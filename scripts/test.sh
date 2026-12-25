#!/usr/bin/env bash
# Runs the tests. They use invisible windows, a private pasteboard, no sound and no network (see Tests/QuietTestDesk).
#
#   ./scripts/test.sh                    every test
#   ./scripts/test.sh --filter <regex>   only the tests whose name matches
#
# SWIFT_BUILD_JOBS=4 limits the build jobs.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

FLAGS=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --filter) FLAGS+=(--filter "${2:?--filter needs a regex}"); shift 2 ;;
    *) echo "ERROR: Unknown option '$1' (supported: --filter <regex>)" >&2; exit 1 ;;
  esac
done
[[ -z "${SWIFT_BUILD_JOBS:-}" ]] || FLAGS+=(-j "$SWIFT_BUILD_JOBS")

DEVELOPER_DIR_ACTIVE="$(xcode-select -p 2>/dev/null || true)"
if [[ "$DEVELOPER_DIR_ACTIVE" == "/Library/Developer/CommandLineTools"* ]]; then
  # Git hooks and xcrun may export SDKROOT=MacOSX27.0.sdk / MacOSX.sdk which lacks SwiftUIMacros under CLT.
  if [[ -d "/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk" ]]; then
    if [[ -z "${SDKROOT:-}" || "${SDKROOT}" == *"MacOSX27."* || "${SDKROOT}" == *"MacOSX.sdk" ]]; then
      export SDKROOT="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
    fi
  fi
  if [[ -f "/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib" ]]; then
    FLAGS+=(-Xswiftc -load-plugin-library -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib)
  fi
fi

# Each test has its own preference domain with a UUID in its name, and macOS keeps the empty file. Remove only those.
# Leftovers only: several runs share this Mac's $TMPDIR and preference folder, and a run that
# ends must never delete the folders and defaults of a run still in progress. A test makes and removes its own folder in
# seconds, and a full run stays under two hours, so nothing touched in the last 3 hours is swept.
sweep() {
  local prefs="$HOME/Library/Preferences" uuid='[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}'
  find -E "$prefs" -maxdepth 1 -type f -mmin +180 -regex "$prefs/(com\.tiago\.)?minibox[^/]*${uuid}[^/]*\.plist" -delete 2>/dev/null || true
  find -E "${TMPDIR:-/tmp}" -maxdepth 1 -mmin +180 -regex ".*/minibox\.(test|preview)\.[^/]*${uuid}" -exec rm -rf {} + 2>/dev/null || true
  find -E "${TMPDIR:-/tmp}/minibox-tests" -mindepth 1 -maxdepth 1 -mmin +180 -regex ".*${uuid}" -exec rm -rf {} + 2>/dev/null || true
}
trap sweep EXIT

# Hundreds of tests with real windows at once starve each other on the main thread, and the ones that wait give up.
export SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH="${SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH:-8}"

if [[ ${#FLAGS[@]} -gt 0 ]]; then
  swift test "${FLAGS[@]}"
else
  swift test
fi
