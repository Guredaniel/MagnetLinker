#!/usr/bin/env bash
set -euo pipefail

INSTALL_APP=false
for arg in "$@"; do
  case "$arg" in
    --install)
      INSTALL_APP=true
      ;;
    -h|--help)
      echo "Usage: $0 [--install]"
      echo "  --install  Quit MagnetLinker, copy to /Applications, refresh LaunchServices, and relaunch."
      exit 0
      ;;
    *)
      echo "Unknown option: $arg" >&2
      exit 1
      ;;
  esac
done

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_PATH="$PROJECT_ROOT/dist/MagnetLinker.app"
CONTENTS_PATH="$APP_PATH/Contents"
BUILD_PATH="$PROJECT_ROOT/.build/arm64"

swift build --package-path "$PROJECT_ROOT" --triple arm64-apple-macosx27.0 \
  --configuration release --product MagnetLinker --build-path "$BUILD_PATH"
BIN_PATH="$(swift build --package-path "$PROJECT_ROOT" --triple arm64-apple-macosx27.0 \
  --configuration release --product MagnetLinker --build-path "$BUILD_PATH" --show-bin-path)"

mkdir -p "$CONTENTS_PATH/MacOS" "$CONTENTS_PATH/Resources"
cp "$BIN_PATH/MagnetLinker" "$CONTENTS_PATH/MacOS/MagnetLinker"
cp "$PROJECT_ROOT/Resources/icon.icns" "$CONTENTS_PATH/Resources/AppIcon.icns"
cp "$PROJECT_ROOT/Resources/icon.png" "$CONTENTS_PATH/Resources/icon.png"
chmod 755 "$CONTENTS_PATH/MacOS/MagnetLinker"

cat > "$CONTENTS_PATH/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>MagnetLinker</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.magnetlinker.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>MagnetLinker</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.5.0</string>
    <key>CFBundleVersion</key>
    <string>3</string>
    <key>LSMinimumSystemVersion</key>
    <string>27.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsLocalNetworking</key>
        <true/>
    </dict>
    <key>NSLocalNetworkUsageDescription</key>
    <string>MagnetLinker connects to your configured qBittorrent server.</string>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key>
            <string>Magnet Link</string>
            <key>CFBundleURLSchemes</key>
            <array>
                <string>magnet</string>
            </array>
        </dict>
    </array>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key>
            <string>BitTorrent Document</string>
            <key>CFBundleTypeRole</key>
            <string>Viewer</string>
            <key>LSHandlerRank</key>
            <string>Alternate</string>
            <key>CFBundleTypeExtensions</key>
            <array>
                <string>torrent</string>
            </array>
            <key>LSItemContentTypes</key>
            <array>
                <string>org.bittorrent.torrent</string>
            </array>
        </dict>
    </array>
</dict>
</plist>
PLIST

plutil -lint "$CONTENTS_PATH/Info.plist"
codesign --force --deep --sign - --identifier com.magnetlinker.app "$APP_PATH"
codesign --verify --deep --strict "$APP_PATH"
echo "Built $APP_PATH"

if [[ "$INSTALL_APP" == true ]]; then
  INSTALL_PATH="/Applications/MagnetLinker.app"
  LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

  osascript -e 'tell application id "com.magnetlinker.app" to quit' >/dev/null 2>&1 || true
  pkill -x MagnetLinker >/dev/null 2>&1 || true
  sleep 0.5

  rm -rf "$INSTALL_PATH"
  cp -R "$APP_PATH" "$INSTALL_PATH"

  if [[ -x "$LSREGISTER" ]]; then
    "$LSREGISTER" -f "$INSTALL_PATH"
  fi

  open "$INSTALL_PATH"
  echo "Installed and launched $INSTALL_PATH"
fi