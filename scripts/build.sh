#!/usr/bin/env bash
# Builds Veto.app into dist/. The target, the binary and the bundle id keep the first name of the app, Apresentacao,
# so macOS keeps the permissions of a copy that is already installed.
#
#   ./scripts/build.sh             builds dist/Veto.app
#   ./scripts/build.sh --install   also puts it in /Applications and opens it
#   ./scripts/build.sh --zip       makes dist/Veto-v<version>-macos-<arch>.zip and its .sha256
#   ./scripts/build.sh --version   prints the version
#   ./scripts/build.sh --universal <folder> [--dry-run]
#                                  for scripts/release.sh: <folder>/Veto.app for both processors, not signed
#
# SWIFT_BUILD_JOBS=4 limits the build jobs. VETO_SIGN_IDENTITY="Developer ID Application: ..." signs with that identity.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PRODUCT="Apresentacao"
APP_NAME="Veto"
DISPLAY_NAME="Veto"
BUNDLE_ID="com.tiago.apresentacao"
VERSION="$(sed -n 's/.*static let version = "\(.*\)"/\1/p' "$ROOT_DIR/Sources/MiniBoxPresentation/PresentationCapture.swift")"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "ERROR: no version in PresentationCapture.swift" >&2; exit 1; }
APP_BUNDLE="$ROOT_DIR/dist/${APP_NAME}.app"
INSTALL=false
ZIP=false
UNIVERSAL=""

case "${1:-}" in
  "") ;;
  --install) INSTALL=true ;;
  --zip) ZIP=true ;;
  --version) echo "$VERSION"; exit 0 ;;
  --universal) UNIVERSAL="${2:?--universal needs a folder}"; APP_BUNDLE="$UNIVERSAL/${APP_NAME}.app" ;;
  *) echo "ERROR: Unknown option '$1' (supported: --install, --zip, --version, --universal)" >&2; exit 1 ;;
esac

cd "$ROOT_DIR"
DEVELOPER_DIR_ACTIVE="$(xcode-select -p 2>/dev/null || true)"
if [[ "$DEVELOPER_DIR_ACTIVE" == "/Library/Developer/CommandLineTools"* && -z "${SDKROOT:-}" && -d "/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk" ]]; then
  export SDKROOT="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
fi

BUILD_NUMBER="$(date '+%Y%m%d%H%M')"
echo "==> Building ${DISPLAY_NAME} v${VERSION} (build ${BUILD_NUMBER}, release)..."
BUILD_FLAGS=(-c release --product "$PRODUCT")
[[ -z "${SWIFT_BUILD_JOBS:-}" ]] || BUILD_FLAGS+=(-j "$SWIFT_BUILD_JOBS")
if [[ -z "$UNIVERSAL" ]]; then
  swift build "${BUILD_FLAGS[@]}"
  BIN_PATH="$(swift build -c release --show-bin-path)/${PRODUCT}"
else
  # One build for each processor: two in one command need the whole Xcode, and this works with the Command Line Tools.
  BIN_PATH="$UNIVERSAL/universal"
  LIPO=(lipo -create "$UNIVERSAL/arm64" "$UNIVERSAL/x86_64" -output "$BIN_PATH")
  for ARCH in arm64 x86_64; do
    echo "+ swift build ${BUILD_FLAGS[*]} --arch $ARCH"
    [[ "${3:-}" != --dry-run ]] || continue
    swift build "${BUILD_FLAGS[@]}" --arch "$ARCH"
    SLICE="$(swift build -c release --arch "$ARCH" --show-bin-path)/${PRODUCT}"
    cp "$SLICE" "$UNIVERSAL/$ARCH"
  done
  echo "+$(printf ' %q' "${LIPO[@]}")"
  [[ "${3:-}" != --dry-run ]] || exit 0
  "${LIPO[@]}"
fi

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/${PRODUCT}"
strip -x "$APP_BUNDLE/Contents/MacOS/${PRODUCT}"

ICONSET_DIR="$(dirname "$APP_BUNDLE")/Veto.iconset"
rm -rf "$ICONSET_DIR"
swift "$ROOT_DIR/scripts/generate-icon.swift" "$ICONSET_DIR"
iconutil -c icns "$ICONSET_DIR" -o "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET_DIR"

cat > "$APP_BUNDLE/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>${PRODUCT}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${DISPLAY_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>${DISPLAY_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key>
            <string>${BUNDLE_ID}.url</string>
            <key>CFBundleURLSchemes</key>
            <array>
                <string>veto</string>
            </array>
        </dict>
    </array>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsArbitraryLoads</key>
        <true/>
    </dict>
    <key>NSLocalNetworkUsageDescription</key>
    <string>O Veto pergunta para a sua IA particular, que pode estar em outro computador da sua rede.</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>Para você falar com o Estúdio e com o Chat. O som vira texto neste Mac. As vozes ao vivo, se você ligar uma, mandam o som para a OpenAI ou o Google.</string>
    <key>NSSpeechRecognitionUsageDescription</key>
    <string>Para transformar a sua fala em texto neste Mac, com o reconhecimento de fala da Apple.</string>
    <key>NSScreenCaptureUsageDescription</key>
    <string>O Veto tira uma foto da tela só quando você pede. A IA que você escolheu lê a foto, e uma IA online a recebe. O histórico fica neste Mac, e você pode desligar.</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>Para ler a página do link que você copiou, no navegador onde você já entrou com o seu login. O Veto não vê a sua senha.</string>
    <key>NSCameraUsageDescription</key>
    <string>Para mover o Painel com a mão. A câmera funciona só com o Painel aberto, e nenhuma imagem é guardada.</string>
</dict>
</plist>
EOF
plutil -lint "$APP_BUNDLE/Contents/Info.plist" >/dev/null

# macOS shows these texts, so they follow the language of the Mac and not the one in the settings of the app.
# A Mac in Portuguese reads the texts above. Any other Mac reads the English ones, as the interface does.
mkdir -p "$APP_BUNDLE/Contents/Resources/pt-BR.lproj" "$APP_BUNDLE/Contents/Resources/en.lproj"
echo "\"CFBundleDisplayName\" = \"${DISPLAY_NAME}\";" > "$APP_BUNDLE/Contents/Resources/pt-BR.lproj/InfoPlist.strings"
cat > "$APP_BUNDLE/Contents/Resources/en.lproj/InfoPlist.strings" <<EOF
"CFBundleDisplayName" = "${DISPLAY_NAME}";
"NSLocalNetworkUsageDescription" = "Veto asks your own AI, which may be on another computer in your network.";
"NSMicrophoneUsageDescription" = "So you can talk to the Studio and to the Chat. The sound becomes text on this Mac. The live voices, if you turn one on, send the sound to OpenAI or Google.";
"NSSpeechRecognitionUsageDescription" = "To turn your speech into text on this Mac, with Apple speech recognition.";
"NSScreenCaptureUsageDescription" = "Veto takes a picture of the screen only when you ask. The AI you chose reads the picture, and an online AI receives it. The history stays on this Mac, and you can turn it off.";
"NSAppleEventsUsageDescription" = "To read the page of the link you copied, in the browser where you are already signed in. Veto does not see your password.";
"NSCameraUsageDescription" = "To move the Panel with your hand. The camera works only while the Panel is open, and no picture is kept.";
EOF
plutil -lint "$APP_BUNDLE/Contents/Resources/"{pt-BR,en}.lproj/InfoPlist.strings >/dev/null

if [[ -n "$UNIVERSAL" ]]; then echo "==> Built, not signed: $APP_BUNDLE"; exit 0; fi

# Without an identity the signature is ad hoc: macOS asks for the permissions again after each build.
SIGN_IDENTITY="${VETO_SIGN_IDENTITY:-}"
[[ -n "$SIGN_IDENTITY" ]] || echo "NOTE: ad hoc signature. macOS will ask for the permissions again after each build." >&2
codesign --force --sign "${SIGN_IDENTITY:--}" --identifier "$BUNDLE_ID" "$APP_BUNDLE"
codesign --verify --strict "$APP_BUNDLE"
echo "==> Built: $APP_BUNDLE"

if [[ "$ZIP" == true ]]; then
  ZIP_FILE="$ROOT_DIR/dist/${APP_NAME}-v${VERSION}-macos-$(uname -m).zip"
  rm -f "$ZIP_FILE" "$ZIP_FILE.sha256"
  ditto -c -k --keepParent "$APP_BUNDLE" "$ZIP_FILE"
  (cd "$ROOT_DIR/dist" && shasum -a 256 "$(basename "$ZIP_FILE")" > "$ZIP_FILE.sha256")
  echo "==> Zip: $ZIP_FILE"
  # True with a Developer ID signature too: Apple did not notarize this zip.
  echo "NOTE: this zip is not notarized: macOS blocks it on another Mac until the person allows it in System Settings > Privacy & Security. scripts/release.sh makes one that opens."
fi

if [[ "$INSTALL" == true ]]; then
  TARGET_APP="/Applications/${APP_NAME}.app"
  STAGED_APP="/Applications/.${APP_NAME}.app.staging.$$"
  rm -rf "$STAGED_APP"
  ditto "$APP_BUNDLE" "$STAGED_APP"
  RUNNING="^/Applications/${APP_NAME}\\.app/Contents/MacOS/${PRODUCT}"
  pkill -f "$RUNNING" || true
  # macOS refuses to open an app whose old process is still closing (error -600).
  for _ in $(seq 1 50); do pgrep -f "$RUNNING" >/dev/null || break; sleep 0.1; done
  if [[ -d "$TARGET_APP" && "$(plutil -extract CFBundleIdentifier raw "$TARGET_APP/Contents/Info.plist" 2>/dev/null)" != "$BUNDLE_ID" ]]; then
    echo "ERROR: $TARGET_APP is another app" >&2; rm -rf "$STAGED_APP"; exit 1
  fi
  rm -rf "$TARGET_APP"
  mv "$STAGED_APP" "$TARGET_APP"
  # One copy on this Mac: Spotlight must never offer a second app with the same shortcuts and dot.
  rm -rf "$APP_BUNDLE"
  # Only the dot: a window that opens by itself after a build would take the keyboard.
  open -g "$TARGET_APP" --args --quiet
  echo "==> Installed and opened: ${TARGET_APP}"
fi
