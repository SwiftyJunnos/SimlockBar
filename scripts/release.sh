#!/usr/bin/env bash
# Build a universal, signed DMG for a GitHub release.
#
#   NOTARY_PROFILE=<profile> ./scripts/release.sh 1.0.0
#
# Create the profile once with `xcrun notarytool store-credentials <profile>`.
# Without NOTARY_PROFILE the DMG is not notarized, and Gatekeeper blocks it on other Macs.
set -euo pipefail

if [[ ! "${1:-}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "usage: [NOTARY_PROFILE=<profile>] $0 <major.minor.patch>" >&2
  exit 2
fi

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT_DIR/build/SimlockBar.app"
DMG="$ROOT_DIR/build/SimlockBar.dmg"
export APP_VERSION="$1"
export UNIVERSAL=1
export SIGN_IDENTITY="${SIGN_IDENTITY:-Developer ID Application}"

"$ROOT_DIR/scripts/bundle.sh"
codesign --verify --strict "$APP"

STAGING="$(mktemp -d)"
trap 'rm -rf "$STAGING"' EXIT
ditto "$APP" "$STAGING/SimlockBar.app"
ln -s /Applications "$STAGING/Applications"
hdiutil create -quiet -ov -volname SimlockBar -srcfolder "$STAGING" -fs HFS+ -format UDZO "$DMG"
codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"

if [[ -z "${NOTARY_PROFILE:-}" ]]; then
  echo "Built: $DMG" >&2
  echo "Not notarized. Do not publish this DMG." >&2
  exit 0
fi

xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$DMG"
spctl --assess --type open --context context:primary-signature --verbose "$DMG"
echo "Ready to publish: $DMG"
