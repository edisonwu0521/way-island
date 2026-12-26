#!/usr/bin/env bash
set -euo pipefail

# One-line source installer for Agent Island on macOS.
# Builds locally against your exact macOS SDK (so macOS 27.3+ gets the native Dynamic Island widget,
# macOS 15.0-27.2 gets the notch pill / menu bar mode, and there is ZERO Gatekeeper quarantine warning).
#
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/edisonwu0521/agent-island/main/Scripts/install.sh | bash
#   curl -fsSL https://raw.githubusercontent.com/edisonwu0521/agent-island/main/Scripts/install.sh | bash -s -- --no-launch

REPO_URL="${AGENT_ISLAND_REPO_URL:-https://github.com/edisonwu0521/agent-island.git}"
REF="${AGENT_ISLAND_REF:-v1.0.0}"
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
  echo "Error: Agent Island is a native macOS app (macOS 15.0+)." >&2
  exit 1
fi

if ! command -v git >/dev/null 2>&1 || ! command -v swift >/dev/null 2>&1; then
  echo "Error: Xcode Command Line Tools (git + swift 6+) are required." >&2
  echo "Run: xcode-select --install" >&2
  exit 1
fi

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/agent-island-install.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "[1/3] Cloning Agent Island (${REF})..."
if ! git clone --depth 1 --branch "$REF" "$REPO_URL" "$TMP_DIR/repo" 2>/dev/null; then
  echo "Tag ${REF} not found, falling back to main..."
  git clone --depth 1 --branch main "$REPO_URL" "$TMP_DIR/repo"
fi

echo "[2/3] Building & installing /Applications/AgentIsland.app..."
cd "$TMP_DIR/repo"
chmod +x ./Scripts/build_app.sh
./Scripts/build_app.sh --install

echo "[3/3] Installed Agent Island successfully!"
if [[ "$LAUNCH_APP" == "true" ]]; then
  open -a /Applications/AgentIsland.app || true
  echo "Launched /Applications/AgentIsland.app."
else
  echo "Launch with: open -a /Applications/AgentIsland.app"
fi
