#!/usr/bin/env bash
# Build SimlockBar.app for this Mac. Pass --install to copy it to ~/Applications.
# release.sh sets the variables below for a distributable build. Without SPARKLE_FEED_URL the app
# has no updater, so a build from source never replaces itself with a release.
set -euo pipefail

APP_VERSION="${APP_VERSION:-0.0.0}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
SPARKLE_FEED_URL="${SPARKLE_FEED_URL:-}"
SPARKLE_PUBLIC_KEY="${SPARKLE_PUBLIC_KEY:-}"
MIN_MACOS_VERSION="13.0"
SDK_VERSION="$(xcrun --show-sdk-version)"
# SwiftPM links executables via `swiftc` -> `clang --sysroot`, which falls back to sdk=minos (13.0)
# when SDKROOT is stripped. Passing -platform_version stamps the real SDK version into LC_BUILD_VERSION
# so AppKit/SwiftUI does not fall back to legacy macOS 13 MenuBarExtra window chrome and sizing.
BUILD_FLAGS=(
  -c release
  -Xlinker -platform_version -Xlinker macos -Xlinker "$MIN_MACOS_VERSION" -Xlinker "$SDK_VERSION"
)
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
mkdir -p "$BUILD_APP/Contents/MacOS" "$BUILD_APP/Contents/Resources" "$BUILD_APP/Contents/Frameworks"
cp "$BIN_PATH" "$BUILD_APP/Contents/MacOS/${APP_NAME}"

# Debug symbols hold the source paths of the build machine.
strip -S "$BUILD_APP/Contents/MacOS/${APP_NAME}"

# SwiftPM adds run paths that point into this checkout and Xcode. The app only needs the bundled framework.
otool -l "$BUILD_APP/Contents/MacOS/${APP_NAME}" |
  sed -n -e '\|path /usr/lib/swift |d' -e 's|^ *path \(/.*\) (offset [0-9]*)$|\1|p' | sort -u |
  while read -r rpath; do
    install_name_tool -delete_rpath "$rpath" "$BUILD_APP/Contents/MacOS/${APP_NAME}" 2>/dev/null
  done

SPARKLE="$BUILD_APP/Contents/Frameworks/Sparkle.framework"
ditto "$ROOT_DIR/.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework" "$SPARKLE"
# Only sandboxed apps use the XPC services.
rm -rf "$SPARKLE/XPCServices" "$SPARKLE/Versions/B/XPCServices"
cp "$ROOT_DIR/Resources/AppIcon.icns" "$BUILD_APP/Contents/Resources/AppIcon.icns"
cp "$ROOT_DIR/LICENSE" "$BUILD_APP/Contents/Resources/LICENSE.txt"
cp "$ROOT_DIR/.build/artifacts/sparkle/Sparkle/LICENSE" "$BUILD_APP/Contents/Resources/Sparkle-LICENSE.txt"
for lang in en ko zh-Hans zh-Hant ja; do
  mkdir -p "$BUILD_APP/Contents/Resources/${lang}.lproj"
  cp "$ROOT_DIR/Sources/SimlockBarCore/Resources/${lang}.lproj/Localizable.strings" \
    "$BUILD_APP/Contents/Resources/${lang}.lproj/Localizable.strings"
  cp "$ROOT_DIR/Resources/${lang}.lproj/InfoPlist.strings" \
    "$BUILD_APP/Contents/Resources/${lang}.lproj/InfoPlist.strings"
done

UPDATE_KEYS=""
if [[ -n "$SPARKLE_FEED_URL" ]]; then
  UPDATE_KEYS="
  <key>SUFeedURL</key>
  <string>${SPARKLE_FEED_URL}</string>
  <key>SUPublicEDKey</key>
  <string>${SPARKLE_PUBLIC_KEY}</string>
  <key>SUEnableAutomaticChecks</key>
  <true/>
  <key>SUAutomaticallyUpdate</key>
  <true/>"
fi

cat > "$BUILD_APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleLocalizations</key>
  <array>
    <string>en</string>
    <string>ko</string>
    <string>zh-Hans</string>
    <string>zh-Hant</string>
    <string>ja</string>
  </array>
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
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${APP_VERSION}</string>
  <key>CFBundleVersion</key>
  <string>${APP_VERSION}</string>
  <key>LSMinimumSystemVersion</key>
  <string>${MIN_MACOS_VERSION}</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
${UPDATE_KEYS}
  <key>NSLocalNetworkUsageDescription</key>
  <string>Fetches Simlock status from other Macs on your local network.</string>
  <!-- Simlock serves plain HTTP, and the user chooses the host. ATS blocks every host but localhost otherwise. -->
  <key>NSAppTransportSecurity</key>
  <dict>
    <key>NSAllowsArbitraryLoads</key>
    <true/>
  </dict>
</dict>
</plist>
PLIST

SIGN_FLAGS=(--force --sign "$SIGN_IDENTITY")
if [[ "$SIGN_IDENTITY" != "-" ]]; then
  SIGN_FLAGS+=(--options runtime --timestamp)
fi
# Sign from the inside out. Sparkle's documentation warns against --deep.
for item in "$SPARKLE/Versions/B/Autoupdate" "$SPARKLE/Versions/B/Updater.app" "$SPARKLE" "$BUILD_APP"; do
  codesign "${SIGN_FLAGS[@]}" "$item"
done

if [[ "${1:-}" == "--install" ]]; then
  mkdir -p "$INSTALL_DIR"
  rm -rf "$INSTALL_APP"
  ditto "$BUILD_APP" "$INSTALL_APP"
  echo "Installed: $INSTALL_APP"
else
  echo "Built: $BUILD_APP"
fi
