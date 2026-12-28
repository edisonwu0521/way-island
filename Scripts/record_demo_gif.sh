#!/usr/bin/env bash
set -euo pipefail

# 15-second demo GIF storyboard & converter for Agent Island README.
# Runs strictly in --demo mode using 100% synthetic fixture data (zero personal data).
#
# Storyboard (15s total):
#   00–03s  Collapsed Dynamic Island notch showing multi-harness quota rings
#   03–06s  Expanded Level-1 Dynamic Island (metrics + dynamic quota slots + Office switch)
#   06–11s  Level-2 Agent HQ Pixel Office (AGY+CDX shared room, CC needs-reply, WB schedule, lights-off room)
#   11–15s  Toggle "看台" switch OFF to pure quota monitoring mode
#
# Usage:
#   ./Scripts/record_demo_gif.sh --auto                   # Fully automatic in-process 14s GIF (no ffmpeg / no permissions needed)
#   ./Scripts/record_demo_gif.sh --launch                 # Launch demo app manually
#   ./Scripts/record_demo_gif.sh input.mov docs/assets/demo-en.gif  # Convert screen recording to crisp 15s GIF

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_BIN="$ROOT_DIR/build/AgentIsland.app/Contents/MacOS/AgentIsland"

if [[ "${1:-}" == "--auto" ]]; then
  if [[ ! -x "$APP_BIN" ]]; then
    echo "Build first: ./Scripts/build_app.sh" >&2
    exit 1
  fi
  OUT_GIF="${2:-$ROOT_DIR/docs/assets/demo-en.gif}"
  echo "Auto-recording 14s synthetic demo GIF -> $OUT_GIF ..."
  exec "$APP_BIN" --demo --record-demo "$OUT_GIF"
fi

if [[ "${1:-}" == "--launch" ]]; then
  if [[ ! -x "$APP_BIN" ]]; then
    echo "Build first: ./Scripts/build_app.sh" >&2
    exit 1
  fi
  echo "Launching Agent Island in --demo mode (synthetic data only)..."
  echo "Record a 15s clip following the storyboard above (Cmd+Shift+5), then run:"
  echo "  $0 <recording.mov> docs/assets/demo-en.gif"
  exec "$APP_BIN" --demo
fi

if [[ $# -lt 2 ]]; then
  echo "Usage: $0 --launch"
  echo "       $0 <input.mov> <output.gif>"
  exit 1
fi

INPUT_MOV="$1"
OUTPUT_GIF="$2"

if ! command -v ffmpeg >/dev/null 2>&1; then
  echo "Error: ffmpeg is required (brew install ffmpeg)" >&2
  exit 1
fi

mkdir -p "$(dirname "$OUTPUT_GIF")"
PALETTE="$(mktemp /tmp/agentisland_palette_XXXXXX.png)"
trap 'rm -f "$PALETTE"' EXIT

FILTERS="fps=15,scale=960:-1:flags=lanczos"
ffmpeg -y -t 15 -i "$INPUT_MOV" -vf "${FILTERS},palettegen=max_colors=128" "$PALETTE"
ffmpeg -y -t 15 -i "$INPUT_MOV" -i "$PALETTE" -lavfi "${FILTERS} [x]; [x][1:v] paletteuse=dither=bayer:bayer_scale=3" "$OUTPUT_GIF"

echo "Generated 15s demo GIF: $OUTPUT_GIF"
ls -lh "$OUTPUT_GIF"
