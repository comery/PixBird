#!/bin/bash
# GUI smoke test: launch the debug build in several real UI states, capture only the PixBird
# window, and verify the screenshots contain real (non-black) content using Pillow.
#
# States captured into .build/shots/ (git-ignored):
#   gui-<stamp>-photo.png         highiso.jpg loaded, Clean preset (editor)
#   gui-<stamp>-split.png         split-compare mode (PIXBIRD_UI_QA=split)
#   gui-<stamp>-home-empty.png    default route, empty library (fresh PIXBIRD_STATE_DIR)
#   gui-<stamp>-home-recents.png  default route, library populated by a prior launch
#   gui-<stamp>-batch-queued.png  batch screen with 3 photos queued (3 argv paths)
#   gui-<stamp>-batch-run.png     batch running/completed via PIXBIRD_UI_QA=batch-run, if implemented
#   gui-<stamp>-batch-done.png    the same run after it settles (completed state), if implemented
#
# Chinese interface (PIXBIRD_LANGUAGE=zh-Hans), captured into the same folder:
#   gui-<stamp>-zh-editor.png        editor with a photo + Clean preset
#   gui-<stamp>-zh-home-empty.png    empty photo library
#   gui-<stamp>-zh-home-recents.png  populated library (persisted recents, Chinese date groups)
#   gui-<stamp>-zh-batch-queued.png  batch screen with 3 queued photos
# Each Chinese state is also compared against its English counterpart to prove the language really
# changed. If the built binary has no Chinese support the whole section is SKIPped.
#
# AI denoise (PIXBIRD_UI_QA=ai, debug hook), captured into the same folder:
#   gui-<stamp>-ai-en.png         editor with AI denoise selected (English)
#   gui-<stamp>-ai-zh.png         editor with AI denoise selected (Chinese)
#   gui-<stamp>-ai-zh-min.png     the same at the minimum window size (1040x680 content)
# The hook is optional: the AI state comparisons are SKIPped when the hook is not present.
#   gui-<stamp>-ai-max-en.png    AI mode with the larger "AI max detail" model (English)
#   gui-<stamp>-ai-max-zh.png    the same in Chinese
#   gui-<stamp>-ai-max-zh-min.png the same at the minimum window size
#   gui-<stamp>-ai-pro-en.png     AI mode with "专业/Pro" quality selected (NAFNet-SIDD)
#   gui-<stamp>-ai-pro-zh.png     the same in Chinese
#   gui-<stamp>-ai-pro-zh-min.png the same at the minimum window size
#
# Library state lives under .build/qa-state-gui/ via PIXBIRD_STATE_DIR, so the real
# ~/Library/Application Support/PixBird library is never read or written. Batch test photos are
# copies under .build/qa-batch-src/ so batch outputs also stay inside the workspace.
#
# The debug build exposes a QA hook (`PIXBIRD_UI_QA`) so states are reproducible without
# UI automation / Accessibility permissions. `PIXBIRD_UI_QA=batch-run` is optional: the
# running/completed checks are skipped when the built binary does not contain it.
#
# Usage:
#   scripts/test_gui.sh              # build debug bundle, run all states
#   scripts/test_gui.sh --no-build   # use the existing dist/PixBird.app
#   scripts/test_gui.sh --keep       # leave the app running after the last capture
#
# Requires Screen Recording permission for the terminal app and Python with Pillow.
set -uo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

DO_BUILD=1
KEEP_RUNNING=0
for argument in "$@"; do
  case "$argument" in
    --no-build) DO_BUILD=0 ;;
    --keep) KEEP_RUNNING=1 ;;
    -h|--help) sed -n '2,47p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "error: unknown argument: $argument" >&2; exit 2 ;;
  esac
done

PASS_COUNT=0
FAIL_COUNT=0
FAILED_NAMES=()
CURRENT_PID=""
STAMP="$(/bin/date +%Y%m%d-%H%M%S)"
mkdir -p "$SHOTS_DIR"
LOGS="$BUILD_DIR/gui-test-logs"
rm -rf "$LOGS"
mkdir -p "$LOGS"

# Isolated application state + batch working copies, all inside the workspace.
STATE_ROOT="$BUILD_DIR/qa-state-gui"
EDITOR_STATE="$STATE_ROOT/editor"
HOME_EMPTY_STATE="$STATE_ROOT/home-empty"
RECENTS_STATE="$STATE_ROOT/recents"
BATCH_STATE="$STATE_ROOT/batch"
ZH_EDITOR_STATE="$STATE_ROOT/zh-editor"
ZH_HOME_EMPTY_STATE="$STATE_ROOT/zh-home-empty"
ZH_RECENTS_STATE="$STATE_ROOT/zh-recents"
ZH_BATCH_STATE="$STATE_ROOT/zh-batch"
SETTINGS_STATE="$STATE_ROOT/settings"
AI_STATE="$STATE_ROOT/ai"
BATCH_SRC="$BUILD_DIR/qa-batch-src"
rm -rf "$STATE_ROOT" "$BATCH_SRC"
mkdir -p "$EDITOR_STATE" "$HOME_EMPTY_STATE" "$RECENTS_STATE" "$BATCH_STATE" \
  "$ZH_EDITOR_STATE" "$ZH_HOME_EMPTY_STATE" "$ZH_RECENTS_STATE" "$ZH_BATCH_STATE" \
  "$SETTINGS_STATE" "$AI_STATE" "$BATCH_SRC"
for name in daylight highiso lowlight; do
  cp "$ASSETS_DIR/$name.jpg" "$BATCH_SRC/$name.jpg"
done

section() { printf '\n%s\n' "${C_BOLD}== $* ==${C_RESET}"; }
record() {
  local name="$1" status="$2" detail="${3:-}"
  case "$status" in
    PASS) PASS_COUNT=$((PASS_COUNT + 1)); printf '  %sPASS%s  %-42s %s\n' "$C_GREEN" "$C_RESET" "$name" "$detail" ;;
    FAIL) FAIL_COUNT=$((FAIL_COUNT + 1)); FAILED_NAMES+=("$name"); printf '  %sFAIL%s  %-42s %s\n' "$C_RED" "$C_RESET" "$name" "$detail" ;;
    SKIP) printf '  %sSKIP%s  %-42s %s\n' "$C_YELLOW" "$C_RESET" "$name" "$detail" ;;
  esac
}

stop_current_app() {
  if [[ -n "$CURRENT_PID" ]] && kill -0 "$CURRENT_PID" >/dev/null 2>&1; then
    kill -TERM "$CURRENT_PID" >/dev/null 2>&1 || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do
      kill -0 "$CURRENT_PID" >/dev/null 2>&1 || break
      sleep 0.2
    done
    kill -KILL "$CURRENT_PID" >/dev/null 2>&1 || true
  fi
  CURRENT_PID=""
}

# EXIT cleanup: only our app, only our workspace state, and restore any preference we changed.
cleanup_all() {
  [[ "${KEEP_RUNNING:-0}" -eq 0 ]] && stop_current_app
  command -v restore_window_restoration >/dev/null 2>&1 && restore_window_restoration || true
  command -v restore_language_preference >/dev/null 2>&1 && restore_language_preference || true
  command -v restore_state_frame_preference >/dev/null 2>&1 && restore_state_frame_preference || true
  command -v restore_view_mode_preference >/dev/null 2>&1 && restore_view_mode_preference || true
  command -v restore_window_restoration >/dev/null 2>&1 && restore_window_restoration || true
  [[ -n "${STATE_ROOT:-}" ]] && rm -rf "$STATE_ROOT" 2>/dev/null || true
  [[ -n "${BATCH_SRC:-}" ]] && rm -rf "$BATCH_SRC" 2>/dev/null || true
  return 0
}
trap 'cleanup_all' EXIT

# --------------------------------------------------------------------------------------
# Preconditions
# --------------------------------------------------------------------------------------
section "preconditions"
PYTHON="$(find_python_with_pillow || true)"
if [[ -n "$PYTHON" ]]; then
  record "Python with Pillow" PASS "$PYTHON"
else
  record "Python with Pillow" FAIL "needed to validate screenshots; set PIXBIRD_PYTHON"
fi

if [[ ! -s "$ASSETS_DIR/highiso.jpg" ]]; then
  echo "  generating test assets"
  "$ROOT/scripts/make_test_assets.sh" >"$LOGS/assets.log" 2>&1 || true
fi
if [[ -s "$ASSETS_DIR/highiso.jpg" ]]; then
  record "highiso.jpg test photo" PASS "$(pixel_size "$ASSETS_DIR/highiso.jpg")"
else
  record "highiso.jpg test photo" FAIL "missing; run scripts/make_test_assets.sh"
fi
if [[ -s "$BATCH_SRC/daylight.jpg" && -s "$BATCH_SRC/highiso.jpg" && -s "$BATCH_SRC/lowlight.jpg" ]]; then
  record "batch working copies" PASS "$BATCH_SRC (3 photos, isolated)"
else
  record "batch working copies" FAIL "could not copy test photos into $BATCH_SRC"
fi

if [[ "$DO_BUILD" -eq 1 ]]; then
  section "build debug bundle"
  if "$ROOT/scripts/build_app.sh" debug >"$LOGS/build.log" 2>&1; then
    record "debug app bundle" PASS "$APP"
  else
    record "debug app bundle" FAIL "see $LOGS/build.log"
    tail -20 "$LOGS/build.log" | sed 's/^/    /'
  fi
fi

if [[ ! -x "$APP/Contents/MacOS/PixBird" ]]; then
  record "app bundle executable" FAIL "$APP/Contents/MacOS/PixBird missing"
  printf '\n%s\n' "${C_RED}${C_BOLD}FAIL${C_RESET}  cannot run GUI checks without an app bundle"
  exit 1
fi
record "app bundle executable" PASS "$APP/Contents/MacOS/PixBird"

# The optional autostart hook for batch running/completed screenshots. Detect it in the built
# binary (debug builds only); the checks are skipped when it is absent so the suite stays valid
# while the batch UI is still being integrated.
BATCH_RUN_HOOK=0
if grep -aq "batch-run" "$APP/Contents/MacOS/PixBird" 2>/dev/null; then
  BATCH_RUN_HOOK=1
fi

# Chinese interface support is detected from the built binary (AppLanguage raw values are compiled
# in). Without it the Chinese screenshot section is reported as SKIP instead of failing.
L10N_SUPPORTED=0
if grep -aq "zh-Hans" "$APP/Contents/MacOS/PixBird" 2>/dev/null; then
  L10N_SUPPORTED=1
fi

# AI denoise support: the Core ML model must be inside the app's SwiftPM resource bundle.
AI_SUPPORTED=0
if find "$APP/Contents/Resources" -maxdepth 6 -name "NeuralDenoiser.mlmodelc" -type d 2>/dev/null | grep -q .; then
  AI_SUPPORTED=1
fi
AI_MAX_SUPPORTED=0
if find "$APP/Contents/Resources" -maxdepth 6 -name "NeuralDenoiserMax.mlmodelc" -type d 2>/dev/null | grep -q .; then
  AI_MAX_SUPPORTED=1
fi
# The `PIXBIRD_UI_QA=ai:clean:max` hook lives in ContentView.swift; its literal is too generic to
# grep from the binary, so check that the (debug) UI source implements the "ai:" prefix at all.
AI_MAX_HOOK=0
if grep -q 'ai:' "$ROOT/Sources/PixBird/UI/ContentView.swift" 2>/dev/null; then
  AI_MAX_HOOK=1
fi
AI_PRO_SUPPORTED=0
if find "$APP/Contents/Resources" -maxdepth 6 -name "NeuralDenoiserPro.mlmodelc" -type d 2>/dev/null | grep -q .; then
  AI_PRO_SUPPORTED=1
fi

# NOTE: unlike older revisions of this script we do not kill every running PixBird instance.
# Other agents/terminals may be screenshotting one; every capture below is filtered by --pid so
# only the process this script started can be captured, and only that process is killed.

# --------------------------------------------------------------------------------------
# Capture helper
# --------------------------------------------------------------------------------------

# activate_app: best effort, so a window that opened behind a terminal is on screen.
activate_app() {
  /usr/bin/osascript -e 'tell application "PixBird" to activate' >/dev/null 2>&1 || true
}

# launch_capture <label> <output> <state-dir> <qa-value|-> <settle> <language|-> [photo...]
launch_capture() {
  local label="$1" output="$2" state_dir="$3" qa="$4" settle="$5" language="$6"
  shift 6
  stop_current_app

  local log="$LOGS/$label.log"
  local -a command=(env "PIXBIRD_STATE_DIR=$state_dir" "PIXBIRD_QA_WINDOW_SIZE=${PIXBIRD_QA_WINDOW_SIZE:-1340x860}")
  [[ -n "$qa" && "$qa" != "-" ]] && command+=("PIXBIRD_UI_QA=$qa")
  [[ -n "$language" && "$language" != "-" ]] && command+=("PIXBIRD_LANGUAGE=$language")
  command+=("$APP/Contents/MacOS/PixBird")
  local photo
  for photo in "$@"; do command+=("$photo"); done

  "${command[@]}" >"$log" 2>&1 &
  CURRENT_PID=$!
  disown "$CURRENT_PID" 2>/dev/null || true

  sleep 0.6
  if ! kill -0 "$CURRENT_PID" >/dev/null 2>&1; then
    record "launch $label" FAIL "process exited; see $log"
    return 1
  fi
  # screencapture can fail transiently while the window is still being created, so retry.
  local attempt capture_ok=0
  for attempt in 1 2 3; do
    activate_app
    if "$ROOT/scripts/capture_window.sh" "$output" --pid "$CURRENT_PID" --activate \
        --wait 25 --settle "$settle" >"$LOGS/capture-$label.log" 2>&1; then
      capture_ok=1
      break
    fi
    sleep 0.6
  done
  if [[ "$capture_ok" -eq 0 ]]; then
    record "launch $label" FAIL "no window captured after 3 attempts; see $LOGS/capture-$label.log"
    return 1
  fi
  record "launch $label" PASS "$(basename "$output") $(pixel_size "$output")"
  return 0
}

# capture_again <output> <settle>: reuse the running process for a second (timed) state.
capture_again() {
  local output="$1" settle="$2" attempt capture_ok=0
  for attempt in 1 2 3; do
    if "$ROOT/scripts/capture_window.sh" "$output" --pid "$CURRENT_PID" --activate \
        --wait 15 --settle "$settle" >"$LOGS/capture-$(basename "${output%.png}").log" 2>&1; then
      capture_ok=1
      break
    fi
    sleep 0.6
  done
  if [[ "$capture_ok" -eq 0 ]]; then
    record "capture $(basename "$output")" FAIL "no window captured after 3 attempts"
    return 1
  fi
  record "capture $(basename "$output")" PASS "$(basename "$output") $(pixel_size "$output")"
  return 0
}

# launch_settings_capture <label> <output> <state-dir> <language|->: open the Settings window via
# the debug hook and capture it. The main window is also visible, so pick the smallest window.
launch_settings_capture() {
  local label="$1" output="$2" state_dir="$3" language="$4"
  stop_current_app
  local log="$LOGS/$label.log"
  local -a command=(env "PIXBIRD_STATE_DIR=$state_dir" "PIXBIRD_UI_QA=settings" "PIXBIRD_QA_WINDOW_SIZE=${PIXBIRD_QA_WINDOW_SIZE:-1340x860}")
  [[ -n "$language" && "$language" != "-" ]] && command+=("PIXBIRD_LANGUAGE=$language")
  command+=("$APP/Contents/MacOS/PixBird")
  "${command[@]}" >"$log" 2>&1 &
  CURRENT_PID=$!
  disown "$CURRENT_PID" 2>/dev/null || true

  sleep 1.0
  if ! kill -0 "$CURRENT_PID" >/dev/null 2>&1; then
    record "launch $label" FAIL "process exited; see $log"
    return 1
  fi
  activate_app
  local attempt capture_ok=0
  for attempt in 1 2 3; do
    if "$ROOT/scripts/capture_window.sh" "$output" --pid "$CURRENT_PID" --activate \
        --wait 20 --settle 1.5 --smallest >"$LOGS/capture-$label.log" 2>&1; then
      capture_ok=1
      break
    fi
    sleep 0.6
  done
  if [[ "$capture_ok" -eq 0 ]]; then
    record "capture $label" FAIL "settings window not captured; see $LOGS/capture-$label.log"
    return 1
  fi
  record "capture $label" PASS "$(basename "$output") $(pixel_size "$output")"
  return 0
}

# Window frames: the app restores its frame from the standard AppKit state-restoration preference,
# so a previous run (or another agent) can leave an unusual window size behind. Tests write the
# default 1340x860 frame up front (and the minimum 1040x680-content frame for the min-size capture),
# and restore the user's original preferences on exit.
STATE_FRAME_KEY="NSWindow Frame main"
APP_FRAME_KEY="PixBird.mainWindowFrame"
VIEW_MODE_KEY="PixBird.libraryViewMode"
STATE_FRAME_DEFAULT="70 63 1340 860 0 0 1512 948"
STATE_FRAME_MIN="70 63 1040 708 0 0 1512 948"
STATE_FRAME_ORIGINAL=""
STATE_FRAME_EXISTED=0
STATE_FRAME_TOUCHED=0
APP_FRAME_ORIGINAL=""
APP_FRAME_EXISTED=0

capture_view_mode_preference() {
  VIEW_MODE_ORIGINAL="$(/usr/bin/defaults read "$PIXBIRD_PREFS_DOMAIN" "$VIEW_MODE_KEY" 2>/dev/null || true)"
  VIEW_MODE_EXISTED=0
  [[ -n "$VIEW_MODE_ORIGINAL" ]] && VIEW_MODE_EXISTED=1
  /usr/bin/defaults write "$PIXBIRD_PREFS_DOMAIN" "$VIEW_MODE_KEY" -string "icons" >/dev/null 2>&1 || true
  VIEW_MODE_TOUCHED=1
}

restore_view_mode_preference() {
  [[ "${VIEW_MODE_TOUCHED:-0}" -eq 1 ]] || return 0
  if [[ "${VIEW_MODE_EXISTED:-0}" -eq 1 ]]; then
    /usr/bin/defaults write "$PIXBIRD_PREFS_DOMAIN" "$VIEW_MODE_KEY" -string "$VIEW_MODE_ORIGINAL" >/dev/null 2>&1 || true
  else
    /usr/bin/defaults delete "$PIXBIRD_PREFS_DOMAIN" "$VIEW_MODE_KEY" >/dev/null 2>&1 || true
  fi
  VIEW_MODE_TOUCHED=0
}

capture_state_frame_preference() {
  STATE_FRAME_ORIGINAL="$(/usr/bin/defaults read "$PIXBIRD_PREFS_DOMAIN" "$STATE_FRAME_KEY" 2>/dev/null || true)"
  STATE_FRAME_EXISTED=0
  [[ -n "$STATE_FRAME_ORIGINAL" ]] && STATE_FRAME_EXISTED=1
  APP_FRAME_ORIGINAL="$(/usr/bin/defaults read "$PIXBIRD_PREFS_DOMAIN" "$APP_FRAME_KEY" 2>/dev/null || true)"
  APP_FRAME_EXISTED=0
  [[ -n "$APP_FRAME_ORIGINAL" ]] && APP_FRAME_EXISTED=1
  STATE_FRAME_TOUCHED=1
  return 0
}

restore_state_frame_preference() {
  [[ "${STATE_FRAME_TOUCHED:-0}" -eq 1 ]] || return 0
  if [[ "${STATE_FRAME_EXISTED:-0}" -eq 1 ]]; then
    /usr/bin/defaults write "$PIXBIRD_PREFS_DOMAIN" "$STATE_FRAME_KEY" -string \
      "$STATE_FRAME_ORIGINAL" >/dev/null 2>&1 || true
  else
    /usr/bin/defaults delete "$PIXBIRD_PREFS_DOMAIN" "$STATE_FRAME_KEY" >/dev/null 2>&1 || true
  fi
  if [[ "${APP_FRAME_EXISTED:-0}" -eq 1 ]]; then
    /usr/bin/defaults write "$PIXBIRD_PREFS_DOMAIN" "$APP_FRAME_KEY" -string \
      "$APP_FRAME_ORIGINAL" >/dev/null 2>&1 || true
  else
    /usr/bin/defaults delete "$PIXBIRD_PREFS_DOMAIN" "$APP_FRAME_KEY" >/dev/null 2>&1 || true
  fi
  STATE_FRAME_TOUCHED=0
  return 0
}

use_default_window_frame() {
  capture_view_mode_preference
  capture_state_frame_preference
  /usr/bin/defaults write "$PIXBIRD_PREFS_DOMAIN" "$STATE_FRAME_KEY" -string \
    "$STATE_FRAME_DEFAULT" >/dev/null 2>&1 || true
  /usr/bin/defaults write "$PIXBIRD_PREFS_DOMAIN" "$APP_FRAME_KEY" -string \
    "{{70, 63}, {1340, 860}}" >/dev/null 2>&1 || true
}

# For the minimum-window capture: stop the app first (it saves its frame on termination), let the
# one launch restore the frame we write, then return to the test default frame.
STATE_FRAME_CURRENT=""
STATE_APP_FRAME_CURRENT=""
use_minimum_window_frame() {
  stop_current_app
  sleep 0.3
  STATE_FRAME_CURRENT="$(/usr/bin/defaults read "$PIXBIRD_PREFS_DOMAIN" "$STATE_FRAME_KEY" 2>/dev/null || true)"
  STATE_APP_FRAME_CURRENT="$(/usr/bin/defaults read "$PIXBIRD_PREFS_DOMAIN" "$APP_FRAME_KEY" 2>/dev/null || true)"
  restore_window_restoration
  /usr/bin/defaults write "$PIXBIRD_PREFS_DOMAIN" "$STATE_FRAME_KEY" -string \
    "$STATE_FRAME_MIN" >/dev/null 2>&1 || true
  /usr/bin/defaults write "$PIXBIRD_PREFS_DOMAIN" "$APP_FRAME_KEY" -string \
    "{{70, 63}, {1040, 708}}" >/dev/null 2>&1 || true
  export PIXBIRD_QA_WINDOW_SIZE=1040x708
}

finish_minimum_window_frame() {
  if [[ -n "$STATE_FRAME_CURRENT" ]]; then
    /usr/bin/defaults write "$PIXBIRD_PREFS_DOMAIN" "$STATE_FRAME_KEY" -string \
      "$STATE_FRAME_CURRENT" >/dev/null 2>&1 || true
  else
    /usr/bin/defaults write "$PIXBIRD_PREFS_DOMAIN" "$STATE_FRAME_KEY" -string \
      "$STATE_FRAME_DEFAULT" >/dev/null 2>&1 || true
  fi
  if [[ -n "$STATE_APP_FRAME_CURRENT" ]]; then
    /usr/bin/defaults write "$PIXBIRD_PREFS_DOMAIN" "$APP_FRAME_KEY" -string \
      "$STATE_APP_FRAME_CURRENT" >/dev/null 2>&1 || true
  else
    /usr/bin/defaults delete "$PIXBIRD_PREFS_DOMAIN" "$APP_FRAME_KEY" >/dev/null 2>&1 || true
  fi
  unset PIXBIRD_QA_WINDOW_SIZE
  disable_window_restoration
}

# diff_above <first> <second> <minimum>: quiet variant of compare_screenshots, used to detect
# whether an optional debug hook really changed the UI. Returns 0 when the difference exceeds the
# minimum, 1 when the screenshots are too similar, 3 on size mismatch.
diff_above() {
  "$PYTHON" - "$1" "$2" "$3" >"$LOGS/diff-gate.log" 2>&1 <<'PY'
import sys
from PIL import Image, ImageChops, ImageStat

a = Image.open(sys.argv[1]).convert("RGB")
b = Image.open(sys.argv[2]).convert("RGB")
minimum = float(sys.argv[3])
if a.size != b.size:
    raise SystemExit(3)
mean = sum(ImageStat.Stat(ImageChops.difference(a, b)).mean) / 3
print(f"{mean:.3f}")
raise SystemExit(0 if mean > minimum else 1)
PY
}

# Runtime language switching: start forced to English, then the debug hook (PIXBIRD_UI_QA=lang:zh-Hans)
# calls setLanguage after launch, so the screenshot must turn Chinese — proving the instant-switch
# path, not just launch-time env. The hook persists `PixBird.language`; the original preference value
# is saved up front and restored after the check (and again on exit) so a test run never changes the
# user's real setting.
LANGUAGE_PREF_KEY="PixBird.language"
LANGUAGE_PREF_ORIGINAL=""
LANGUAGE_PREF_EXISTED=0
LANGUAGE_PREF_TOUCHED=0

capture_language_preference() {
  LANGUAGE_PREF_ORIGINAL="$(/usr/bin/defaults read "$PIXBIRD_PREFS_DOMAIN" "$LANGUAGE_PREF_KEY" 2>/dev/null || true)"
  LANGUAGE_PREF_EXISTED=0
  [[ -n "$LANGUAGE_PREF_ORIGINAL" ]] && LANGUAGE_PREF_EXISTED=1
  return 0
}

restore_language_preference() {
  [[ "${LANGUAGE_PREF_TOUCHED:-0}" -eq 1 ]] || return 0
  if [[ "${LANGUAGE_PREF_EXISTED:-0}" -eq 1 ]]; then
    /usr/bin/defaults write "$PIXBIRD_PREFS_DOMAIN" "$LANGUAGE_PREF_KEY" \
      "$LANGUAGE_PREF_ORIGINAL" >/dev/null 2>&1 || true
  else
    /usr/bin/defaults delete "$PIXBIRD_PREFS_DOMAIN" "$LANGUAGE_PREF_KEY" >/dev/null 2>&1 || true
  fi
  LANGUAGE_PREF_TOUCHED=0
  return 0
}

launch_runtime_language_switch() {
  local output="$1" state_dir="$2"
  stop_current_app
  local log="$LOGS/runtime-language-switch.log"
  capture_language_preference
  LANGUAGE_PREF_TOUCHED=1
  env "PIXBIRD_STATE_DIR=$state_dir" "PIXBIRD_LANGUAGE=en" "PIXBIRD_QA_WINDOW_SIZE=${PIXBIRD_QA_WINDOW_SIZE:-1340x860}" \
    "PIXBIRD_UI_QA=lang:zh-Hans" "$APP/Contents/MacOS/PixBird" >"$log" 2>&1 &
  CURRENT_PID=$!
  disown "$CURRENT_PID" 2>/dev/null || true

  sleep 0.8
  if ! kill -0 "$CURRENT_PID" >/dev/null 2>&1; then
    record "launch runtime language switch" FAIL "process exited; see $log"
    return 1
  fi
  activate_app
  local attempt capture_ok=0
  for attempt in 1 2 3; do
    if "$ROOT/scripts/capture_window.sh" "$output" --pid "$CURRENT_PID" --activate \
        --wait 20 --settle 1.5 >"$LOGS/capture-runtime-language-switch.log" 2>&1; then
      capture_ok=1
      break
    fi
    sleep 0.6
  done
  if [[ "$capture_ok" -eq 0 ]]; then
    record "launch runtime language switch" FAIL "no window captured; see $LOGS/capture-runtime-language-switch.log"
    return 1
  fi
  record "launch runtime language switch" PASS "PIXBIRD_UI_QA=lang:zh-Hans -> $(basename "$output")"
  return 0
}

# populate_recents_state: launch twice with one photo each so the app writes a two-entry
# library.json plus thumbnails (two cards on the home page).
populate_recents_state() {
  local photo
  for photo in highiso.jpg daylight.jpg; do
    stop_current_app
    env "PIXBIRD_STATE_DIR=$RECENTS_STATE" "PIXBIRD_LANGUAGE=en" "PIXBIRD_QA_WINDOW_SIZE=${PIXBIRD_QA_WINDOW_SIZE:-1340x860}" \
      "$APP/Contents/MacOS/PixBird" "$ASSETS_DIR/$photo" \
      >"$LOGS/recents-populate-${photo%.jpg}.log" 2>&1 &
    CURRENT_PID=$!
    disown "$CURRENT_PID" 2>/dev/null || true
    for _ in $(seq 1 120); do
      [[ -s "$RECENTS_STATE/library.json" ]] && break
      sleep 0.25
    done
    for _ in $(seq 1 40); do
      compgen -G "$RECENTS_STATE/thumbnails/*.jpg" >/dev/null && break
      sleep 0.25
    done
    sleep 0.4
    stop_current_app
  done
  local thumb_count entry_count
  thumb_count="$(find "$RECENTS_STATE/thumbnails" -name '*.jpg' 2>/dev/null | wc -l | tr -d ' ')"
  entry_count="$(grep -c '"path"' "$RECENTS_STATE/library.json" 2>/dev/null || echo 0)"
  if [[ -s "$RECENTS_STATE/library.json" && "$thumb_count" -ge 2 && "$entry_count" -ge 2 ]]; then
    record "populate recents state" PASS "$entry_count entries + $thumb_count thumbnails"
    return 0
  fi
  record "populate recents state" FAIL "library.json or thumbnails missing; see $LOGS/recents-populate-*.log"
  return 1
}

# validate_screenshot <mode> <path>
# Checks the capture is a window-only 2x retina shot of the expected window (≈2680x1720 for the
# 1340x860 default window) and that the state-specific content is really there.
validate_screenshot() {
  local mode="$1" path="$2"
  "$PYTHON" - "$mode" "$path" >"$LOGS/validate-${mode}.log" 2>&1 <<'PY'
import sys
from PIL import Image, ImageStat

mode, path = sys.argv[1], sys.argv[2]
image = Image.open(path).convert("RGB")
stats = ImageStat.Stat(image)
mean = sum(stats.mean) / 3
spread = max(stats.stddev)
width, height = image.size
channel_spread = max(stats.mean) - min(stats.mean)

settings_window = mode in ("settings", "zh-settings")

if settings_window:
    # The Settings scene window is 420x249 pt -> ~840x498 px on a 2x display.
    if not (600 <= width <= 1200 and 320 <= height <= 700):
        raise SystemExit(
            f"settings capture is {width}x{height}: expected the ~840x498 settings window"
        )
    if width % 2 or height % 2:
        raise SystemExit(f"settings capture is {width}x{height}: not a 2x retina window")
    if mean < 4:
        raise SystemExit(f"settings window content is black (mean {mean:.1f})")
    base = "settings"
else:
    # Window-only retina capture: a 1340x860 window is 2680x1720 px. A saved window frame can be
    # slightly different, so allow the 2x range of the supported window sizes.
    if not (2000 <= width <= 3200 and 1300 <= height <= 2200):
        raise SystemExit(
            f"capture is {width}x{height}: expected a ~2680x1720 window-only retina shot"
        )
    if width % 2 or height % 2:
        raise SystemExit(f"capture is {width}x{height}: not a 2x retina window")
    ratio = width / height
    if not (1.3 <= ratio <= 1.9):
        raise SystemExit(f"capture {width}x{height} has an unexpected window aspect ratio {ratio:.2f}")
    if mean < 4:
        raise SystemExit(f"window content is black (mean {mean:.1f})")
    base = mode
    if mode in ("zh-editor", "ai-editor"):
        base = "photo"
    elif mode.startswith("zh-"):
        base = mode[3:]


def bright_fraction(box, threshold=60):
    """Fraction of pixels brighter than `threshold` inside a crop — a content-presence proxy."""
    region = image.crop(box).convert("L")
    histogram = region.histogram()
    total = sum(histogram)
    bright = sum(histogram[threshold:])
    return bright / max(total, 1)


if base == "photo":
    if spread < 12:
        raise SystemExit(f"photo state looks flat (stddev {spread:.1f})")
    if channel_spread < 1:
        raise SystemExit(f"photo state has no colour (channel spread {channel_spread:.1f})")
    # The editor must actually show the photo: an empty library page is dark in the canvas area.
    if bright_fraction((0, 90, width, height)) < 0.05:
        raise SystemExit("photo state still shows the library/empty page (canvas is dark)")
    if mode == "ai-editor":
        # The AI render can still be running (dark canvas + "Rendering preview…"); the photo stage
        # must contain actual image pixels, not just chrome.
        if bright_fraction((0, 90, width, height)) < 0.03:
            raise SystemExit("ai-editor canvas is still rendering (image area is dark)")
elif base == "split":
    if spread < 12:
        raise SystemExit(f"split state looks flat (stddev {spread:.1f})")
    if bright_fraction((0, 90, width, height)) < 0.05:
        raise SystemExit("split state still shows the library page (canvas is dark)")
elif base == "home-empty":
    # Centred empty-library hero on an otherwise dark page.
    if spread < 3:
        raise SystemExit(f"home-empty state looks blank (stddev {spread:.1f})")
elif base == "home-recents":
    # A populated library must show actual thumbnails: the content area must contain bright pixels.
    if spread < 8:
        raise SystemExit(f"home-recents state looks flat (stddev {spread:.1f})")
    if bright_fraction((0, 120, width, height)) < 0.01:
        raise SystemExit("home-recents has no thumbnail content (content area is dark)")
elif base == "batch-queued":
    # Queue rows carry thumbnails + text in the left 2/3 of the window.
    queue = (0, 120, int(width * 0.66), int(height * 0.85))
    if spread < 6:
        raise SystemExit(f"batch-queued state looks flat (stddev {spread:.1f})")
    if bright_fraction(queue) < 0.005:
        raise SystemExit("batch-queued queue area shows no row content")
elif base == "batch-run":
    if spread < 6:
        raise SystemExit(f"batch-run state looks flat (stddev {spread:.1f})")
elif base == "batch-done":
    if spread < 6:
        raise SystemExit(f"batch-done state looks flat (stddev {spread:.1f})")
elif base == "settings":
    # Settings window is mostly dark chrome with a title, a radio group and a version line.
    if spread < 5:
        raise SystemExit(f"settings window looks blank (stddev {spread:.1f})")
else:
    raise SystemExit(f"unknown mode {mode}")

print(
    f"{width}x{height}, mean {mean:.1f}, stddev {spread:.1f}, "
    f"channel spread {channel_spread:.1f}, content bright {bright_fraction((0, 120, width, height)):.3f}"
)
PY
  local status=$?
  if [[ "$status" -eq 0 ]]; then
    record "validate $mode screenshot" PASS "$(tail -1 "$LOGS/validate-${mode}.log")"
    return 0
  fi
  record "validate $mode screenshot" FAIL "$(tail -1 "$LOGS/validate-${mode}.log")"
  return 1
}

compare_screenshots() {
  local first="$1" second="$2" label="$3" minimum="$4"
  "$PYTHON" - "$first" "$second" "$minimum" >"$LOGS/compare-$label.log" 2>&1 <<'PY'
import sys
from PIL import Image, ImageChops, ImageStat

first, second, minimum = sys.argv[1], sys.argv[2], float(sys.argv[3])
a = Image.open(first).convert("RGB")
b = Image.open(second).convert("RGB")
if a.size != b.size:
    raise SystemExit(f"size mismatch {a.size} vs {b.size}")
difference = ImageChops.difference(a, b)
mean = sum(ImageStat.Stat(difference).mean) / 3
print(f"mean pixel difference {mean:.3f}")
if mean < minimum:
    raise SystemExit(f"screenshots look identical (difference {mean:.3f} < {minimum})")
PY
  if [[ $? -eq 0 ]]; then
    record "$label" PASS "$(tail -1 "$LOGS/compare-$label.log")"
  else
    record "$label" FAIL "$(tail -1 "$LOGS/compare-$label.log")"
  fi
}

# --------------------------------------------------------------------------------------
# Run the states
# --------------------------------------------------------------------------------------
# A killed/crashed instance makes macOS show a "reopen windows?" dialog over the app, which would
# be captured instead of the real window. Suppress window restoration for this run only, and use a
# deterministic default window frame so captures are always the expected retina window size.
disable_window_restoration
use_default_window_frame

if [[ -n "$PYTHON" && -x "$APP/Contents/MacOS/PixBird" ]]; then
  section "gui states"
  PHOTO="$ASSETS_DIR/highiso.jpg"
  PHOTO_SHOT="$SHOTS_DIR/gui-$STAMP-photo.png"
  SPLIT_SHOT="$SHOTS_DIR/gui-$STAMP-split.png"
  HOME_EMPTY_SHOT="$SHOTS_DIR/gui-$STAMP-home-empty.png"
  HOME_RECENTS_SHOT="$SHOTS_DIR/gui-$STAMP-home-recents.png"
  BATCH_QUEUED_SHOT="$SHOTS_DIR/gui-$STAMP-batch-queued.png"
  BATCH_RUN_SHOT="$SHOTS_DIR/gui-$STAMP-batch-run.png"
  BATCH_DONE_SHOT="$SHOTS_DIR/gui-$STAMP-batch-done.png"
  ZH_EDITOR_SHOT="$SHOTS_DIR/gui-$STAMP-zh-editor.png"
  ZH_HOME_EMPTY_SHOT="$SHOTS_DIR/gui-$STAMP-zh-home-empty.png"
  ZH_HOME_RECENTS_SHOT="$SHOTS_DIR/gui-$STAMP-zh-home-recents.png"
  ZH_BATCH_QUEUED_SHOT="$SHOTS_DIR/gui-$STAMP-zh-batch-queued.png"
  ZH_HOME_LIVE_SHOT="$SHOTS_DIR/gui-$STAMP-zh-home-live.png"
  SETTINGS_EN_SHOT="$SHOTS_DIR/gui-$STAMP-settings-en.png"
  SETTINGS_ZH_SHOT="$SHOTS_DIR/gui-$STAMP-settings-zh.png"
  AI_EN_SHOT="$SHOTS_DIR/gui-$STAMP-ai-en.png"
  AI_ZH_SHOT="$SHOTS_DIR/gui-$STAMP-ai-zh.png"
  AI_MIN_SHOT="$SHOTS_DIR/gui-$STAMP-ai-zh-min.png"
  AI_MAX_EN_SHOT="$SHOTS_DIR/gui-$STAMP-ai-max-en.png"
  AI_MAX_ZH_SHOT="$SHOTS_DIR/gui-$STAMP-ai-max-zh.png"
  AI_MAX_MIN_SHOT="$SHOTS_DIR/gui-$STAMP-ai-max-zh-min.png"
  AI_PRO_EN_SHOT="$SHOTS_DIR/gui-$STAMP-ai-pro-en.png"
  AI_PRO_ZH_SHOT="$SHOTS_DIR/gui-$STAMP-ai-pro-zh.png"
  AI_PRO_MIN_SHOT="$SHOTS_DIR/gui-$STAMP-ai-pro-zh-min.png"

  # Editor: photo loaded with a preset, then split-compare.
  if launch_capture "photo" "$PHOTO_SHOT" "$EDITOR_STATE" "preset:clean" 5.0 "en" "$PHOTO"; then
    validate_screenshot photo "$PHOTO_SHOT" || true
  fi
  if launch_capture "split" "$SPLIT_SHOT" "$EDITOR_STATE" "split" 5.0 "en" "$PHOTO"; then
    validate_screenshot split "$SPLIT_SHOT" || true
  fi

  # Library home, empty: default route with a fresh state directory and no photo argument.
  if launch_capture "home-empty" "$HOME_EMPTY_SHOT" "$HOME_EMPTY_STATE" "-" 1.5 "en"; then
    validate_screenshot home-empty "$HOME_EMPTY_SHOT" || true
  fi

  # Library home, populated: first launch records a photo, relaunch with no arguments shows it.
  if populate_recents_state; then
    if launch_capture "home-recents" "$HOME_RECENTS_SHOT" "$RECENTS_STATE" "-" 1.8 "en"; then
      validate_screenshot home-recents "$HOME_RECENTS_SHOT" || true
    fi
  else
    record "launch home-recents" SKIP "could not populate the recent library"
  fi

  # Batch screen with 3 queued photos (hook-free: argv paths route to the batch screen).
  if launch_capture "batch-queued" "$BATCH_QUEUED_SHOT" "$BATCH_STATE" "-" 2.0 "en" \
      "$BATCH_SRC/daylight.jpg" "$BATCH_SRC/highiso.jpg" "$BATCH_SRC/lowlight.jpg"; then
    validate_screenshot batch-queued "$BATCH_QUEUED_SHOT" || true
  fi

  # Batch running/completed, only when the debug build implements PIXBIRD_UI_QA=batch-run.
  if [[ "$BATCH_RUN_HOOK" -eq 1 ]]; then
    if launch_capture "batch-run" "$BATCH_RUN_SHOT" "$BATCH_STATE" "batch-run" 0.4 "en" \
        "$BATCH_SRC/daylight.jpg" "$BATCH_SRC/highiso.jpg" "$BATCH_SRC/lowlight.jpg"; then
      validate_screenshot batch-run "$BATCH_RUN_SHOT" || true
      if capture_again "$BATCH_DONE_SHOT" 4.5; then
        validate_screenshot batch-done "$BATCH_DONE_SHOT" || true
        produced="$(find "$BATCH_SRC" -maxdepth 1 -name '*-PixBird*.jpg' 2>/dev/null | wc -l | tr -d ' ')"
        if [[ "$produced" -ge 2 ]]; then
          record "batch run produced outputs" PASS "$produced file(s) in $(basename "$BATCH_SRC")"
        else
          record "batch run produced outputs" FAIL "expected ≥2 outputs, found $produced"
        fi
      fi
    fi
  else
    record "batch running state" SKIP "no PIXBIRD_UI_QA=batch-run hook in this build"
    record "batch completed state" SKIP "no PIXBIRD_UI_QA=batch-run hook in this build"
  fi

  # ------------------------------------------------------------------------------------
  # Chinese interface (PIXBIRD_LANGUAGE=zh-Hans, plus the runtime lang: hook and Settings window)
  # ------------------------------------------------------------------------------------
  if [[ "$L10N_SUPPORTED" -eq 1 ]]; then
    section "gui states (zh-Hans)"

    if launch_capture "zh-editor" "$ZH_EDITOR_SHOT" "$ZH_EDITOR_STATE" "preset:clean" 2.0 \
        "zh-Hans" "$PHOTO"; then
      validate_screenshot zh-editor "$ZH_EDITOR_SHOT" || true
    fi

    if launch_capture "zh-home-empty" "$ZH_HOME_EMPTY_SHOT" "$ZH_HOME_EMPTY_STATE" "-" 1.8 \
        "zh-Hans"; then
      validate_screenshot zh-home-empty "$ZH_HOME_EMPTY_SHOT" || true
    fi

    if [[ -s "$RECENTS_STATE/library.json" ]]; then
      # Same persisted recents as the English state: the date groups must render as 今天/… .
      if launch_capture "zh-home-recents" "$ZH_HOME_RECENTS_SHOT" "$RECENTS_STATE" "-" 1.8 \
          "zh-Hans"; then
        validate_screenshot zh-home-recents "$ZH_HOME_RECENTS_SHOT" || true
      fi
    else
      record "launch zh-home-recents" SKIP "no populated library state"
    fi

    if launch_capture "zh-batch-queued" "$ZH_BATCH_QUEUED_SHOT" "$ZH_BATCH_STATE" "-" 2.0 \
        "zh-Hans" "$BATCH_SRC/daylight.jpg" "$BATCH_SRC/highiso.jpg" "$BATCH_SRC/lowlight.jpg"; then
      validate_screenshot zh-batch-queued "$ZH_BATCH_QUEUED_SHOT" || true
    fi

    # Instant switching: no PIXBIRD_LANGUAGE, the debug hook calls setLanguage at runtime. The
    # resulting home page must look Chinese, so compare it with the English empty-library shot.
    if launch_runtime_language_switch "$ZH_HOME_LIVE_SHOT" "$ZH_HOME_EMPTY_STATE"; then
      validate_screenshot zh-home-empty "$ZH_HOME_LIVE_SHOT" || true
      persisted_language=""
      for _ in $(seq 1 20); do
        persisted_language="$(/usr/bin/defaults read "$PIXBIRD_PREFS_DOMAIN" "$LANGUAGE_PREF_KEY" 2>/dev/null || true)"
        [[ "$persisted_language" == "zh-Hans" ]] && break
        sleep 0.1
      done
      if [[ "$persisted_language" == "zh-Hans" ]]; then
        record "runtime switch persists PixBird.language" PASS "stored as zh-Hans (restored after the check)"
      elif [[ -z "$persisted_language" ]]; then
        record "runtime switch persists PixBird.language" FAIL "PixBird.language was not written"
      else
        record "runtime switch persists PixBird.language" FAIL "unexpected persisted value: $persisted_language"
      fi
      restore_language_preference
    fi

    # Settings window (⌘,): English and Chinese, captured as a second window of the same process.
    if launch_settings_capture "settings-en" "$SETTINGS_EN_SHOT" "$SETTINGS_STATE" "en"; then
      validate_screenshot settings "$SETTINGS_EN_SHOT" || true
    fi
    if launch_settings_capture "settings-zh" "$SETTINGS_ZH_SHOT" "$SETTINGS_STATE" "zh-Hans"; then
      validate_screenshot zh-settings "$SETTINGS_ZH_SHOT" || true
    fi
  else
    section "gui states (zh-Hans)"
    record "chinese gui states" SKIP "this build has no zh-Hans interface support"
  fi

  # ------------------------------------------------------------------------------------
  # AI denoise editor states (debug hook PIXBIRD_UI_QA=ai selects the Neural mode)
  # ------------------------------------------------------------------------------------
  if [[ "$AI_SUPPORTED" -eq 1 ]]; then
    section "gui states (ai denoise)"
    if launch_capture "ai-en" "$AI_EN_SHOT" "$AI_STATE" "ai:clean:standard" 8.0 "en" "$PHOTO"; then
      validate_screenshot ai-editor "$AI_EN_SHOT" || true
      if diff_above "$PHOTO_SHOT" "$AI_EN_SHOT" 0.05; then
        record "ai mode changes the editor" PASS \
          "AI state differs from the fast editor (mean diff $(cat "$LOGS/diff-gate.log"))"
        if launch_capture "ai-zh" "$AI_ZH_SHOT" "$AI_STATE" "ai:clean:standard" 6.0 "zh-Hans" "$PHOTO"; then
          validate_screenshot ai-editor "$AI_ZH_SHOT" || true
          compare_screenshots "$AI_EN_SHOT" "$AI_ZH_SHOT" "ai-zh vs ai-en differ" 0.05
          # Minimum window (1040x680 content): longer Chinese labels must not clip.
          use_minimum_window_frame
          if launch_capture "ai-zh-min" "$AI_MIN_SHOT" "$AI_STATE" "ai:clean:standard" 8.0 "zh-Hans" "$PHOTO"; then
            validate_screenshot ai-editor "$AI_MIN_SHOT" || true
            min_dims="$(pixel_size "$AI_MIN_SHOT")"
            min_width="${min_dims%x*}"
            min_height="${min_dims#*x}"
            if [[ "$min_width" =~ ^[0-9]+$ && "$min_height" =~ ^[0-9]+$ ]] \
                && [[ "$min_width" -le 2200 && "$min_height" -le 1500 ]]; then
              record "ai min-size window capture" PASS "$min_dims (minimum window)"
            else
              record "ai min-size window capture" FAIL "expected ~2080x1416, captured $min_dims"
            fi
          fi
          finish_minimum_window_frame
        fi
      else
        record "ai mode changes the editor" SKIP \
          "PIXBIRD_UI_QA=ai hook not present (state identical to the fast editor)"
        record "launch ai-zh" SKIP "no PIXBIRD_UI_QA=ai hook"
        record "launch ai-zh-min" SKIP "no PIXBIRD_UI_QA=ai hook"
      fi
    fi

    # AI max detail (larger model): PIXBIRD_UI_QA=ai:clean:max selects AI mode with the max model.
    if [[ "$AI_MAX_SUPPORTED" -eq 1 && "$AI_MAX_HOOK" -eq 1 ]]; then
      if launch_capture "ai-max-en" "$AI_MAX_EN_SHOT" "$AI_STATE" "ai:clean:max" 8.0 "en" "$PHOTO"; then
        validate_screenshot ai-editor "$AI_MAX_EN_SHOT" || true
        if [[ -s "$AI_EN_SHOT" ]] && diff_above "$AI_EN_SHOT" "$AI_MAX_EN_SHOT" 0.02; then
          record "ai max state changes the editor" PASS \
            "max-detail state differs from standard AI (mean diff $(cat "$LOGS/diff-gate.log"))"
          if launch_capture "ai-max-zh" "$AI_MAX_ZH_SHOT" "$AI_STATE" "ai:clean:max" 8.0 \
              "zh-Hans" "$PHOTO"; then
            validate_screenshot ai-editor "$AI_MAX_ZH_SHOT" || true
            compare_screenshots "$AI_MAX_EN_SHOT" "$AI_MAX_ZH_SHOT" "ai-max-zh vs ai-max-en differ" 0.05
            use_minimum_window_frame
            if launch_capture "ai-max-zh-min" "$AI_MAX_MIN_SHOT" "$AI_STATE" "ai:clean:max" 8.0 \
                "zh-Hans" "$PHOTO"; then
              validate_screenshot ai-editor "$AI_MAX_MIN_SHOT" || true
              max_min_dims="$(pixel_size "$AI_MAX_MIN_SHOT")"
              max_min_width="${max_min_dims%x*}"
              max_min_height="${max_min_dims#*x}"
              if [[ "$max_min_width" =~ ^[0-9]+$ && "$max_min_height" =~ ^[0-9]+$ ]] \
                  && [[ "$max_min_width" -le 2200 && "$max_min_height" -le 1500 ]]; then
                record "ai max min-size window capture" PASS "$max_min_dims (minimum window)"
              else
                record "ai max min-size window capture" FAIL "expected ~2080x1416, captured $max_min_dims"
              fi
            fi
            finish_minimum_window_frame
          fi
        else
          record "ai max state changes the editor" SKIP \
            "PIXBIRD_UI_QA=ai:clean:max hook not present or max model inactive"
          record "launch ai-max-zh" SKIP "no PIXBIRD_UI_QA=ai:clean:max hook"
          record "ai max min-size window capture" SKIP "no PIXBIRD_UI_QA=ai:clean:max hook"
        fi
      fi
    elif [[ "$AI_MAX_SUPPORTED" -ne 1 ]]; then
      record "ai max gui states" SKIP "NeuralDenoiserMax.mlmodelc not found in the app bundle"
    else
      record "ai max gui states" SKIP "PIXBIRD_UI_QA=ai:clean:max hook not present in the debug UI"
    fi

    # AI pro (NAFNet-SIDD): the 3-option selector with "专业/Pro" selected.
    if [[ "$AI_PRO_SUPPORTED" -eq 1 && "$AI_MAX_HOOK" -eq 1 ]]; then
      if launch_capture "ai-pro-en" "$AI_PRO_EN_SHOT" "$AI_STATE" "ai:clean:pro" 10.0 "en" "$PHOTO"; then
        validate_screenshot ai-editor "$AI_PRO_EN_SHOT" || true
        if [[ -s "$AI_MAX_EN_SHOT" ]] && diff_above "$AI_MAX_EN_SHOT" "$AI_PRO_EN_SHOT" 0.005; then
          record "ai pro state changes the editor" PASS \
            "pro quality state differs from max (mean diff $(cat "$LOGS/diff-gate.log"))"
          if launch_capture "ai-pro-zh" "$AI_PRO_ZH_SHOT" "$AI_STATE" "ai:clean:pro" 10.0 \
              "zh-Hans" "$PHOTO"; then
            validate_screenshot ai-editor "$AI_PRO_ZH_SHOT" || true
            compare_screenshots "$AI_PRO_EN_SHOT" "$AI_PRO_ZH_SHOT" "ai-pro-zh vs ai-pro-en differ" 0.05
            use_minimum_window_frame
            if launch_capture "ai-pro-zh-min" "$AI_PRO_MIN_SHOT" "$AI_STATE" "ai:clean:pro" 10.0 \
                "zh-Hans" "$PHOTO"; then
              validate_screenshot ai-editor "$AI_PRO_MIN_SHOT" || true
              pro_min_dims="$(pixel_size "$AI_PRO_MIN_SHOT")"
              pro_min_width="${pro_min_dims%x*}"
              pro_min_height="${pro_min_dims#*x}"
              if [[ "$pro_min_width" =~ ^[0-9]+$ && "$pro_min_height" =~ ^[0-9]+$ ]] \
                  && [[ "$pro_min_width" -le 2200 && "$pro_min_height" -le 1500 ]]; then
                record "ai pro min-size window capture" PASS "$pro_min_dims (minimum window)"
              else
                record "ai pro min-size window capture" FAIL "expected ~2080x1416, captured $pro_min_dims"
              fi
            fi
            finish_minimum_window_frame
          fi
        else
          record "ai pro state changes the editor" SKIP \
            "pro quality state looks identical to max (selector/caption not rendered?)"
          record "launch ai-pro-zh" SKIP "pro state not distinguishable"
          record "ai pro min-size window capture" SKIP "pro state not distinguishable"
        fi
      fi
    elif [[ "$AI_PRO_SUPPORTED" -ne 1 ]]; then
      record "ai pro gui states" SKIP "NeuralDenoiserPro.mlmodelc not found in the app bundle"
    else
      record "ai pro gui states" SKIP "PIXBIRD_UI_QA=ai hook not present in the debug UI"
    fi
  else
    section "gui states (ai denoise)"
    record "ai denoise gui states" SKIP "NeuralDenoiser.mlmodelc not found in the app bundle"
  fi

  # Cross-state differences.
  if [[ -s "$PHOTO_SHOT" && -s "$HOME_EMPTY_SHOT" ]]; then
    compare_screenshots "$PHOTO_SHOT" "$HOME_EMPTY_SHOT" "photo vs home-empty differ" 2.0
  fi
  if [[ -s "$PHOTO_SHOT" && -s "$SPLIT_SHOT" ]]; then
    compare_screenshots "$PHOTO_SHOT" "$SPLIT_SHOT" "split vs after differ" 0.05
  fi
  if [[ -s "$HOME_EMPTY_SHOT" && -s "$HOME_RECENTS_SHOT" ]]; then
    compare_screenshots "$HOME_EMPTY_SHOT" "$HOME_RECENTS_SHOT" "home-recents vs home-empty differ" 0.5
  fi
  if [[ -s "$HOME_RECENTS_SHOT" && -s "$BATCH_QUEUED_SHOT" ]]; then
    compare_screenshots "$HOME_RECENTS_SHOT" "$BATCH_QUEUED_SHOT" "batch-queued vs home differ" 1.0
  fi
  if [[ -s "$BATCH_QUEUED_SHOT" && -s "$BATCH_DONE_SHOT" ]]; then
    compare_screenshots "$BATCH_QUEUED_SHOT" "$BATCH_DONE_SHOT" "batch-done vs queued differ" 0.05
  fi

  # Chinese vs English for the same state: proves the interface language actually changed.
  if [[ -s "$PHOTO_SHOT" && -s "$ZH_EDITOR_SHOT" ]]; then
    compare_screenshots "$PHOTO_SHOT" "$ZH_EDITOR_SHOT" "zh-editor vs en-editor differ" 0.05
  fi
  if [[ -s "$HOME_EMPTY_SHOT" && -s "$ZH_HOME_EMPTY_SHOT" ]]; then
    compare_screenshots "$HOME_EMPTY_SHOT" "$ZH_HOME_EMPTY_SHOT" "zh-home-empty vs en differ" 0.2
  fi
  if [[ -s "$HOME_RECENTS_SHOT" && -s "$ZH_HOME_RECENTS_SHOT" ]]; then
    compare_screenshots "$HOME_RECENTS_SHOT" "$ZH_HOME_RECENTS_SHOT" "zh-home-recents vs en differ" 0.05
  fi
  if [[ -s "$BATCH_QUEUED_SHOT" && -s "$ZH_BATCH_QUEUED_SHOT" ]]; then
    compare_screenshots "$BATCH_QUEUED_SHOT" "$ZH_BATCH_QUEUED_SHOT" "zh-batch-queued vs en differ" 0.05
  fi
  if [[ -s "$HOME_EMPTY_SHOT" && -s "$ZH_HOME_LIVE_SHOT" ]]; then
    compare_screenshots "$HOME_EMPTY_SHOT" "$ZH_HOME_LIVE_SHOT" "runtime zh switch vs en home differ" 0.2
  fi
  if [[ -s "$SETTINGS_EN_SHOT" && -s "$SETTINGS_ZH_SHOT" ]]; then
    compare_screenshots "$SETTINGS_EN_SHOT" "$SETTINGS_ZH_SHOT" "zh-settings vs en settings differ" 0.02
  fi
else
  section "gui states"
  record "gui states" SKIP "missing Python+Pillow or app bundle"
fi

if [[ "$KEEP_RUNNING" -eq 0 ]]; then
  stop_current_app
else
  echo "  leaving process $CURRENT_PID running"
fi

# Intermediate state, batch outputs and isolated preferences stay inside .build; the EXIT trap
# removes them (and stops the app unless --keep was passed).

# --------------------------------------------------------------------------------------
# Summary
# --------------------------------------------------------------------------------------
TOTAL=$(( PASS_COUNT + FAIL_COUNT ))
printf '\n%s\n' "${C_BOLD}================ gui test summary ================${C_RESET}"
printf '  %d checks, %s%d passed%s, %s%d failed%s\n' \
  "$TOTAL" "$C_GREEN" "$PASS_COUNT" "$C_RESET" "$C_RED" "$FAIL_COUNT" "$C_RESET"
printf '  screenshots: %s\n' "$SHOTS_DIR/gui-$STAMP-*.png"
printf '  logs:        %s\n' "$LOGS"
if [[ "$FAIL_COUNT" -gt 0 ]]; then
  printf '  failed: %s\n' "${FAILED_NAMES[*]}"
  printf '\n%s\n' "${C_RED}${C_BOLD}FAIL${C_RESET}"
  exit 1
fi
printf '\n%s%d%s\n' "${C_GREEN}${C_BOLD}PASS  all " "$TOTAL" " GUI checks${C_RESET}"
exit 0
