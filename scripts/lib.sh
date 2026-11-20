#!/bin/bash
# Shared helpers for PixBird scripts. Source this file; do not execute it.
#
#   ROOT, BUILD_DIR, APP, SHOTS_DIR, ASSETS_DIR, SOURCE_WALLPAPER ...
#   find_python_with_pillow / find_python
#   pixel_size <file>
#
# All scripts use `set -euo pipefail` before sourcing this file.
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export ROOT

XCODE_DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
BUILD_DIR="$ROOT/.build"
DEBUG_BIN="$BUILD_DIR/out/Products/Debug/PixBird"
RELEASE_BIN="$BUILD_DIR/out/Products/Release/PixBird"
APP="$ROOT/dist/PixBird.app"
SHOTS_DIR="$BUILD_DIR/shots"
ASSETS_DIR="$ROOT/test-assets/generated"
VERIFY_OUT="$ROOT/dist/verify"
SOURCE_WALLPAPER="/System/Library/Desktop Pictures/.wallpapers/Sonoma Horizon/Sonoma Horizon.heic"

# A Python with Pillow is needed for icon/test-asset generation and for GUI pixel checks.
# Order: explicit override, project venv, the bundled agent runtime used on this machine,
# then whatever python3 is on PATH.
find_python_with_pillow() {
  local candidate
  for candidate in \
    "${PIXBIRD_PYTHON:-}" \
    "$ROOT/.venv/bin/python3" \
    "/Applications/DSH Desktop.app/Contents/Resources/office-runtime/primary-runtime/dependencies/python/bin/python3" \
    "$(command -v python3 2>/dev/null || true)" \
    "/usr/bin/python3"; do
    [[ -n "$candidate" && -x "$candidate" ]] || continue
    if "$candidate" -c "import PIL" >/dev/null 2>&1; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  return 1
}

find_python() {
  local candidate
  for candidate in \
    "${PIXBIRD_PYTHON:-}" \
    "$ROOT/.venv/bin/python3" \
    "/Applications/DSH Desktop.app/Contents/Resources/office-runtime/primary-runtime/dependencies/python/bin/python3" \
    "$(command -v python3 2>/dev/null || true)" \
    "/usr/bin/python3"; do
    [[ -n "$candidate" && -x "$candidate" ]] || continue
    if "$candidate" -c "import sys" >/dev/null 2>&1; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  return 1
}

# pixel_size <file> -> "WxH" (sips, no Python required)
pixel_size() {
  local file="$1" width="" height="" line
  while IFS= read -r line; do
    case "$line" in
      *pixelWidth:*) width="${line##*: }" ;;
      *pixelHeight:*) height="${line##*: }" ;;
    esac
  done < <(/usr/bin/sips -g pixelWidth -g pixelHeight "$file" 2>/dev/null)
  printf '%sx%s\n' "$width" "$height"
}

# file_size_bytes <file> -> bytes
file_size_bytes() {
  /usr/bin/stat -f '%z' "$1" 2>/dev/null || echo 0
}

# build_binary <debug|release> -> path to the SwiftPM product
build_binary() {
  local config="${1:-debug}"
  if [[ "$config" == "release" ]]; then
    printf '%s\n' "$RELEASE_BIN"
  else
    printf '%s\n' "$DEBUG_BIN"
  fi
}

# ensure_app_bundle [debug|release] -> builds dist/PixBird.app if missing/stale (via build_app.sh)
ensure_app_bundle() {
  local config="${1:-release}"
  if [[ ! -x "$APP/Contents/MacOS/PixBird" ]]; then
    "$ROOT/scripts/build_app.sh" "$config" >/dev/null
  fi
}

# kill_app -> stop any running PixBird GUI instance (debug or bundle).
kill_app() {
  /usr/bin/pkill -f "PixBird.app/Contents/MacOS/PixBird" >/dev/null 2>&1 || true
  /usr/bin/pkill -f "Products/Debug/PixBird" >/dev/null 2>&1 || true
  /usr/bin/pkill -f "Products/Release/PixBird" >/dev/null 2>&1 || true
  sleep 0.3
}

# Window restoration / crash-recovery dialogs can appear on top of the PixBird window when a test
# run was killed (or a previous agent's copy crashed), which would break window-only screenshots.
# These helpers set/restore the user-visible preference for the duration of a test run only.
PIXBIRD_PREFS_DOMAIN="com.pixbird.app"
PIXBIRD_RESTORATION_KEY="ApplePersistenceIgnoreState"
PIXBIRD_RESTORATION_WAS_SET=0
PIXBIRD_RESTORATION_OLD_VALUE=""

disable_window_restoration() {
  local current
  current="$(/usr/bin/defaults read "$PIXBIRD_PREFS_DOMAIN" "$PIXBIRD_RESTORATION_KEY" 2>/dev/null || true)"
  if [[ -n "$current" ]]; then
    PIXBIRD_RESTORATION_WAS_SET=1
    PIXBIRD_RESTORATION_OLD_VALUE="$current"
  fi
  /usr/bin/defaults write "$PIXBIRD_PREFS_DOMAIN" "$PIXBIRD_RESTORATION_KEY" -bool YES >/dev/null 2>&1 || true
}

restore_window_restoration() {
  if [[ "${PIXBIRD_RESTORATION_WAS_SET:-0}" -eq 1 ]]; then
    /usr/bin/defaults write "$PIXBIRD_PREFS_DOMAIN" "$PIXBIRD_RESTORATION_KEY" \
      "${PIXBIRD_RESTORATION_OLD_VALUE:-YES}" >/dev/null 2>&1 || true
  else
    /usr/bin/defaults delete "$PIXBIRD_PREFS_DOMAIN" "$PIXBIRD_RESTORATION_KEY" >/dev/null 2>&1 || true
  fi
}

# Colors (only when stderr/stdout is a terminal).
if [[ -t 1 ]]; then
  C_RED=$'\033[31m'; C_GREEN=$'\033[32m'; C_YELLOW=$'\033[33m'
  C_BOLD=$'\033[1m'; C_DIM=$'\033[2m'; C_RESET=$'\033[0m'
else
  C_RED=""; C_GREEN=""; C_YELLOW=""; C_BOLD=""; C_DIM=""; C_RESET=""
fi
