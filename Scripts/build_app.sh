#!/usr/bin/env bash
set -euo pipefail

# Build Agent Island into ./build/AgentIsland.app ONLY by default.
# Pass --install explicitly to copy to /Applications/AgentIsland.app.
# Never touches any other app (e.g. personal forks or running tools).

INSTALL_TO_APPLICATIONS=false
for arg in "$@"; do
  case "$arg" in
    --install)
      INSTALL_TO_APPLICATIONS=true
      ;;
    --help|-h)
      echo "Usage: $0 [--install]"
      echo "Environment variables:"
      echo "  BUNDLE_ID      Host bundle identifier (default: io.github.agent-island.AgentIsland)"
      echo "  SIGN_IDENTITY  Code signing identity (default: '-' ad-hoc signing)"
      echo "  DISPLAY_NAME   Display name in Info.plist (default: Agent Island)"
      echo "  URL_SCHEME     Custom URL scheme (default: agentisland)"
      echo "  MIN_MACOS      Minimum macOS target/version (default: 27.3)"
      exit 0
      ;;
    *)
      echo "Unknown option: $arg" >&2
      exit 1
      ;;
  esac
done

if [[ -d "/Applications/Xcode.app/Contents/Developer" ]]; then
  export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
fi

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="AgentIsland"
WIDGET_NAME="AgentIslandWidget"
DISPLAY_NAME="${DISPLAY_NAME:-Agent Island}"
BUNDLE_ID="${BUNDLE_ID:-io.github.agent-island.AgentIsland}"
WIDGET_BUNDLE_ID="${BUNDLE_ID}.Widget"
URL_SCHEME="${URL_SCHEME:-agentisland}"
MIN_MACOS="${MIN_MACOS:-27.3}"
SIGN_ID="${SIGN_IDENTITY:--}"
ARCH="$(uname -m)"
TARGET_TRIPLE="${ARCH}-apple-macos${MIN_MACOS}"

BUILD_DIR="$ROOT_DIR/build"
APP_DIR="$BUILD_DIR/$APP_NAME.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RES_DIR="$CONTENTS_DIR/Resources"
PLUGINS_DIR="$CONTENTS_DIR/PlugIns"
APPEX_DIR="$PLUGINS_DIR/$WIDGET_NAME.appex"
APPEX_CONTENTS="$APPEX_DIR/Contents"
APPEX_MACOS="$APPEX_CONTENTS/MacOS"

cd "$ROOT_DIR"

echo "[1/5] Building Swift host binary (release, target=${TARGET_TRIPLE})..."
SDK_PATH="$(xcrun --sdk macosx --show-sdk-path)"
swift build -c release \
  -Xswiftc -target -Xswiftc "$TARGET_TRIPLE" \
  -Xswiftc -sdk -Xswiftc "$SDK_PATH"

BIN_PATH="$(swift build -c release -Xswiftc -target -Xswiftc "$TARGET_TRIPLE" -Xswiftc -sdk -Xswiftc "$SDK_PATH" --show-bin-path)/$APP_NAME"
if [[ ! -x "$BIN_PATH" ]]; then
  echo "Error: compiled binary not found at $BIN_PATH" >&2
  exit 1
fi

echo "[2/5] Assembling $APP_DIR..."
rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RES_DIR" "$APPEX_MACOS"
cp "$BIN_PATH" "$MACOS_DIR/$APP_NAME"

echo "[3/5] Compiling native macOS WidgetKit Live Activity extension..."
xcrun swiftc -O -parse-as-library \
  -target "$TARGET_TRIPLE" \
  -sdk "$SDK_PATH" \
  -application-extension \
  -Xlinker -e -Xlinker _NSExtensionMain \
  -Xlinker -u -Xlinker _main \
  -framework WidgetKit \
  -framework ActivityKit \
  -framework SwiftUI \
  -framework Foundation \
  -framework AppKit \
  "$ROOT_DIR/Sources/AgentIslandCore/AgentIslandAttributes.swift" \
  "$ROOT_DIR/WidgetExtension/AgentIslandLiveActivity.swift" \
  -o "$APPEX_MACOS/$WIDGET_NAME"

cat > "$APPEX_CONTENTS/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>${DISPLAY_NAME} Live Activity</string>
    <key>CFBundleExecutable</key>
    <string>${WIDGET_NAME}</string>
    <key>CFBundleIdentifier</key>
    <string>${WIDGET_BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${WIDGET_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>XPC!</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleSupportedPlatforms</key>
    <array>
        <string>MacOSX</string>
    </array>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>${MIN_MACOS}</string>
    <key>NSSupportsLiveActivities</key>
    <true/>
    <key>NSExtension</key>
    <dict>
        <key>NSExtensionPointIdentifier</key>
        <string>com.apple.widgetkit-extension</string>
    </dict>
</dict>
</plist>
PLIST

cat > "$CONTENTS_DIR/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>${DISPLAY_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeRole</key>
            <string>Viewer</string>
            <key>CFBundleURLName</key>
            <string>${BUNDLE_ID}.url</string>
            <key>CFBundleURLSchemes</key>
            <array>
                <string>${URL_SCHEME}</string>
            </array>
        </dict>
    </array>
    <key>CFBundleSupportedPlatforms</key>
    <array>
        <string>MacOSX</string>
    </array>
    <key>LSMinimumSystemVersion</key>
    <string>${MIN_MACOS}</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSSupportsLiveActivities</key>
    <true/>
    <key>NSSupportsLiveActivitiesFrequentUpdates</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

echo "[4/5] Signing WidgetKit extension and host app bundle (identity: ${SIGN_ID})..."
if [[ "$SIGN_ID" != "-" ]]; then
  if ! security find-identity -v -p codesigning | grep -qF "$SIGN_ID"; then
    echo "Warning: SIGN_IDENTITY '$SIGN_ID' not found in keychain; falling back to ad-hoc '-'" >&2
    SIGN_ID="-"
  fi
fi

codesign --force --entitlements "$ROOT_DIR/Resources/Entitlements/Widget.entitlements" --sign "$SIGN_ID" "$APPEX_DIR"
codesign --force --sign "$SIGN_ID" "$APP_DIR"

echo "[5/5] Verifying code signatures..."
codesign --verify --strict "$APPEX_DIR"
codesign --verify --strict "$APP_DIR"

echo "Built and signed successfully: $APP_DIR"

if [[ "$INSTALL_TO_APPLICATIONS" == "true" ]]; then
  INSTALL_DIR="/Applications/$APP_NAME.app"
  echo "Installing to $INSTALL_DIR (--install requested)..."
  pkill -x "$APP_NAME" 2>/dev/null || true
  pkill -x "$WIDGET_NAME" 2>/dev/null || true
  sleep 0.4
  rm -rf "$INSTALL_DIR"
  cp -R "$APP_DIR" "$INSTALL_DIR"
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$INSTALL_DIR" || true
  echo "Installed successfully: $INSTALL_DIR"
else
  echo "Skipping /Applications install (pass --install to install)."
fi
