#!/usr/bin/env bash
set -euo pipefail

# Build WayIsland into ./build/WayIsland.app ONLY by default.
# Pass --install explicitly to copy to /Applications/WayIsland.app.
# Automatically adapts to the installed macOS SDK:
#   - SDK >= 27.3: builds host + native WidgetKit Live Activity extension
#   - SDK <  27.3: builds host in macOS 15+ floating-pill / menu bar mode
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
      echo "  BUNDLE_ID      Host bundle identifier (default: io.github.way-island.WayIsland)"
      echo "  SIGN_IDENTITY  Code signing identity (default: '-' ad-hoc signing)"
      echo "  DISPLAY_NAME   Display name in Info.plist (default: WayIsland)"
      echo "  VERSION        CFBundleShortVersionString (default: 1.0.5)"
      echo "  BUILD_NUMBER   CFBundleVersion (default: 1)"
      echo "  URL_SCHEME     Custom URL scheme (default: wayisland)"
      echo "  MIN_MACOS      Minimum macOS target/version (auto-detected if unset)"
      echo "  SKIP_WIDGET    Set to 1 to skip building WidgetKit Live Activity extension"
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
BINARY_NAME="AgentIsland"
APP_NAME="WayIsland"
WIDGET_NAME="WayIslandWidget"
DISPLAY_NAME="${DISPLAY_NAME:-WayIsland}"
VERSION="${VERSION:-1.0.5}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
BUNDLE_ID="${BUNDLE_ID:-io.github.way-island.WayIsland}"
WIDGET_BUNDLE_ID="${BUNDLE_ID}.Widget"
URL_SCHEME="${URL_SCHEME:-wayisland}"
SIGN_ID="${SIGN_IDENTITY:--}"
ARCH="$(uname -m)"

SDK_PATH="$(xcrun --sdk macosx --show-sdk-path)"
SDK_VERSION="$(xcrun --sdk macosx --show-sdk-version)"

version_ge() {
  python3 - "$1" "$2" <<'PY'
import sys
def parse(v):
    parts = [int(p) for p in v.split(".") if p.isdigit()]
    while len(parts) < 3:
        parts.append(0)
    return tuple(parts[:3])
sys.exit(0 if parse(sys.argv[1]) >= parse(sys.argv[2]) else 1)
PY
}

BUILD_WIDGET=false
HOST_MIN_MACOS="${MIN_MACOS:-15.0}"
WIDGET_MIN_MACOS="27.3"
HOST_LINKER_FLAGS=()
if version_ge "$SDK_VERSION" "27.3"; then
  HOST_LINKER_FLAGS=(-Xlinker -weak_framework -Xlinker ActivityKit)
  if [[ "${SKIP_WIDGET:-0}" != "1" ]]; then
    BUILD_WIDGET=true
  fi
fi
EXTRA_SWIFTC_FLAGS=()
if [[ "${DEV_ASSET_TOOLS:-0}" == "1" ]]; then
  EXTRA_SWIFTC_FLAGS=(-Xswiftc -DDEV_ASSET_TOOLS)
fi
HOST_TARGET_TRIPLE="${ARCH}-apple-macos${HOST_MIN_MACOS}"
WIDGET_TARGET_TRIPLE="${ARCH}-apple-macos${WIDGET_MIN_MACOS}"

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

echo "Detected macOS SDK ${SDK_VERSION} (host_target=${HOST_TARGET_TRIPLE}, widget_target=${WIDGET_TARGET_TRIPLE}, build_widget=${BUILD_WIDGET})"
echo "[1/5] Building Swift host binary (release)..."
swift build -c release \
  -Xswiftc -target -Xswiftc "$HOST_TARGET_TRIPLE" \
  -Xswiftc -sdk -Xswiftc "$SDK_PATH" \
  ${EXTRA_SWIFTC_FLAGS[@]+"${EXTRA_SWIFTC_FLAGS[@]}"} \
  ${HOST_LINKER_FLAGS[@]+"${HOST_LINKER_FLAGS[@]}"}

BIN_PATH="$(swift build -c release -Xswiftc -target -Xswiftc "$HOST_TARGET_TRIPLE" -Xswiftc -sdk -Xswiftc "$SDK_PATH" ${EXTRA_SWIFTC_FLAGS[@]+"${EXTRA_SWIFTC_FLAGS[@]}"} ${HOST_LINKER_FLAGS[@]+"${HOST_LINKER_FLAGS[@]}"} --show-bin-path)/$BINARY_NAME"
if [[ ! -x "$BIN_PATH" ]]; then
  echo "Error: compiled binary not found at $BIN_PATH" >&2
  exit 1
fi

echo "[2/5] Assembling $APP_DIR..."
rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RES_DIR"
cp "$BIN_PATH" "$MACOS_DIR/$APP_NAME"
if [[ -f "$ROOT_DIR/Resources/AppIcon.icns" ]]; then
  cp "$ROOT_DIR/Resources/AppIcon.icns" "$RES_DIR/AppIcon.icns"
fi

if [[ "$BUILD_WIDGET" == "true" ]]; then
  echo "[3/5] Compiling native macOS 27.3+ WidgetKit Live Activity extension..."
  mkdir -p "$APPEX_MACOS"
  xcrun swiftc -O -parse-as-library \
    -target "$WIDGET_TARGET_TRIPLE" \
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
    <string>${VERSION}</string>
    <key>CFBundleSupportedPlatforms</key>
    <array>
        <string>MacOSX</string>
    </array>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSMinimumSystemVersion</key>
    <string>${WIDGET_MIN_MACOS}</string>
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
else
  echo "[3/5] Skipping Live Activity widget (macOS SDK ${SDK_VERSION} < 27.3 or SKIP_WIDGET=1); building floating-pill/menu-bar mode."
fi

cat > "$CONTENTS_DIR/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.developer-tools</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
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
    <string>${HOST_MIN_MACOS}</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSSupportsLiveActivities</key>
    <true/>
    <key>NSSupportsLiveActivitiesFrequentUpdates</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSAppleEventsUsageDescription</key>
    <string>WayIsland uses Apple Events only when you click a CLI session, to bring its existing Terminal or iTerm2 tab to the front. It never injects commands or installs hooks.</string>
</dict>
</plist>
PLIST

echo "[4/5] Signing app bundle (identity: ${SIGN_ID})..."
if [[ "$SIGN_ID" != "-" ]]; then
  if ! security find-identity -v -p codesigning | grep -qF "$SIGN_ID"; then
    echo "Warning: SIGN_IDENTITY '$SIGN_ID' not found in keychain; falling back to ad-hoc '-'" >&2
    SIGN_ID="-"
  fi
fi

if [[ "$BUILD_WIDGET" == "true" ]]; then
  codesign --force --entitlements "$ROOT_DIR/Resources/Entitlements/Widget.entitlements" --sign "$SIGN_ID" "$APPEX_DIR"
fi
codesign --force --entitlements "$ROOT_DIR/Resources/Entitlements/App.entitlements" --sign "$SIGN_ID" "$APP_DIR"

echo "[5/5] Verifying code signatures..."
if [[ "$BUILD_WIDGET" == "true" ]]; then
  codesign --verify --strict "$APPEX_DIR"
fi
codesign --verify --strict "$APP_DIR"

echo "Built and signed successfully: $APP_DIR"

if [[ "$INSTALL_TO_APPLICATIONS" == "true" ]]; then
  INSTALL_DIR="/Applications/$APP_NAME.app"
  STAGE_DIR="/Applications/.${APP_NAME}.app.staging.$$"
  BACKUP_DIR="/Applications/.${APP_NAME}.app.backup.$$"
  echo "Installing to $INSTALL_DIR (--install requested)..."

  # Stage & verify the new bundle BEFORE stopping or touching the existing app.
  rm -rf "$STAGE_DIR" "$BACKUP_DIR"
  if ! ditto "$APP_DIR" "$STAGE_DIR"; then
    rm -rf "$STAGE_DIR"
    echo "Error: Failed to copy new app bundle to staging path; existing installation untouched." >&2
    exit 1
  fi
  if [[ "$BUILD_WIDGET" == "true" ]]; then
    if ! codesign --verify --strict "$STAGE_DIR/Contents/PlugIns/$WIDGET_NAME.appex"; then
      rm -rf "$STAGE_DIR"
      echo "Error: Staged widget signature verification failed; existing installation untouched." >&2
      exit 1
    fi
  fi
  if ! codesign --verify --strict "$STAGE_DIR"; then
    rm -rf "$STAGE_DIR"
    echo "Error: Staged app signature verification failed; existing installation untouched." >&2
    exit 1
  fi

  pkill -x "$APP_NAME" 2>/dev/null || true
  pkill -x "$WIDGET_NAME" 2>/dev/null || true
  sleep 0.4

  HAD_EXISTING=false
  if [[ -e "$INSTALL_DIR" ]]; then
    HAD_EXISTING=true
    if ! mv "$INSTALL_DIR" "$BACKUP_DIR"; then
      rm -rf "$STAGE_DIR"
      echo "Error: Failed to move existing installation to backup path; aborting upgrade." >&2
      exit 1
    fi
  fi

  rollback_install() {
    rm -rf "$INSTALL_DIR"
    if [[ "$HAD_EXISTING" == "true" && -e "$BACKUP_DIR" ]]; then
      mv "$BACKUP_DIR" "$INSTALL_DIR" || echo "Error: Failed to restore backup from $BACKUP_DIR." >&2
    fi
    rm -rf "$STAGE_DIR"
  }

  if ! mv "$STAGE_DIR" "$INSTALL_DIR"; then
    rollback_install
    echo "Error: Failed to move staged bundle into $INSTALL_DIR; rolled back previous version." >&2
    exit 1
  fi
  if ! codesign --verify --strict "$INSTALL_DIR"; then
    rollback_install
    echo "Error: Installed app signature verification failed; rolled back previous version." >&2
    exit 1
  fi

  rm -rf "$BACKUP_DIR"
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$INSTALL_DIR" || true
  echo "Installed successfully: $INSTALL_DIR"
else
  echo "Skipping /Applications install (pass --install to install)."
fi
