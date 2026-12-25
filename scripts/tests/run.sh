#!/usr/bin/env bash
# Tests scripts/build.sh and scripts/release.sh with fake tools, on macOS and on Linux. Nothing is built, signed or sent.
#
#   ./scripts/tests/run.sh
#
# They prove the order, the stops and the names. They do not prove that Apple accepts the app: only a real release does.
set -euo pipefail

SCRIPTS="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEMP="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$TEMP"' EXIT
REPO="$TEMP/a repo"   # The space is part of the test.
OUT="$TEMP/output"
FINAL="$REPO/dist/Veto-v9.8.7"
ZIP="Veto-v9.8.7-macos-universal.zip"
HASH="AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"
FAILED=0

mkdir -p "$TEMP/bin"
for TOOL in swift codesign xcrun lipo hdiutil ditto spctl security strip iconutil plutil xcode-select gh curl open pkill pgrep; do
  cp "$SCRIPTS/tests/fake-tool.sh" "$TEMP/bin/$TOOL"
  chmod +x "$TEMP/bin/$TOOL"
done
export PATH="$TEMP/bin:$PATH" FAKE_CALLS="$TEMP/calls" FAKE_IDENTITIES="$TEMP/identities"
unset VETO_SIGN_IDENTITY VETO_NOTARY_PROFILE SWIFT_BUILD_JOBS
# Nothing may read or print these.
export APPLE_PASSWORD="hunter2-secret" NOTARY_PASSWORD="hunter2-secret"

ok() { echo "ok    $1"; }
bad() { echo "FAIL  $1"; FAILED=$((FAILED + 1)); }
check() { local name="$1"; shift; if "$@"; then ok "$name"; else bad "$name"; fi; }
not() { ! "$@"; }
says() { grep -qF -- "$1" "$OUT"; }
called() { grep -qE -- "$1" "$FAKE_CALLS"; }

fresh() { # a small copy of the repository, with one commit
  rm -rf "$REPO"
  mkdir -p "$REPO/Sources/MiniBoxPresentation"
  cp -R "$SCRIPTS" "$REPO/scripts"
  echo '    package static let version = "9.8.7"' > "$REPO/Sources/MiniBoxPresentation/PresentationCapture.swift"
  printf 'dist/\n.build/\n' > "$REPO/.gitignore"
  printf '  1) %s "Developer ID Application: Someone (TEAM123456)"\n  2) BBBB "Apple Development: Someone (OTHER)"\n     2 valid identities found\n' "$HASH" > "$FAKE_IDENTITIES"
  git -C "$REPO" init -q
  commit
}
commit() { git -C "$REPO" add -A; git -C "$REPO" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false commit -qm test; }
run() { # runs a script of the copy: CODE, $OUT and $FAKE_CALLS say what it did
  : > "$FAKE_CALLS"
  CODE=0
  "$REPO/scripts/$1" "${@:2}" > "$OUT" 2>&1 < /dev/null || CODE=$?
}
passed() { [[ "$CODE" == 0 ]] || { cat "$OUT"; return 1; }; }
stopped() { [[ "$CODE" != 0 && ! -e "$FINAL" && ! -e "$REPO/dist/.release-work" ]]; }
calls() { sed -e "s|$REPO|REPO|g" "$FAKE_CALLS"; }
same_calls() { # the calls are the lines of stdin, in that order
  cat > "$TEMP/expected"
  calls | diff "$TEMP/expected" -
}

echo "== build.sh"
fresh
no_arguments() { passed && same_calls <<'CALLS'
swift build -c release --product Apresentacao
swift build -c release --show-bin-path
strip -x REPO/dist/Veto.app/Contents/MacOS/Apresentacao
swift REPO/scripts/generate-icon.swift REPO/dist/Veto.iconset
iconutil -c icns REPO/dist/Veto.iconset -o REPO/dist/Veto.app/Contents/Resources/AppIcon.icns
plutil -lint REPO/dist/Veto.app/Contents/Info.plist
plutil -lint REPO/dist/Veto.app/Contents/Resources/pt-BR.lproj/InfoPlist.strings REPO/dist/Veto.app/Contents/Resources/en.lproj/InfoPlist.strings
codesign --force --sign - --identifier com.tiago.apresentacao REPO/dist/Veto.app
codesign --verify --strict REPO/dist/Veto.app
CALLS
}
run build.sh
check "with no arguments it builds for this Mac with an ad hoc signature" no_arguments

export VETO_SIGN_IDENTITY="Developer ID Application: Someone (TEAM123456)"
run build.sh --zip
unset VETO_SIGN_IDENTITY
check "--zip says that macOS blocks it, with a Developer ID signature too: it is not notarized" says "macOS blocks it on another Mac"

echo "== release.sh: a good release"
fresh
export VETO_NOTARY_PROFILE="some-profile"
run release.sh
unset VETO_NOTARY_PROFILE
SIGN="codesign --force --options runtime --timestamp --sign $HASH"
right_order() { passed && same_calls <<CALLS
xcrun --find notarytool
xcrun --find stapler
security find-identity -v -p codesigning
xcrun notarytool history --keychain-profile some-profile
swift build -c release --product Apresentacao --arch arm64
swift build -c release --arch arm64 --show-bin-path
swift build -c release --product Apresentacao --arch x86_64
swift build -c release --arch x86_64 --show-bin-path
lipo -create REPO/dist/.release-work/arm64 REPO/dist/.release-work/x86_64 -output REPO/dist/.release-work/universal
strip -x REPO/dist/.release-work/Veto.app/Contents/MacOS/Apresentacao
swift REPO/scripts/generate-icon.swift REPO/dist/.release-work/Veto.iconset
iconutil -c icns REPO/dist/.release-work/Veto.iconset -o REPO/dist/.release-work/Veto.app/Contents/Resources/AppIcon.icns
plutil -lint REPO/dist/.release-work/Veto.app/Contents/Info.plist
plutil -lint REPO/dist/.release-work/Veto.app/Contents/Resources/pt-BR.lproj/InfoPlist.strings REPO/dist/.release-work/Veto.app/Contents/Resources/en.lproj/InfoPlist.strings
lipo REPO/dist/.release-work/Veto.app/Contents/MacOS/Apresentacao -verify_arch arm64
lipo REPO/dist/.release-work/Veto.app/Contents/MacOS/Apresentacao -verify_arch x86_64
$SIGN --entitlements REPO/scripts/entitlements.plist REPO/dist/.release-work/Veto.app
codesign --verify --deep --strict --verbose=2 REPO/dist/.release-work/Veto.app
ditto -c -k --keepParent REPO/dist/.release-work/Veto.app REPO/dist/.release-work/upload.zip
xcrun notarytool submit REPO/dist/.release-work/upload.zip --keychain-profile some-profile --wait --timeout 2h --output-format json
xcrun stapler staple REPO/dist/.release-work/Veto.app
ditto -c -k --keepParent REPO/dist/.release-work/Veto.app REPO/dist/.release-work/result/$ZIP
ditto -x -k REPO/dist/.release-work/result/$ZIP REPO/dist/.release-work/check
codesign --verify --deep --strict --verbose=2 REPO/dist/.release-work/check/Veto.app
xcrun stapler validate REPO/dist/.release-work/check/Veto.app
spctl --assess --type execute --verbose=4 REPO/dist/.release-work/check/Veto.app
CALLS
}
check "every step runs once, in the right order" right_order
STEPS="$(($(wc -l < "$FAKE_CALLS")))"
grep '^ *+ ' "$OUT" | sed "s/$HASH/IDENTITY/" > "$TEMP/real-commands" || true
only_result() { [[ "$(cd "$REPO/dist" && find . -type f | sort)" == "$(printf './Veto-v9.8.7/%s\n./Veto-v9.8.7/%s.sha256' "$ZIP" "$ZIP")" ]]; }
check "dist has the zip and its sha256, and nothing else" only_result
right_sum() { (cd "$FINAL" && shasum -a 256 -c "$ZIP.sha256" >/dev/null 2>&1); }
check "the sha256 is the one of the zip" right_sum
whole_app() {
  rm -rf "$TEMP/app"; mkdir "$TEMP/app"
  tar -xf "$FINAL/$ZIP" -C "$TEMP/app" 2>/dev/null &&
    [[ -f "$TEMP/app/Veto.app/Contents/CodeResources" && -f "$TEMP/app/Veto.app/Contents/_CodeSignature/CodeResources" ]] &&
    grep -q arm64 "$TEMP/app/Veto.app/Contents/MacOS/Apresentacao" && grep -q x86_64 "$TEMP/app/Veto.app/Contents/MacOS/Apresentacao"
}
check "the app in the zip has both processors, the signature and the ticket" whole_app
check "it prints the command to publish" says "gh release create v9.8.7"
check "it publishes nothing" not called '^(gh|curl) '
no_secret() { [[ "$CODE" == 0 ]] && ! grep -q hunter2 "$OUT" "$FAKE_CALLS" && ! called '--(password|apple-id|key|key-id|issuer)( |=|$)'; }
check "no password in the output or in an argument" no_secret

FIRST="$(cat "$FINAL/$ZIP.sha256" 2>/dev/null || true)"
mkdir -p "$REPO/dist"; echo leftover > "$REPO/dist/note"
run release.sh
second() { passed && right_sum && whole_app && [[ -n "$FIRST" && -f "$REPO/dist/note" && ! -e "$FINAL/result" && "$(find "$FINAL" -type f | wc -l)" -eq 2 ]]; }
check "a second run replaces the result" second

echo "== release.sh: each failure stops"
fresh
each_failure() {
  local n
  [[ "$STEPS" -gt 20 ]] || { echo "the good release did not run"; return 1; }
  for ((n = 1; n <= STEPS; n++)); do
    FAKE_FAIL_AT="$n" run release.sh
    stopped || { echo "step $n failed and the release did not stop, or left files:"; sed -n "${n}p" "$FAKE_CALLS"; return 1; }
    [[ "$(($(wc -l < "$FAKE_CALLS")))" == "$n" ]] || { echo "step $n failed and other steps ran after it:"; calls | tail -n 2; return 1; }
    says ERROR || { echo "step $n failed with no message"; return 1; }
  done
}
check "a failure at any of the $STEPS steps stops there and leaves nothing" each_failure

keeps_old() {
  local before
  run release.sh; passed || return 1
  before="$(cat "$FINAL/$ZIP.sha256")"
  FAKE_FAIL_AT="$STEPS" run release.sh
  [[ "$CODE" != 0 && "$(cat "$FINAL/$ZIP.sha256")" == "$before" ]] && right_sum
}
check "a failure keeps the good result of the run before" keeps_old

fresh
FAKE_STATUS=Invalid run release.sh
invalid() { stopped && says "does not include a secure timestamp" && says "Invalid" && not called 'stapler (staple|validate)'; }
check "notarization Invalid with exit code 0 stops and shows the log" invalid
FAKE_STATUS=Invalid FAKE_SUBMIT_CODE=69 run release.sh
check "notarization Invalid with an error code stops and shows the log" invalid
FAKE_STATUS="In Progress" run release.sh
check "a notarization that did not end stops" stopped
FAKE_SOURCE="Developer ID" run release.sh
check "Gatekeeper that accepts for another reason than the notarization stops" stopped

: > "$FAKE_IDENTITIES"
run release.sh
no_certificate() { stopped && says "Developer ID Application" && not called '^swift'; }
check "no certificate stops before the build" no_certificate
printf '  1) A1 "Developer ID Application: One (T1)"\n  2) B2 "Developer ID Application: Two (T2)"\n' > "$FAKE_IDENTITIES"
run release.sh
check "two certificates and no choice stops before the build" no_certificate
VETO_SIGN_IDENTITY="Developer ID Application: Two (T2)" run release.sh
chosen() { passed && called '--sign B2 ' && not called '--sign A1 '; }
check "VETO_SIGN_IDENTITY chooses one" chosen

fresh
echo change >> "$REPO/.gitignore"
run release.sh
check "changes with no commit stop" stopped
fresh
git -C "$REPO" tag v9.8.7
echo change >> "$REPO/.gitignore"; commit
run release.sh
check "a version that another commit already has stops" stopped

fresh
run release.sh --password=hunter2-secret
unknown() { stopped && not says hunter2 && [[ ! -s "$FAKE_CALLS" ]]; }
check "an unknown option stops and is not repeated in the output" unknown

mkdir -p "$REPO/dist/.release-work"; echo $$ > "$REPO/dist/.release-work/pid"
run release.sh
busy() { [[ "$CODE" != 0 && -f "$REPO/dist/.release-work/pid" && ! -s "$FAKE_CALLS" ]]; }
check "two releases at the same time: the second stops and does not touch the first" busy
# No process has this number: a run that was killed.
echo 99999999 > "$REPO/dist/.release-work/pid"
run release.sh
check "the rest of a killed run does not block the next one" passed

echo "== release.sh: signs from the inside out"
fresh
# The icon tool is the last one that writes into the app: here it also leaves code inside code.
cat > "$TEMP/bin/iconutil" <<'NESTED'
#!/usr/bin/env bash
set -e
for LAST in "$@"; do :; done
echo icon > "$LAST"
INNER="$(dirname "$LAST")/../Frameworks/Some Kit.framework"
mkdir -p "$INNER"; echo lib > "$INNER/libinner.dylib"
NESTED
run release.sh
inside_out() { passed && grep '^codesign --force' "$FAKE_CALLS" | sed -e "s|^$SIGN ||" -e "s|$REPO/dist/.release-work/||" -e "s|$REPO|REPO|" > "$TEMP/signed" && diff "$TEMP/signed" - <<'CALLS'
Veto.app/Contents/Frameworks/Some Kit.framework/libinner.dylib
Veto.app/Contents/Frameworks/Some Kit.framework
--entitlements REPO/scripts/entitlements.plist Veto.app
CALLS
}
check "the library, then its framework, then the app, and only the app has the entitlements" inside_out
cp "$SCRIPTS/tests/fake-tool.sh" "$TEMP/bin/iconutil"

echo "== release.sh --dry-run"
fresh
: > "$FAKE_IDENTITIES"
VETO_NOTARY_PROFILE=some-profile run release.sh --dry-run
dry() { passed && [[ ! -s "$FAKE_CALLS" && ! -e "$REPO/dist" && ! -e "$REPO/.build" ]]; }
check "it runs no tool and writes nothing, with no certificate" dry
grep '^ *+ ' "$OUT" > "$TEMP/dry-commands" || true
same_commands() { [[ -s "$TEMP/dry-commands" ]] && diff "$TEMP/real-commands" "$TEMP/dry-commands"; }
check "it prints the commands of the real run" same_commands

echo "== entitlements.plist and the workflows"
entitlements() {
  python3 - "$SCRIPTS/entitlements.plist" <<'PYTHON'
import pathlib, plistlib, sys
raw = pathlib.Path(sys.argv[1]).read_bytes()
# Some versions of macOS close an app when the entitlements in its signature have a comment.
assert b"<!--" not in raw, "a comment"
assert plistlib.loads(raw) == {"com.apple.security.automation.apple-events": True, "com.apple.security.device.audio-input": True, "com.apple.security.device.camera": True}
PYTHON
}
check "only the microphone, the camera and Apple events, with no comment" entitlements
workflows() {
  local files=("$SCRIPTS"/../.github/workflows/*.yml)
  [[ -f "${files[0]}" ]] || return 1
  not grep -nE 'release\.sh|secrets\.|pull_request_target|: *write' "${files[@]}" || return 1
  grep -q '^permissions:$' "${files[@]}" && grep -q 'timeout-minutes:' "${files[@]}" || return 1
  [[ "$(cat "${files[@]}" | grep -cE '^ *(- )?uses:')" == "$(cat "${files[@]}" | grep -cE '^ *(- )?uses: [^@ ]+@[0-9a-f]{40}( |$)')" ]]
}
check "the workflow has no secret, no write permission and no release, and its actions are pinned" workflows

if [[ "$FAILED" != 0 ]]; then echo "$FAILED failed"; exit 1; fi
echo "All passed"
