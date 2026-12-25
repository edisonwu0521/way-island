#!/usr/bin/env bash
set -euo pipefail

# Optional Claude Code statusLine bridge for Agent Island.
# Reads Claude Code's statusLine JSON from stdin and writes ONLY rate_limits + model name
# into ~/Library/Caches/AgentIsland/claude_quota_cache.json (zero prompts, zero secrets).
# Zero Python dependency: uses jq if available, otherwise macOS built-in osascript (JXA).
# Always reads from stdin so large JSON payloads never hit ARG_MAX.

CACHE_DIR="${HOME}/Library/Caches/AgentIsland"
CACHE_FILE="${CACHE_DIR}/claude_quota_cache.json"
mkdir -p "$CACHE_DIR"

TMP_FILE="$(mktemp "${CACHE_DIR}/.claude_quota_XXXXXX")"
trap 'rm -f "$TMP_FILE"' EXIT

if command -v jq >/dev/null 2>&1; then
  RAW_SUMMARY="$(jq -c --argjson now "$(date +%s)" '
    if (.rate_limits | type) == "object" then
      {
        updated_epoch: $now,
        five_hour: .rate_limits.five_hour,
        seven_day: .rate_limits.seven_day
      } + (if (.model.display_name? // "") != "" then {model: .model.display_name} else {} end)
    else empty end
  ' 2>/dev/null || true)"
  if [[ -n "$RAW_SUMMARY" ]]; then
    printf '%s' "$RAW_SUMMARY" > "$TMP_FILE"
    mv -f "$TMP_FILE" "$CACHE_FILE"
    FIVE="$(printf '%s' "$RAW_SUMMARY" | jq -r '.five_hour.used_percentage // empty' 2>/dev/null || true)"
    SEVEN="$(printf '%s' "$RAW_SUMMARY" | jq -r '.seven_day.used_percentage // empty' 2>/dev/null || true)"
    PARTS=()
    [[ -n "$FIVE" ]] && PARTS+=("5h:${FIVE%.*}%")
    [[ -n "$SEVEN" ]] && PARTS+=("7d:${SEVEN%.*}%")
    if [[ ${#PARTS[@]} -gt 0 ]]; then
      echo "Claude [${PARTS[*]}]"
    fi
  fi
  exit 0
fi

# Fallback: macOS built-in JavaScript for Automation (no python3, no Xcode CLT prompt, reads stdin directly)
if [[ -x /usr/bin/osascript ]]; then
  JXA_OUT="$(/usr/bin/osascript -l JavaScript -e '
    ObjC.import("Foundation");
    function run(argv) {
      var tmpFile = argv[0];
      var data = $.NSFileHandle.fileHandleWithStandardInput.readDataToEndOfFile;
      if (!data || data.length === 0) return "";
      var raw = ObjC.unwrap($.NSString.alloc.initWithDataEncoding(data, $.NSUTF8StringEncoding));
      if (!raw) return "";
      var payload;
      try { payload = JSON.parse(raw); } catch (e) { return ""; }
      var rl = payload && payload.rate_limits;
      if (!rl || typeof rl !== "object") return "";
      var out = {
        updated_epoch: Math.floor(Date.now() / 1000),
        five_hour: rl.five_hour || null,
        seven_day: rl.seven_day || null
      };
      if (payload.model && payload.model.display_name) {
        out.model = String(payload.model.display_name);
      }
      var jsonStr = JSON.stringify(out);
      var nsStr = $.NSString.stringWithString(jsonStr);
      if (!nsStr.writeToFileAtomicallyEncodingError(tmpFile, true, $.NSUTF8StringEncoding, null)) {
        return "";
      }
      var parts = [];
      if (rl.five_hour && typeof rl.five_hour.used_percentage === "number") {
        parts.push("5h:" + Math.floor(rl.five_hour.used_percentage) + "%");
      }
      if (rl.seven_day && typeof rl.seven_day.used_percentage === "number") {
        parts.push("7d:" + Math.floor(rl.seven_day.used_percentage) + "%");
      }
      return parts.length ? ("Claude [" + parts.join(" ") + "]") : "";
    }
  ' -- "$TMP_FILE" 2>/dev/null || true)"
  if [[ -s "$TMP_FILE" ]]; then
    mv -f "$TMP_FILE" "$CACHE_FILE"
  fi
  if [[ -n "$JXA_OUT" ]]; then
    echo "$JXA_OUT"
  fi
fi
