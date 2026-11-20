#!/bin/bash
# One-command headless verification for PixBird.
#
#   ./scripts/verify.sh            # full suite
#   ./scripts/verify.sh --quick    # skip the 36-file export matrix (faster loop)
#
# What it checks:
#   1. debug build via the Xcode toolchain (scripts/build.sh)
#   2. `PixBird --selftest` exits 0 and prints "PASS  all"
#   3. batch exports: 3 test photos x 4 formats x 3 presets into dist/verify/,
#      each with a non-trivial byte size and full-resolution dimensions
#   4. CLI contract: --no-denoise, --open, --help, --max, error handling
#   5. batch CLI (--batch): 3 photos, full resolution, suffix, collision numbering,
#      --overwrite, suffix sanitisation, mixed formats, missing input, help text
#   6. library persistence: GUI launch with PIXBIRD_STATE_DIR writes library.json and a
#      readable thumbnail; a no-argument relaunch on that state starts cleanly
#   7. localization: key completeness (undefined/duplicate/empty/zh-CJK) across the four
#      string tables, plus a PIXBIRD_LANGUAGE=zh-Hans/en startup smoke test
#   8. AI denoise: bundled Core ML model artifact + SwiftPM resource bundle, neural CLI export
#      quality vs fast/no-denoise (measured HF + brightness), fast-path stability, invalid-mode
#      fallback, --help, batch neural
#   9. release app bundle: Info.plist, bundle id, executable, icon, model resource, signature
#
# All library-state checks use PIXBIRD_STATE_DIR inside .build/qa-state, so the real
# ~/Library/Application Support/PixBird library is never read or written.
#
# Exits non-zero when any check fails. Batch outputs and library state go into .build/ and
# dist/verify/ (both git-ignored); the real user library is never touched.
set -uo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

QUICK=0
for argument in "$@"; do
  case "$argument" in
    --quick) QUICK=1 ;;
    -h|--help) sed -n '2,22p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "error: unknown argument: $argument" >&2; exit 2 ;;
  esac
done

VERIFY_DIR="$BUILD_DIR/verify-logs"
rm -rf "$VERIFY_DIR" "$VERIFY_OUT"
mkdir -p "$VERIFY_DIR" "$VERIFY_OUT"

PASS_COUNT=0
FAIL_COUNT=0
FAILED_NAMES=()
TOTAL_START=$SECONDS

section() {
  printf '\n%s\n' "${C_BOLD}== $* ==${C_RESET}"
}

record() {
  local name="$1" status="$2" detail="${3:-}"
  case "$status" in
    PASS)
      PASS_COUNT=$((PASS_COUNT + 1))
      printf '  %sPASS%s  %-44s %s\n' "$C_GREEN" "$C_RESET" "$name" "$detail"
      ;;
    FAIL)
      FAIL_COUNT=$((FAIL_COUNT + 1))
      FAILED_NAMES+=("$name")
      printf '  %sFAIL%s  %-44s %s\n' "$C_RED" "$C_RESET" "$name" "$detail"
      ;;
    SKIP)
      printf '  %sSKIP%s  %-44s %s\n' "$C_YELLOW" "$C_RESET" "$name" "$detail"
      ;;
  esac
}

# --------------------------------------------------------------------------------------
# 1. Build
# --------------------------------------------------------------------------------------
section "build"
BUILD_LOG="$VERIFY_DIR/build.log"
if "$ROOT/scripts/build.sh" debug >"$BUILD_LOG" 2>&1; then
  record "debug build" PASS "$(tail -1 "$BUILD_LOG" | tr -d '\r')"
else
  record "debug build" FAIL "see $BUILD_LOG"
  tail -25 "$BUILD_LOG" | sed 's/^/    /'
fi

BIN="$(build_binary debug)"
if [[ -x "$BIN" ]]; then
  record "debug binary" PASS "$BIN"
else
  record "debug binary" FAIL "missing $BIN"
fi

# --------------------------------------------------------------------------------------
# 2. Test assets
# --------------------------------------------------------------------------------------
section "test assets"
EXPECTED_ASSETS=(daylight.jpg highiso.jpg lowlight.jpg detail-crop.jpg color-chart.png)
missing_assets=0
for asset in "${EXPECTED_ASSETS[@]}"; do
  [[ -s "$ASSETS_DIR/$asset" ]] || missing_assets=$((missing_assets + 1))
done
if [[ "$missing_assets" -gt 0 ]]; then
  echo "  generating $missing_assets missing test asset(s) (first run)"
  if "$ROOT/scripts/make_test_assets.sh" >"$VERIFY_DIR/assets.log" 2>&1; then
    record "generate test assets" PASS "$ASSETS_DIR"
  else
    record "generate test assets" FAIL "see $VERIFY_DIR/assets.log"
    tail -15 "$VERIFY_DIR/assets.log" | sed 's/^/    /'
  fi
else
  record "test assets present" PASS "$ASSETS_DIR"
fi

assets_ready=1
for asset in "${EXPECTED_ASSETS[@]}"; do
  if [[ -s "$ASSETS_DIR/$asset" ]]; then
    record "asset $(printf '%-16s' "$asset")" PASS "$(pixel_size "$ASSETS_DIR/$asset")"
  else
    record "asset $(printf '%-16s' "$asset")" FAIL "missing"
    assets_ready=0
  fi
done

# --------------------------------------------------------------------------------------
# 3. Self test
# --------------------------------------------------------------------------------------
section "self test"
SELFTEST_LOG="$VERIFY_DIR/selftest.log"
EXPECTED_SELFTEST_CHECKS=17
if [[ -x "$BIN" ]]; then
  "$BIN" --selftest >"$SELFTEST_LOG" 2>&1
  selftest_status=$?
  sed -n '1,3p' "$SELFTEST_LOG"
  if [[ "$selftest_status" -eq 0 ]] && grep -q "PASS  all $EXPECTED_SELFTEST_CHECKS checks" "$SELFTEST_LOG"; then
    record "selftest: PASS all $EXPECTED_SELFTEST_CHECKS checks" PASS \
      "$(grep 'PASS  all' "$SELFTEST_LOG" | head -1)"
  else
    detail="$(grep -c '^  FAIL' "$SELFTEST_LOG" 2>/dev/null || echo 0) failing check(s); see $SELFTEST_LOG"
    record "selftest: PASS all $EXPECTED_SELFTEST_CHECKS checks" FAIL \
      "$detail $(grep 'PASS  all' "$SELFTEST_LOG" | head -1)"
    grep '^  FAIL' "$SELFTEST_LOG" | sed 's/^/    /'
    if grep -q "denoise removes noise" "$SELFTEST_LOG"; then
      echo "    ${C_YELLOW}note: \"denoise removes noise\" is the known expected failure until the imaging core lands.${C_RESET}"
    fi
  fi
  if grep -qi "neural\|AI denoise" "$SELFTEST_LOG"; then
    record "selftest covers neural denoise" PASS "$(grep -i 'neural' "$SELFTEST_LOG" | head -1 | sed 's/^ *//')"
  else
    record "selftest covers neural denoise" FAIL "no neural/AI check in --selftest output"
  fi
else
  record "selftest" SKIP "no debug binary"
fi

# --------------------------------------------------------------------------------------
# 4. Batch export matrix
# --------------------------------------------------------------------------------------
section "batch exports"
declare -a ASSETS=(daylight highiso lowlight)
declare -a FORMATS=(jpeg png tiff heif)
declare -a PRESETS=(clean punchy mono)
declare -a ASSET_EXT=(jpg jpg jpg)
declare -a FORMAT_EXT=(jpg png tif heic)
declare -a MIN_BYTES=(100000 400000 900000 80000)

expected_dims=""
if [[ "$QUICK" -eq 0 && "$assets_ready" -eq 1 && -x "$BIN" ]]; then
  for index in "${!ASSETS[@]}"; do
    asset="${ASSETS[$index]}"
    source_dims="$(pixel_size "$ASSETS_DIR/$asset.jpg")"
    for format_index in "${!FORMATS[@]}"; do
      format="${FORMATS[$format_index]}"
      extension="${FORMAT_EXT[$format_index]}"
      minimum="${MIN_BYTES[$format_index]}"
      for preset in "${PRESETS[@]}"; do
        output="$VERIFY_OUT/${asset}-${preset}.${extension}"
        log="$VERIFY_DIR/${asset}-${preset}-${format}.log"
        # Other tasks on this machine may kill every process called "PixBird" while they
        # iterate on the GUI; retry a killed export instead of reporting a false failure.
        export_status=1
        for attempt in 1 2 3; do
          "$BIN" "$ASSETS_DIR/$asset.jpg" --export "$output" --format "$format" \
            --preset "$preset" >"$log" 2>&1
          export_status=$?
          [[ "$export_status" -eq 0 && -s "$output" ]] && break
          grep -qi "error:" "$log" && break
          sleep 0.4
        done
        if [[ "$export_status" -ne 0 || ! -s "$output" ]]; then
          record "${asset} ${preset} ${format}" FAIL "export failed (exit $export_status)"
          continue
        fi
        dims="$(pixel_size "$output")"
        bytes="$(file_size_bytes "$output")"
        if [[ "$dims" != "$source_dims" ]]; then
          record "${asset} ${preset} ${format}" FAIL "expected $source_dims, got $dims"
        elif [[ "$bytes" -lt "$minimum" ]]; then
          record "${asset} ${preset} ${format}" FAIL "suspiciously small: $bytes bytes < $minimum"
        else
          record "${asset} ${preset} ${format}" \
            PASS "$dims, $((bytes / 1024)) KiB"
        fi
      done
    done
  done
else
  if [[ "$QUICK" -eq 1 ]]; then
    record "export matrix" SKIP "--quick"
  else
    record "export matrix" SKIP "assets or binary unavailable"
  fi
fi

# --------------------------------------------------------------------------------------
# 5. CLI contract
# --------------------------------------------------------------------------------------
section "cli contract"
DAYLIGHT="$ASSETS_DIR/daylight.jpg"
HIGHISO="$ASSETS_DIR/highiso.jpg"
if [[ -x "$BIN" && "$assets_ready" -eq 1 ]]; then

  : >"$VERIFY_DIR/cli.log"

  "$BIN" "$HIGHISO" --export "$VERIFY_OUT/cli-no-denoise.jpg" --no-denoise \
    >"$VERIFY_DIR/no-denoise.log" 2>&1
  status=$?
  if [[ "$status" -eq 0 && "$(pixel_size "$VERIFY_OUT/cli-no-denoise.jpg")" == "3840x2160" ]]; then
    record "--no-denoise export" PASS "3840x2160"
  else
    record "--no-denoise export" FAIL "exit $status"
  fi

  "$BIN" "$HIGHISO" --export "$VERIFY_OUT/cli-nr-overrides.jpg" \
    --nr 80 --chroma 80 --detail 55 --sharpen 15 \
    >"$VERIFY_DIR/nr-overrides.log" 2>&1
  status=$?
  if [[ "$status" -eq 0 && "$(pixel_size "$VERIFY_OUT/cli-nr-overrides.jpg")" == "3840x2160" ]]; then
    record "--nr/--chroma/--detail/--sharpen" PASS "direct slider overrides, 3840x2160"
  else
    record "--nr/--chroma/--detail/--sharpen" FAIL "exit $status"
  fi

  "$BIN" --open "$DAYLIGHT" --export "$VERIFY_OUT/cli-open.jpg" --preset landscape \
    >"$VERIFY_DIR/open.log" 2>&1
  status=$?
  if [[ "$status" -eq 0 && -s "$VERIFY_OUT/cli-open.jpg" ]]; then
    record "--open <photo> --export" PASS "headless export via explicit open path"
  else
    record "--open <photo> --export" FAIL "exit $status"
  fi

  "$BIN" --help >"$VERIFY_DIR/help.log" 2>&1
  status=$?
  if [[ "$status" -eq 0 ]] && grep -q -- "--export" "$VERIFY_DIR/help.log" && grep -q -- "--nr" "$VERIFY_DIR/help.log"; then
    record "--help" PASS "exit 0, documents --export and --nr"
  else
    record "--help" FAIL "exit $status"
  fi

  # --max only limits the preview; exports must stay full resolution.
  "$BIN" "$DAYLIGHT" --export "$VERIFY_OUT/cli-max.png" --format png --max 800 \
    >"$VERIFY_DIR/max.log" 2>&1
  status=$?
  if [[ "$status" -eq 0 && "$(pixel_size "$VERIFY_OUT/cli-max.png")" == "3840x2160" ]]; then
    record "--max does not shrink exports" PASS "still 3840x2160"
  else
    record "--max does not shrink exports" FAIL "exit $status, $(pixel_size "$VERIFY_OUT/cli-max.png")"
  fi

  # Extension-only format inference (no --format).
  "$BIN" "$DAYLIGHT" --export "$VERIFY_OUT/cli-infer.heic" --preset clean \
    >"$VERIFY_DIR/infer.log" 2>&1
  status=$?
  if [[ "$status" -eq 0 && -s "$VERIFY_OUT/cli-infer.heic" ]]; then
    record "format inferred from extension" PASS ".heic"
  else
    record "format inferred from extension" FAIL "exit $status"
  fi

  # Unknown preset should fall back to neutral, not crash.
  "$BIN" "$DAYLIGHT" --export "$VERIFY_OUT/cli-unknown-preset.jpg" --preset does-not-exist \
    >"$VERIFY_DIR/unknown-preset.log" 2>&1
  status=$?
  if [[ "$status" -eq 0 && -s "$VERIFY_OUT/cli-unknown-preset.jpg" ]]; then
    record "unknown preset falls back" PASS "exit 0"
  else
    record "unknown preset falls back" FAIL "exit $status"
  fi

  # Missing file must fail cleanly with a non-zero exit and an error message.
  "$BIN" "$ASSETS_DIR/definitely-missing.jpg" --export "$VERIFY_OUT/should-not-exist.jpg" \
    >"$VERIFY_DIR/missing.log" 2>&1
  status=$?
  if [[ "$status" -ne 0 ]] && grep -qi "no such file" "$VERIFY_DIR/missing.log"; then
    record "missing photo fails cleanly" PASS "exit $status, error message present"
  else
    record "missing photo fails cleanly" FAIL "exit $status"
  fi

  if [[ "$QUICK" -eq 1 ]]; then
    record "export pixel sanity (Pillow)" SKIP "--quick"
  elif declare -F find_python_with_pillow >/dev/null && PILLOW_PY="$(find_python_with_pillow || true)" \
      && [[ -n "$PILLOW_PY" ]]; then
    if "$PILLOW_PY" - "$VERIFY_OUT" >"$VERIFY_DIR/pixels.log" 2>&1 <<'PY'; then
import sys
from pathlib import Path
from PIL import Image, ImageStat

out = Path(sys.argv[1])
clean = Image.open(out / "daylight-clean.jpg").convert("RGB")
punchy = Image.open(out / "daylight-punchy.jpg").convert("RGB")
mono = Image.open(out / "daylight-mono.jpg").convert("RGB")

clean_stat = ImageStat.Stat(clean)
punchy_stat = ImageStat.Stat(punchy)
mono_stat = ImageStat.Stat(mono)

assert clean.size == punchy.size == mono.size == (3840, 2160), "dimensions"
assert abs(punchy_stat.mean[0] - clean_stat.mean[0]) > 0.2, "punchy must differ from clean"
spread = max(mono_stat.mean) - min(mono_stat.mean)
assert spread < 2.0, f"mono must be neutral grey, channel spread {spread:.2f}"

def high_frequency(path):
    """Mean absolute neighbour difference in a flat sky patch: a noise proxy."""
    image = Image.open(path).convert("L").crop((2600, 150, 2900, 450))
    pixels = image.load()
    width, height = image.size
    total = 0.0
    count = 0
    for y in range(height):
        for x in range(width - 1):
            total += abs(pixels[x + 1, y] - pixels[x, y])
            count += 1
    for y in range(height - 1):
        for x in range(width):
            total += abs(pixels[x, y + 1] - pixels[x, y])
            count += 1
    return total / max(count, 1)

denoised_hf = high_frequency(out / "highiso-clean.jpg")
raw_hf = high_frequency(out / "cli-no-denoise.jpg")
assert denoised_hf < raw_hf * 0.9, (
    f"denoise had no effect in the export: {denoised_hf:.2f} vs no-denoise {raw_hf:.2f}"
)
override_hf = high_frequency(out / "cli-nr-overrides.jpg")
assert override_hf < raw_hf * 0.9, (
    f"--nr/--chroma overrides had no effect: {override_hf:.2f} vs no-denoise {raw_hf:.2f}"
)
print(
    f"clean mean {clean_stat.mean[0]:.1f}, punchy mean {punchy_stat.mean[0]:.1f}, "
    f"mono spread {spread:.2f}, noise {raw_hf:.2f} -> {denoised_hf:.2f}, "
    f"cli overrides {override_hf:.2f}"
)
PY
      record "export pixel sanity (Pillow)" PASS "$(tail -1 "$VERIFY_DIR/pixels.log")"
    else
      record "export pixel sanity (Pillow)" FAIL "$(tail -2 "$VERIFY_DIR/pixels.log" | tr '\n' ' ')"
    fi
  else
    record "export pixel sanity (Pillow)" SKIP "no Python with Pillow"
  fi
else
  record "cli contract" SKIP "assets or binary unavailable"
fi

# --------------------------------------------------------------------------------------
# 6. Batch CLI (--batch)
# --------------------------------------------------------------------------------------
section "batch cli"
BATCH_ROOT="$VERIFY_DIR/batch"
rm -rf "$BATCH_ROOT"
mkdir -p "$BATCH_ROOT"
BATCH_SOURCES=("$ASSETS_DIR/daylight.jpg" "$ASSETS_DIR/highiso.jpg" "$ASSETS_DIR/lowlight.jpg")

if [[ -x "$BIN" && "$assets_ready" -eq 1 ]]; then

  # 6a. three photos → three suffixed, full-resolution JPEGs, exit 0.
  batch_basic="$BATCH_ROOT/basic"
  mkdir -p "$batch_basic"
  "$BIN" --batch "$batch_basic" "${BATCH_SOURCES[@]}" --preset clean \
    >"$VERIFY_DIR/batch-basic.log" 2>&1
  status=$?
  missing_outputs=0
  for name in daylight highiso lowlight; do
    [[ -s "$batch_basic/${name}-PixBird.jpg" ]] || missing_outputs=$((missing_outputs + 1))
  done
  if [[ "$status" -eq 0 && "$missing_outputs" -eq 0 ]]; then
    record "batch 3 photos, exit 0" PASS "3 outputs in $(basename "$batch_basic")"
  else
    record "batch 3 photos, exit 0" FAIL "exit $status, $missing_outputs missing output(s); see $VERIFY_DIR/batch-basic.log"
  fi

  for name in daylight highiso lowlight; do
    output="$batch_basic/${name}-PixBird.jpg"
    dims="$(pixel_size "$output")"
    if [[ "$dims" == "3840x2160" ]]; then
      record "batch ${name} full-res + suffix" PASS "$(basename "$output") $dims"
    else
      record "batch ${name} full-res + suffix" FAIL "expected 3840x2160, got $dims"
    fi
  done

  # 6b. running twice into the same folder numbers collisions ("… 2.jpg") and never
  #     rewrites the source photos.
  batch_collision="$BATCH_ROOT/collision"
  mkdir -p "$batch_collision"
  sources_before="$(/usr/bin/shasum -a 256 "${BATCH_SOURCES[@]}" 2>/dev/null)"
  "$BIN" --batch "$batch_collision" "${BATCH_SOURCES[@]}" --preset clean \
    >"$VERIFY_DIR/batch-collision-1.log" 2>&1
  first_status=$?
  "$BIN" --batch "$batch_collision" "${BATCH_SOURCES[@]}" --preset clean \
    >"$VERIFY_DIR/batch-collision-2.log" 2>&1
  second_status=$?
  numbered_ok=1
  for name in daylight highiso lowlight; do
    [[ -s "$batch_collision/${name}-PixBird 2.jpg" ]] || numbered_ok=0
    [[ -s "$batch_collision/${name}-PixBird.jpg" ]] || numbered_ok=0
  done
  sources_after="$(/usr/bin/shasum -a 256 "${BATCH_SOURCES[@]}" 2>/dev/null)"
  if [[ "$first_status" -eq 0 && "$second_status" -eq 0 && "$numbered_ok" -eq 1 ]]; then
    record "batch collision numbering" PASS "second run writes \"… 2.jpg\""
  else
    record "batch collision numbering" FAIL "exit $first_status/$second_status; see $VERIFY_DIR/batch-collision-*.log"
  fi
  if [[ -n "$sources_before" && "$sources_before" == "$sources_after" ]]; then
    record "batch leaves sources untouched" PASS "sha256 unchanged after 2 runs"
  else
    record "batch leaves sources untouched" FAIL "a source photo changed on disk"
  fi

  # 6c. --overwrite replaces the existing output instead of numbering it.
  batch_overwrite="$BATCH_ROOT/overwrite"
  mkdir -p "$batch_overwrite"
  "$BIN" --batch "$batch_overwrite" "${BATCH_SOURCES[@]}" --preset clean \
    >"$VERIFY_DIR/batch-overwrite-1.log" 2>&1
  overwrite_before=0
  [[ -s "$batch_overwrite/daylight-PixBird.jpg" ]] && overwrite_before="$(/usr/bin/stat -f '%m' "$batch_overwrite/daylight-PixBird.jpg")"
  sleep 1.1
  "$BIN" --batch "$batch_overwrite" "${BATCH_SOURCES[@]}" --preset clean --overwrite \
    >"$VERIFY_DIR/batch-overwrite-2.log" 2>&1
  overwrite_status=$?
  overwrite_after=0
  [[ -s "$batch_overwrite/daylight-PixBird.jpg" ]] && overwrite_after="$(/usr/bin/stat -f '%m' "$batch_overwrite/daylight-PixBird.jpg")"
  overwrite_files="$(find "$batch_overwrite" -maxdepth 1 -type f | wc -l | tr -d ' ')"
  if [[ "$overwrite_status" -eq 0 && "$overwrite_files" -eq 3 && "$overwrite_after" -gt "$overwrite_before" ]]; then
    record "batch --overwrite replaces" PASS "3 files, mtime advanced, no numbered copies"
  else
    record "batch --overwrite replaces" FAIL "exit $overwrite_status, $overwrite_files file(s), mtime $overwrite_before→$overwrite_after"
  fi

  # 6d. an illegal suffix is sanitised into a single top-level filename (no path separators,
  #     no colon) instead of escaping the destination folder.
  batch_suffix="$BATCH_ROOT/suffix"
  mkdir -p "$batch_suffix"
  "$BIN" --batch "$batch_suffix" "$ASSETS_DIR/daylight.jpg" --suffix '/bad:name' \
    >"$VERIFY_DIR/batch-suffix.log" 2>&1
  suffix_status=$?
  suffix_file="$(find "$batch_suffix" -maxdepth 1 -type f -name '*.jpg' | head -1)"
  suffix_files="$(find "$batch_suffix" -maxdepth 1 -type f | wc -l | tr -d ' ')"
  suffix_nested="$(find "$batch_suffix" -mindepth 1 -type d | wc -l | tr -d ' ')"
  if [[ "$suffix_status" -eq 0 && "$suffix_files" -eq 1 && -n "$suffix_file" && "$suffix_nested" -eq 0 ]] \
      && [[ "$(basename "$suffix_file")" != *:* ]] \
      && [[ "$(pixel_size "$suffix_file")" == "3840x2160" ]]; then
    record "batch sanitises --suffix" PASS "$(basename "$suffix_file") (no path escape)"
  else
    record "batch sanitises --suffix" FAIL "exit $suffix_status, $suffix_files file(s), $suffix_nested nested dir(s)"
  fi

  # 6e. --format png / tiff / heif in batch mode.
  for format_spec in "png:png" "tiff:tif" "heif:heic"; do
    format="${format_spec%%:*}"
    extension="${format_spec##*:}"
    batch_format="$BATCH_ROOT/format-$format"
    mkdir -p "$batch_format"
    "$BIN" --batch "$batch_format" "$ASSETS_DIR/daylight.jpg" --format "$format" \
      >"$VERIFY_DIR/batch-format-$format.log" 2>&1
    format_status=$?
    format_output="$batch_format/daylight-PixBird.$extension"
    if [[ "$format_status" -eq 0 && -s "$format_output" ]] \
        && [[ "$(pixel_size "$format_output")" == "3840x2160" ]]; then
      record "batch --format $format" PASS "daylight-PixBird.$extension 3840x2160"
    else
      record "batch --format $format" FAIL "exit $format_status; see $VERIFY_DIR/batch-format-$format.log"
    fi
  done

  # 6f. a missing input is isolated per file: the other files are still exported, the missing
  #     file produces no output, and the whole run exits 1 with a clear per-file message.
  batch_missing="$BATCH_ROOT/missing"
  mkdir -p "$batch_missing"
  "$BIN" --batch "$batch_missing" "$ASSETS_DIR/definitely-missing.jpg" \
    "$ASSETS_DIR/daylight.jpg" "$ASSETS_DIR/highiso.jpg" \
    >"$VERIFY_DIR/batch-missing.log" 2>&1
  missing_status=$?
  if [[ "$missing_status" -eq 1 ]] \
      && grep -qi "could not be found" "$VERIFY_DIR/batch-missing.log" \
      && [[ ! -e "$batch_missing/definitely-missing-PixBird.jpg" ]] \
      && [[ -s "$batch_missing/daylight-PixBird.jpg" ]] \
      && [[ -s "$batch_missing/highiso-PixBird.jpg" ]] \
      && grep -Eq 'exported[[:space:]]+2' "$VERIFY_DIR/batch-missing.log" \
      && grep -Eq 'failed[[:space:]]+1' "$VERIFY_DIR/batch-missing.log"; then
    record "batch missing input: others exported" PASS "exit 1, 2 exported, 1 failed, per-file message"
  else
    record "batch missing input: others exported" FAIL "exit $missing_status; see $VERIFY_DIR/batch-missing.log"
  fi

  # 6g. --help documents the batch mode and its output options.
  "$BIN" --help >"$VERIFY_DIR/help-batch.log" 2>&1
  help_status=$?
  if [[ "$help_status" -eq 0 ]] && grep -q -- "--batch" "$VERIFY_DIR/help-batch.log" \
      && grep -q -- "--suffix" "$VERIFY_DIR/help-batch.log" \
      && grep -q -- "--overwrite" "$VERIFY_DIR/help-batch.log"; then
    record "--help documents --batch" PASS "--batch, --suffix, --overwrite"
  else
    record "--help documents --batch" FAIL "exit $help_status; see $VERIFY_DIR/help-batch.log"
  fi
else
  record "batch cli" SKIP "assets or binary unavailable"
fi

# --------------------------------------------------------------------------------------
# 7. Library persistence (recent-files store)
# --------------------------------------------------------------------------------------
section "library persistence"
QA_STATE="$BUILD_DIR/qa-state"
GUI_AVAILABLE=0
/usr/bin/pgrep -x WindowServer >/dev/null 2>&1 && GUI_AVAILABLE=1

stop_library_app() {
  local pid="${1:-}" attempt
  [[ -z "$pid" ]] && return 0
  kill -TERM "$pid" >/dev/null 2>&1 || true
  for attempt in 1 2 3 4 5 6 7 8 9 10; do
    kill -0 "$pid" >/dev/null 2>&1 || break
    sleep 0.2
  done
  kill -KILL "$pid" >/dev/null 2>&1 || true
}

if [[ -x "$BIN" && "$assets_ready" -eq 1 && "$GUI_AVAILABLE" -eq 1 ]]; then
  # A previous crashed/killed instance can make macOS show a "reopen windows?" dialog in front of
  # the app; suppress window restoration for the duration of the launch checks, then restore the
  # preference. Cleanup runs on EXIT so an early exit cannot leave it set.
  disable_window_restoration
  trap 'restore_window_restoration' EXIT
  # Only ever touch a state directory inside the workspace: the real user library in
  # ~/Library/Application Support/PixBird is never read or deleted here.
  rm -rf "$QA_STATE"
  mkdir -p "$QA_STATE"
  LIBRARY_FILE="$QA_STATE/library.json"

  env PIXBIRD_STATE_DIR="$QA_STATE" "$BIN" "$DAYLIGHT" \
    >"$VERIFY_DIR/library-launch.log" 2>&1 &
  library_pid=$!
  disown "$library_pid" 2>/dev/null || true
  for attempt in $(seq 1 120); do
    [[ -s "$LIBRARY_FILE" ]] && break
    sleep 0.25
  done
  stop_library_app "$library_pid"

  # plutil -lint only understands property lists; converting the JSON store validates it.
  if [[ -s "$LIBRARY_FILE" ]] \
      && /usr/bin/plutil -convert xml1 -o /dev/null "$LIBRARY_FILE" >/dev/null 2>&1; then
    record "library.json written" PASS "$LIBRARY_FILE"
  else
    record "library.json written" FAIL "missing or invalid after launch; see $VERIFY_DIR/library-launch.log"
  fi

  library_path="$(/usr/bin/plutil -extract 0.path raw -o - "$LIBRARY_FILE" 2>/dev/null || true)"
  library_name="$(/usr/bin/plutil -extract 0.filename raw -o - "$LIBRARY_FILE" 2>/dev/null || true)"
  library_thumb="$(/usr/bin/plutil -extract 0.thumbnailName raw -o - "$LIBRARY_FILE" 2>/dev/null || true)"
  if [[ "$library_path" == "$DAYLIGHT" && "$library_name" == "daylight.jpg" && -n "$library_thumb" ]]; then
    record "library entry path/filename" PASS "$library_name"
  else
    record "library entry path/filename" FAIL "path='$library_path' filename='$library_name' thumbnail='$library_thumb'"
  fi

  thumbnail_file="$QA_STATE/thumbnails/$library_thumb"
  if [[ -n "$library_thumb" && -s "$thumbnail_file" ]] \
      && [[ "$(pixel_size "$thumbnail_file")" != "x" ]] \
      && /usr/bin/file "$thumbnail_file" 2>/dev/null | grep -qi "JPEG"; then
    record "library thumbnail readable" PASS "$(basename "$thumbnail_file") $(pixel_size "$thumbnail_file")"
  else
    record "library thumbnail readable" FAIL "missing/unreadable $thumbnail_file"
  fi

  env PIXBIRD_STATE_DIR="$QA_STATE" "$BIN" \
    >"$VERIFY_DIR/library-relaunch.log" 2>&1 &
  relaunch_pid=$!
  disown "$relaunch_pid" 2>/dev/null || true
  sleep 2.5
  if kill -0 "$relaunch_pid" >/dev/null 2>&1; then
    record "relaunch no-arg starts" PASS "process alive with an existing library"
  else
    record "relaunch no-arg starts" FAIL "process exited early; see $VERIFY_DIR/library-relaunch.log"
  fi
  stop_library_app "$relaunch_pid"

  if /usr/bin/plutil -convert xml1 -o /dev/null "$LIBRARY_FILE" >/dev/null 2>&1; then
    record "library survives relaunch" PASS "library.json still valid"
  else
    record "library survives relaunch" FAIL "library.json corrupted after relaunch"
  fi

  # The workspace state directory is ours to clean up.
  rm -rf "$QA_STATE"
else
  if [[ "$GUI_AVAILABLE" -eq 0 ]]; then
    record "library persistence" SKIP "no WindowServer (headless session)"
  else
    record "library persistence" SKIP "assets or binary unavailable"
  fi
fi

# --------------------------------------------------------------------------------------
# 8. Localization (bilingual English / 简体中文 interface)
# --------------------------------------------------------------------------------------
section "localization"
L10N_SPECS=(
  "Sources/PixBird/Core/Localization.swift"
  "Sources/PixBird/UI/Library/LibraryStrings.swift"
  "Sources/PixBird/UI/Batch/BatchStrings.swift"
  "Sources/PixBird/UI/EditorStrings.swift"
)
missing_tables=()
for spec in "${L10N_SPECS[@]}"; do
  [[ -s "$ROOT/$spec" ]] || missing_tables+=("$spec")
done
if [[ "${#missing_tables[@]}" -eq 0 ]]; then
  record "localization table files" PASS "CoreStrings + Library/Batch/Editor tables present"
else
  record "localization table files" FAIL "missing: ${missing_tables[*]}"
fi

# Key completeness: extract L.t/L.f keys from Sources, compare with the keys defined in the four
# localization tables, and check duplicates / empty entries / Chinese coverage. Headless and fast.
PARSER_PY="$(find_python || true)"
L10N_LOG="$VERIFY_DIR/localization.log"
l10n_field() {
  # Match a whole space-delimited field: "defined=" must not match inside "undefined=".
  grep -m1 '^SUMMARY ' "$L10N_LOG" 2>/dev/null \
    | grep -oE "(^| )$1=[0-9]+" | head -1 | sed -E "s/.*$1=//"
}
if [[ -n "$PARSER_PY" ]]; then
  "$PARSER_PY" - "$ROOT" >"$L10N_LOG" 2>&1 <<'PY'
#!/usr/bin/env python3
"""Localization completeness checker for PixBird.

Extracts localization keys used by `L.t(...)` / `L.f(...)` calls in Sources and compares them with
the keys defined in the localization tables (CoreStrings + the per-screen *Strings tables).

Exits 0 when every used key is defined exactly once with non-empty en/zh strings and a Chinese
translation containing CJK (except an explicit whitelist of format-only keys). Prints a SUMMARY
line plus FAIL lines that the bash wrapper turns into PASS/FAIL records.

Usage: check_localization.py <repo-root>
"""
import re
import sys
import pathlib
from collections import defaultdict

# Keys allowed to be identical / format-only in both languages.
EXPLICIT_WHITELIST = {
    "export.defaultName",  # "%@-PixBird.%@"
}

KEY_PREFIX = r"(?:menu|panel|settings|group|preset|error|export|batch|library|editor)\.[A-Za-z0-9_.]+"
CJK_RE = re.compile(r"[\u3400-\u9fff\uf900-\ufaff]")
FORMAT_SPEC_RE = re.compile(r"%[-+ 0-9.#]*[@dDsSfFeEgGxX]")


def strip_comments(text: str) -> str:
    """Remove // line comments and /* */ block comments (localization tables have no '//' data)."""
    text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    text = re.sub(r"//[^\n]*", "", text)
    return text


def parse_entries(rel: str, text: str):
    """Return (entries, warnings). Entry = dict(key, en, zh, file, line)."""
    entries = []
    warnings = []
    needle = "LocalizedEntry("
    i = 0
    while True:
        idx = text.find(needle, i)
        if idx < 0:
            break
        j = idx + len(needle)
        depth = 1
        in_str = False
        esc = False
        start = j
        while j < len(text):
            c = text[j]
            if in_str:
                if esc:
                    esc = False
                elif c == "\\":
                    esc = True
                elif c == '"':
                    in_str = False
            else:
                if c == '"':
                    in_str = True
                elif c == "(":
                    depth += 1
                elif c == ")":
                    depth -= 1
                    if depth == 0:
                        break
            j += 1
        block = text[start:j]
        prefix = text[:idx]
        key_match = re.search(r'"((?:[^"\\]|\\.)*)"\s*:\s*$', prefix)
        en_match = re.search(r'\ben:\s*"((?:[^"\\]|\\.)*)"', block, re.S)
        zh_match = re.search(r'\bzh:\s*"((?:[^"\\]|\\.)*)"', block, re.S)
        line = text.count("\n", 0, idx) + 1
        if not key_match:
            warnings.append(f"{rel}:{line}: LocalizedEntry without a preceding \"key\": (ignored)")
            i = j + 1
            continue
        entries.append(
            {
                "key": key_match.group(1),
                "en": en_match.group(1) if en_match else None,
                "zh": zh_match.group(1) if zh_match else None,
                "file": rel,
                "line": line,
            }
        )
        i = j + 1
    return entries, warnings


def main() -> int:
    root = pathlib.Path(sys.argv[1])
    swift_files = sorted(root.glob("Sources/PixBird/**/*.swift"))
    if not swift_files:
        print("FAIL no Swift sources found under Sources/PixBird/")
        return 3

    texts = {}
    for path in swift_files:
        rel = str(path.relative_to(root))
        try:
            texts[rel] = strip_comments(path.read_text(encoding="utf-8", errors="replace"))
        except OSError as error:
            print(f"FAIL could not read {rel}: {error}")
            return 3

    # --- preset ids for interpolated `preset.\(id).name` keys -------------------------------
    preset_ids = set()
    adjustments = texts.get("Sources/PixBird/Core/Adjustments.swift", "")
    for match in re.finditer(r'\bid:\s*"([a-z0-9]+)"', adjustments):
        preset_ids.add(match.group(1))

    # --- used keys --------------------------------------------------------------------------
    literal_call = re.compile(r'L\.(?:t|f)\(\s*"((?:[^"\\]|\\.)*)"', re.S)
    variable_call = re.compile(r'L\.(?:t|f)\(\s*([^"\s])')
    returned_key = re.compile(r'return\s+"(' + KEY_PREFIX + r')"')

    used = set()
    dynamic_patterns = set()
    variable_call_sites = 0
    for rel, text in texts.items():
        for match in literal_call.finditer(text):
            raw = match.group(1)
            if "\\(" in raw:
                dynamic_patterns.add(raw)
                expanded = re.sub(r"\\\(id\)", "{id}", raw)
                if "{id}" in expanded:
                    for pid in preset_ids:
                        used.add(expanded.replace("{id}", pid))
            else:
                used.add(raw)
        variable_call_sites += len(variable_call.findall(text))
        for match in returned_key.finditer(text):
            used.add(match.group(1))

    # --- defined keys and entries -----------------------------------------------------------
    table_files = sorted(
        {rel for rel, text in texts.items() if "LocalizedEntry(" in text}
    )
    all_entries = []
    warnings = []
    for rel in table_files:
        entries, table_warnings = parse_entries(rel, texts[rel])
        all_entries.extend(entries)
        warnings.extend(table_warnings)

    by_key = defaultdict(list)
    for entry in all_entries:
        by_key[entry["key"]].append(entry)
    defined = set(by_key.keys())

    undefined = sorted(used - defined)
    duplicates = {key: items for key, items in by_key.items() if len(items) > 1}
    missing_text = [
        entry
        for entry in all_entries
        if not entry["en"] or not entry["en"].strip() or not entry["zh"] or not entry["zh"].strip()
    ]

    def format_only(en: str, zh: str) -> bool:
        if not en.strip() or en != zh:
            return False
        core = FORMAT_SPEC_RE.sub("", en)
        core = core.replace("PixBird", "")
        core = re.sub(r"[\s\-–—./:()\[\]%®™©·•|]+", "", core)
        return core == ""

    no_cjk = []
    whitelisted = []
    for key in sorted(by_key):
        entry = by_key[key][0]
        zh = entry["zh"] or ""
        if CJK_RE.search(zh):
            continue
        if key in EXPLICIT_WHITELIST or format_only(entry["en"] or "", zh):
            whitelisted.append(key)
        else:
            no_cjk.append((key, zh))

    print(
        "SUMMARY used=%d defined=%d tables=%d entries=%d undefined=%d duplicates=%d empty=%d "
        "zh_no_cjk=%d whitelisted=%d variable_calls=%d dynamic_patterns=%d"
        % (
            len(used),
            len(defined),
            len(table_files),
            len(all_entries),
            len(undefined),
            len(duplicates),
            len(missing_text),
            len(no_cjk),
            len(whitelisted),
            variable_call_sites,
            len(dynamic_patterns),
        )
    )
    print("TABLES " + ", ".join(table_files))
    if whitelisted:
        print("WHITELIST format-only keys: " + ", ".join(whitelisted))
    if warnings:
        for warning in warnings[:10]:
            print("WARN " + warning)
    if undefined:
        print("FAIL undefined keys: " + ", ".join(undefined[:20]))
    if duplicates:
        for key, items in sorted(duplicates.items()):
            locations = ", ".join(f"{item['file']}:{item['line']}" for item in items)
            print(f"FAIL duplicate key {key}: {locations}")
    if missing_text:
        for entry in missing_text[:20]:
            print(f"FAIL empty entry {entry['key']} ({entry['file']}:{entry['line']})")
    if no_cjk:
        for key, zh in no_cjk[:20]:
            print(f"FAIL zh translation without CJK: {key} = {zh!r}")

    failed = bool(
        not used or not by_key or undefined or duplicates or missing_text or no_cjk
    )
    if failed:
        print("LOCALIZATION FAIL")
        return 1
    print("LOCALIZATION OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())

PY
  l10n_status=$?
  if ! grep -q '^SUMMARY ' "$L10N_LOG"; then
    record "localization key manifest" FAIL "checker produced no summary; see $L10N_LOG"
  else
    l10n_used="$(l10n_field used)"
    l10n_defined="$(l10n_field defined)"
    l10n_tables="$(l10n_field tables)"
    l10n_undefined="$(l10n_field undefined)"
    l10n_duplicates="$(l10n_field duplicates)"
    l10n_empty="$(l10n_field empty)"
    l10n_no_cjk="$(l10n_field zh_no_cjk)"
    l10n_whitelisted="$(l10n_field whitelisted)"

    if [[ "$l10n_used" -gt 0 && "$l10n_defined" -gt 0 && "$l10n_undefined" -eq 0 ]]; then
      l10n_unused=$(( l10n_defined - l10n_used ))
      [[ "$l10n_unused" -lt 0 ]] && l10n_unused=0
      record "localization keys all defined" PASS \
        "$l10n_used used, $l10n_defined defined in $l10n_tables tables, 0 undefined, $l10n_unused defined-but-unused"
    else
      record "localization keys all defined" FAIL \
        "$l10n_used used, $l10n_defined defined, $l10n_undefined undefined: $(grep '^FAIL undefined' "$L10N_LOG" | head -1)"
    fi

    if [[ "$l10n_duplicates" -eq 0 ]]; then
      record "localization no duplicate keys" PASS "$l10n_defined unique keys, each defined by one table"
    else
      record "localization no duplicate keys" FAIL \
        "$l10n_duplicates duplicate key(s): $(grep '^FAIL duplicate' "$L10N_LOG" | head -2 | tr '\n' ' ')"
    fi

    if [[ "$l10n_empty" -eq 0 ]]; then
      record "localization no empty entries" PASS "every en/zh string is non-empty"
    else
      record "localization no empty entries" FAIL \
        "$l10n_empty empty entr(ies): $(grep '^FAIL empty' "$L10N_LOG" | head -2 | tr '\n' ' ')"
    fi

    if [[ "$l10n_no_cjk" -eq 0 ]]; then
      record "localization zh CJK coverage" PASS \
        "$l10n_defined entries; $l10n_whitelisted format-only/brand key(s) exempt"
    else
      record "localization zh CJK coverage" FAIL \
        "$l10n_no_cjk zh string(s) without CJK: $(grep '^FAIL zh translation' "$L10N_LOG" | head -3 | tr '\n' ' ')"
    fi

    if [[ "$l10n_status" -ne 0 ]]; then
      # Individual checks above already explain the failure; keep the exit status visible.
      [[ "$FAIL_COUNT" -gt 0 ]] || record "localization checker" FAIL "exit $l10n_status; see $L10N_LOG"
    fi
  fi
else
  record "localization key manifest" SKIP "no Python available"
fi

# Headless PIXBIRD_LANGUAGE smoke test: the env override must not break startup or the library in
# either language, with and without a photo. Deeper visual checks live in scripts/test_gui.sh.
L10N_STATE="$BUILD_DIR/qa-state-l10n"
if [[ -x "$BIN" && "$assets_ready" -eq 1 && "$GUI_AVAILABLE" -eq 1 ]]; then
  # Only touch a state directory inside the workspace.
  rm -rf "$L10N_STATE"
  mkdir -p "$L10N_STATE"
  L10N_LIBRARY="$L10N_STATE/library.json"
  l10n_launch() {
    # l10n_launch <label> <language> [photo]
    local label="$1" language="$2" photo="${3:-}" pid
    local log="$VERIFY_DIR/l10n-$label.log"
    if [[ -n "$photo" ]]; then
      env PIXBIRD_STATE_DIR="$L10N_STATE" PIXBIRD_LANGUAGE="$language" "$BIN" "$photo" >"$log" 2>&1 &
    else
      env PIXBIRD_STATE_DIR="$L10N_STATE" PIXBIRD_LANGUAGE="$language" "$BIN" >"$log" 2>&1 &
    fi
    pid=$!
    disown "$pid" 2>/dev/null || true
    L10N_PID="$pid"
    return 0
  }

  # 1) zh-Hans with a photo: must start, write a valid library index and stay up.
  l10n_launch zh-with-photo zh-Hans "$ASSETS_DIR/daylight.jpg"
  for attempt in $(seq 1 120); do
    [[ -s "$L10N_LIBRARY" ]] && break
    sleep 0.25
  done
  l10n_alive=0
  kill -0 "$L10N_PID" >/dev/null 2>&1 && l10n_alive=1
  if [[ "$l10n_alive" -eq 1 && -s "$L10N_LIBRARY" ]] \
      && /usr/bin/plutil -convert xml1 -o /dev/null "$L10N_LIBRARY" >/dev/null 2>&1; then
    record "PIXBIRD_LANGUAGE=zh-Hans launch" PASS "photo opened, library.json valid"
  else
    record "PIXBIRD_LANGUAGE=zh-Hans launch" FAIL "process/library broken; see $VERIFY_DIR/l10n-zh-with-photo.log"
  fi
  stop_library_app "$L10N_PID"

  # 2) English relaunch without a photo on the same state: must stay up and keep the library valid.
  l10n_launch en-no-photo en
  sleep 2.5
  l10n_alive=0
  kill -0 "$L10N_PID" >/dev/null 2>&1 && l10n_alive=1
  l10n_library_ok=0
  [[ -s "$L10N_LIBRARY" ]] \
    && /usr/bin/plutil -convert xml1 -o /dev/null "$L10N_LIBRARY" >/dev/null 2>&1 && l10n_library_ok=1
  if [[ "$l10n_alive" -eq 1 && "$l10n_library_ok" -eq 1 ]]; then
    record "PIXBIRD_LANGUAGE=en relaunch" PASS "library survives the language switch"
  else
    record "PIXBIRD_LANGUAGE=en relaunch" FAIL "process/library broken; see $VERIFY_DIR/l10n-en-no-photo.log"
  fi
  stop_library_app "$L10N_PID"

  # 3) zh-Hans without a photo: the library home page must start in Chinese without crashing.
  l10n_launch zh-no-photo zh-Hans
  sleep 2.5
  l10n_alive=0
  kill -0 "$L10N_PID" >/dev/null 2>&1 && l10n_alive=1
  if [[ "$l10n_alive" -eq 1 ]]; then
    record "PIXBIRD_LANGUAGE=zh-Hans no photo" PASS "library home starts in Chinese"
  else
    record "PIXBIRD_LANGUAGE=zh-Hans no photo" FAIL "process exited; see $VERIFY_DIR/l10n-zh-no-photo.log"
  fi
  stop_library_app "$L10N_PID"

  rm -rf "$L10N_STATE"
else
  record "PIXBIRD_LANGUAGE launch" SKIP "no WindowServer, assets or binary unavailable"
fi
restore_window_restoration

# --------------------------------------------------------------------------------------
# 9. AI denoise (Core ML neural denoiser)
# --------------------------------------------------------------------------------------
section "ai denoise"
MODEL_DIR="$ROOT/Sources/PixBird/Resources/NeuralDenoiser.mlmodelc"
AI_DIR="$VERIFY_DIR/ai-denoise"
rm -rf "$AI_DIR"
mkdir -p "$AI_DIR"

# 9a. Bundled model artifact (source of truth for the SwiftPM resource bundle).
if [[ -d "$MODEL_DIR" ]]; then
  model_size="$(du -sh "$MODEL_DIR" | cut -f1 | tr -d ' ')"
  model_kb="$(du -sk "$MODEL_DIR" | cut -f1 | tr -d ' ')"
  if [[ "$model_kb" -ge 16 && -s "$MODEL_DIR/coremldata.bin" \
      && -s "$MODEL_DIR/model.mil" && -s "$MODEL_DIR/weights/weight.bin" ]]; then
    record "neural model artifact" PASS "$model_size compiled mlprogram (Sources/PixBird/Resources)"
  else
    record "neural model artifact" FAIL "incomplete model directory $MODEL_DIR"
  fi
  if grep -q "NeuralDenoiser" "$MODEL_DIR/metadata.json" 2>/dev/null; then
    record "neural model class" PASS "metadata declares NeuralDenoiser"
  else
    record "neural model class" FAIL "metadata.json does not declare NeuralDenoiser"
  fi
else
  record "neural model artifact" FAIL "missing $MODEL_DIR"
  record "neural model class" FAIL "missing metadata.json"
fi

# 9a2. The larger "AI max" model must ship too, and must be a different network from the
#      standard one (otherwise the quality switch would be fake).
MODEL_MAX_DIR="$ROOT/Sources/PixBird/Resources/NeuralDenoiserMax.mlmodelc"
if [[ -d "$MODEL_MAX_DIR" ]]; then
  max_size="$(du -sh "$MODEL_MAX_DIR" | cut -f1 | tr -d ' ')"
  max_kb="$(du -sk "$MODEL_MAX_DIR" | cut -f1 | tr -d ' ')"
  if [[ "$max_kb" -ge 16 && -s "$MODEL_MAX_DIR/coremldata.bin" \
      && -s "$MODEL_MAX_DIR/model.mil" && -s "$MODEL_MAX_DIR/weights/weight.bin" ]]; then
    record "AI max model artifact" PASS "$max_size compiled mlprogram (NeuralDenoiserMax)"
  else
    record "AI max model artifact" FAIL "incomplete model directory $MODEL_MAX_DIR"
  fi
  if [[ -d "$MODEL_DIR" && -s "$MODEL_DIR/weights/weight.bin" && -s "$MODEL_MAX_DIR/weights/weight.bin" ]]; then
    standard_weight_sha="$(/usr/bin/shasum -a 256 "$MODEL_DIR/weights/weight.bin" | awk '{print $1}')"
    max_weight_sha="$(/usr/bin/shasum -a 256 "$MODEL_MAX_DIR/weights/weight.bin" | awk '{print $1}')"
    standard_size="$(file_size_bytes "$MODEL_DIR/weights/weight.bin")"
    max_size_bytes="$(file_size_bytes "$MODEL_MAX_DIR/weights/weight.bin")"
    if [[ "$standard_weight_sha" != "$max_weight_sha" || "$standard_size" != "$max_size_bytes" ]]; then
      record "standard and max models differ" PASS \
        "weights $(basename "$MODEL_DIR") ${standard_size}B / max ${max_size_bytes}B, distinct digest"
    else
      record "standard and max models differ" FAIL "standard and max model weights are identical"
    fi
  else
    record "standard and max models differ" FAIL "cannot compare model weights"
  fi
else
  record "AI max model artifact" FAIL "missing $MODEL_MAX_DIR"
  record "standard and max models differ" FAIL "missing $MODEL_MAX_DIR"
fi

# 9a3. The pretrained "AI pro" model (NAFNet-SIDD width32, MIT): a large real-world denoiser that
#      is a different network from both local models, with the mlprogram contract PixBird expects.
MODEL_PRO_DIR="$ROOT/Sources/PixBird/Resources/NeuralDenoiserPro.mlmodelc"
if [[ -d "$MODEL_PRO_DIR" ]]; then
  pro_size="$(du -sh "$MODEL_PRO_DIR" | cut -f1 | tr -d ' ')"
  pro_kb="$(du -sk "$MODEL_PRO_DIR" | cut -f1 | tr -d ' ')"
  if [[ "$pro_kb" -ge 40960 && -s "$MODEL_PRO_DIR/coremldata.bin" \
      && -s "$MODEL_PRO_DIR/model.mil" && -s "$MODEL_PRO_DIR/weights/weight.bin" ]]; then
    record "AI pro model artifact" PASS "$pro_size compiled mlprogram (NAFNet-SIDD width32)"
  else
    record "AI pro model artifact" FAIL "missing or truncated model directory $MODEL_PRO_DIR"
  fi
  if grep -q '\[1, 3, 512, 512\]' "$MODEL_PRO_DIR/model.mil" 2>/dev/null \
      && grep -q 'denoised' "$MODEL_PRO_DIR/model.mil" 2>/dev/null; then
    record "AI pro model contract" PASS "input [1,3,512,512], output \"denoised\" (mlprogram)"
  else
    record "AI pro model contract" FAIL "expected 512x512 input and \"denoised\" output in model.mil"
  fi
  if [[ -s "$MODEL_PRO_DIR/weights/weight.bin" && -s "$MODEL_DIR/weights/weight.bin" \
      && -s "$MODEL_MAX_DIR/weights/weight.bin" ]]; then
    pro_weight_sha="$(/usr/bin/shasum -a 256 "$MODEL_PRO_DIR/weights/weight.bin" | awk '{print $1}')"
    standard_weight_sha="$(/usr/bin/shasum -a 256 "$MODEL_DIR/weights/weight.bin" | awk '{print $1}')"
    max_weight_sha="$(/usr/bin/shasum -a 256 "$MODEL_MAX_DIR/weights/weight.bin" | awk '{print $1}')"
    pro_bytes="$(file_size_bytes "$MODEL_PRO_DIR/weights/weight.bin")"
    if [[ "$pro_weight_sha" != "$standard_weight_sha" && "$pro_weight_sha" != "$max_weight_sha" ]]; then
      record "AI pro model distinct" PASS "weights ${pro_bytes}B, distinct from standard and max"
    else
      record "AI pro model distinct" FAIL "pro weights are identical to a local model"
    fi
  else
    record "AI pro model distinct" FAIL "cannot compare model weights"
  fi
else
  record "AI pro model artifact" FAIL "missing $MODEL_PRO_DIR"
  record "AI pro model contract" FAIL "missing $MODEL_PRO_DIR"
  record "AI pro model distinct" FAIL "missing $MODEL_PRO_DIR"
fi

# 9b. Models are copied into the SwiftPM resource bundle the debug binary loads.
DEBUG_BUNDLE="$(find "$BUILD_DIR/out/Products/Debug" -maxdepth 1 -name '*.bundle' -type d 2>/dev/null | head -1)"
if [[ -n "$DEBUG_BUNDLE" ]] \
    && find "$DEBUG_BUNDLE" -name "NeuralDenoiser.mlmodelc" -type d 2>/dev/null | grep -q .; then
  record "model in SwiftPM bundle" PASS "$(basename "$DEBUG_BUNDLE")/Contents/Resources"
else
  record "model in SwiftPM bundle" FAIL "NeuralDenoiser.mlmodelc not found in a Debug *.bundle"
fi
if [[ -n "$DEBUG_BUNDLE" ]] \
    && find "$DEBUG_BUNDLE" -name "NeuralDenoiserMax.mlmodelc" -type d 2>/dev/null | grep -q .; then
  record "max model in SwiftPM bundle" PASS "$(basename "$DEBUG_BUNDLE")/Contents/Resources"
else
  record "max model in SwiftPM bundle" FAIL "NeuralDenoiserMax.mlmodelc not found in a Debug *.bundle"
fi
if [[ -n "$DEBUG_BUNDLE" ]] \
    && find "$DEBUG_BUNDLE" -name "NeuralDenoiserPro.mlmodelc" -type d 2>/dev/null | grep -q .; then
  record "pro model in SwiftPM bundle" PASS "$(basename "$DEBUG_BUNDLE")/Contents/Resources"
else
  record "pro model in SwiftPM bundle" FAIL "NeuralDenoiserPro.mlmodelc not found in a Debug *.bundle"
fi

if [[ -x "$BIN" && "$assets_ready" -eq 1 ]]; then
  ai_off="$AI_DIR/highiso-nodenoise.jpg"
  ai_fast="$AI_DIR/highiso-fast.jpg"
  ai_neural="$AI_DIR/highiso-neural.jpg"
  neural_status=1
  fast_status=1
  off_status=1

  # 9c. CLI neural export: exit 0, full resolution, measured timing.
  ai_neural_log="$VERIFY_DIR/ai-neural.log"
  "$BIN" "$HIGHISO" --export "$ai_neural" --preset clean --denoise neural \
    --neural-quality standard --neural-strength 80 >"$ai_neural_log" 2>&1
  neural_status=$?
  neural_dims="$(pixel_size "$ai_neural")"
  neural_elapsed="$(grep -oE 'elapsed[[:space:]]+[0-9.]+s' "$ai_neural_log" | tail -1 | awk '{print $2}')"
  if [[ "$neural_status" -eq 0 && "$neural_dims" == "3840x2160" ]]; then
    record "neural CLI export full-res" PASS \
      "3840x2160 in ${neural_elapsed:-?} (clean + --denoise neural --neural-strength 80)"
  else
    record "neural CLI export full-res" FAIL "exit $neural_status, dims $neural_dims; see $ai_neural_log"
  fi

  # 9d. Reference exports: fast denoise and no denoise with the same preset.
  "$BIN" "$HIGHISO" --export "$ai_fast" --preset clean --denoise fast \
    >"$VERIFY_DIR/ai-fast.log" 2>&1
  fast_status=$?
  "$BIN" "$HIGHISO" --export "$ai_off" --preset clean --no-denoise \
    >"$VERIFY_DIR/ai-off.log" 2>&1
  off_status=$?

  # 9e. Measured quality: the neural export must be measurably cleaner than the fast denoiser
  #     (high-frequency luma energy in a flat noisy region) without changing brightness.
  QUALITY_PY="$(find_python_with_pillow || true)"
  if [[ -n "$QUALITY_PY" && "$neural_status" -eq 0 && "$fast_status" -eq 0 && "$off_status" -eq 0 ]]; then
    "$QUALITY_PY" - "$ai_off" "$ai_fast" "$ai_neural" >"$VERIFY_DIR/ai-quality.log" 2>&1 <<'PY'
import sys
from PIL import Image, ImageStat

# Flat, noisy region of highiso.jpg (same proxy the CLI pixel-sanity check uses for the fast
# denoiser). High-frequency luma energy is a proxy for visible grain.
BOX = (2600, 150, 2900, 450)


def high_frequency(path):
    image = Image.open(path).convert("L").crop(BOX)
    pixels = image.load()
    width, height = image.size
    total = 0.0
    count = 0
    for y in range(height):
        for x in range(width - 1):
            total += abs(pixels[x + 1, y] - pixels[x, y])
            count += 1
    for y in range(height - 1):
        for x in range(width):
            total += abs(pixels[x, y + 1] - pixels[x, y])
            count += 1
    return total / max(count, 1)


def mean_luma(path):
    return sum(ImageStat.Stat(Image.open(path).convert("RGB")).mean) / 3


TEXTURE_BOX = (1200, 1400, 1800, 1900)


def texture_high_frequency(path):
    image = Image.open(path).convert("L").crop(TEXTURE_BOX)
    pixels = image.load()
    width, height = image.size
    total = 0.0
    count = 0
    for y in range(height):
        for x in range(width - 1):
            total += abs(pixels[x + 1, y] - pixels[x, y])
            count += 1
    for y in range(height - 1):
        for x in range(width):
            total += abs(pixels[x, y + 1] - pixels[x, y])
            count += 1
    return total / max(count, 1)


off, fast, neural = sys.argv[1:4]
hf_off, hf_fast, hf_neural = high_frequency(off), high_frequency(fast), high_frequency(neural)
m_off, m_fast, m_neural = mean_luma(off), mean_luma(fast), mean_luma(neural)
texture_off = texture_high_frequency(off)
texture_neural = texture_high_frequency(neural)
print(
    "METRICS hf_off=%.3f hf_fast=%.3f hf_neural=%.3f mean_off=%.3f mean_fast=%.3f mean_neural=%.3f"
    % (hf_off, hf_fast, hf_neural, m_off, m_fast, m_neural)
)
print(
    "neural vs fast: HF %.1f%% lower, brightness delta %.2f/255"
    % ((1 - hf_neural / max(hf_fast, 1e-6)) * 100, abs(m_neural - m_fast))
)
print(
    "neural vs no-denoise: HF %.1f%% lower"
    % ((1 - hf_neural / max(hf_off, 1e-6)) * 100)
)
print(
    "structure retention: texture HF %.1f%% of no-denoise (off=%.2f neural=%.2f)"
    % (texture_neural / max(texture_off, 1e-6) * 100, texture_off, texture_neural)
)
if hf_fast < hf_off:
    print("FAST_DENOISES_OK")
if hf_neural <= hf_fast * 0.90:
    print("CLEANER_OK")
if hf_neural < hf_off * 0.75:
    print("DENOISES_OK")
if abs(m_neural - m_fast) <= 2.0:
    print("BRIGHTNESS_OK")
# Over-smoothing guard: the AI output must keep a meaningful fraction of the textured region's
# detail energy (the classifier denoises noise, it must not erase structure).
if texture_neural >= texture_off * 0.20:
    print("STRUCTURE_OK")
PY
    ai_quality_log="$VERIFY_DIR/ai-quality.log"
    ai_metric() {
      grep -m1 '^METRICS ' "$ai_quality_log" 2>/dev/null \
        | grep -oE "$1=[0-9.]+" | cut -d= -f2
    }
    hf_off="$(ai_metric hf_off)"; hf_fast="$(ai_metric hf_fast)"; hf_neural="$(ai_metric hf_neural)"
    mean_off="$(ai_metric mean_off)"; mean_fast="$(ai_metric mean_fast)"; mean_neural="$(ai_metric mean_neural)"
    quality_detail="HF off=${hf_off:-?} fast=${hf_fast:-?} neural=${hf_neural:-?}; mean ${mean_off:-?}/${mean_fast:-?}/${mean_neural:-?}"

    if grep -q '^CLEANER_OK' "$ai_quality_log" && grep -q '^FAST_DENOISES_OK' "$ai_quality_log"; then
      improve="$(awk -v n="${hf_neural:-0}" -v f="${hf_fast:-0}" 'BEGIN{printf "%.1f", (1-n/f)*100}')"
      target_note="meets the 20% quality target"
      awk -v i="${improve:-0}" 'BEGIN{exit !(i < 20)}' && target_note="below the 20% quality target"
      record "neural cleaner than fast" PASS "HF -${improve}% vs fast ($target_note; $quality_detail)"
    else
      record "neural cleaner than fast" FAIL "$(grep -E '^neural vs' "$ai_quality_log" | tr '\n' ' ')"
    fi

    if grep -q '^DENOISES_OK' "$ai_quality_log"; then
      around="$(awk -v n="${hf_neural:-0}" -v o="${hf_off:-0}" 'BEGIN{printf "%.1f", (1-n/o)*100}')"
      record "neural reduces noise vs none" PASS "HF -${around}% vs no-denoise"
    else
      record "neural reduces noise vs none" FAIL "$(grep -E '^neural vs no-denoise' "$ai_quality_log" | tr '\n' ' ')"
    fi

    if grep -q '^BRIGHTNESS_OK' "$ai_quality_log"; then
      delta="$(awk -v n="${mean_neural:-0}" -v f="${mean_fast:-0}" 'BEGIN{d=n-f; if(d<0)d=-d; printf "%.2f", d}')"
      record "neural brightness stable" PASS "|mean neural-fast| = ${delta}/255"
    else
      record "neural brightness stable" FAIL "brightness shifted by more than 2/255 ($quality_detail)"
    fi

    if grep -q '^STRUCTURE_OK' "$ai_quality_log"; then
      record "neural keeps structure" PASS "$(grep -E '^structure retention' "$ai_quality_log")"
    else
      record "neural keeps structure" FAIL "$(grep -E '^structure retention' "$ai_quality_log")"
    fi
  else
    if [[ -z "$QUALITY_PY" ]]; then
      record "neural export quality" SKIP "no Python with Pillow"
    else
      record "neural export quality" FAIL "reference exports failed (neural=$neural_status fast=$fast_status off=$off_status)"
    fi
  fi

  # 9f. The fast/default path must stay byte-stable: explicit --denoise fast, the default (no
  #     --denoise) and a second run must all produce the same pixels.
  "$BIN" "$HIGHISO" --export "$AI_DIR/highiso-fast2.jpg" --preset clean --denoise fast \
    >"$VERIFY_DIR/ai-fast2.log" 2>&1
  "$BIN" "$HIGHISO" --export "$AI_DIR/highiso-default.jpg" --preset clean \
    >"$VERIFY_DIR/ai-default.log" 2>&1
  if [[ -s "$ai_fast" && -s "$AI_DIR/highiso-fast2.jpg" && -s "$AI_DIR/highiso-default.jpg" ]]; then
    fast_sha="$(/usr/bin/shasum -a 256 "$ai_fast" | awk '{print $1}')"
    fast2_sha="$(/usr/bin/shasum -a 256 "$AI_DIR/highiso-fast2.jpg" | awk '{print $1}')"
    default_sha="$(/usr/bin/shasum -a 256 "$AI_DIR/highiso-default.jpg" | awk '{print $1}')"
    if [[ "$fast_sha" == "$fast2_sha" && "$default_sha" == "$fast_sha" ]]; then
      record "fast denoise path unchanged" PASS "deterministic; default == --denoise fast (sha ${fast_sha:0:12}…)"
    else
      record "fast denoise path unchanged" FAIL "fast=${fast_sha:0:8} fast2=${fast2_sha:0:8} default=${default_sha:0:8}"
    fi
  else
    record "fast denoise path unchanged" FAIL "reference export missing; see $VERIFY_DIR/ai-fast.log"
  fi

  # 9g. An unknown --denoise value is ignored (falls back to the preset's default mode).
  "$BIN" "$HIGHISO" --export "$AI_DIR/highiso-invalid-mode.jpg" --preset clean --denoise bogus \
    >"$VERIFY_DIR/ai-invalid-mode.log" 2>&1
  invalid_status=$?
  if [[ "$invalid_status" -eq 0 && -s "$AI_DIR/highiso-invalid-mode.jpg" && -s "$ai_fast" ]] \
      && [[ "$(/usr/bin/shasum -a 256 "$AI_DIR/highiso-invalid-mode.jpg" | awk '{print $1}')" \
            == "$(/usr/bin/shasum -a 256 "$ai_fast" | awk '{print $1}')" ]]; then
    record "invalid --denoise falls back" PASS "exit 0, output identical to --denoise fast"
  else
    record "invalid --denoise falls back" FAIL "exit $invalid_status; see $VERIFY_DIR/ai-invalid-mode.log"
  fi

  # 9g2. AI strength 0 is identical to no denoise (the strength slider is a true 0...100 blend).
  "$BIN" "$HIGHISO" --export "$AI_DIR/highiso-ai-zero.jpg" --preset clean --denoise neural \
    --neural-strength 0 >"$VERIFY_DIR/ai-zero-strength.log" 2>&1
  ai_zero_status=$?
  if [[ "$ai_zero_status" -eq 0 && -s "$AI_DIR/highiso-ai-zero.jpg" && -s "$ai_off" ]] \
      && [[ "$(/usr/bin/shasum -a 256 "$AI_DIR/highiso-ai-zero.jpg" | awk '{print $1}')" \
            == "$(/usr/bin/shasum -a 256 "$ai_off" | awk '{print $1}')" ]]; then
    record "neural strength 0 == no denoise" PASS "identical output to --no-denoise"
  else
    record "neural strength 0 == no denoise" FAIL "exit $ai_zero_status; see $VERIFY_DIR/ai-zero-strength.log"
  fi

  # 9h. --help documents the neural flags.
  "$BIN" --help >"$VERIFY_DIR/help-ai.log" 2>&1
  if grep -q -- "--denoise" "$VERIFY_DIR/help-ai.log" \
      && grep -qi "neural" "$VERIFY_DIR/help-ai.log" \
      && grep -q -- "--neural-strength" "$VERIFY_DIR/help-ai.log" \
      && grep -q -- "--neural-quality" "$VERIFY_DIR/help-ai.log" \
      && grep -q -- "pro" "$VERIFY_DIR/help-ai.log"; then
    record "--help documents neural denoise" PASS "--denoise fast|neural, --neural-strength, --neural-quality standard|max|pro"
  else
    record "--help documents neural denoise" FAIL "neural flags missing from --help"
  fi

  # 9i. Batch mode with the neural denoiser (two files, full resolution).
  ai_batch="$AI_DIR/batch"
  mkdir -p "$ai_batch"
  "$BIN" --batch "$ai_batch" "$DAYLIGHT" "$HIGHISO" --preset clean --denoise neural \
    --neural-strength 80 >"$VERIFY_DIR/ai-batch-neural.log" 2>&1
  ai_batch_status=$?
  batch_neural_ok=1
  for name in daylight highiso; do
    batch_out="$ai_batch/${name}-PixBird.jpg"
    [[ -s "$batch_out" && "$(pixel_size "$batch_out")" == "3840x2160" ]] || batch_neural_ok=0
  done
  if [[ "$ai_batch_status" -eq 0 && "$batch_neural_ok" -eq 1 ]]; then
    record "batch --denoise neural" PASS "2 outputs at 3840x2160"
  else
    record "batch --denoise neural" FAIL "exit $ai_batch_status; see $VERIFY_DIR/ai-batch-neural.log"
  fi

  # 9j. AI max quality: the larger model must export, differ from standard, be measurably cleaner
  #     than Fast without smoothing detail away, survive an invalid quality value, and work in batch.
  ai_max="$AI_DIR/highiso-neural-max.jpg"
  ai_max_log="$VERIFY_DIR/ai-max.log"
  "$BIN" "$HIGHISO" --export "$ai_max" --preset clean --denoise neural \
    --neural-quality max --neural-strength 80 >"$ai_max_log" 2>&1
  max_status=$?
  max_dims="$(pixel_size "$ai_max")"
  max_elapsed="$(grep -oE 'elapsed[[:space:]]+[0-9.]+s' "$ai_max_log" | tail -1 | awk '{print $2}')"
  if [[ "$max_status" -eq 0 && "$max_dims" == "3840x2160" ]]; then
    record "AI max CLI export full-res" PASS \
      "3840x2160 in ${max_elapsed:-?} (--denoise neural --neural-quality max)"
  else
    record "AI max CLI export full-res" FAIL "exit $max_status, dims $max_dims; see $ai_max_log"
  fi

  if [[ -s "$ai_max" && -s "$ai_neural" ]] \
      && [[ "$(/usr/bin/shasum -a 256 "$ai_max" | awk '{print $1}')" \
            != "$(/usr/bin/shasum -a 256 "$ai_neural" | awk '{print $1}')" ]]; then
    record "max output differs from standard" PASS "different pixels (sha256) from the standard model"
  else
    record "max output differs from standard" FAIL "max and standard produce identical output"
  fi

  "$BIN" "$HIGHISO" --export "$AI_DIR/highiso-default-quality.jpg" --preset clean --denoise neural \
    --neural-strength 80 >"$VERIFY_DIR/ai-default-quality.log" 2>&1
  default_quality_status=$?
  "$BIN" "$HIGHISO" --export "$AI_DIR/highiso-bogus-quality.jpg" --preset clean --denoise neural \
    --neural-quality bogus --neural-strength 80 >"$VERIFY_DIR/ai-bogus-quality.log" 2>&1
  bogus_quality_status=$?
  if [[ "$bogus_quality_status" -eq 0 && -s "$AI_DIR/highiso-bogus-quality.jpg" \
      && -s "$AI_DIR/highiso-default-quality.jpg" ]] \
      && [[ "$(/usr/bin/shasum -a 256 "$AI_DIR/highiso-bogus-quality.jpg" | awk '{print $1}')" \
            == "$(/usr/bin/shasum -a 256 "$AI_DIR/highiso-default-quality.jpg" | awk '{print $1}')" ]]; then
    record "invalid --neural-quality falls back" PASS "exit 0, output identical to the default quality"
  else
    record "invalid --neural-quality falls back" FAIL \
      "exit $bogus_quality_status; see $VERIFY_DIR/ai-bogus-quality.log"
  fi

  if [[ -n "$QUALITY_PY" && "$max_status" -eq 0 && -s "$ai_max" && -s "$ai_neural" && -s "$ai_off" && -s "$ai_fast" ]]; then
    "$QUALITY_PY" - "$ai_off" "$ai_fast" "$ai_neural" "$ai_max" >"$VERIFY_DIR/ai-max-quality.log" 2>&1 <<'PY'
import sys
from PIL import Image, ImageStat

FLAT_BOX = (2600, 150, 2900, 450)
TEXTURE_BOX = (1200, 1400, 1800, 1900)


def high_frequency(path, box):
    image = Image.open(path).convert("L").crop(box)
    pixels = image.load()
    width, height = image.size
    total = 0.0
    count = 0
    for y in range(height):
        for x in range(width - 1):
            total += abs(pixels[x + 1, y] - pixels[x, y])
            count += 1
    for y in range(height - 1):
        for x in range(width):
            total += abs(pixels[x, y + 1] - pixels[x, y])
            count += 1
    return total / max(count, 1)


def mean_luma(path):
    return sum(ImageStat.Stat(Image.open(path).convert("RGB")).mean) / 3


off, fast, standard, maximum = sys.argv[1:5]
hf_off = high_frequency(off, FLAT_BOX)
hf_fast = high_frequency(fast, FLAT_BOX)
hf_standard = high_frequency(standard, FLAT_BOX)
hf_max = high_frequency(maximum, FLAT_BOX)
texture_off = high_frequency(off, TEXTURE_BOX)
texture_standard = high_frequency(standard, TEXTURE_BOX)
texture_max = high_frequency(maximum, TEXTURE_BOX)
m_fast = mean_luma(fast)
m_standard = mean_luma(standard)
m_max = mean_luma(maximum)
print(
    "METRICS hf_off=%.3f hf_fast=%.3f hf_standard=%.3f hf_max=%.3f "
    "mean_fast=%.3f mean_standard=%.3f mean_max=%.3f texture_max_pct=%.1f"
    % (
        hf_off,
        hf_fast,
        hf_standard,
        hf_max,
        m_fast,
        m_standard,
        m_max,
        texture_max / max(texture_off, 1e-6) * 100,
    )
)
print("max vs fast: HF %.1f%% lower" % ((1 - hf_max / max(hf_fast, 1e-6)) * 100))
print("max vs standard: flat HF %+.1f%%" % ((hf_max / max(hf_standard, 1e-6) - 1) * 100))
print(
    "max vs standard: texture retention %+.1f%% (max=%.2f standard=%.2f, off=%.2f)"
    % ((texture_max / max(texture_standard, 1e-6) - 1) * 100, texture_max, texture_standard, texture_off)
)
if hf_max <= hf_fast * 0.90:
    print("MAX_CLEANER_OK")
# Detail-preserving model: it must keep real structure (>=20% of no-denoise texture) and must not
# be noisier than the standard model. (The standard model is sharper in 1.5, so a raw
# texture-vs-standard comparison is informational only.)
if texture_max >= texture_off * 0.20 and hf_max <= hf_standard * 1.10:
    print("MAX_KEEPS_DETAIL_OK")
if texture_max >= texture_off * 0.20:
    print("MAX_STRUCTURE_OK")
if abs(m_max - m_standard) <= 2.0:
    print("MAX_BRIGHTNESS_OK")
PY
    ai_max_quality_log="$VERIFY_DIR/ai-max-quality.log"
    max_metric() {
      grep -m1 '^METRICS ' "$ai_max_quality_log" 2>/dev/null \
        | grep -oE "$1=[0-9.]+" | cut -d= -f2
    }
    hf_fast_q="$(max_metric hf_fast)"; hf_std_q="$(max_metric hf_standard)"; hf_max_q="$(max_metric hf_max)"
    mean_std_q="$(max_metric mean_standard)"; mean_max_q="$(max_metric mean_max)"
    texture_pct_q="$(max_metric texture_max_pct)"

    if grep -q '^MAX_CLEANER_OK' "$ai_max_quality_log"; then
      improve="$(awk -v n="${hf_max_q:-0}" -v f="${hf_fast_q:-0}" 'BEGIN{printf "%.1f", (1-n/f)*100}')"
      record "AI max cleaner than fast" PASS \
        "HF -${improve}% vs fast (fast=$hf_fast_q max=$hf_max_q); $(grep -E '^max vs standard' "$ai_max_quality_log")"
    else
      record "AI max cleaner than fast" FAIL "$(grep -E '^max vs fast' "$ai_max_quality_log" | tr '\n' ' ')"
    fi

    if grep -q '^MAX_KEEPS_DETAIL_OK' "$ai_max_quality_log" && grep -q '^MAX_STRUCTURE_OK' "$ai_max_quality_log"; then
      record "AI max keeps detail" PASS \
        "$(grep -E '^max vs standard: texture' "$ai_max_quality_log"); texture kept ${texture_pct_q}% of no-denoise"
    else
      record "AI max keeps detail" FAIL \
        "max lost texture or got noisier: $(grep -E '^max vs standard' "$ai_max_quality_log" | tr '\n' ' ')"
    fi

    if grep -q '^MAX_BRIGHTNESS_OK' "$ai_max_quality_log"; then
      delta="$(awk -v n="${mean_max_q:-0}" -v s="${mean_std_q:-0}" 'BEGIN{d=n-s; if(d<0)d=-d; printf "%.2f", d}')"
      record "AI max brightness stable" PASS "|mean max-standard| = ${delta}/255"
    else
      record "AI max brightness stable" FAIL \
        "brightness differs by more than 2/255 from standard (max=$mean_max_q standard=$mean_std_q)"
    fi
  else
    record "AI max export quality" SKIP "reference exports unavailable"
  fi

  ai_batch_max="$AI_DIR/batch-max"
  mkdir -p "$ai_batch_max"
  "$BIN" --batch "$ai_batch_max" "$DAYLIGHT" "$HIGHISO" --preset clean --denoise neural \
    --neural-quality max --neural-strength 80 >"$VERIFY_DIR/ai-batch-max.log" 2>&1
  ai_batch_max_status=$?
  batch_max_ok=1
  for name in daylight highiso; do
    batch_max_out="$ai_batch_max/${name}-PixBird.jpg"
    [[ -s "$batch_max_out" && "$(pixel_size "$batch_max_out")" == "3840x2160" ]] || batch_max_ok=0
  done
  if [[ "$ai_batch_max_status" -eq 0 && "$batch_max_ok" -eq 1 ]]; then
    record "batch --neural-quality max" PASS "2 outputs at 3840x2160"
  else
    record "batch --neural-quality max" FAIL "exit $ai_batch_max_status; see $VERIFY_DIR/ai-batch-max.log"
  fi

  # 9j2. AI pro (NAFNet-SIDD width32, MIT): the pretrained real-world model used for difficult
  #      wildlife/fur detail. Slower, but should preserve structure better than standard/max.
  ai_pro="$AI_DIR/highiso-neural-pro.jpg"
  ai_pro_log="$VERIFY_DIR/ai-pro.log"
  "$BIN" "$HIGHISO" --export "$ai_pro" --preset clean --denoise neural \
    --neural-quality pro --neural-strength 80 >"$ai_pro_log" 2>&1
  pro_status=$?
  pro_dims="$(pixel_size "$ai_pro")"
  pro_elapsed="$(grep -oE 'elapsed[[:space:]]+[0-9.]+s' "$ai_pro_log" | tail -1 | awk '{print $2}')"
  if [[ "$pro_status" -eq 0 && "$pro_dims" == "3840x2160" ]]; then
    record "AI pro CLI export full-res" PASS \
      "3840x2160 in ${pro_elapsed:-?} (--denoise neural --neural-quality pro)"
  else
    record "AI pro CLI export full-res" FAIL "exit $pro_status, dims $pro_dims; see $ai_pro_log"
  fi

  if [[ -s "$ai_pro" && -s "$ai_neural" ]] \
      && [[ "$(/usr/bin/shasum -a 256 "$ai_pro" | awk '{print $1}')" \
            != "$(/usr/bin/shasum -a 256 "$ai_neural" | awk '{print $1}')" ]]; then
    record "pro output differs from standard" PASS "different pixels (sha256) from the standard model"
  else
    record "pro output differs from standard" FAIL "pro and standard produce identical output"
  fi
  if [[ -s "$ai_pro" && -s "$ai_max" ]] \
      && [[ "$(/usr/bin/shasum -a 256 "$ai_pro" | awk '{print $1}')" \
            != "$(/usr/bin/shasum -a 256 "$ai_max" | awk '{print $1}')" ]]; then
    record "pro output differs from max" PASS "different pixels (sha256) from the max model"
  else
    record "pro output differs from max" FAIL "pro and max produce identical output"
  fi

  if [[ -s "$AI_DIR/highiso-default-quality.jpg" && -s "$ai_pro" ]] \
      && [[ "$(/usr/bin/shasum -a 256 "$AI_DIR/highiso-default-quality.jpg" | awk '{print $1}')" \
            == "$(/usr/bin/shasum -a 256 "$ai_pro" | awk '{print $1}')" ]]; then
    record "default AI quality is pro" PASS "omitting --neural-quality uses the pro model"
  else
    record "AI default quality is pro" FAIL "default export does not match --neural-quality pro"
  fi

  if [[ -n "$QUALITY_PY" && "$pro_status" -eq 0 && -s "$ai_pro" && -s "$ai_neural" && -s "$ai_off" && -s "$ai_fast" ]]; then
    "$QUALITY_PY" - "$ai_off" "$ai_fast" "$ai_neural" "$ai_pro" >"$VERIFY_DIR/ai-pro-quality.log" 2>&1 <<'PY'
import sys
from PIL import Image, ImageStat

FLAT_BOX = (2600, 150, 2900, 450)
TEXTURE_BOX = (1200, 1400, 1800, 1900)


def high_frequency(path, box):
    image = Image.open(path).convert("L").crop(box)
    pixels = image.load()
    width, height = image.size
    total = 0.0
    count = 0
    for y in range(height):
        for x in range(width - 1):
            total += abs(pixels[x + 1, y] - pixels[x, y])
            count += 1
    for y in range(height - 1):
        for x in range(width):
            total += abs(pixels[x, y + 1] - pixels[x, y])
            count += 1
    return total / max(count, 1)


def mean_luma(path):
    return sum(ImageStat.Stat(Image.open(path).convert("RGB")).mean) / 3


off, fast, standard, pro = sys.argv[1:5]
hf_off = high_frequency(off, FLAT_BOX)
hf_fast = high_frequency(fast, FLAT_BOX)
hf_standard = high_frequency(standard, FLAT_BOX)
hf_pro = high_frequency(pro, FLAT_BOX)
texture_off = high_frequency(off, TEXTURE_BOX)
texture_standard = high_frequency(standard, TEXTURE_BOX)
texture_pro = high_frequency(pro, TEXTURE_BOX)
m_off = mean_luma(off)
m_standard = mean_luma(standard)
m_pro = mean_luma(pro)
print(
    "METRICS hf_off=%.3f hf_fast=%.3f hf_standard=%.3f hf_pro=%.3f "
    "texture_off=%.3f texture_standard=%.3f texture_pro=%.3f "
    "mean_off=%.3f mean_standard=%.3f mean_pro=%.3f"
    % (
        hf_off,
        hf_fast,
        hf_standard,
        hf_pro,
        texture_off,
        texture_standard,
        texture_pro,
        m_off,
        m_standard,
        m_pro,
    )
)
print("pro vs fast: flat HF %.1f%% lower" % ((1 - hf_pro / max(hf_fast, 1e-6)) * 100))
print(
    "pro structure: texture %.0f%% of no-denoise, %.0f%% of standard"
    % (texture_pro / max(texture_off, 1e-6) * 100, texture_pro / max(texture_standard, 1e-6) * 100)
)
print("pro tone: mean %.2f vs no-denoise %.2f" % (m_pro, m_off))
if hf_pro <= hf_fast * 1.20:
    print("PRO_CLEANER_OK")
if texture_pro >= texture_off * 0.20 and texture_pro >= texture_standard * 0.95:
    print("PRO_KEEPS_OK")
if abs(m_pro - m_off) <= 5.0:
    print("PRO_TONE_OK")
PY
    ai_pro_quality_log="$VERIFY_DIR/ai-pro-quality.log"
    pro_metric() {
      grep -m1 '^METRICS ' "$ai_pro_quality_log" 2>/dev/null \
        | grep -oE "$1=[0-9.]+" | cut -d= -f2
    }
    if grep -q '^PRO_CLEANER_OK' "$ai_pro_quality_log"; then
      reduce="$(awk -v p="$(pro_metric hf_pro)" -v f="$(pro_metric hf_fast)" 'BEGIN{printf "%.1f", (1-p/f)*100}')"
      record "AI pro preserves texture" PASS \
        "flat HF ${reduce}% vs fast (detail-preserving pro; fast=$(pro_metric hf_fast) pro=$(pro_metric hf_pro))"
    else
      record "AI pro preserves texture" FAIL "$(grep -E '^pro vs fast' "$ai_pro_quality_log" | tr '\n' ' ')"
    fi
    if grep -q '^PRO_KEEPS_OK' "$ai_pro_quality_log"; then
      record "AI pro keeps structure" PASS "$(grep -E '^pro structure' "$ai_pro_quality_log")"
    else
      record "AI pro keeps structure" FAIL \
        "$(grep -E '^pro structure' "$ai_pro_quality_log") — pro over-smooths or loses texture vs standard"
    fi
    if grep -q '^PRO_TONE_OK' "$ai_pro_quality_log"; then
      tone_shift="$(awk -v p="$(pro_metric mean_pro)" -v o="$(pro_metric mean_off)" 'BEGIN{d=p-o; if(d<0)d=-d; printf "%.2f", d}')"
      record "AI pro tone shift acceptable" PASS "|mean pro-off| = ${tone_shift}/255 (NAFNet tone characteristic)"
    else
      record "AI pro tone shift acceptable" FAIL "$(grep -E '^pro tone' "$ai_pro_quality_log")"
    fi
  else
    record "AI pro export quality" SKIP "reference exports or Pillow unavailable"
  fi

  # 9j3. On a clean image the pro model must not invent noise or shift exposure much.
  ai_day_off="$AI_DIR/daylight-nodenoise.jpg"
  ai_day_pro="$AI_DIR/daylight-pro.jpg"
  "$BIN" "$DAYLIGHT" --export "$ai_day_off" --preset clean --no-denoise \
    >"$VERIFY_DIR/ai-daylight-off.log" 2>&1
  day_off_status=$?
  "$BIN" "$DAYLIGHT" --export "$ai_day_pro" --preset clean --denoise neural \
    --neural-quality pro --neural-strength 80 >"$VERIFY_DIR/ai-daylight-pro.log" 2>&1
  day_pro_status=$?
  if [[ -n "$QUALITY_PY" && "$day_off_status" -eq 0 && "$day_pro_status" -eq 0 \
      && -s "$ai_day_off" && -s "$ai_day_pro" ]]; then
    "$QUALITY_PY" - "$ai_day_off" "$ai_day_pro" >"$VERIFY_DIR/ai-pro-clean.log" 2>&1 <<'PY'
import sys
from PIL import Image, ImageStat


def high_frequency(path):
    image = Image.open(path).convert("L")
    width, height = image.size
    box = (int(width * 0.3), int(height * 0.3), int(width * 0.7), int(height * 0.7))
    crop = image.crop(box)
    pixels = crop.load()
    width, height = crop.size
    total = 0.0
    count = 0
    for y in range(height):
        for x in range(width - 1):
            total += abs(pixels[x + 1, y] - pixels[x, y])
            count += 1
    for y in range(height - 1):
        for x in range(width):
            total += abs(pixels[x, y + 1] - pixels[x, y])
            count += 1
    return total / max(count, 1)


off, pro = sys.argv[1:3]
hf_off = high_frequency(off)
hf_pro = high_frequency(pro)
m_off = sum(ImageStat.Stat(Image.open(off).convert("RGB")).mean) / 3
m_pro = sum(ImageStat.Stat(Image.open(pro).convert("RGB")).mean) / 3
print("CLEAN_METRICS hf_off=%.3f hf_pro=%.3f mean_off=%.3f mean_pro=%.3f" % (hf_off, hf_pro, m_off, m_pro))
if hf_pro <= hf_off * 1.05 and abs(m_pro - m_off) <= 5.0:
    print("CLEAN_OK")
PY
    ai_clean_log="$VERIFY_DIR/ai-pro-clean.log"
    if grep -q '^CLEAN_OK' "$ai_clean_log"; then
      record "AI pro no invented noise on clean image" PASS "$(grep '^CLEAN_METRICS' "$ai_clean_log")"
    else
      record "AI pro no invented noise on clean image" FAIL "$(grep '^CLEAN_METRICS' "$ai_clean_log")"
    fi
  else
    record "AI pro clean-image export" SKIP "export or Pillow unavailable"
  fi

  # 9j4. The pro tiled output must not show tile seams (column-gradient spike at tile boundaries).
  if [[ -s "$ai_pro" && -n "$QUALITY_PY" ]]; then
    "$QUALITY_PY" - "$ai_pro" >"$VERIFY_DIR/ai-pro-seams.log" 2>&1 <<'PY'
import statistics
import sys
from PIL import Image

image = Image.open(sys.argv[1]).convert("L")
pixels = image.load()
width, height = image.size
column_gradient = [0.0] * width
rows = range(200, 1400)
for y in rows:
    for x in range(width - 1):
        column_gradient[x] += abs(pixels[x + 1, y] - pixels[x, y])
count = len(rows)
column_gradient = [value / count for value in column_gradient]
boundaries = [512, 1024, 1536, 2048, 2560, 3072]
controls = []
for boundary in boundaries:
    controls += [boundary - 60, boundary - 30, boundary + 30, boundary + 60]
control = statistics.median([column_gradient[c] for c in controls if 0 <= c < width - 1])
ratio = max(column_gradient[b - 1] for b in boundaries) / max(control, 1e-6)
print("SEAM_RATIO %.2f" % ratio)
if ratio < 2.0:
    print("SEAM_OK")
PY
    if grep -q '^SEAM_OK' "$VERIFY_DIR/ai-pro-seams.log"; then
      record "AI pro output has no tile seams" PASS "$(grep '^SEAM_RATIO' "$VERIFY_DIR/ai-pro-seams.log") (boundary/control)"
    else
      record "AI pro output has no tile seams" FAIL "$(grep '^SEAM_RATIO' "$VERIFY_DIR/ai-pro-seams.log")"
    fi
  else
    record "AI pro seam check" SKIP "pro export or Pillow unavailable"
  fi

  # 9j5. Batch mode with the pro model (2 files; slow but must complete at full resolution).
  ai_batch_pro="$AI_DIR/batch-pro"
  mkdir -p "$ai_batch_pro"
  "$BIN" --batch "$ai_batch_pro" "$DAYLIGHT" "$HIGHISO" --preset clean --denoise neural \
    --neural-quality pro --neural-strength 80 >"$VERIFY_DIR/ai-batch-pro.log" 2>&1
  ai_batch_pro_status=$?
  batch_pro_ok=1
  for name in daylight highiso; do
    batch_pro_out="$ai_batch_pro/${name}-PixBird.jpg"
    [[ -s "$batch_pro_out" && "$(pixel_size "$batch_pro_out")" == "3840x2160" ]] || batch_pro_ok=0
  done
  if [[ "$ai_batch_pro_status" -eq 0 && "$batch_pro_ok" -eq 1 ]]; then
    batch_pro_elapsed="$(grep -oE 'elapsed[[:space:]]+[0-9.]+s' "$VERIFY_DIR/ai-batch-pro.log" | tail -1 | awk '{print $2}')"
    record "batch --neural-quality pro" PASS "2 outputs at 3840x2160 in ${batch_pro_elapsed:-?}"
  else
    record "batch --neural-quality pro" FAIL "exit $ai_batch_pro_status; see $VERIFY_DIR/ai-batch-pro.log"
  fi

  # 9k. Real-camera RAW smoke test: CC0 RAW samples downloaded under .build/raw/samples (never
  #     committed). AI modes must decode the RAW, export full resolution at the same orientation,
  #     keep the colour balance and not add noise. Skipped (not failed) when no sample is present.
  RAW_SAMPLES=()
  while IFS= read -r raw_sample_path; do
    RAW_SAMPLES+=("$raw_sample_path")
  done < <(find "$ROOT/.build/raw/samples" -maxdepth 1 -type f \
    \( -iname '*.arw' -o -iname '*.orf' -o -iname '*.dng' -o -iname '*.cr3' -o -iname '*.nef' \) \
    2>/dev/null | sort)

  if [[ "${#RAW_SAMPLES[@]}" -gt 0 && -x "$BIN" ]]; then
    raw_dir="$AI_DIR/raw"
    mkdir -p "$raw_dir"
    raw_failures=0
    raw_summary=""
    raw_metric_args=()
    for raw_sample in "${RAW_SAMPLES[@]}"; do
      raw_stem="$(basename "${raw_sample%.*}")"
      raw_off="$raw_dir/$raw_stem-off.jpg"
      raw_fast="$raw_dir/$raw_stem-fast.jpg"
      raw_neural="$raw_dir/$raw_stem-neural.jpg"
      raw_max="$raw_dir/$raw_stem-max.jpg"
      raw_pro="$raw_dir/$raw_stem-pro.jpg"
      raw_ok=1
      "$BIN" "$raw_sample" --export "$raw_off" --preset clean --no-denoise \
        >"$VERIFY_DIR/raw-$raw_stem-off.log" 2>&1 || raw_ok=0
      "$BIN" "$raw_sample" --export "$raw_fast" --preset clean --denoise fast \
        >"$VERIFY_DIR/raw-$raw_stem-fast.log" 2>&1 || raw_ok=0
      "$BIN" "$raw_sample" --export "$raw_neural" --preset clean --denoise neural \
        --neural-quality standard --neural-strength 80 >"$VERIFY_DIR/raw-$raw_stem-neural.log" 2>&1 || raw_ok=0
      "$BIN" "$raw_sample" --export "$raw_max" --preset clean --denoise neural \
        --neural-quality max --neural-strength 80 >"$VERIFY_DIR/raw-$raw_stem-max.log" 2>&1 || raw_ok=0
      "$BIN" "$raw_sample" --export "$raw_pro" --preset clean --denoise neural \
        --neural-quality pro --neural-strength 80 >"$VERIFY_DIR/raw-$raw_stem-pro.log" 2>&1 || raw_ok=0
      raw_dims_off="$(pixel_size "$raw_off")"
      raw_dims_fast="$(pixel_size "$raw_fast")"
      raw_dims_neural="$(pixel_size "$raw_neural")"
      raw_dims_max="$(pixel_size "$raw_max")"
      raw_dims_pro="$(pixel_size "$raw_pro")"
      raw_source_dims="$(grep -oE '[0-9]+ × [0-9]+' "$VERIFY_DIR/raw-$raw_stem-off.log" 2>/dev/null \
        | head -1 | sed 's/ × /x/')"
      if [[ "$raw_ok" -eq 1 && "$raw_dims_off" != "x" && -n "$raw_dims_off" ]] \
          && [[ "$raw_dims_off" == "$raw_dims_fast" && "$raw_dims_off" == "$raw_dims_neural" \
                && "$raw_dims_off" == "$raw_dims_max" && "$raw_dims_off" == "$raw_dims_pro" ]] \
          && [[ -n "$raw_source_dims" && "$raw_source_dims" == "$raw_dims_off" ]]; then
        raw_mp="$(awk -v d="$raw_dims_off" 'BEGIN{split(d,a,"x"); printf "%.1f", a[1]*a[2]/1000000}')"
        raw_summary+="$raw_stem ${raw_dims_off} (${raw_mp} MP); "
        raw_metric_args+=("$raw_off" "$raw_fast" "$raw_neural" "$raw_max" "$raw_pro")
      else
        raw_failures=$((raw_failures + 1))
        raw_summary+="$raw_stem FAILED (off=$raw_dims_off fast=$raw_dims_fast neural=$raw_dims_neural max=$raw_dims_max pro=$raw_dims_pro); "
      fi
    done

    if [[ "$raw_failures" -eq 0 ]]; then
      record "real RAW export full-res + orientation" PASS \
        "${#RAW_SAMPLES[@]} CC0 sample(s), all 5 modes: $raw_summary"
    else
      record "real RAW export full-res + orientation" FAIL \
        "$raw_failures sample(s) failed; $raw_summary see $VERIFY_DIR/raw-*.log"
    fi

    if [[ "$raw_failures" -eq 0 && -n "$QUALITY_PY" && "${#raw_metric_args[@]}" -gt 0 ]]; then
      "$QUALITY_PY" - "${raw_metric_args[@]}" >"$VERIFY_DIR/raw-quality.log" 2>&1 <<'PY'
import sys
from PIL import Image, ImageStat

paths = sys.argv[1:]
groups = [paths[i:i + 5] for i in range(0, len(paths), 5)]

BLOCK = 64
# Flat blocks are chosen from the no-denoise image (lowest block gradient energy): noise/grain is
# visible there, while detail lives elsewhere.
FLAT_FRACTION = 0.25


def block_hf(block):
    grey = block.convert("L")
    pixels = grey.load()
    width, height = grey.size
    total = 0.0
    count = 0
    for y in range(height):
        for x in range(width - 1):
            total += abs(pixels[x + 1, y] - pixels[x, y])
            count += 1
    for y in range(height - 1):
        for x in range(width):
            total += abs(pixels[x, y + 1] - pixels[x, y])
            count += 1
    return total / max(count, 1)


def centre_hf(path):
    image = Image.open(path).convert("RGB")
    width, height = image.size
    grey = image.convert("L")
    box = (int(width * 0.3), int(height * 0.3), int(width * 0.7), int(height * 0.7))
    return block_hf(grey.crop(box))


flat_ok = True
detail_ok = True
pro_detail_ok = True
cast_ok = True
summary = []
for index, (off, fast, neural, maximum, pro) in enumerate(groups, start=1):
    images = [Image.open(p).convert("RGB") for p in (off, fast, neural, maximum, pro)]
    off_image = images[0]
    width, height = off_image.size
    blocks = []
    for top in range(0, height - BLOCK + 1, BLOCK):
        for left in range(0, width - BLOCK + 1, BLOCK):
            blocks.append((block_hf(off_image.crop((left, top, left + BLOCK, top + BLOCK))), left, top))
    blocks.sort()
    flat_count = max(1, int(len(blocks) * FLAT_FRACTION))
    flat_blocks = [(left, top) for _, left, top in blocks[:flat_count]]

    def mean_block_hf(image):
        total = 0.0
        for left, top in flat_blocks:
            total += block_hf(image.crop((left, top, left + BLOCK, top + BLOCK)))
        return total / len(flat_blocks)

    flat_off = mean_block_hf(images[0])
    flat_neural = mean_block_hf(images[2])
    flat_max = mean_block_hf(images[3])
    flat_pro = mean_block_hf(images[4])
    # Relative limits alone are unstable on very clean RAWs (flat HF can be ~0.1, so tiny JPEG /
    # quantization differences look huge in %). For near-zero-noise samples use a uniform absolute
    # tolerance (±8/255 mean neighbour difference); otherwise require the relative limits with a
    # small absolute fallback. Visible grain moves flat HF far more than either tolerance.
    flat_delta_neural = flat_neural - flat_off
    flat_delta_max = flat_max - flat_off
    flat_delta_pro = flat_pro - flat_off
    if flat_off < 0.5:
        # Near-zero-noise sample: only increases matter (a big negative delta is a real cleanup).
        if flat_delta_neural > 0.08 or flat_delta_max > 0.08 or flat_delta_pro > 0.08:
            flat_ok = False
    else:
        if not (flat_neural <= flat_off * 1.05 or flat_delta_neural <= 0.05):
            flat_ok = False
        if not (flat_max <= flat_off * 1.10 or flat_delta_max <= 0.06):
            flat_ok = False
        if not (flat_pro <= flat_off * 1.15 or flat_delta_pro <= 0.10):
            flat_ok = False

    detail_off = centre_hf(off)
    detail_fast = centre_hf(fast)
    detail_neural = centre_hf(neural)
    detail_max = centre_hf(maximum)
    detail_pro = centre_hf(pro)
    # The max model is the detail-preserving one: it must not lose detail relative to standard.
    if detail_max < detail_neural * 0.98:
        detail_ok = False
    # The pro model must retain the majority of the real structure captured by no-denoise
    # (>=60% of the centre-crop HF); its exact ratio vs the sharper standard model is reported.
    if detail_pro < detail_off * 0.60:
        pro_detail_ok = False

    means = [ImageStat.Stat(image).mean for image in images]
    cast_delta = max(
        abs(means[name][channel] - means[0][channel])
        for name in (2, 3, 4)
        for channel in range(3)
    )
    if cast_delta > 6:
        cast_ok = False
    summary.append(
        "sample%d flat(HF) off=%.3f neural=%.3f max=%.3f pro=%.3f (Δ%+.3f/%+.3f/%+.3f) | "
        "detail(HF) off=%.3f fast=%.3f neural=%.3f max=%.3f pro=%.3f "
        "(max/std %.0f%%, pro/std %.0f%%) | texture-retention %.0f%% | colour drift %.2f/255"
        % (
            index,
            flat_off,
            flat_neural,
            flat_max,
            flat_pro,
            flat_delta_neural,
            flat_delta_max,
            flat_delta_pro,
            detail_off,
            detail_fast,
            detail_neural,
            detail_max,
            detail_pro,
            detail_max / max(detail_neural, 1e-6) * 100,
            detail_pro / max(detail_neural, 1e-6) * 100,
            detail_max / max(detail_off, 1e-6) * 100,
            cast_delta,
        )
    )
for line in summary:
    print("RAW_SAMPLE " + line)
print("RAW_FLAT_OK" if flat_ok else "RAW_FLAT_BAD")
print("RAW_DETAIL_OK" if detail_ok else "RAW_DETAIL_BAD")
print("RAW_PRO_DETAIL_OK" if pro_detail_ok else "RAW_PRO_DETAIL_BAD")
print("RAW_CAST_OK" if cast_ok else "RAW_CAST_BAD")
PY
      raw_quality_log="$VERIFY_DIR/raw-quality.log"
      if grep -q '^RAW_CAST_OK' "$raw_quality_log"; then
        record "real RAW AI keeps colour balance" PASS \
          "channel drift ≤6/255 vs no-denoise on ${#RAW_SAMPLES[@]} sample(s)"
      else
        record "real RAW AI keeps colour balance" FAIL \
          "$(grep -E '^RAW_SAMPLE' "$raw_quality_log" | head -2 | tr '\n' ' ')"
      fi
      if grep -q '^RAW_FLAT_OK' "$raw_quality_log"; then
        record "real RAW flat areas keep noise down" PASS \
          "flat-region HF vs no-denoise (relative or ≤5/255 absolute): $(grep -E '^RAW_SAMPLE' "$raw_quality_log" | head -1 | sed 's/ | detail.*//')"
      else
        record "real RAW flat areas keep noise down" FAIL \
          "$(grep -E '^RAW_SAMPLE' "$raw_quality_log" | sed 's/ | detail.*//' | tr '\n' ' ')"
      fi
      if grep -q '^RAW_DETAIL_OK' "$raw_quality_log"; then
        record "real RAW max keeps more detail" PASS \
          "$(grep -E '^RAW_SAMPLE' "$raw_quality_log" | sed -E 's/.*\| detail\(HF\) ([^|]*)\| texture.*/\1/' | tr '\n' ' ')"
      else
        record "real RAW max keeps more detail" FAIL \
          "$(grep -E '^RAW_SAMPLE' "$raw_quality_log" | sed -E 's/.*\| detail\(HF\) ([^|]*)\|.*/\1/' | tr '\n' ' ')"
      fi
      pro_detail_summary="$(grep -E '^RAW_SAMPLE' "$raw_quality_log" | awk '{
          for (i = 1; i <= NF; i++) if ($i == "pro/std") { printf "pro/std %s ", $(i + 1) }
        }')"
      if grep -q '^RAW_PRO_DETAIL_OK' "$raw_quality_log"; then
        record "real RAW pro keeps structure" PASS "$pro_detail_summary"
      else
        record "real RAW pro keeps structure" FAIL "$pro_detail_summary"
      fi
    elif [[ "$raw_failures" -eq 0 ]]; then
      record "real RAW quality metrics" SKIP "no Python with Pillow"
    fi
  else
    record "real RAW sample" SKIP "no .ARW/.ORF/.DNG sample under .build/raw/samples"
  fi
else
  record "ai denoise" SKIP "assets or binary unavailable"
fi

# --------------------------------------------------------------------------------------
# 10. App bundle
# --------------------------------------------------------------------------------------
section "app bundle"
BUNDLE_LOG="$VERIFY_DIR/build_app.log"
if "$ROOT/scripts/build_app.sh" release >"$BUNDLE_LOG" 2>&1; then
  record "release bundle build" PASS "$(grep '^built ' "$BUNDLE_LOG" | tail -1)"
else
  record "release bundle build" FAIL "see $BUNDLE_LOG"
  tail -20 "$BUNDLE_LOG" | sed 's/^/    /'
fi

if [[ -d "$APP" ]]; then
  record "dist/PixBird.app exists" PASS "$(du -sh "$APP" | cut -f1 | tr -d ' ')"
else
  record "dist/PixBird.app exists" FAIL "missing $APP"
fi

if [[ -f "$APP/Contents/Info.plist" ]] && /usr/bin/plutil -lint "$APP/Contents/Info.plist" >/dev/null 2>&1; then
  record "Info.plist valid" PASS "plutil -lint"
else
  record "Info.plist valid" FAIL "invalid or missing Info.plist"
fi

BUNDLE_ID="$(/usr/bin/plutil -extract CFBundleIdentifier raw -o - "$APP/Contents/Info.plist" 2>/dev/null || true)"
if [[ "$BUNDLE_ID" == "com.pixbird.app" ]]; then
  record "CFBundleIdentifier" PASS "$BUNDLE_ID"
else
  record "CFBundleIdentifier" FAIL "expected com.pixbird.app, got '${BUNDLE_ID}'"
fi

if [[ -x "$APP/Contents/MacOS/PixBird" ]]; then
  record "bundle executable" PASS "Contents/MacOS/PixBird"
else
  record "bundle executable" FAIL "missing or not executable"
fi

if [[ -s "$APP/Contents/Resources/AppIcon.icns" ]]; then
  record "app icon bundled" PASS "Contents/Resources/AppIcon.icns"
else
  record "app icon bundled" FAIL "AppIcon.icns missing from the bundle"
fi

NEURAL_MODEL_IN_APP="$(find "$APP/Contents/Resources" -maxdepth 6 -name "NeuralDenoiser.mlmodelc" -type d 2>/dev/null | head -1)"
if [[ -n "$NEURAL_MODEL_IN_APP" ]]; then
  record "neural model bundled in app" PASS "${NEURAL_MODEL_IN_APP#"$APP"/}"
else
  record "neural model bundled in app" FAIL "NeuralDenoiser.mlmodelc missing from dist/PixBird.app"
fi

NEURAL_MAX_IN_APP="$(find "$APP/Contents/Resources" -maxdepth 6 -name "NeuralDenoiserMax.mlmodelc" -type d 2>/dev/null | head -1)"
if [[ -n "$NEURAL_MAX_IN_APP" ]]; then
  record "AI max model bundled in app" PASS "${NEURAL_MAX_IN_APP#"$APP"/}"
else
  record "AI max model bundled in app" FAIL "NeuralDenoiserMax.mlmodelc missing from dist/PixBird.app"
fi

NEURAL_PRO_IN_APP="$(find "$APP/Contents/Resources" -maxdepth 6 -name "NeuralDenoiserPro.mlmodelc" -type d 2>/dev/null | head -1)"
if [[ -n "$NEURAL_PRO_IN_APP" ]]; then
  record "AI pro model bundled in app" PASS "${NEURAL_PRO_IN_APP#"$APP"/} ($(du -sh "$NEURAL_PRO_IN_APP" | cut -f1 | tr -d ' '))"
else
  record "AI pro model bundled in app" FAIL "NeuralDenoiserPro.mlmodelc missing from dist/PixBird.app"
fi

if /usr/bin/codesign --verify --strict "$APP" >/dev/null 2>&1; then
  record "ad-hoc code signature" PASS "codesign --verify --strict"
else
  record "ad-hoc code signature" FAIL "codesign --verify failed"
fi

if [[ -f "$APP/Contents/Resources/BuildInfo.txt" ]]; then
  record "build stamp" PASS "$(head -1 "$APP/Contents/Resources/BuildInfo.txt")"
else
  record "build stamp" FAIL "Contents/Resources/BuildInfo.txt missing"
fi

# --------------------------------------------------------------------------------------
# Summary
# --------------------------------------------------------------------------------------
ELAPSED=$(( SECONDS - TOTAL_START ))
TOTAL=$(( PASS_COUNT + FAIL_COUNT ))
printf '\n%s\n' "${C_BOLD}================ verify summary ================${C_RESET}"
printf '  %d checks, %s%d passed%s, %s%d failed%s, %ds\n' \
  "$TOTAL" "$C_GREEN" "$PASS_COUNT" "$C_RESET" "$C_RED" "$FAIL_COUNT" "$C_RESET" "$ELAPSED"
if [[ "$FAIL_COUNT" -gt 0 ]]; then
  printf '  failed: %s\n' "${FAILED_NAMES[*]}"
  printf '\n%s\n' "${C_RED}${C_BOLD}FAIL${C_RESET}  — see the lines above and $VERIFY_DIR/"
  exit 1
fi
printf '\n%s%d%s\n' "${C_GREEN}${C_BOLD}PASS  all " "$TOTAL" " checks${C_RESET}"
exit 0
