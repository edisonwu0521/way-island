#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

# Generic secret and private-key leak patterns safe to keep in the public repository.
# Personal/local blocklist terms can be placed (one regex per line) in `.privacy_patterns.local` (gitignored).
PATTERN='AIza[A-Za-z0-9_-]{20,}|sk-[A-Za-z0-9_-]{16,}|ghp_[A-Za-z0-9]{20,}|gho_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|-----BEGIN (RSA |EC |OPENSSH )?PRIVATE KEY-----'

LOCAL_PATTERNS_FILE="$ROOT_DIR/.privacy_patterns.local"
if [[ -f "$LOCAL_PATTERNS_FILE" ]]; then
  while IFS= read -r line || [[ -n "$line" ]]; do
    # Skip empty lines and comments
    [[ -z "$line" || "$line" =~ ^[[:space:]]*# ]] && continue
    PATTERN="${PATTERN}|${line}"
  done < "$LOCAL_PATTERNS_FILE"
fi

EXCLUDES=(
  "--exclude-dir=.git"
  "--exclude-dir=.build"
  "--exclude-dir=build"
  "--exclude=check_privacy.sh"
  "--exclude=*.local"
)

# Allow only exact public product URL and support address while keeping all other configured references blocked.
set +e
RAW_GREP="$(grep -rnE "${EXCLUDES[@]}" "$PATTERN" .)"
GREP_RC=$?
set -e
if [[ $GREP_RC -gt 1 ]]; then
  echo "ERROR: grep failed with exit code $GREP_RC during privacy scan." >&2
  exit "$GREP_RC"
fi
BINARY_MATCHES="$(printf '%s\n' "$RAW_GREP" | grep -E '^Binary file .* matches$' || true)"
if [[ -n "$BINARY_MATCHES" ]]; then
  echo "$BINARY_MATCHES"
  echo ""
  echo "ERROR: Potential personal data or secret matched inside binary file(s) above." >&2
  exit 1
fi
MATCHES="$(printf '%s\n' "$RAW_GREP" | sed -e 's|https://island\.waystudio\.dev||g' -e 's|https://agentisland\.waystudio\.dev||g' -e 's|support@waystudio\.dev||g' -e 's|waystudio-dev/way-island||g' | grep -E "$PATTERN" || true)"
if [[ -n "$MATCHES" ]]; then
  echo "$MATCHES"
  echo ""
  echo "ERROR: Potential personal data or secret matched above." >&2
  exit 1
fi

echo "OK: No configured privacy-rule matches found."
