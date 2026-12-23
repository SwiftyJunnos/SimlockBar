#!/usr/bin/env bash
# Build the files of a GitHub release: a universal, signed DMG and the Sparkle appcast.
#
#   NOTARY_PROFILE=<profile> ./scripts/release.sh 1.0.0
#
# Create the profile once with `xcrun notarytool store-credentials <profile>`.
# Without NOTARY_PROFILE the DMG is not notarized, and Gatekeeper blocks it on other Macs.
#
# The appcast is signed with the "SimlockBar" Sparkle key in the login keychain. Installed apps accept
# updates from this key, so keep a backup of it (generate_keys --account SimlockBar -x <file>).
set -euo pipefail

if [[ ! "${1:-}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "usage: [NOTARY_PROFILE=<profile>] $0 <major.minor.patch>" >&2
  exit 2
fi

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
REPO_URL="https://github.com/SwiftyJunnos/SimlockBar"
APP="$ROOT_DIR/build/SimlockBar.app"
OUT="$ROOT_DIR/build/release"
DMG="$OUT/SimlockBar.dmg"
export APP_VERSION="$1"
export UNIVERSAL=1
export SIGN_IDENTITY="${SIGN_IDENTITY:-Developer ID Application}"
# GitHub redirects "latest" to the newest release that is not a prerelease.
export SPARKLE_FEED_URL="$REPO_URL/releases/latest/download/appcast.xml"
export SPARKLE_PUBLIC_KEY="fhRsreShbvkc7VUS8IlIj5FBFQjOZhXEbtZ9QPlDC+E="

"$ROOT_DIR/scripts/bundle.sh"
codesign --verify --deep --strict "$APP"

rm -rf "$OUT"
mkdir -p "$OUT"
STAGING="$(mktemp -d)"
trap 'rm -rf "$STAGING"' EXIT
ditto "$APP" "$STAGING/SimlockBar.app"
ln -s /Applications "$STAGING/Applications"
hdiutil create -quiet -volname SimlockBar -srcfolder "$STAGING" -fs HFS+ -format UDZO "$DMG"
codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"

if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG"
  spctl --assess --type open --context context:primary-signature --verbose "$DMG"
fi

# Stapling changes the DMG, so the appcast signature comes last.
"$ROOT_DIR/.build/artifacts/sparkle/Sparkle/bin/generate_appcast" \
  --account SimlockBar \
  --download-url-prefix "$REPO_URL/releases/download/v$APP_VERSION/" \
  --link "$REPO_URL/releases/tag/v$APP_VERSION" \
  "$OUT"

if [[ -z "${NOTARY_PROFILE:-}" ]]; then
  echo "Not notarized. Do not publish the files in $OUT." >&2
  exit 0
fi
echo "Ready. Publish with:"
echo "  gh release create v$APP_VERSION $OUT/SimlockBar.dmg $OUT/appcast.xml --title v$APP_VERSION --generate-notes"
