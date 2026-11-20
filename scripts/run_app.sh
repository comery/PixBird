#!/bin/bash
# Launch the built PixBird GUI, optionally with a photo, and optionally capture its window.
#
# Usage:
#   scripts/run_app.sh                                  # empty state
#   scripts/run_app.sh test-assets/generated/highiso.jpg
#   scripts/run_app.sh photo.jpg --shot .build/shots/open.png --wait 15
#   scripts/run_app.sh --debug                          # use the debug build
#
# The app is launched from dist/PixBird.app (built on demand). It keeps running when this
# script exits; use `pkill -f "PixBird.app/Contents/MacOS/PixBird"` to stop it.
set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

PHOTO=""
CONFIG="release"
SHOT=""
WAIT_SECONDS=3

while [[ $# -gt 0 ]]; do
  case "$1" in
    --debug) CONFIG="debug"; shift ;;
    --shot) SHOT="$2"; shift 2 ;;
    --wait) WAIT_SECONDS="$2"; shift 2 ;;
    -h|--help)
      sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    -*)
      echo "error: unknown option: $1" >&2
      exit 2
      ;;
    *)
      if [[ -z "$PHOTO" ]]; then PHOTO="$1"; else
        echo "error: unexpected argument: $1" >&2
        exit 2
      fi
      shift
      ;;
  esac
done

if [[ -n "$PHOTO" && ! -f "$PHOTO" ]]; then
  echo "error: photo not found: $PHOTO" >&2
  exit 1
fi

if [[ "$CONFIG" == "debug" ]]; then
  "$ROOT/scripts/build_app.sh" debug >/dev/null
else
  if [[ ! -x "$APP/Contents/MacOS/PixBird" ]]; then
    echo "==> app bundle missing, building release bundle"
    "$ROOT/scripts/build_app.sh" release >/dev/null
  fi
fi

kill_app
echo "==> launching $APP${PHOTO:+ with $PHOTO}"
# Launch the bundle executable directly (rather than `open`) so this script knows the exact
# PID: screenshots are then filtered to this instance and cannot pick up a stale GUI.
if [[ -n "$PHOTO" ]]; then
  PHOTO_ABS="$(cd "$(dirname "$PHOTO")" && pwd)/$(basename "$PHOTO")"
  "$APP/Contents/MacOS/PixBird" "$PHOTO_ABS" >"$BUILD_DIR/run_app.log" 2>&1 &
else
  "$APP/Contents/MacOS/PixBird" >"$BUILD_DIR/run_app.log" 2>&1 &
fi
APP_PID=$!
disown "$APP_PID" 2>/dev/null || true

# Give it a moment to load the photo and render the first preview.
for _ in $(seq 1 $(( WAIT_SECONDS * 4 ))); do
  if ! kill -0 "$APP_PID" >/dev/null 2>&1; then
    echo "error: PixBird exited during startup; see $BUILD_DIR/run_app.log" >&2
    exit 1
  fi
  sleep 0.25
done

echo "running: $APP_PID (logs: $BUILD_DIR/run_app.log)"

if [[ -n "$SHOT" ]]; then
  "$ROOT/scripts/capture_window.sh" "$SHOT" --pid "$APP_PID" --wait 10 --settle 1.0
fi
