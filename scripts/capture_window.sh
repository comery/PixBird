#!/bin/bash
# Capture just one PixBird window (not the whole screen) to a PNG.
#
# Compiles scripts/capture_window.swift once into .build/tools/winid, asks CoreGraphics for the
# window number of the PixBird window (optionally restricted to a process id), then runs:
#   screencapture -x -o -l <windowNumber> <output.png>
#
# Usage:
#   scripts/capture_window.sh .build/shots/gui.png          # wait up to 10s for a PixBird window
#   scripts/capture_window.sh out.png --wait 20 --pid 1234  # specific process (avoids other runs)
#   scripts/capture_window.sh out.png --settle 1.5          # let animations/QA state settle
#   scripts/capture_window.sh out.png --smallest            # pick the smallest window (e.g. Settings)
#   scripts/capture_window.sh out.png --max-width 700       # pick a window narrower than 700 pt
#   scripts/capture_window.sh out.png --pid 1234 --activate  # bring that app's windows on screen
#   scripts/capture_window.sh --list                        # list matching windows
#
# Requires Screen Recording permission for the terminal app (macOS prompts once).
set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

FILTER="PixBird"
PID_FILTER=""
WAIT_SECONDS=10
SETTLE_SECONDS=0
OUTPUT=""
LIST_ONLY=0
SMALLEST=0
MAX_WIDTH=""
ACTIVATE=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --list)
      LIST_ONLY=1
      if [[ $# -gt 1 && "$2" != -* ]]; then FILTER="$2"; shift; fi
      shift
      ;;
    --wait)
      if [[ $# -lt 2 ]]; then echo "error: --wait needs a value" >&2; exit 2; fi
      WAIT_SECONDS="$2"
      shift 2
      ;;
    --pid)
      if [[ $# -lt 2 ]]; then echo "error: --pid needs a value" >&2; exit 2; fi
      PID_FILTER="$2"
      shift 2
      ;;
    --settle)
      if [[ $# -lt 2 ]]; then echo "error: --settle needs a value" >&2; exit 2; fi
      SETTLE_SECONDS="$2"
      shift 2
      ;;
    --filter)
      if [[ $# -lt 2 ]]; then echo "error: --filter needs a value" >&2; exit 2; fi
      FILTER="$2"
      shift 2
      ;;
    --smallest)
      SMALLEST=1
      shift
      ;;
    --activate)
      ACTIVATE=1
      shift
      ;;
    --max-width)
      if [[ $# -lt 2 ]]; then echo "error: --max-width needs a value" >&2; exit 2; fi
      MAX_WIDTH="$2"
      shift 2
      ;;
    -h|--help)
      sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *)
      if [[ -z "$OUTPUT" ]]; then OUTPUT="$1"; else
        echo "error: unexpected argument: $1" >&2
        exit 2
      fi
      shift
      ;;
  esac
done

# Compile the window-id helper once (the Xcode toolchain is the project's build toolchain).
TOOLS_DIR="$BUILD_DIR/tools"
WINID="$TOOLS_DIR/winid"
SOURCE="$ROOT/scripts/capture_window.swift"
mkdir -p "$TOOLS_DIR"
if [[ ! -x "$WINID" || "$SOURCE" -nt "$WINID" ]]; then
  echo "==> compiling window helper" >&2
  DEVELOPER_DIR_PATH="${DEVELOPER_DIR:-$XCODE_DEVELOPER_DIR}"
  SDKROOT_PATH="$DEVELOPER_DIR_PATH/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"
  export CLANG_MODULE_CACHE_PATH="$BUILD_DIR/clang-cache"
  mkdir -p "$CLANG_MODULE_CACHE_PATH"
  "$DEVELOPER_DIR_PATH/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc" \
    -sdk "$SDKROOT_PATH" -O -o "$WINID" "$SOURCE"
fi

list_windows() {
  if [[ -n "$PID_FILTER" ]]; then
    if [[ "$ACTIVATE" -eq 1 ]]; then
      "$WINID" --filter "$FILTER" --pid "$PID_FILTER" --activate 2>/dev/null || true
    else
      "$WINID" --filter "$FILTER" --pid "$PID_FILTER" 2>/dev/null || true
    fi
  else
    "$WINID" --filter "$FILTER" 2>/dev/null || true
  fi
}

if [[ "$LIST_ONLY" -eq 1 ]]; then
  list_windows
  exit 0
fi

if [[ -z "$OUTPUT" ]]; then
  echo "error: missing output path" >&2
  exit 2
fi
mkdir -p "$(dirname "$OUTPUT")"

select_window_id() {
  if [[ "$SMALLEST" -eq 1 ]]; then
    # Smallest normal window (Settings is 420 pt wide, the main window ≥ 1040 pt).
    list_windows | awk -F '\t' '$2 == 0 {
      split($5, dims, "x"); width = dims[1] + 0;
      if (best == "" || width < best_width) { best = $1; best_width = width }
    } END { if (best != "") print best }'
  elif [[ -n "$MAX_WIDTH" ]]; then
    list_windows | awk -F '\t' -v max_width="$MAX_WIDTH" '$2 == 0 {
      split($5, dims, "x"); if (dims[1] + 0 <= max_width + 0) { print $1; exit }
    }'
  else
    list_windows | awk -F '\t' '$2 == 0 { print $1; exit }'
  fi
}

WINDOW_ID=""
ATTEMPTS=$(( WAIT_SECONDS * 4 ))
for (( attempt = 1; attempt <= ATTEMPTS; attempt++ )); do
  # Prefer the normal window layer (0); ignore shadows/menus/overlays.
  WINDOW_ID="$(select_window_id)"
  [[ -n "$WINDOW_ID" ]] && break
  sleep 0.25
done

if [[ -z "$WINDOW_ID" ]]; then
  echo "error: no PixBird window found after ${WAIT_SECONDS}s (is the app running?)" >&2
  exit 1
fi

if [[ "$SETTLE_SECONDS" != "0" ]]; then
  sleep "$SETTLE_SECONDS"
fi

SCREENCAPTURE="$(command -v screencapture || true)"
if [[ -z "$SCREENCAPTURE" ]]; then SCREENCAPTURE="/usr/sbin/screencapture"; fi
"$SCREENCAPTURE" -x -o -l "$WINDOW_ID" "$OUTPUT"
if [[ ! -s "$OUTPUT" ]]; then
  echo "error: screencapture produced no image (Screen Recording permission?)" >&2
  exit 1
fi

SIZE="$(pixel_size "$OUTPUT")"
echo "captured window $WINDOW_ID -> $OUTPUT ($SIZE)"
