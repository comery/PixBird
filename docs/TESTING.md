# Testing PixBird

PixBird ships with three layers of automated verification plus the generators for the assets they
use. Everything can run headlessly except the GUI smoke test, which launches the real app and
captures its window.

```
selftest        imaging pipeline, 17 checks, ~4.6 s release / ~3 s debug (in-process, no GUI; loads all three AI models)
verify.sh       full headless suite, ~134 checks, ~170 s (build + exports + batch CLI + library + localization + AI standard/max/pro + RAW + app bundle)
test_gui.sh     real GUI, ~74 checks, ~220 s            (English + Chinese + AI standard/max/pro window-only screenshots)
```

All checks print `PASS`/`FAIL` lines and every script exits non-zero if anything failed.

## Expected outputs (current, frozen integration)

```text
# selftest (17 checks: the 9 imaging checks + AI standard/max/pro model + denoise checks)
PASS  all 17 checks in ~4.6s (release) / ~3s (debug)

# verify.sh  (PixBird 1.5 bundle stamp)
================ verify summary ================
  134 checks, 134 passed, 0 failed, ~160s

PASS  all 134 checks

# verify.sh --quick (skips the 36-file export matrix)
  97 checks, 97 passed, 0 failed, ~135s

# test_gui.sh  (with debug bundle build; fewer with --no-build)
================ gui test summary ================
  74 checks, 74 passed, 0 failed
```

Counts can grow when checks are added; only `0 failed` and exit code `0` are the contract.

> Generated test assets (`test-assets/generated/`) and screenshots/logs (`.build/shots/`,
> `.build/gui-test-logs/`, `.build/verify-logs/`, `dist/`) are **git-ignored**. Generators and
> their scripts are committed; the binary artifacts are not.

---

## 1. Self test (`--selftest`)

```bash
dist/PixBird.app/Contents/MacOS/PixBird --selftest
# or
.build/out/Products/Debug/PixBird --selftest
```

`Diagnostics.swift` builds a deterministic synthetic "high-ISO photo" (sky gradient, colour
patches, fine checkerboard detail, shadow-noise wall), renders it through the real pipeline and
checks:

| Check | What it proves |
| --- | --- |
| `preview renders` | the preview path returns pixels at the expected size |
| `preview speed` | first preview under 1000 ms (includes Metal kernel compilation) |
| `denoise removes noise` | high-frequency energy in a flat dark region drops by > 30 % |
| `denoise keeps brightness` | mean luminance changes by < 0.08 (no global darkening) |
| `denoise speed` | a denoised preview takes under 2000 ms |
| `detail retained` | edge energy in a fine-detail patch keeps > 35 % after denoising |
| `histogram` | histogram has ≥ 32 bins and a plausible mean |
| `slider extremes render` | every slider at min and max still renders (no crash / nil image) |
| `export` | JPEG export writes a valid file at the fixture's full resolution |
| `neural model` | the bundled standard Core ML denoiser model loads |
| `neural removes noise` | high-frequency energy drops by > 30 % through the AI denoiser |
| `neural keeps brightness` | the AI output's mean stays within 0.02 of the input |
| `neural render speed` | a neural render of the 1600 px fixture stays well under 15 s (measured ~0.07 s release / ~2 s debug) |
| `neural max model` | the larger AI max model loads from the bundle |
| `neural pro model` | the 56 MB NAFNet-SIDD pro model loads from the bundle |
| `neural pro removes noise` | a pro render reduces high-frequency energy by > 30 % (synthetic fixture) |

Expected tail of a healthy run:

```text
PASS  all 17 checks in ~4.6s (release build; loading the three models dominates the time)
```

`--selftest` returns `0` only when all checks pass, `1` otherwise. It is the fastest signal for
imaging regressions and needs no test assets on disk. The pro model is 56 MB, so the release
self test is ~4-5 s rather than sub-second.

---

## 2. Headless suite (`scripts/verify.sh`)

> The AI models themselves (training data, real-camera noise calibration, environment, export
> contract, quality limitations) are documented in **[TRAINING.md](TRAINING.md)**; the pro
> model's licence/provenance is in **[THIRD_PARTY.md](THIRD_PARTY.md)**; the post-demosaic
> limitation and the joint-demosaic plan are in **[RAW_ROADMAP.md](RAW_ROADMAP.md)**.

```bash
./scripts/verify.sh            # full suite
./scripts/verify.sh --quick    # skip the 36-file export matrix (fast iteration)
```

It runs, in order:

1. **build** — debug build through `scripts/build.sh` (Xcode toolchain) and the debug binary.
2. **test assets** — generates `test-assets/generated/` on first run, then sanity-checks every
   asset's dimensions.
3. **self test** — runs `--selftest`, requires exit 0 and `PASS  all`.
4. **batch exports** — 3 photos (`daylight`, `highiso`, `lowlight`) × 4 formats
   (`jpeg`, `png`, `tiff`, `heif`) × 3 presets (`clean`, `punchy`, `mono`) = 36 files in
   `dist/verify/`. For each file it checks the exit code, a non-trivial byte size (per-format
   minimum) and that the exported dimensions equal the source dimensions (3840×2160, i.e. full
   resolution — not the 2400 px preview size).
5. **CLI contract** — `--no-denoise`, direct slider overrides (`--nr`, `--chroma`, `--detail`,
   `--sharpen`), `--open <photo> --export`, `--help` (exit 0 and documents `--export` and `--nr`),
   `--max` must not shrink the export, format inference from the output extension, unknown preset
   falls back to neutral, missing input fails cleanly with an error message.
   When a Python with Pillow is available it also samples the exported pixels: Punchy must
   differ from Clean, Mono must be channel-neutral, and both the denoised export and the
   `--nr/--chroma` override export must have measurably less high-frequency energy than the
   `--no-denoise` export (proving denoise runs end-to-end in the export path, not just in the
   preview).
6. **batch CLI (`--batch`)** — the full batch contract, with outputs and logs in `.build/verify-logs/batch/`:
   - 3 photos → 3 outputs named `<name>-PixBird.jpg`, exit 0, each 3840×2160 through `sips`;
   - running the same command twice into one folder without `--overwrite` writes
     `…-PixBird 2.jpg` numbered copies, keeps the originals, and leaves the source photos
     byte-identical (sha256 compared before/after);
   - `--overwrite` replaces the named output instead of numbering it (mtime advances, no ` … 2`
     copy is created);
   - an illegal suffix (`/bad:name`) is sanitised: exactly one file lands directly in the
     destination folder, no sub-directory is created, the filename contains no `:` — so a suffix
     can never escape the output folder;
   - `--format png|tiff|heif` produces `.png`/`.tif`/`.heic` at full resolution;
   - a missing input is isolated per file: exit code 1 with a clear `could not be found` message,
     no output for the missing file, the other files still exported, summary `exported 2 / failed 1`;
   - `--help` documents `--batch`, `--suffix` and `--overwrite`.
7. **library persistence** — launches the debug binary (GUI) with `PIXBIRD_STATE_DIR` pointing at
   `.build/qa-state`, opens one photo, waits for `library.json`, and checks that it validates, that
   the entry carries the photo path/filename/thumbnail name, and that the thumbnail JPEG exists and
   is readable (dimensions via `sips`). It then relaunches the binary with no arguments on the same
   state directory, asserts the process stays up, and that `library.json` is still valid. The state
   directory is deleted afterwards; the real `~/Library/Application Support/PixBird` is never
   touched. On a session without a WindowServer these checks are reported as `SKIP`.
   The launch checks briefly set `ApplePersistenceIgnoreState` (see GUI section) and restore it.
8. **localization** — a headless completeness check plus language launch smokes:
   - extracts every `L.t("…")` / `L.f("…")` key from `Sources/PixBird/**` (multi-line calls,
     dynamic `preset.\(id).name/summary` templates expanded over the preset ids, and statically
     returned warning keys), and every key defined in the four tables (`CoreStrings` +
     `LibraryStrings` / `BatchStrings` / `EditorStrings`);
   - fails if a used key is undefined, if a key is defined by more than one table, if any `en`/`zh`
     string is empty, or if a `zh` translation has no CJK characters (an explicit whitelist covers
     format-only/brand keys such as `export.defaultName`);
   - reports `used / defined / undefined / defined-but-unused` counts;
   - launches the GUI three times with `PIXBIRD_STATE_DIR` under `.build`: `PIXBIRD_LANGUAGE=zh-Hans`
     with a photo (must stay up and write a valid `library.json`), `PIXBIRD_LANGUAGE=en` relaunch
     without a photo (library survives the switch), and `PIXBIRD_LANGUAGE=zh-Hans` without a photo
     (the library home starts in Chinese). On a session without a WindowServer the launch checks
     are `SKIP`.
9. **AI denoise** — the optional Core ML denoiser:
   - model artifact `Sources/PixBird/Resources/NeuralDenoiser.mlmodelc` exists with a non-trivial
     size and the expected compiled-mlprogram files (`coremldata.bin`, `model.mil`,
     `weights/weight.bin`), and its metadata declares the `NeuralDenoiser` class;
   - the SwiftPM resource bundle used by the debug binary contains the model, and the release
     `.app` bundle contains it too (checked in the app-bundle step);
   - `--denoise neural --neural-strength 80` (with `--preset clean`) exports a full-resolution
     3840×2160 JPEG;
   - measured quality on `highiso.jpg`: high-frequency luma energy in a flat noisy region must be
     measurably lower than `--denoise fast` (**≥10% hard requirement**, the ~20% improvement is
     the quality target printed in the check detail) and clearly lower than `--no-denoise`, while
     the mean brightness stays within 2/255 of the fast export (numbers are printed);
   - an **over-smoothing guard**: in a textured region the AI output must keep at least 20% of the
     no-denoise high-frequency energy (structure must survive, not just be blurred away);
   - **AI max**: both `NeuralDenoiser.mlmodelc` and `NeuralDenoiserMax.mlmodelc` are present,
     compiled and **distinct**, in the debug SwiftPM bundle and the release app; the max CLI
     export is full-resolution and differs from standard; max is measurably cleaner than Fast
     without over-smoothing relative to standard (HF + texture-retention + brightness guards);
     `--neural-quality bogus` falls back to the default quality and `--help` documents
     `--neural-quality standard|max|pro` (default `pro`); batch `--neural-quality max` processes
     two files;
   - **AI pro (NAFNet-SIDD)**: `NeuralDenoiserPro.mlmodelc` is a ~56 MB compiled mlprogram with
     the expected contract (input `[1,3,512,512]`, output `denoised`), distinct from both local
     models, present in the debug SwiftPM bundle and the release app; a pro CLI export is
     full-resolution, differs from standard and max, is not noisier than Fast on the synthetic
     flat crop and keeps structure (≥20% of no-denoise texture, ≥95% of standard's texture) with
     a small tone shift (≤5/255); on the clean daylight image pro must not invent noise
     (HF not above no-denoise +5%) or shift exposure (≤5/255); the tiled pro output has no tile
     seams (boundary/control column-gradient ratio < 2); batch `--neural-quality pro` processes
     two files; omitting `--neural-quality` produces the same output as `pro` (the 1.5 default);
   - **real RAW smoke test** (when CC0 samples exist under `.build/raw/samples/`): the ARW/ORF
     samples are exported off/fast/neural-standard/neural-max/neural-pro; all modes must decode
     to the same full-resolution orientation as the decoded source and keep colour balance within
     6/255 of no-denoise. Noise is measured on **flat blocks** picked from the no-denoise image
     (the neural output must not exceed +5% flat-region HF; AI max +10%; AI pro, a general
     real-world model, +15%). On very clean RAWs where flat HF is at the JPEG-quantization level
     a uniform absolute tolerance applies instead (±8/255 mean neighbour difference), because
     relative changes there are meaningless. Detail retention is measured on a textured/centre
     region: max must keep ≥98% of standard's detail, pro must keep ≥60% of the no-denoise
     detail (the pro/std ratio is printed for context: it is deliberately a real-world model and
     may be smoother than the sharper synthetic-trained standard model on one scene). Absent
     samples are a `SKIP`, not a failure; the samples are large/untracked and never committed.
   - `--denoise fast` and the default path are byte-identical and deterministic across runs;
   - an unknown `--denoise` value is ignored (falls back to the preset default and produces the
     same output as `--denoise fast`);
   - `--help` documents `--denoise` (including `neural`), `--neural-strength` and
     `--neural-quality standard|max|pro`;
   - `--batch ... --denoise neural --neural-strength 80` processes two files at full resolution;
   - `--neural-strength 0` produces byte-identical output to `--no-denoise` (the blend is a true
     0…100 strength, no offline fast sliders leak into AI mode);
   - a textured-region check guards against over-smoothing (see above). The light in-engine
     cleanup that runs after the network is part of AI mode and is not used by the Fast path.
   The AI exports measured here use the **debug** binary (the same one the CLI contract uses);
   timings are reported but are not asserted as wall-clock limits. The quality check requires a
   measurable improvement over Fast (at least 10% lower high-frequency energy) and prints the
   exact numbers plus whether the ~20% quality target is met, so a regression shows up while a
   small model/engine change is still reported honestly.
   The selftest step also requires `PASS  all 17 checks` and neural/max/pro checks in the output.
10. **app bundle** — builds the release bundle and checks: `dist/PixBird.app` exists, Info.plist
    passes `plutil -lint`, `CFBundleIdentifier` is `com.pixbird.app`, the executable exists and is
    executable, `AppIcon.icns` is bundled, all three models (`NeuralDenoiser.mlmodelc`,
    `NeuralDenoiserMax.mlmodelc`, `NeuralDenoiserPro.mlmodelc`) are in the bundled resource
    bundle, `codesign --verify --strict` passes, and a `BuildInfo.txt` version stamp is present.

Expected tail:

```text
================ verify summary ================
  134 checks, 134 passed, 0 failed, ~160s
PASS  all 134 checks
```

Logs and per-export stdout go to `.build/verify-logs/`; exported files go to `dist/verify/`
(both git-ignored). On failure the summary lists the failed check names and the script exits `1`.

### What to do when it fails

| Failing check | Likely cause |
| --- | --- |
| `debug build` | source mid-edit by another task; wait and retry, or read `.build/verify-logs/build.log` |
| `selftest …` | imaging regression — read the printed `FAIL` lines and the full log |
| `<asset> <preset> <format>` | export path/format regression or wrong dimensions; check the per-file log |
| `ad-hoc code signature` | `codesign` failed — rebuild the bundle and check `codesign -dv dist/PixBird.app` |
| `export pixel sanity (Pillow)` | preset not applied, mono not neutral, or Pillow missing (it reports `SKIP` then) |
| `batch …` | batch naming/collision/overwrite/suffix/format regression; read the per-check log in `.build/verify-logs/` |
| `batch missing input: others exported` | per-file error isolation or exit-code contract regressed; check `.build/verify-logs/batch-missing.log` |
| `library.json written` / `relaunch no-arg starts` | the GUI launch crashed or `PIXBIRD_STATE_DIR` is unwritable; read `.build/verify-logs/library-*.log` |
| `localization keys all defined` | an `L.t`/`L.f` key is missing from the tables (the detail lists up to 20) — add it to the owning domain table |
| `localization no duplicate keys` | two tables define the same key; exactly one table should own each key (`L.entry` uses the first match, so the other copy is dead) |
| `localization zh CJK coverage` | a Chinese entry is still English — translate it, or whitelist it if it is a format-only/brand string |
| `PIXBIRD_LANGUAGE=…` checks | the app crashed or failed to write `library.json` under a forced language; read `.build/verify-logs/l10n-*.log` |
| `neural model artifact` / `model in SwiftPM bundle` / `neural model bundled in app` | the model was not replaced/committed or `scripts/build_app.sh` did not copy `PixBird_PixBird.bundle`; rebuild and check `Sources/PixBird/Resources/NeuralDenoiser.mlmodelc` |
| `neural cleaner than fast` / `neural reduces noise vs none` | the neural path fell back to Fast (model missing/placeholder) or the model quality regressed; the detail prints the measured HF/mean numbers |
| `AI pro model artifact` / `AI pro model contract` / `pro model in SwiftPM bundle` / `AI pro model bundled in app` | `NeuralDenoiserPro.mlmodelc` missing/truncated or the mlprogram contract changed (input `[1,3,512,512]`, output `denoised`); rebuild after `tools/convert_nafnet.py` |
| `pro output differs from standard` / `pro output differs from max` / `default AI quality is pro` | the pro quality fell back to a local model, or the engine no longer selects the pro model by default |
| `AI pro cleaner than fast` / `AI pro keeps structure` / `AI pro tone shift acceptable` | pro quality/tone regressed; compare the printed flat-HF/texture/mean numbers with `.build/verify-logs/ai-pro-quality.log` |
| `AI pro no invented noise on clean image` | pro adds texture/exposure drift on the clean daylight image; check `.build/verify-logs/ai-pro-clean.log` |
| `AI pro output has no tile seams` | tiling/feathering regression in the pro path; the seam ratio is printed (must be < 2.0) |
| `real RAW pro keeps structure` | the pro export erased too much real detail (<60% of no-denoise centre HF) or the RAW export failed; check `.build/verify-logs/raw-*.log` |
| `ai pro gui states` SKIP | `NeuralDenoiserPro.mlmodelc` is not in the built debug app bundle (or the UI hook is missing) |
| `neural brightness stable` | the neural output shifts exposure by more than 2/255 vs Fast |
| `selftest: PASS all 17 checks` | the imaging selftest lost or failed a check (including the AI standard/max/pro model and denoise checks) |
| `neural CLI export full-res` is very slow | the model is the small placeholder/large export: first inference includes model load; see `.build/verify-logs/ai-neural.log` |
| `batch cli` / `library persistence` reports `SKIP` | assets/binary unavailable, or no WindowServer (library only — expected on a headless session) |

---

## 3. GUI smoke test (`scripts/test_gui.sh`)

```bash
./scripts/test_gui.sh              # rebuilds the debug bundle and runs all states
./scripts/test_gui.sh --no-build   # reuse the existing dist/PixBird.app
./scripts/test_gui.sh --keep       # leave the app running afterwards
```

`--no-build` reuses the existing bundle and therefore reports one fewer check (the bundle build
check is skipped); the default run reports 47.

The debug build contains QA-only hooks compiled under `#if DEBUG` (`Sources/PixBird/UI/ContentView.swift`
and `Sources/PixBird/UI/Batch/BatchView.swift`), so release bundles ignore them entirely.
`scripts/verify.sh` and the release bundle checks never depend on them; only `test_gui.sh` uses a
debug bundle.

**Isolation.** Every launch gets `PIXBIRD_STATE_DIR` pointed inside the workspace — the editor
states use `.build/qa-state-gui/editor`, the empty library `.build/qa-state-gui/home-empty`, the
populated library `.build/qa-state-gui/recents`, batch states `.build/qa-state-gui/batch`. Batch
photos are copied to `.build/qa-batch-src/` first so batch outputs stay inside `.build` too. The
real `~/Library/Application Support/PixBird` is never read or written, and the script removes its
state directories afterwards.

Two user-visible preferences are touched transiently and restored on exit (also on early exit via
the EXIT trap), so a test run leaves the user's settings exactly as it found them:
`ApplePersistenceIgnoreState` (set to YES during the run so a previously killed/crashed instance
cannot show a macOS "reopen windows?" dialog in front of the captured window) and
`PixBird.language` (written by the runtime language-switch check, restored to its previous value —
absent stays absent). The host Mac's system language is Chinese, so English states are captured
with an explicit `PIXBIRD_LANGUAGE=en` rather than relying on the unset default.

States captured (window-only, into `.build/shots/`):

| State file | How it is reached | What it proves |
| --- | --- | --- |
| `gui-<stamp>-photo.png` | `PIXBIRD_UI_QA=preset:clean` + one photo argv | editor renders a loaded photo |
| `gui-<stamp>-split.png` | `PIXBIRD_UI_QA=split` + one photo argv | split-compare mode renders |
| `gui-<stamp>-home-empty.png` | no argv, fresh state dir (default route) | home page is the default route and shows the empty library |
| `gui-<stamp>-home-recents.png` | populate state with two photo launches, then relaunch with no argv | recents persist, are grouped, and render thumbnails |
| `gui-<stamp>-batch-queued.png` | three photo argv paths | multiple argv files route to the batch screen with a real queue |
| `gui-<stamp>-batch-run.png` | `PIXBIRD_UI_QA=batch-run` + three photo argv (debug hook) | batch run starts and shows progress/completion |
| `gui-<stamp>-batch-done.png` | the same process, second capture after settling | completion summary + DONE rows; outputs were written |
| `gui-<stamp>-zh-editor.png` | `PIXBIRD_LANGUAGE=zh-Hans` + `PIXBIRD_UI_QA=preset:clean` + photo | Chinese editor: top bar, adjustment rail, presets |
| `gui-<stamp>-zh-home-empty.png` | `PIXBIRD_LANGUAGE=zh-Hans`, no argv, fresh state dir | Chinese empty library (default route, system language overridden) |
| `gui-<stamp>-zh-home-recents.png` | `PIXBIRD_LANGUAGE=zh-Hans` on the populated state dir | Chinese date groups (`今天`) and library chrome |
| `gui-<stamp>-zh-batch-queued.png` | `PIXBIRD_LANGUAGE=zh-Hans` + three photo argv paths | Chinese batch screen, queue rows, settings rail |
| `gui-<stamp>-zh-home-live.png` | `PIXBIRD_UI_QA=lang:zh-Hans`, launched with `PIXBIRD_LANGUAGE=en` | **runtime** switch: starts English, becomes Chinese after launch |
| `gui-<stamp>-settings-en.png` | `PIXBIRD_UI_QA=settings` (debug hook), forced English | Settings window (840×498 px) with the language picker |
| `gui-<stamp>-settings-zh.png` | `PIXBIRD_UI_QA=settings` + `PIXBIRD_LANGUAGE=zh-Hans` | Chinese Settings window |
| `gui-<stamp>-ai-en.png` | `PIXBIRD_UI_QA=ai:clean:standard` (debug hook) + `PIXBIRD_LANGUAGE=en` + photo | AI denoise mode selected: Off/Fast/AI control, amber AI badge, AI strength slider, quality selector with **Standard** active |
| `gui-<stamp>-ai-zh.png` | `PIXBIRD_UI_QA=ai:clean:standard` + `PIXBIRD_LANGUAGE=zh-Hans` + photo | the same in Chinese (AI 模式 / AI 强度 / 标准) |
| `gui-<stamp>-ai-zh-min.png` | the same at the minimum window (1040×708 content) | longer Chinese labels and the AI controls do not clip at the minimum size |
| `gui-<stamp>-ai-max-en.png` | `PIXBIRD_UI_QA=ai:clean:max` + `PIXBIRD_LANGUAGE=en` + photo | AI mode with **Max detail** selected in the quality selector |
| `gui-<stamp>-ai-max-zh.png` | `PIXBIRD_UI_QA=ai:clean:max` + `PIXBIRD_LANGUAGE=zh-Hans` | the same in Chinese (精细) |
| `gui-<stamp>-ai-max-zh-min.png` | the same at the minimum window | max controls readable without clipping at the minimum size |
| `gui-<stamp>-ai-pro-en.png` | `PIXBIRD_UI_QA=ai:clean:pro` + `PIXBIRD_LANGUAGE=en` + photo | AI mode with **Pro** selected, pro caption + tooltip visible |
| `gui-<stamp>-ai-pro-zh.png` | `PIXBIRD_UI_QA=ai:clean:pro` + `PIXBIRD_LANGUAGE=zh-Hans` | the same in Chinese (专业) |
| `gui-<stamp>-ai-pro-zh-min.png` | the same at the minimum window | pro selector/caption readable without clipping at the minimum size |

Hook values used by the script: `preset:<id>`, `split`, `batch-run`, `settings`, `lang:zh-Hans`, `ai`, `ai:clean:standard`, `ai:clean:max`, `ai:clean:pro`. The AI quality hook is parsed as `ai[:preset][:quality]` where quality is one of `standard|max|pro`; without a quality it uses the app default (`pro`).
The batch running/completed checks and the whole Chinese section are **opt-in by build**: the
script greps the debug binary for `batch-run` and `zh-Hans` and reports those checks as `SKIP` when
the hooks are absent, so the suite stays valid while the UI is being changed. The queued-batch
state never needs a hook (argv routing is production behaviour), and the English states are
captured with an explicit `PIXBIRD_LANGUAGE=en` so they do not depend on the host's system language.
Every Chinese state is also compared with its English counterpart (pixel difference must be
meaningful), which proves the language actually changed; the Settings window is captured as the
smallest window of the process (`capture_window.sh --smallest`) because the main window stays open.
The runtime-switch check also polls `defaults read com.pixbird.app PixBird.language` and expects
`zh-Hans` (the hook persists the choice), then restores the previous value.

The AI editor states are **opt-in by build**: the section is `SKIP`ped when
`NeuralDenoiser.mlmodelc` is not inside the app's resource bundle, and when
`PIXBIRD_UI_QA=ai` does not change the UI the mode check is reported as `SKIP` instead of failing.
The AI max states additionally require `NeuralDenoiserMax.mlmodelc` in the bundle and the
`ai:clean:max` hook in `Sources/PixBird/UI/ContentView.swift` (detected from the debug sources,
because the `ai:` literal is too generic to grep from the binary); otherwise they are `SKIP`ped.
The AI pro states likewise require `NeuralDenoiserPro.mlmodelc` in the bundle; the pro states
must differ from the max-en capture (proving the quality selector renders the selection), and the
Chinese pro capture must differ from the English one.
AI renders are slower than Fast on the first frame (model load + inference), so those captures use
a longer settle time and validate that the photo area is not still dark ("Rendering preview…").
The minimum-window AI capture temporarily writes the standard AppKit window-frame preference
(`NSWindow Frame main`) and allows state restoration for that one launch (the rest of the run
suppresses window restoration), then restores both preferences and re-disables restoration.

For each state the test:

1. launches `dist/PixBird.app/Contents/MacOS/PixBird` with `PIXBIRD_STATE_DIR` (+ optional
   `PIXBIRD_UI_QA`) and any photo arguments, and activates the app so the window is on screen,
2. captures **only the PixBird window** (not the desktop) with
   `scripts/capture_window.sh --pid <pid>` → `.build/shots/gui-<timestamp>-<state>.png`
   (screencapture is retried up to 3× because it can fail transiently while a window is created),
3. validates the screenshot with Pillow:
   - it must be a **window-only 2× retina capture**: the default 1340×860 window is 2680×1720 px,
     so the script requires 2000–3200 × 1300–2200 px, even dimensions, and a window aspect ratio
     (1.3–1.9) — this catches both crops and full-screen grabs;
   - the Settings window is checked separately as a ~840×498 px 2× capture;
   - content must be non-black; per-state thresholds: photo/split (English or Chinese) stddev ≥ 12,
     home-recents ≥ 8 plus actual bright thumbnail pixels in the content area, home-empty ≥ 3,
     batch states ≥ 6 plus row content in the queue area, Settings ≥ 5;
4. compares states that must differ (photo vs home-empty, split vs after, home-recents vs
   home-empty, batch-queued vs home, batch-done vs batch-queued) and every Chinese state against
   its English counterpart (including the runtime switch and the Settings window),
5. after the batch hook run, asserts ≥ 2 output files were actually written to the isolated batch
   source folder,
6. kills only the app it launched (by PID), so other instances are untouched.

Expected tail:

```text
================ gui test summary ================
  56 checks, 56 passed, 0 failed
  screenshots: .build/shots/gui-20261117-170318-*.png

PASS  all 56 GUI checks
```

Screenshots stay in `.build/shots/` (git-ignored) together with logs in
`.build/gui-test-logs/`. They are window-only retina captures (a 1340×860 window becomes
2680×1720 px; the minimum window becomes 2080×1416 px; the Settings window becomes 840×498 px). The English screenshots are additionally
spot-checked during the QA gate against the pre-localization build: photo/split/home-empty are
pixel-identical (mean difference 0.000), and the batch screens differ by <0.01 (version stamp).

**Requirements**

- Screen Recording permission for the terminal app (macOS prompts once the first time
  `screencapture` captures a window).
- A Python with Pillow for the pixel checks (`PIXBIRD_PYTHON=/path/to/python` overrides
  auto-detection; the bundled agent runtime is detected automatically on this machine).

### Window capture helper

`scripts/capture_window.sh` compiles `scripts/capture_window.swift` once into
`.build/tools/winid`, asks CoreGraphics for the on-screen window owned by a process, then calls
`screencapture -x -o -l <windowNumber> <output.png>`:

```bash
./scripts/capture_window.sh --list                        # list matching windows
./scripts/capture_window.sh .build/shots/empty.png        # wait up to 10 s for a window
./scripts/capture_window.sh shot.png --pid 1234 --wait 20 --settle 1.5
./scripts/capture_window.sh settings.png --pid 1234 --smallest   # Settings (second window)
./scripts/capture_window.sh shot.png --pid 1234 --max-width 700  # window narrower than 700 pt
```

`--pid` restricts the capture to one process (avoids grabbing a GUI instance left running by
another task), `--settle` waits after the window appears so animations/QA state are applied before
the shot, and `--smallest` picks the smallest normal window of that process — used to capture the
Settings window (420×249 pt) while the main window is also open.

---

## 4. Test assets (`scripts/make_test_assets.py`, `scripts/make_test_assets.sh`)

Source: `/System/Library/Desktop Pictures/.wallpapers/Sonoma Horizon/Sonoma Horizon.heic`
(3840×2160, a real photograph — the Sonoma Horizon wallpaper).

```bash
./scripts/make_test_assets.sh            # generate (skips if all five exist)
./scripts/make_test_assets.sh --force    # regenerate
./scripts/make_test_assets.sh --check    # dimensions only
```

Output in `test-assets/generated/` (git-ignored):

| File | Size | Purpose |
| --- | --- | --- |
| `daylight.jpg` | 3840×2160 | clean source photo (JPEG q92) |
| `highiso.jpg` | 3840×2160 | simulated ISO ~12800: gaussian luminance + chroma noise, stronger in shadows, detail kept |
| `lowlight.jpg` | 3840×2160 | ≈1.5 stops darker with heavy low-frequency chroma blotches |
| `detail-crop.jpg` | 1600×1200 | vineyard rows at 1:1 for denoise artefact inspection |
| `color-chart.png` | 1600×1200 | synthetic 24-patch colour chart + neutral grey ramp |

The generator uses Pillow. Without Pillow (or with `--stdlib`) it falls back to `sips` for
HEIC decode/encode plus the Python standard library for the pixel work — no third-party packages
are required on a bare developer machine, but the noisy variants are approximations in that mode.
If the system wallpaper is absent, pass another photo:
`python3 scripts/make_test_assets.py --source /path/photo.jpg`.

## 5. App icon

```bash
python3 scripts/make_icon.py     # rewrites Resources/AppIcon.icns + Resources/icon/AppIcon-1024.png
```

Draws the dark squircle + amber bird/lens mark at 4× for each size (16/32/64/128/256/512/1024)
and assembles the iconset with `iconutil`. Sizes ≤ 64 px use a simplified composition so the mark
reads at 16 px. The generated `.icns` and the 1024 px master are committed; the intermediate
iconset lands in `.build/icon/` (git-ignored).

---

## Regenerating the committed artifacts

```bash
# App icon: rewrites Resources/AppIcon.icns + Resources/icon/AppIcon-1024.png
python3 scripts/make_icon.py

# Test assets: rewrites test-assets/generated/ (git-ignored)
./scripts/make_test_assets.sh --force

# Release bundle with icon + version stamp (optional DMG)
./scripts/build_app.sh release [--dmg]
```

## Reproducing the full QA run

```bash
./scripts/verify.sh        # headless suite; also builds the release bundle
./scripts/test_gui.sh      # GUI suite; rebuilds the debug bundle
./scripts/build_app.sh release   # LAST: so dist/PixBird.app ends as the release 1.2 bundle
```

Useful environment variables:

| Variable | Effect |
| --- | --- |
| `PIXBIRD_PYTHON` | force the Python interpreter used for icon/asset generation and pixel checks |
| `PIXBIRD_UI_QA` | debug builds only: `preset:<id>`, `split`, `batch`, `batch:run`, `batch-run`, `settings`, `lang:zh-Hans`, `ai`, `home`, `zoom` |
| `PIXBIRD_QA_FILES` | debug builds only: colon-separated paths used by `PIXBIRD_UI_QA=batch`/`batch:run` |
| `PIXBIRD_STATE_DIR` | override the library state folder (default `~/Library/Application Support/PixBird`); tests point it at `.build/qa-state*` |
| `PIXBIRD_LANGUAGE` | force the interface language for one launch (`en` / `zh-Hans`); takes precedence over the saved `PixBird.language` and is not persisted |

## Troubleshooting

| Symptom | Fix |
| --- | --- |
| `swift build` fails with missing SwiftUI macros | use `./scripts/build.sh` / `./scripts/build_app.sh`; they force the Xcode toolchain |
| transient compile errors while other work is in progress | retry in a minute; verify.sh reports the build log path |
| `screencapture` produces an empty/black image | grant Screen Recording permission to the terminal app, then retry (the script already retries transient failures 3×) |
| GUI test grabs the wrong window | `test_gui.sh` captures only the window of the PID it launched; if a stale instance is in the way, quit it manually |
| `batch running state` is `SKIP` | the debug build has no `PIXBIRD_UI_QA=batch-run` hook — a skip, not a failure; rebuild with the current batch UI |
| `chinese gui states` is `SKIP` | the built binary has no `zh-Hans` support — rebuild the debug bundle from the current sources |
| macOS "reopen windows?" dialog appears | a previous run was killed abnormally; `test_gui.sh` sets `ApplePersistenceIgnoreState` during the run (and restore it afterwards), so this should not happen — if it persists, quit the stale instance manually |
| English screenshots look Chinese (or vice versa) | the host system language is Chinese, so states must be captured with an explicit `PIXBIRD_LANGUAGE`; the scripts do that, so check a stale process or a modified env |
| `runtime switch persists PixBird.language` fails | the `lang:` hook did not call `setLanguage`, or `cfprefsd` had not flushed yet; re-run, and check `defaults read com.pixbird.app PixBird.language` (the script restores the previous value afterwards) |
| `ai denoise gui states` is `SKIP` | `NeuralDenoiser.mlmodelc` is not in the app bundle (debug build without the resource) — rebuild; model availability is also shown in the editor as "AI unavailable" |
| `ai max gui states` is `SKIP` | `NeuralDenoiserMax.mlmodelc` missing from the bundle or the `ai:clean:max` debug hook not present — rebuild with the current sources |
| `standard and max models differ` / `max output differs from standard` | the Max model was replaced by a copy of the standard model (placeholder); re-export/copy the trained Max model |
| `real RAW ...` checks are `SKIP` | no `.ARW/.ORF/.DNG` sample under `.build/raw/samples` — expected on a clean checkout; download CC0 samples (see TRAINING.md) to run them |
| `real RAW ...` checks fail on colour/noise | decoder NR bypass or AI tone handling regressed on real RAW; inspect `.build/verify-logs/raw-*.log` and the sample exports |
| AI screenshot shows "Rendering preview…"/"AI denoising…" | first AI render had not finished; increase the settle time in `test_gui.sh` or use a faster/final model |
| `ai min-size window capture` fails | window state restoration was suppressed or the frame preference was overwritten; the helper stops the app before writing `NSWindow Frame main` and restores both preferences afterwards |
| `no Python with Pillow` | `PIXBIRD_PYTHON=/path/to/python3` (one where `import PIL` works) |
| every export is 2400 px wide | `--max` was passed to a *preview*; check the CLI flags — exports are always full resolution |
| disk fills up | `dist/verify/` holds ~500 MB of test exports; it is deleted at the start of every `verify.sh` run |
