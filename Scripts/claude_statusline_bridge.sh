#!/usr/bin/env bash
set -euo pipefail

# Optional Claude Code statusLine bridge for Agent Island.
# Reads Claude Code's statusLine JSON from stdin and writes ONLY rate_limits
# into ~/Library/Caches/AgentIsland/claude_quota_cache.json (no prompts or secrets).
#
# Configure in ~/.claude/settings.json:
#   {
#     "statusLine": {
#       "type": "command",
#       "command": "/path/to/AgentIsland/Scripts/claude_statusline_bridge.sh"
#     }
#   }

CACHE_DIR="${HOME}/Library/Caches/AgentIsland"
CACHE_FILE="${CACHE_DIR}/claude_quota_cache.json"
mkdir -p "$CACHE_DIR"

INPUT="$(cat)"
if [[ -z "$INPUT" ]]; then
  exit 0
fi

python3 - "$CACHE_FILE" <<'PY' "$INPUT"
import json, sys, time, os, tempfile

cache_file = sys.argv[1]
raw = sys.argv[2]
try:
    payload = json.loads(raw)
except Exception:
    sys.exit(0)

rl = payload.get("rate_limits")
if not isinstance(rl, dict):
    sys.exit(0)

out = {
    "updated_epoch": int(time.time()),
    "five_hour": rl.get("five_hour"),
    "seven_day": rl.get("seven_day"),
}
model = payload.get("model")
if isinstance(model, dict) and model.get("display_name"):
    out["model"] = str(model["display_name"])

d = os.path.dirname(cache_file)
fd, tmp = tempfile.mkstemp(prefix=".claude_quota_", dir=d)
with os.fdopen(fd, "w", encoding="utf-8") as f:
    json.dump(out, f)
os.replace(tmp, cache_file)
PY

# Optional: print a compact single-line summary back for the Claude Code terminal status line.
if command -v jq >/dev/null 2>&1; then
  five="$(echo "$INPUT" | jq -r '.rate_limits.five_hour.used_percentage // empty')"
  seven="$(echo "$INPUT" | jq -r '.rate_limits.seven_day.used_percentage // empty')"
  parts=()
  [[ -n "$five" ]] && parts+=("5h:${five%.*}%")
  [[ -n "$seven" ]] && parts+=("7d:${seven%.*}%")
  if [[ ${#parts[@]} -gt 0 ]]; then
    echo "Claude [${parts[*]}]"
  fi
fi
