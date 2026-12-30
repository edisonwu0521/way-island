#!/usr/bin/env bash
set -euo pipefail

# One-line source installer for WayIsland on macOS.
# Builds locally against your exact macOS SDK (requires full Xcode with Swift 6+;
# macOS 27.3+ adds native Live Activity, macOS 15.0-27.2 uses notch pill / menu bar mode).
#
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/waystudio-dev/way-island/v1.0.5/Scripts/install.sh | bash
#   curl -fsSL https://raw.githubusercontent.com/waystudio-dev/way-island/v1.0.5/Scripts/install.sh | bash -s -- --no-launch

REPO_URL="${WAY_ISLAND_REPO_URL:-https://github.com/waystudio-dev/way-island.git}"
REF="${WAY_ISLAND_REF:-v1.0.5}"
LAUNCH_APP=true

for arg in "$@"; do
  case "$arg" in
    --no-launch)
      LAUNCH_APP=false
      ;;
    --help|-h)
      echo "Usage: install.sh [--no-launch]"
      exit 0
      ;;
    *)
      echo "Unknown option: $arg" >&2
      exit 1
      ;;
  esac
done

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "Error: WayIsland is a native macOS app (macOS 15.0+)." >&2
  exit 1
fi

if ! command -v git >/dev/null 2>&1 || ! command -v swift >/dev/null 2>&1; then
  echo "Error: Full Xcode (git + swift 6+) is required." >&2
  echo "Install Xcode from the App Store or run: xcode-select --install" >&2
  exit 1
fi

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/way-island-install.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "[1/3] Cloning WayIsland (${REF})..."
if ! git clone --depth 1 --branch "$REF" "$REPO_URL" "$TMP_DIR/repo"; then
  echo "Error: Failed to clone tag/branch '${REF}' from ${REPO_URL}." >&2
  echo "Refusing to silently fall back to 'main'. Set WAY_ISLAND_REF=main explicitly if you want the development branch." >&2
  exit 1
fi

echo "[2/3] Building & installing /Applications/WayIsland.app..."
cd "$TMP_DIR/repo"
chmod +x ./Scripts/build_app.sh
./Scripts/build_app.sh --install

if [[ "$LAUNCH_APP" == "true" ]]; then
  if open -a /Applications/WayIsland.app; then
    echo "[3/3] Installed and launched /Applications/WayIsland.app."
  else
    echo "Error: Installed /Applications/WayIsland.app, but failed to launch automatically." >&2
    exit 1
  fi
else
  echo "[3/3] Installed /Applications/WayIsland.app."
  echo "Launch with: open -a /Applications/WayIsland.app"
fi
