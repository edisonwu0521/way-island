#!/usr/bin/env bash
set -euo pipefail

# Build, Developer-ID sign, package as drag-to-Applications .dmg, and optionally
# notarize + staple WayIsland for public distribution (zero Gatekeeper warning).
#
# Never hardcode signing identities or Apple ID credentials in this repository.
#
# Required env:
#   SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"
#
# Optional env:
#   BUNDLE_ID="io.github.way-island.WayIsland"
#   VERSION="1.0.0"
#   NOTARY_PROFILE="agent-island-notary"   # created via: xcrun notarytool store-credentials
#
# Example:
#   export SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"
#   export NOTARY_PROFILE="agent-island-notary"
#   ./Scripts/build_notarized_dmg.sh

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="${VERSION:-1.0.0}"
APP_NAME="WayIsland"
BUNDLE_ID="${BUNDLE_ID:-io.github.way-island.WayIsland}"
SIGN_ID="${SIGN_IDENTITY:-}"
NOTARY_PROFILE="${NOTARY_PROFILE:-}"

if [[ -z "$SIGN_ID" ]]; then
  echo "Error: SIGN_IDENTITY is required (e.g. 'Developer ID Application: Your Name (TEAMID)')." >&2
  echo "Available identities:" >&2
  security find-identity -v -p codesigning >&2 || true
  exit 1
fi

if ! security find-identity -v -p codesigning | grep -qF "$SIGN_ID"; then
  echo "Error: Signing identity not found in keychain: $SIGN_ID" >&2
  exit 1
fi

cd "$ROOT_DIR"

echo "[1/6] Running privacy scan & unit tests..."
./Scripts/check_privacy.sh
swift test

echo "[2/6] Building release app bundle..."
BUNDLE_ID="$BUNDLE_ID" VERSION="$VERSION" SIGN_IDENTITY="$SIGN_ID" ./Scripts/build_app.sh

APP_DIR="$ROOT_DIR/build/$APP_NAME.app"
APPEX_DIR="$APP_DIR/Contents/PlugIns/WayIslandWidget.appex"

echo "[3/6] Re-signing with Hardened Runtime + secure timestamp..."
if [[ -d "$APPEX_DIR" ]]; then
  codesign --force --options runtime --timestamp \
    --entitlements "$ROOT_DIR/Resources/Entitlements/Widget.entitlements" \
    --sign "$SIGN_ID" "$APPEX_DIR"
fi
codesign --force --options runtime --timestamp \
  --entitlements "$ROOT_DIR/Resources/Entitlements/App.entitlements" \
  --sign "$SIGN_ID" "$APP_DIR"
codesign --verify --deep --strict --verbose=2 "$APP_DIR"

echo "[4/6] Packaging drag-to-Applications DMG..."
DMG_NAME="WayIsland-${VERSION}-macos-$(uname -m).dmg"
DMG_PATH="$ROOT_DIR/build/$DMG_NAME"
STAGE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/wayisland-dmg.XXXXXX")"
trap 'rm -rf "$STAGE_DIR"' EXIT

cp -R "$APP_DIR" "$STAGE_DIR/$APP_NAME.app"
ln -s /Applications "$STAGE_DIR/Applications"
rm -f "$DMG_PATH"

hdiutil create -volname "WayIsland" \
  -srcfolder "$STAGE_DIR" \
  -ov -format UDZO \
  "$DMG_PATH"

echo "[5/6] Signing DMG..."
codesign --force --timestamp --sign "$SIGN_ID" "$DMG_PATH"

if [[ -n "$NOTARY_PROFILE" ]]; then
  echo "[6/6] Submitting to Apple Notary Service (profile: $NOTARY_PROFILE)..."
  xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG_PATH"
  xcrun stapler validate "$DMG_PATH"
  spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG_PATH" || true
else
  echo "[6/6] NOTARY_PROFILE not set — skipping notarization."
  echo "      To notarize later:"
  echo "      xcrun notarytool store-credentials agent-island-notary --apple-id <id> --team-id <TEAMID> --password <app-specific-password>"
  echo "      NOTARY_PROFILE=agent-island-notary $0"
fi

echo ""
echo "Done: $DMG_PATH"
ls -lh "$DMG_PATH"
shasum -a 256 "$DMG_PATH"
