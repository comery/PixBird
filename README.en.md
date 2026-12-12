# PixBird

![PixBird icon](Resources/icon/AppIcon-1024.png)

**A local RAW noise-reduction and colour editor for high-ISO photographs.** Current version **1.5**: AI denoise now has **three quality levels (Standard / Max detail / Pro)**, adding an **AI Pro** option based on the mature NAFNet-SIDD real-noise model that fixes over-smoothed fur/feather detail on real wildlife photos (now the default). **English / 简体中文** interface.

Open a photo → pull the denoise sliders where they belong → pick a preset → export. You can also pick up where you left off from the photo library home page, or queue a whole batch. Everything runs on the GPU of your Mac: nothing is uploaded, no account, no subscription.

PixBird is a native macOS photo editor focused on two things: **cleaning up noise in high-ISO shots** and **getting colour right with a small, well-behaved set of sliders and presets** — plus a restrained photo library home page and a batch workflow so a whole folder is one run, not a chore. It is not a compositor, not an album manager, and not a Lightroom clone.

> 中文说明（主文档）：[README.md](README.md)

---

## Features

### Noise reduction
- Three modes: **Off / Fast / AI** (segmented control at the top of the Denoise panel).
- **Fast**: independent luminance and chroma noise reduction plus a detail-preservation slider; a custom edge-preserving (bilateral-style) denoiser — luminance is range-weighted so real edges keep their contrast, chroma is smoothed over a wider support to kill colour blotches without bleeding colour across tonal edges. Uses Metal kernels compiled at runtime, falling back to Core Image filters.
- **AI (new)**: a bundled ~**43k-parameter** residual CNN (Core ML, 512×512 tiles with feathered blending) handles luminance and colour noise in one pass, after demosaic and before white balance/tone/colour.
  - **Three quality levels (selected inside AI mode; default is Pro since 1.5)**:
    - **Standard**: the compact 1.3 network (~43k parameters) — fastest and smoothest, good for ordinary high-ISO photos.
    - **Max detail**: a larger self-trained network (~119k parameters) calibrated on real-camera RAW noise (CC0 samples from raw.pixls.us; validation PSNR ≈ 31.5 dB); keeps more detail, may retain a little grain on clean photos.
    - **Pro (new)**: bundled **NAFNet-SIDD width32** (MIT, CVPR 2022, ~**29M parameters**, **56 MB** Core ML fp16), trained on the SIDD real-noise dataset — a **general real-world sRGB denoiser**. It is slower but preserves fur/feather/antler detail on real wildlife photos much better than the compact models, which over-smooth that detail. The engine applies light tone matching plus a restrained micro-contrast sharpen to restore fur texture. **It is not a bird/wildlife-specific model** (no mature open animal denoiser exists), and as a general SIDD model it only approximates some camera noise profiles.
  - **RAW-aware**: in AI mode the RAW decoder **no longer** maps the fast NR/detail/sharpness settings into `CIRAWFilter`, so the network sees an un-pre-denoised demosaiced image (decoding/white balance still come from the system RAW decoder). Fast mode behaviour is unchanged; the Pro model benefits from this too.
  - **Still post-demosaic AI, not joint demosaic+denoise**: macOS does not expose RAW Bayer data to third-party apps; joint demosaic+denoise is **not implemented** (including for Pro). The LibRaw + Bayer-domain plan is in **[docs/RAW_ROADMAP.md](docs/RAW_ROADMAP.md)**.
  - **Fallback**: Pro unavailable → Max → Standard. All models ship inside the app (app size grows to ~61 MB); inference is fully on-device.
  - The **AI strength** slider blends between the original and the network output (0 = no effect, 100 = full network output).
  - The first AI render loads the model and runs inference (a few seconds); the result is cached per document + rendered extent, so dragging exposure/colour/strength afterwards just re-blends in milliseconds instead of re-running the network.
  - Exports run inference over the full-resolution image in tiles, so **large 45 MP exports are noticeably slower than Fast**; batch runs behave the same way.
  - After the network there is a **light in-engine cleanup pass** (a small amount of luminance + colour cleanup scaling with AI strength): the model is trained on a slightly different noise distribution than extreme synthetic high-ISO images, so this removes residual colour speckle/grain. It is part of AI mode and **not used by Fast mode**.
  - The model is **fully local**: inference runs on this Mac's Neural Engine/GPU, nothing is uploaded.
  - If the model is missing or fails to load, PixBird **falls back to Fast** (and tells you AI is unavailable) instead of failing the render.

### Light and colour
- **7 built-in presets**: Neutral, Clean, Punchy, Portrait, Landscape, Film, Mono.
- **Light**: Exposure, Contrast, Highlights, Shadows, Whites, Blacks, Clarity.
- **Colour**: Temp, Tint, Vibrance, Saturation, and a black & white toggle.
- **Detail**: output sharpening Amount and Radius.
- Deliberate processing order: denoise → white balance → single smooth tone curve → vibrance/saturation → clarity → monochrome → output sharpening last.

### Viewing and comparing
- **Before / Split / After** compare modes (Before shows the unedited original); the split divider is draggable.
- RGB + luminance histogram with shadow/highlight clipping percentages.
- Canvas zoom and pan: trackpad pinch, drag, double-click to toggle fit ↔ 2× (as implemented in the current UI; zoom up to 400% relative to fit).

### Photo library (home page)
- With no photo open, the main window is the "Recent Photos" library: photos you opened or exported, grouped by **Today / Yesterday / Previous 7 Days / Previous 30 Days / month**.
- Every card shows a thumbnail, filename, folder, dimensions and RAW/RGB chip; exported files get an **EXPORTED** badge, moved/deleted originals get a **MISSING** warning.
- Click a card to reopen it in the editor; right-click for Open / Show in Finder / Remove from Library; the footer can clear the whole library.
- Open Photos… (⇧⌘O) with a multi-selection, or drop files anywhere on the window: **one file → editor, several → batch queue**.
- The index and thumbnails persist on this Mac (see "Where the library is stored"), so the grid is there after a relaunch.

### Culling (before batch)
- Open the culling desk from the library's "Cull…" button or overflow menu, then import a folder (first level; JPEG/HEIC/TIFF/PNG and common RAW formats).
- Large preview plus a filmstrip; use ← / → or Space to browse.
- The camera autofocus point is read automatically (Sony MakerNote FocusLocation/FocusFrameSize) and drawn as a camera-like focus box; **F** jumps to it (2.5× centred), **Esc** fits the frame again. Photos without AF metadata fall back to Vision subject detection.
- **P** marks Pass, **X** marks Fail, **U** clears; filter by All / Pass / Fail.
- Pass/Fail marks are stored per file path on this Mac; the focus box is re-detected from camera metadata or subject detection. "Send Pass to Batch" queues only the passing photos.

### Batch processing
- Reach it with ⌘B or the Batch Process button: add photos with Add Photos…, by dropping them on the window, or by launching the app with several file paths.
- One shared setting applies to the whole batch: preset, output format (JPEG/PNG/TIFF/HEIF), quality, destination folder, filename suffix and whether to overwrite existing files.
- Files are processed one at a time (sequentially, to keep RAW decode memory bounded), with a progress strip and Cancel; one unreadable/corrupt file does not abort the batch.
- Output naming: `<original name><suffix>.<ext>` (default suffix `-PixBird`). If a file with that name already exists and Overwrite is off, a numbered copy is written (`… 2.jpg`, `… 3.jpg`). Illegal characters in the suffix (`/`, `:` …) are sanitised, outputs can never escape the destination folder, and source files are never overwritten.
- When the run finishes you get an "N / M exported" summary and a Show in Finder action.
- The editor's current look can be carried straight into a batch with **⇧⌘B (Batch Apply Current Look…)**.

### Interface language (English / 简体中文)
- **First launch follows the system language**: a Chinese macOS starts in Simplified Chinese, anything else starts in English. Change it any time in **Settings (⌘,) → Interface Language** or the **View → Interface Language** menu.
- **Switching is immediate** — no restart: the current window, menus, error messages and batch progress/summary all switch at once.
- The choice is persisted in `PixBird.language`; automation/tests can force a language with the `PIXBIRD_LANGUAGE=en|zh-Hans` environment variable (it takes precedence and is not persisted).
- Technical strings stay as-is: file names, folder paths, RAW / RGB / JPEG / HEIC / TIFF / PNG / JPG, percentages and dimensions, the `-PixBird` suffix, camera EXIF strings. CLI output remains English.
- System menu-bar items and the Settings window title (“PixBird Settings”) come from macOS and stay English — a known boundary of this lightweight localization layer.

### Open and export
- The app opens on the photo library; drag & drop, ⌘O or the Open button takes you into the editor. JPEG, HEIC, TIFF and PNG.
- ⇧⌘O (Open Photos…) opens a multi-selection: one file goes to the editor, several go to the batch queue.
- RAW files decode through macOS `CIRAWFilter` (supported cameras depend on the system RAW decoder).
- Full-resolution export to **JPEG / PNG / TIFF / HEIF**, sRGB, adjustable quality (JPEG/HEIF).
- Export is pixels-only: orientation is baked in and **EXIF / camera metadata is not written**.
- Opening and exporting both record the file in the photo library.
- Native dark UI — no Electron, no web view.

### Headless CLI
- `--selftest` verifies the imaging pipeline (preview, denoise, detail retention, histogram, slider extremes, export).
- Single-photo export: `PixBird <photo> --export <out> --preset clean --format jpeg --quality 0.92`.
- Batch export: `PixBird --batch <output-dir> <photo...> [--preset clean] [--suffix -PixBird] [--overwrite]` — same naming, collision-numbering and suffix-sanitising rules as the batch GUI.
- The CLI and the GUI share the exact same renderer, which makes regression testing meaningful.

### Privacy
- Everything (including AI denoise) happens on your Mac. No network access, no uploads. The AI model ships inside the app and inference runs on the local Neural Engine/GPU.

---

## Requirements

| | |
| --- | --- |
| OS | macOS 14 Sonoma or newer |
| CPU | This build targets Apple Silicon (arm64); Intel may work through Core Image fallbacks but is **not verified on Intel hardware** |
| Building from source | Full **Xcode** install (SwiftUI macros do not build with Command Line Tools only) |
| Disk | app is ~61 MB (incl. the 56 MB Pro model); build cache separate |

---

## Build

```bash
# Release app bundle: dist/PixBird.app (icon, Info.plist, ad-hoc signature)
./scripts/build_app.sh

# Debug executable only, for selftest / CLI work
./scripts/build.sh            # → .build/out/Products/Debug/PixBird
```

Optional:

```bash
./scripts/build_app.sh debug      # debug build, exposes the PIXBIRD_UI_QA test hook
./scripts/build_app.sh --dmg      # also try to produce dist/PixBird-<version>.dmg
./scripts/build_app.sh --no-icon  # skip the icon
```

The script lints `Resources/Info.plist` (`plutil -lint`), copies the binary and `AppIcon.icns`, writes a version stamp (version comes from Info.plist, currently **1.2**; build time/config in `Contents/Resources/BuildInfo.txt`), then ad-hoc signs and verifies the bundle.

---

## Run

```bash
open dist/PixBird.app
```

or launch with a photo:

```bash
./scripts/run_app.sh                                    # photo library (empty)
./scripts/run_app.sh test-assets/generated/highiso.jpg  # open a test photo
./scripts/run_app.sh photo.jpg --shot .build/shots/open.png   # launch + window-only screenshot
```

### First launch (Gatekeeper)

- On the Mac that built it, `open dist/PixBird.app` works; the local ad-hoc signature is enough.
- If you move the app to another Mac, or quarantine it, macOS will block it: **right-click → Open**, or
  ```bash
  xattr -dr com.apple.quarantine dist/PixBird.app
  ```
- This is a locally built app: **no Developer ID signature, no notarization**, not an App Store build.
- To "install" it, drag `dist/PixBird.app` into `/Applications` yourself (the build scripts deliberately do not write to system folders).

---

## Usage

### Photo library (home page)

1. Launch PixBird: with no photo open you land on the library, with recent opens/exports grouped by date.
2. Click a card to reopen it; right-click for Open / Show in Finder / Remove from Library; the footer's Clear Library removes everything (and its thumbnails).
3. Open Photos… (⇧⌘O) with several files: one goes to the editor, several go to the batch queue.
4. Dropping one file on the window opens the editor; dropping several opens the batch queue.
5. ⌘W (close photo) or Photo Library (⌘L) returns to the grid.

### Editing

1. **Open** a photo with drag & drop, ⌘O, or by clicking a card in the library.
2. **Pick a preset** in the adjustment rail. A photo opens at **Neutral (a true identity edit — the preview is the original pixels)**; Clean suits high-ISO files, Mono goes straight to black & white. Reset also returns to identity.
3. **Pick a denoise mode**: **Off / Fast / AI** at the top of the Denoise panel. AI mode shows an **AI strength** slider (default 80); the first switch waits for the model (the canvas shows an "AI denoising…" notice), and subsequent slider moves reuse the cached result.
4. **Adjust** the Denoise / Light / Colour / Detail groups; double-click a slider to reset it (hold ⌥ for fine control).
5. **Compare** with Before / Split / After — drag the split divider to inspect noise reduction at the same spot.
6. **Export** with ⌘E or Export…, choose format and quality, save. The default name is `<name>-PixBird.<ext>` and the file is revealed in Finder when done.

### Interface language

1. Open **Settings (⌘,) → Interface Language**, or use the **View → Interface Language** menu, and pick English / 简体中文; it applies immediately.
2. The first launch follows the macOS system language; afterwards your choice is remembered (`PixBird.language`).
3. To launch temporarily in one language (e.g. for screenshots): `PIXBIRD_LANGUAGE=zh-Hans open dist/PixBird.app`.

### Batch processing

1. ⌘B (or Batch Process on the home page); add photos with Add Photos…, by dropping them, or by launching with several file paths.
2. The right-hand settings apply to the whole queue: preset, format, quality, destination (default Next to Originals), filename suffix and Overwrite existing files.
3. Start Batch processes one file at a time with a progress strip; Cancel at any point (outputs already written are kept).
4. When it finishes, read the summary ("3 of 3 exported") and use Show in Finder; failed rows stay in the queue with their error, and Remove Finished clears them.

### Keyboard shortcuts

| Shortcut | Action |
| --- | --- |
| ⌘O | Open photo |
| ⇧⌘O | Open photos (1 → editor, several → batch) |
| ⌘, | Settings (interface language) |
| ⌘B | Batch Process |
| ⇧⌘B | Batch Apply Current Look |
| ⌘L | Photo Library |
| ⌘1 | Editor |
| ⌘E | Export photo |
| ⌘W | Close photo (back to library) |
| ⇧⌘R | Reset all adjustments |
| ⌥⌘B | Toggle black & white |
| ⌘+ / ⌘− | Zoom in / out |
| ⌘0 | Fit to window |
| Double-click canvas | Toggle fit ↔ 2× |

---

## CLI reference

Two equivalent entry points:

```bash
dist/PixBird.app/Contents/MacOS/PixBird
.build/out/Products/Debug/PixBird
```

```text
PixBird <photo> [photo...]              Open a photo, or several on the batch screen (GUI)
PixBird --open <photo>                  Explicit form
PixBird <photo> --export <out> [opts]   Render and export without the GUI, then exit
PixBird --batch <dir> <photo...> [opts] Batch render and export without the GUI, then exit
PixBird --selftest                      Run the imaging self test, then exit
PixBird --help                          Show help
```

### Batch export options

| Option | Values | Default | Description |
| --- | --- | --- | --- |
| `--preset <id>` | `neutral` `clean` `punchy` `portrait` `landscape` `film` `mono` | single `neutral` / batch `clean` | Built-in preset |
| `--format <fmt>` | `jpeg` `png` `tiff` `heif` | single: from `--export` extension / batch: `jpeg` | Export format |
| `--quality <0..1>` | 0–1 | `0.92` | JPEG / HEIF quality |
| `--max <px>` | pixels | `2400` | Interactive preview longest edge (**never changes export size**; ignored by `--batch`) |
| `--denoise <mode>` | `fast` `neural` | from the preset (default `fast`) | Denoise engine: fast bilateral or the AI network |
| `--neural-strength <0..100>` | 0–100 | `80` | AI denoise strength (blend between original and network output) |
| `--neural-quality <q>` | `standard` `max` `pro` | `pro` | AI model: standard / max detail / pro (falls back pro → max → standard when unavailable) |
| `--no-denoise` | — | — | Disable noise reduction |
| `--nr <0..100>` | 0–100 | preset value | Override luminance noise reduction |
| `--chroma <0..100>` | 0–100 | preset value | Override chroma noise reduction |
| `--detail <0..100>` | 0–100 | preset value | Override detail preservation |
| `--sharpen <0..100>` | 0–100 | preset value | Override output sharpening |
| `--suffix <text>` | text | `-PixBird` | Batch output filename suffix (illegal characters such as `/` and `:` are sanitised) |
| `--overwrite` | — | — | Replace existing outputs instead of numbering them |

### Examples

```bash
BIN=dist/PixBird.app/Contents/MacOS/PixBird

$BIN --selftest
$BIN test-assets/generated/highiso.jpg --export ~/Desktop/highiso-clean.jpg --preset clean
$BIN test-assets/generated/daylight.jpg --export ~/Desktop/daylight.heic --format heif --quality 0.8

# Denoise on/off comparison
$BIN test-assets/generated/highiso.jpg --export /tmp/with-denoise.jpg --preset clean
$BIN test-assets/generated/highiso.jpg --export /tmp/no-denoise.jpg --preset clean --no-denoise

# No preset: drive the noise/sharpen values directly (no other adjustments)
$BIN test-assets/generated/highiso.jpg --export /tmp/nr-only.jpg \
  --nr 80 --chroma 80 --detail 55 --sharpen 15

# AI denoise (on-device Core ML), strength 80, full-resolution export
$BIN test-assets/generated/highiso.jpg --export /tmp/highiso-ai.jpg \
  --preset clean --denoise neural --neural-strength 80

# AI max detail (real-camera noise calibration, slower, keeps more detail)
$BIN test-assets/generated/highiso.jpg --export /tmp/highiso-ai-max.jpg \
  --preset clean --denoise neural --neural-quality max --neural-strength 80

# AI Pro (NAFNet-SIDD, default quality; better fur/feather detail on real wildlife RAWs, slower export)
$BIN /path/to/DSC09286.ARW --export /tmp/wildlife-pro.jpg \
  --preset clean --denoise neural --neural-quality pro --neural-strength 80

# RAW works in AI mode too; in AI mode the decoder no longer pre-denoises
$BIN /path/to/photo.ARW --export /tmp/raw-ai.jpg \
  --preset clean --denoise neural --neural-quality max

# Compare AI / Fast / Off
$BIN test-assets/generated/highiso.jpg --export /tmp/highiso-ai.jpg  --preset clean --denoise neural
$BIN test-assets/generated/highiso.jpg --export /tmp/highiso-fast.jpg --preset clean --denoise fast
$BIN test-assets/generated/highiso.jpg --export /tmp/highiso-off.jpg  --preset clean --no-denoise

# Batch export into one folder: default Clean preset, JPEG, -PixBird suffix
$BIN --batch /tmp/batch-out test-assets/generated/daylight.jpg \
  test-assets/generated/highiso.jpg test-assets/generated/lowlight.jpg --preset clean
# → /tmp/batch-out/daylight-PixBird.jpg …

# Existing names without --overwrite are numbered ("-PixBird 2.jpg"); with --overwrite
# they are replaced. Illegal suffix characters are sanitised:
$BIN --batch /tmp/batch-out test-assets/generated/daylight.jpg --suffix '/bad:name'
# → /tmp/batch-out/daylightbadname.jpg

# Batch PNG
$BIN --batch /tmp/batch-out test-assets/generated/*.jpg --format png

# Batch HEIF at quality 0.8
$BIN --batch /tmp/batch-out test-assets/generated/*.jpg --format heif --quality 0.8
```

Exit codes: `0` success; `1` failure (missing file, unsupported format, render/write error) with a message on stderr. `--batch` also returns `1` when any file fails or the run is cancelled. Missing/unreadable inputs are isolated per file: that file is reported as failed (e.g. `FAIL missing.jpg: "missing.jpg" could not be found.`), the rest of the queue is still exported, and the summary prints `exported N / failed M` before exiting `1`.

---

## Architecture

```text
Sources/PixBird/
├── App/
│   ├── PixBirdApp.swift        entry point, menus/shortcuts (GUI vs headless CLI)
│   ├── CLI.swift               argument parsing, --selftest, single export, --batch, --help
│   ├── AppState.swift          route (library/editor/batch), editor state, recents, export, drops
│   ├── AppPaths.swift          Application Support paths + the PIXBIRD_STATE_DIR override
│   ├── Localization.swift      AppLanguage (en/zh-Hans), L.t/L.f, CoreStrings table, preset names
│   ├── RecentStore.swift       library index: persistence, date grouping, thumbnails, removal
│   ├── ThumbnailCache.swift    persisted library thumbnails + batch queue thumbnails
│   ├── BatchModel.swift        batch queue state: progress, cancel, summary, settings persistence
│   ├── Environment.swift       shared AppState singleton
│   └── Diagnostics.swift       synthetic high-ISO fixture + 13-check self test (9 imaging + 4 AI checks)
├── Resources/
│   ├── NeuralDenoiser.mlmodelc    standard Core ML model (mlprogram, ~43k parameters)
│   ├── NeuralDenoiserMax.mlmodelc larger AI max model (real-camera noise calibrated)
│   └── NeuralDenoiserPro.mlmodelc Pro NAFNet-SIDD model (56 MB, MIT; see docs/THIRD_PARTY.md)
├── Core/
│   ├── Adjustments.swift       serialisable edit state, 7 presets, compare modes, export formats
│   ├── BatchSettings.swift     batch output settings (preset/format/quality/destination/suffix/overwrite)
│   ├── BatchProcessor.swift    UI-free sequential batch rendering, collisions, error isolation, cancel
│   ├── NeuralDenoiser.swift    on-device Core ML denoise: standard + max + pro models, 512 px tiled inference, load/fallback
│   ├── NeuralDenoiseCache.swift LRU cache of network results (per document + extent, memory bounded)
│   ├── PhotoDocument.swift     metadata, orientation, preview base (≤2200 px), lazy full decode, RAW
│   ├── RAWSupport.swift        CIRAWFilter: cached preview decode + full-resolution decode
│   ├── ProcessingEngine.swift  render orchestration: preview / export / histogram
│   ├── ImagePipeline.swift     creative stage order: denoise → WB → tone curve → colour → clarity → mono → sharpen
│   ├── ToneCurveBuilder.swift  single CIColorCurves LUT instead of stacked filters
│   ├── DenoiseFilter.swift     runtime-compiled Metal kernels (bilateral / clarity / sharpen) + CI fallback
│   └── HistogramData.swift     RGB + luminance histogram data
└── UI/
    ├── ContentView.swift       route: library / batch / editor; global drop, errors, QA hook
    ├── Theme.swift             dark design tokens
    ├── Library/                HomeView, LibraryHeader, RecentSection, HomeCard, LibraryEmptyState, LibraryFooter (+ LibraryStrings table)
    ├── Batch/                  BatchView, BatchQueueRow, BatchSettingsPanel, BatchRunFooter, BatchEmptyState (+ BatchStrings table)
    ├── Settings/               SettingsView (⌘, interface language)
    ├── Components/             TopBar, CanvasView, EmptyStateView, ExportSheet, HistogramView, PBSliderRow, AIMaxQualityRow
    ├── Panels/                 AdjustmentRail, PresetGrid (+ the top-level EditorStrings table)
```

Key points:

- **One renderer**: preview and final export both go through `ProcessingEngine` → `ImagePipeline`; only the input resolution differs. The batch GUI and `--batch` share `BatchProcessor`.
- **Preview** uses a preview base image (non-RAW ≤2200 px) and renders at ≤2400 px; RAW uses the cached `CIRAWFilter` preview.
- **Export** decodes the full-resolution image and runs the same pipeline, so what you see is what you get.
- **Working space** is sRGB, 8-bit RGBA in and out; filters are evaluated in the sRGB-encoded domain, which is the right domain for perceptual noise thresholds and sharpening.
- **RAW**: `CIRAWFilter` decodes; white balance / noise reduction / sharpening are mapped into the decoder when supported to avoid double processing.
- **AI denoise**: AI runs **after demosaic and before white balance/tone/colour** — it is a post-demosaic denoiser, not DxO-style joint demosaic+denoise (platform limit + LibRaw plan: [docs/RAW_ROADMAP.md](docs/RAW_ROADMAP.md)). `NeuralDenoiser` loads the **standard** and **AI max** Core ML models independently (per-model availability, selected by `--neural-quality` / the UI switch; Max falls back to standard when unavailable), reads the 512×512 tile size from the model description, renders tiles with feathered weights (only one row-band of accumulators, bounded memory for full-resolution exports), and the result cache is keyed by document + extent + model identity. **RAW-aware**: in AI mode `RAWSupport` no longer maps the fast NR/detail/sharpness amounts into `CIRAWFilter`, so the network sees the decoder's un-pre-denoised demosaiced image (Fast mode keeps the old behaviour). After the network a light `colourCleanup` pass (small luminance + colour cleanup scaled by AI strength) removes residual speckle; it is part of AI mode and is not used by Fast mode. `NeuralDenoiser` reads the tile size from the Core ML model description (512×512, 48 px overlap), renders tiles with feathered weights and keeps only one row-band of float accumulators (bounded memory even for full-resolution exports). `NeuralDenoiseCache` keys results by document + rendered extent, so tone/colour/strength moves re-blend instead of re-running the network; `prepare(for:)` purges it when a different photo opens. Missing/failing model → automatic fallback to the fast denoiser.
- **Library and batch**: `RecentStore` keeps the index (`library.json`) and thumbnails under Application Support; `BatchProcessor` processes one file at a time and releases decode caches between files, so a long RAW batch keeps a bounded memory footprint.
- **Localization**: `Core/Localization.swift` provides a dependency-free `L.t(key)` / `L.f(key, args…)` (String(format:) with the active locale) plus four per-domain tables (Core / Library / Batch / Editor). `AppState.language` is `@Published`; switching updates `L` and re-renders the views, so no restart is needed. A missing translation falls back to the key itself (visible in QA, never a crash). Date groups, preset names/summaries, batch summaries/errors, panels, menus and Settings are localized; file names, paths and technical format names stay literal.

### Where the library is stored

- Default folder: `~/Library/Application Support/PixBird/`
  - `library.json` — recent opens/exports (max 150 entries; path, filename, dimensions, RAW flag, open count, last-open/last-export time, thumbnail name).
  - `thumbnails/thumb-<hash>.jpg` — library thumbnails (~520 px longest edge, JPEG).
- `PIXBIRD_STATE_DIR` redirects all of it; the automated tests point it at `.build/qa-state` so they never read or write the real user library.
- The library only records opens/exports: no sidecar files, no adjustment history.

---

## Performance

Measured on an Apple Silicon Mac (M5, 10 cores, 32 GB):

| Scenario (Apple M5, final build) | Measured |
| --- | --- |
| `--selftest`, all 17 checks (release build, loads all 3 AI models) | ≈ 4.6–5.2 s |
| Neutral JPEG export (no GPU kernels) | ≈ 0.15–0.2 s |
| Clean-preset JPEG export (denoise + sharpen, fresh process incl. first Metal kernel compile) | ≈ 0.6–0.7 s |
| Clean-preset PNG / TIFF / HEIF export | ≈ 0.6–0.8 s |
| Headless batch, 3 × 3840×2160 JPEG (Clean, one process) | ≈ 0.9 s |
| Headless batch, 8 × 3840×2160 JPEG (Clean) | ≈ 1.8 s |
| Headless batch, 8 × 3840×2160 JPEG (Neutral) | ≈ 1.1 s |
| AI denoise full-resolution export (standard model, 1 × 3840×2160 JPEG, Clean, release build) | ≈ 0.9 s |
| AI max full-resolution export (8.3 MP JPEG, release build) | ≈ 1.0 s (debug ≈ 1.2 s) |
| AI max full-resolution export (32.7 MP RAW → JPEG, release build) | ≈ 2.8 s |
| AI Pro full-resolution export (8.3 MP JPEG, release build) | ≈ 5.6 s |
| AI Pro full-resolution export (32.7 MP RAW → JPEG, release build) | ≈ 15.5 s |
| First AI Pro preview (model load + first frame; later slider moves hit the cache) | < ~1 s |
| AI denoise batch export, 2 × 3840×2160 JPEG (release build) | ≈ 1.1 s |
| AI denoise preview-scale inference (1600 px, release build) | ≈ 0.07–0.1 s |
| First AI render (model load + first frame, release build) | ≈ 0.3–0.5 s (slider moves afterwards re-blend from cache in ms) |
| AI denoise full-resolution export (debug build, used by the test suite) | ≈ 0.9–1.1 s |
| First denoise frame inside the self test (includes Metal kernel compile) | ≈ 0.3 s |
| Neutral preview inside the self test | ≈ 8 ms |

Previews are debounced (40 ms) and rendered off the main thread; the histogram is computed on a 640 px thumbnail.

---

## Verification

```bash
# Imaging self test (17 checks, incl. standard/max/pro AI denoise)
dist/PixBird.app/Contents/MacOS/PixBird --selftest

# Headless suite (134 checks): build, 3 photos × 4 formats × 3 presets, batch CLI matrix
# (naming/collisions/overwrite/suffix/format options/missing input), library persistence
# (PIXBIRD_STATE_DIR), localization completeness (undefined/duplicate/empty keys, zh CJK coverage)
# plus PIXBIRD_LANGUAGE launch smokes, AI denoise (standard + max + pro model
# artifacts/distinctness, neural export quality vs fast/off, max over-smoothing guard, pro
# contract/quality/seams/fallback, CLI fallback, batch neural/pro), a real RAW smoke test when CC0
# samples exist under .build/raw/samples (ARW/ORF × off/fast/neural/max/pro, SKIPped when absent),
# CLI contract, app bundle structure/signature. Non-zero exit on failure.
./scripts/verify.sh

# GUI smoke test (74 checks): launches the real app, captures only the PixBird window, and checks
# pixels in the photo / split / empty library / populated library / batch-queued / batch-completed
# states plus Chinese editor / library / batch states, the Settings window, a runtime language
# switch, and the AI denoise editor with all three quality levels (Standard/Max/Pro, en/zh +
# minimum window); English screenshots are checked to be unchanged.
./scripts/test_gui.sh
```

Test assets are generated by `scripts/make_test_assets.py` from the local Sonoma Horizon wallpaper (clean photo, simulated ISO 12800, low light, 1:1 detail crop, 24-patch colour chart) into `test-assets/generated/` (git-ignored; generators are committed).

Full details: **[docs/TESTING.md](docs/TESTING.md)**; how the AI models were trained/calibrated, reproduced and where their limits are: **[docs/TRAINING.md](docs/TRAINING.md)**; third-party model licence/provenance: **[docs/THIRD_PARTY.md](docs/THIRD_PARTY.md)**; the RAW-domain (joint demosaic) platform limit and LibRaw plan: **[docs/RAW_ROADMAP.md](docs/RAW_ROADMAP.md)** (not implemented yet).

---

## Limitations

Not in the current version:

- ❌ Crop, rotate, lens correction, perspective correction, spot removal
- ❌ No per-file batch settings: one shared setting for the whole queue, and no pause/resume (cancel only)
- ❌ AI denoise is still **not DxO DeepPRIME**: Standard/Max are small self-trained networks; Pro is a mature NAFNet-SIDD but a **general SIDD real-world model, not a bird/wildlife-specific model**, and may not match DeepPRIME/DeepPRIME XD on extreme high-ISO RAWs
- ❌ Pro is trained on SIDD (largely smartphone real noise): other cameras' noise differs; it is better for fur/feather detail but not guaranteed better on every camera/ISO
- ❌ Pro grows the app to ~61 MB (+56 MB model) and full-resolution exports are clearly slower (32.7 MP RAW takes ~10–20 s); Standard remains the fast option
- ❌ AI denoise is a **post-demosaic** denoiser (Core Image decodes RAW first, then the network runs); **no joint demosaic+denoise** — macOS does not expose RAW Bayer data; see docs/RAW_ROADMAP.md for the planned LibRaw + Bayer-domain approach (not implemented)
- ❌ AI mode exposes a single strength slider (no separate luminance/chroma sliders); **AI max is slower than the standard model**, and 45 MP full-resolution exports are noticeably slower than Fast
- ❌ The CC0 RAW samples used for noise calibration (raw.pixls.us; Sony A7V / Olympus E-P5 etc.) are large and **not distributed with the repo** — they are only used for training/calibration and local verification
- ❌ Batch runs sequentially (no parallel rendering) and does not open the output when it finishes
- ❌ Sidecar files, edit history, undo/redo stack (`Adjustments` is serialisable but not persisted)
- ❌ Albums / stacks: the library is a flat list of recent opens/exports, it does not scan folders
- ❌ The library does not discover moved/deleted files: entries show MISSING until you remove them
- ❌ Wide-gamut / 16-bit / custom ICC export (sRGB 8-bit only)
- ❌ EXIF / camera metadata preservation: exported files carry no original EXIF (aperture, shutter, ISO, lens); orientation is baked into pixels
- ❌ True full-resolution pixel-level inspection: interactive preview is limited to ≈2400 px; the on-screen “100%” is relative to fit, not pixel 1:1. **Exports are still full resolution.**
- ❌ Lens profiles, in-camera denoise metadata editing, HDR merging
- ❌ Auto-update, notarization, Developer ID signing (local ad-hoc builds)
- ❌ Only English / 简体中文 interfaces; the macOS menu bar and the Settings window title stay English

Also:

- RAW support depends entirely on the macOS RAW decoder; supported files differ per OS version and camera. Automated tests do not include a real RAW sample.
- Metal kernels require dynamic-library support; without it PixBird falls back to Core Image (not measured on Intel Macs).
- One window: the editor holds one photo at a time; opening several from Finder routes to batch processing. Reopening the same photo reuses the window (⌘W closes it and returns to the library).
- In Chinese, file names, folder paths, camera EXIF strings, technical format names (RAW/JPEG/HEIC/…) and numbers stay literal; CLI output is always English.
- The Settings window title (“PixBird Settings”) is generated by macOS from the app name and is not localized.

---

## Roadmap

- Crop / rotate / lens correction
- Sidecar files + edit history / undo-redo
- Larger/better-trained AI denoise models (same mlprogram contract)
- RAW joint demosaic+denoise (LibRaw + Bayer-domain model, see docs/RAW_ROADMAP.md; not implemented)
- Per-file batch settings, pause/resume and parallel batch rendering
- Full-resolution inspection (on-demand tiled decoding)
- Wide-gamut and 16-bit export
- RAW decode options
- More interface languages (currently English / 简体中文)
- Signing / notarization / auto-update, if this ever ships

---

## Layout

```text
PixBird/
├── Package.swift
├── Resources/            # Info.plist, AppIcon.icns, icon source sizes
├── Sources/PixBird/      # App / Core / UI
├── tools/                # AI denoiser training script (see docs/TRAINING.md)
├── scripts/              # build, icon, test assets, verification, screenshots
├── docs/                 # TESTING.md, TRAINING.md (model training), RAW_ROADMAP.md (RAW-domain plan), THIRD_PARTY.md (third-party licences) etc.
├── test-assets/          # generators (generated output is git-ignored)
├── dist/                 # built PixBird.app (git-ignored)
└── .build/               # SwiftPM output, screenshots, logs (git-ignored)
```
