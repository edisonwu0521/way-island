#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

# Scan repository files for personal identifiers, secrets, or hardcoded local paths.
PATTERN='WAY大厦|WayHQ|secretary::way|\bWAY\b|AntigravityIsland|Antigravity HQ|Shangbin|C6YUZ9G9CW|com\.way\.|gen-lang-client|win-desktop|7900\s*XT|杭州|/Users/way|waystudio|xau_rl|AIza[A-Za-z0-9_-]{20,}|sk-[A-Za-z0-9_-]{16,}|ghp_[A-Za-z0-9]{20,}'

EXCLUDES=(
  "--exclude-dir=.git"
  "--exclude-dir=.build"
  "--exclude-dir=build"
  "--exclude=check_privacy.sh"
)

# Allow only exact public product URL and support address while keeping all other waystudio references blocked.
set +e
RAW_GREP="$(grep -rnE "${EXCLUDES[@]}" "$PATTERN" .)"
GREP_RC=$?
set -e
if [[ $GREP_RC -gt 1 ]]; then
  echo "ERROR: grep failed with exit code $GREP_RC during privacy scan." >&2
  exit "$GREP_RC"
fi
MATCHES="$(printf '%s\n' "$RAW_GREP" | sed -e 's|https://agentisland\.waystudio\.dev||g' -e 's|support@waystudio\.dev||g' | grep -E "$PATTERN" || true)"
if [[ -n "$MATCHES" ]]; then
  echo "$MATCHES"
  echo ""
  echo "ERROR: Potential personal data or secret matched above." >&2
  exit 1
fi

echo "OK: No configured privacy-rule matches found."
