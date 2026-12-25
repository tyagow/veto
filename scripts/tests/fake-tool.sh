#!/usr/bin/env bash
# Stands in for each tool of Apple in the tests. run.sh links it under the name of the tool, first on the PATH.
# Each call goes to $FAKE_CALLS. FAKE_FAIL_AT=3 makes the third call fail. FAKE_STATUS is the answer of the notary.
set -euo pipefail
TOOL="$(basename "$0")"
LAST=""
for ARG in "$@"; do LAST="$ARG"; done
# An answer about this Mac that build.sh may live without: not a step.
[[ "$TOOL" != xcode-select ]] || exit 1

echo "$TOOL $*" >> "$FAKE_CALLS"
if [[ "$(($(wc -l < "$FAKE_CALLS")))" == "${FAKE_FAIL_AT:-none}" ]]; then echo "fake $TOOL failed" >&2; exit 7; fi

after() { # the argument that follows $1
  local wanted="$1" previous="" arg
  shift
  for arg in "$@"; do [[ "$previous" != "$wanted" ]] || { echo "$arg"; return; }; previous="$arg"; done
}

case "$TOOL $*" in
  "swift build "*)
    ARCH="$(after --arch "$@")"
    FOLDER="$PWD/.build/${ARCH:-host}/release"
    if [[ "$LAST" == --show-bin-path ]]; then echo "$FOLDER"; exit 0; fi
    mkdir -p "$FOLDER"; echo "code for ${ARCH:-host}" > "$FOLDER/Apresentacao"; chmod +x "$FOLDER/Apresentacao" ;;
  "swift "*) mkdir -p "$LAST" ;;
  "iconutil "*) echo icon > "$LAST" ;;
  "lipo -create "*) cat "$2" "$3" > "$LAST"; chmod +x "$LAST" ;;
  "lipo "*" -verify_arch "*) [[ $# -eq 3 ]] && grep -q "$3" "$1" ;;
  "security find-identity "*) cat "$FAKE_IDENTITIES" ;;
  "codesign --verify "*) [[ -f "$LAST/Contents/_CodeSignature/CodeResources" ]] ;;
  "codesign --force "*)
    [[ ! -d "$LAST/Contents" ]] || { mkdir -p "$LAST/Contents/_CodeSignature"; echo "$*" > "$LAST/Contents/_CodeSignature/CodeResources"; } ;;
  "ditto -c "*) tar -cf "$LAST" -C "$(dirname "$4")" "$(basename "$4")" ;;
  "ditto -x "*) mkdir -p "$LAST"; tar -xf "$3" -C "$LAST" ;;
  "ditto "*) cp -R "$1" "$2" ;;
  "xcrun --find "*) echo "/fake/$LAST" ;;
  "xcrun notarytool submit "*)
    echo "Current status: In Progress..." >&2
    echo "{\"path\":\"$4\",\"message\":\"Processing complete\",\"id\":\"1111-2222\",\"status\":\"${FAKE_STATUS:-Accepted}\"}"
    exit "${FAKE_SUBMIT_CODE:-0}" ;;
  "xcrun notarytool log "*) echo '{"issues":[{"message":"The signature does not include a secure timestamp."}]}' ;;
  "xcrun stapler staple "*) echo ticket > "$LAST/Contents/CodeResources" ;;
  "xcrun stapler validate "*) [[ -f "$LAST/Contents/CodeResources" ]] ;;
  "spctl "*) printf '%s: accepted\nsource=%s\n' "$LAST" "${FAKE_SOURCE:-Notarized Developer ID}" >&2 ;;
esac
