#!/usr/bin/env bash
# Build SimlockBar.app for this Mac. Pass --install to copy it to ~/Applications.
# release.sh sets APP_VERSION, SIGN_IDENTITY and UNIVERSAL for a distributable build.
set -euo pipefail

APP_VERSION="${APP_VERSION:-0.0.0}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
BUILD_FLAGS=(-c release)
if [[ "${UNIVERSAL:-0}" == "1" ]]; then
  BUILD_FLAGS+=(--arch arm64 --arch x86_64)
fi

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="SimlockBar"
BUILD_APP="$ROOT_DIR/build/${APP_NAME}.app"
INSTALL_DIR="${HOME}/Applications"
INSTALL_APP="${INSTALL_DIR}/${APP_NAME}.app"

cd "$ROOT_DIR"
swift build "${BUILD_FLAGS[@]}"

BIN_PATH="$(swift build "${BUILD_FLAGS[@]}" --show-bin-path)/${APP_NAME}"
if [[ ! -x "$BIN_PATH" ]]; then
  echo "Built binary not found at $BIN_PATH" >&2
  exit 1
fi

rm -rf "$BUILD_APP"
mkdir -p "$BUILD_APP/Contents/MacOS" "$BUILD_APP/Contents/Resources"
cp "$BIN_PATH" "$BUILD_APP/Contents/MacOS/${APP_NAME}"

cat > "$BUILD_APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>ko</string>
  <key>CFBundleExecutable</key>
  <string>SimlockBar</string>
  <key>CFBundleIdentifier</key>
  <string>dev.junnos.SimlockBar</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>SimlockBar</string>
  <key>CFBundleDisplayName</key>
  <string>SimlockBar</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${APP_VERSION}</string>
  <key>CFBundleVersion</key>
  <string>${APP_VERSION}</string>
  <key>LSMinimumSystemVersion</key>
  <string>13.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSLocalNetworkUsageDescription</key>
  <string>다른 Mac의 Simlock 상태를 가져옵니다.</string>
  <!-- Simlock serves plain HTTP, and the user chooses the host. ATS blocks every host but localhost otherwise. -->
  <key>NSAppTransportSecurity</key>
  <dict>
    <key>NSAllowsArbitraryLoads</key>
    <true/>
  </dict>
</dict>
</plist>
PLIST

if [[ "$SIGN_IDENTITY" == "-" ]]; then
  codesign --force --sign - "$BUILD_APP"
else
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$BUILD_APP"
fi

if [[ "${1:-}" == "--install" ]]; then
  mkdir -p "$INSTALL_DIR"
  rm -rf "$INSTALL_APP"
  ditto "$BUILD_APP" "$INSTALL_APP"
  echo "Installed: $INSTALL_APP"
else
  echo "Built: $BUILD_APP"
fi
