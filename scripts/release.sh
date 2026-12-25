#!/usr/bin/env bash
# Makes the download of Veto: both processors, signed with a Developer ID, notarized by Apple and checked.
# The result is dist/Veto-v<version>/ with the zip and its .sha256. It publishes nothing: it prints the command that does.
#
#   ./scripts/release.sh             makes the download
#   ./scripts/release.sh --dry-run   prints each command and runs none. It needs no certificate
#
# VETO_SIGN_IDENTITY="Developer ID Application: ..." chooses a certificate when this Mac has more than one.
# VETO_NOTARY_PROFILE is the keychain profile of notarytool (veto-notary if not set). The password stays in the keychain.
# The first time: docs/RELEASE.md.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROFILE="${VETO_NOTARY_PROFILE:-veto-notary}"
DRY_RUN=false

die() { echo "ERROR: $*" >&2; exit 1; }
show() { echo "+$(printf ' %q' "$@")"; }
run() {
  show "$@"
  [[ "$DRY_RUN" == false ]] || return 0
  "$@" || die "this step failed: $1 ${2:-}. Nothing was published, and no new result was left."
}

# The option is not repeated in the message: it may be a password typed by mistake.
[[ $# -le 1 ]] || die "too many options (supported: --dry-run)"
case "${1:-}" in
  "") ;;
  --dry-run) DRY_RUN=true ;;
  *) die "unknown option (supported: --dry-run)" ;;
esac

cd "$ROOT_DIR"
VERSION="$(./scripts/build.sh --version)"
NAME="Veto-v${VERSION}"
FINAL="$ROOT_DIR/dist/$NAME"
WORK="$ROOT_DIR/dist/.release-work"   # Beside the result, so that the last step is one rename.
APP="$WORK/Veto.app"
ZIP="$NAME-macos-universal.zip"
COMMIT="$(git rev-parse HEAD)"

if [[ "$DRY_RUN" == false ]]; then
  # The folder is also the lock: only one release at a time.
  mkdir -p "$ROOT_DIR/dist"
  if ! mkdir "$WORK" 2>/dev/null; then
    OTHER="$(cat "$WORK/pid" 2>/dev/null || true)"
    if [[ -z "$OTHER" ]] || kill -0 "$OTHER" 2>/dev/null; then
      die "another release is running (process ${OTHER:-unknown}). If it is not, delete $WORK"
    fi
    rm -rf "$WORK"
    mkdir "$WORK"
  fi
  trap 'rm -rf "$WORK"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM HUP
  echo $$ > "$WORK/pid"

  [[ -z "$(git status --porcelain)" ]] || die "there are changes with no commit. The download must be the code of one commit."
  TAGGED="$(git rev-parse -q --verify "refs/tags/v$VERSION^{commit}" || true)"
  [[ -z "$TAGGED" || "$TAGGED" == "$COMMIT" ]] || die "v$VERSION is already another commit. Raise the version in PresentationCapture.swift."
fi

echo "==> What this Mac needs, before the long build"
run xcrun --find notarytool
run xcrun --find stapler
show security find-identity -v -p codesigning
IDENTITY="IDENTITY"
if [[ "$DRY_RUN" == false ]]; then
  security find-identity -v -p codesigning > "$WORK/identities" || die "security could not list the certificates"
  # The hash and not the name: after a renewal two certificates have the same name.
  IDENTITY="$(grep '"Developer ID Application: ' "$WORK/identities" | grep -F -- "${VETO_SIGN_IDENTITY:-Developer ID Application: }" | awk '{print $2}' | sort -u || true)"
  [[ -n "$IDENTITY" ]] || die "no Developer ID Application certificate that fits. See docs/RELEASE.md"
  [[ "$IDENTITY" != *$'\n'* ]] || die "more than one Developer ID Application certificate. Choose one with VETO_SIGN_IDENTITY (its name, or its hash from: security find-identity -v -p codesigning)"
fi
run xcrun notarytool history --keychain-profile "$PROFILE"

echo "==> Build"
show ./scripts/build.sh --universal "$WORK"
if [[ "$DRY_RUN" == true ]]; then
  ./scripts/build.sh --universal "$WORK" --dry-run
else
  ./scripts/build.sh --universal "$WORK" || die "the build failed"
fi
# One processor for each call: the lipo of Xcode 27 reads the second name as one more file.
for ARCH in arm64 x86_64; do run lipo "$APP/Contents/MacOS/Apresentacao" -verify_arch "$ARCH"; done

echo "==> Sign"
SIGN=(codesign --force --options runtime --timestamp --sign "$IDENTITY")
if [[ "$DRY_RUN" == false ]]; then
  # From the inside out: a signature covers the ones inside it. Today Veto has one binary and this list is empty.
  find "$APP/Contents" -depth \
    \( -type d \( -name '*.framework' -o -name '*.app' -o -name '*.xpc' -o -name '*.appex' \) \
    -o -type f \( -name '*.dylib' -o -name '*.so' -o -perm -111 \) ! -path "$APP/Contents/MacOS/Apresentacao" \) > "$WORK/inside"
  while IFS= read -r CODE <&3; do run "${SIGN[@]}" "$CODE"; done 3< "$WORK/inside"
fi
# docs/RELEASE.md gives the reason of each entitlement. Not in the file: a comment there can stop the app from opening.
run "${SIGN[@]}" --entitlements "$ROOT_DIR/scripts/entitlements.plist" "$APP"
run codesign --verify --deep --strict --verbose=2 "$APP"

echo "==> Notarize. Apple receives the app and answers, most times in minutes"
run ditto -c -k --keepParent "$APP" "$WORK/upload.zip"
SUBMIT=(xcrun notarytool submit "$WORK/upload.zip" --keychain-profile "$PROFILE" --wait --timeout 2h --output-format json)
show "${SUBMIT[@]}"
if [[ "$DRY_RUN" == false ]]; then
  SUBMIT_CODE=0
  "${SUBMIT[@]}" > "$WORK/answer.json" || SUBMIT_CODE=$?
  answer() { sed -n "s/.*\"$1\" *: *\"\\([^\"]*\\)\".*/\\1/p" "$WORK/answer.json" | tail -n 1; }
  STATUS="$(answer status)"
  ID="$(answer id)"
  # Both: notarytool can end with code 0 and the status Invalid.
  if [[ "$SUBMIT_CODE" != 0 || "$STATUS" != Accepted ]]; then
    cat "$WORK/answer.json" >&2
    if [[ -n "$ID" ]]; then
      show xcrun notarytool log "$ID" --keychain-profile "$PROFILE" >&2
      xcrun notarytool log "$ID" --keychain-profile "$PROFILE" >&2 || echo "There is no log yet. Run the command above later." >&2
    fi
    die "Apple did not accept the app: status ${STATUS:-unknown}, code $SUBMIT_CODE."
  fi
fi
run xcrun stapler staple "$APP"

echo "==> Zip, and check the copy that a person will get"
run mkdir "$WORK/result"
run ditto -c -k --keepParent "$APP" "$WORK/result/$ZIP"
run ditto -x -k "$WORK/result/$ZIP" "$WORK/check"
run codesign --verify --deep --strict --verbose=2 "$WORK/check/Veto.app"
run xcrun stapler validate "$WORK/check/Veto.app"
GATEKEEPER=(spctl --assess --type execute --verbose=4 "$WORK/check/Veto.app")
show "${GATEKEEPER[@]}"
if [[ "$DRY_RUN" == false ]]; then
  "${GATEKEEPER[@]}" > "$WORK/gatekeeper" 2>&1 || { cat "$WORK/gatekeeper" >&2; die "Gatekeeper refused the app"; }
  cat "$WORK/gatekeeper"
  # With Gatekeeper off, spctl accepts everything. Only this source means that another Mac accepts it too.
  grep -q '^source=Notarized Developer ID$' "$WORK/gatekeeper" || die "Gatekeeper did not accept the app because of the notarization"
  (cd "$WORK/result" && shasum -a 256 "$ZIP" > "$ZIP.sha256") || die "no sha256"
  # One rename gives the final name to the finished folder.
  if [[ -e "$FINAL" ]]; then mv "$FINAL" "$WORK/old"; fi
  if ! mv "$WORK/result" "$FINAL"; then
    [[ ! -e "$WORK/old" ]] || mv "$WORK/old" "$FINAL"
    die "the result could not be moved to $FINAL"
  fi
  echo "==> Ready: $FINAL/$ZIP"
  cat "$FINAL/$ZIP.sha256"
fi

echo
echo "Nothing was published. After you open the app on another Mac and push the commit, this publishes it:"
printf ' %q' gh release create "v$VERSION" "$FINAL/$ZIP" "$FINAL/$ZIP.sha256" --repo tyagow/veto --target "$COMMIT" --title "Veto $VERSION" --generate-notes
echo
