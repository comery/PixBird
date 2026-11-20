# LibRaw + Bayer-domain denoiser (experimental CLI)

Status: **experimental CLI path implemented; not yet exposed in the GUI.** The shipping
1.6.x app is unchanged unless you pass `--raw-bayer` on the command line.

## What is implemented now

1. **Vendored LibRaw master** under `Vendor/libraw/`:
   - headers `Vendor/libraw/include/libraw/`
   - static library `Vendor/libraw/lib/libraw.a` (arm64, built with zlib; no JPEG/LCMS
     dependency)
   - `LICENSE.CDDL`, `LICENSE.LGPL`, `COPYRIGHT`
   The stock Homebrew 0.22.0/0.22.2 cannot open the Sony ILCE-7M5 files; LibRaw master can
   open `DSC06723.ARW` (but still not `DSC09286.ARW`).
2. **`LibRawBridge` C++ target** (`Sources/LibRawBridge`): open/unpack a RAW, expose
   raw16 Bayer + black/white/CFA/WB/colour-matrix metadata, replace the Bayer plane with a
   denoised one, run `dcraw_process` (sRGB, camera WB, AHD) and return RGB8.
3. **`BayerDenoiser` Swift/Core ML** (`Sources/PixBird/Core/BayerDenoiser.swift`):
   1-channel 512×512 tiled inference with feathered overlap. The model is trained by
   `tools/train_bayer_denoiser.py` on real Bayer planes from CC0 RAW samples with
   calibrated Poisson-Gaussian noise (plus a small gradient loss for texture).
4. **Experimental CLI**:
   ```bash
   PixBird DSC06723.ARW --export out.jpg --raw-bayer --preset clean
   ```
   It decodes with LibRaw, denoises the Bayer plane, lets LibRaw demosaic + apply camera
   colour, then runs PixBird's normal tone/colour pipeline (preset selectable) and writes
   JPEG/PNG/TIFF.
5. `tools/libraw_probe.cpp` remains as a low-level probe for dumping/applying Bayer planes.
6. `tools/apply_bayer_denoiser.py` is the Python reference for the tiled inference.

## Current quality (DSC06723.ARW, ISO 10000 bird)

| Build | 1:1 bird-crop HF | Notes |
| --- | --- | --- |
| DxO PhotoLab 10 | 5.79 | reference |
| PixBird 1.6 sRGB AI Pro | 5.69 | texture-restored post-demosaic |
| LibRaw + Bayer 4 000 steps + 50% Bayer blend + post sharpening | 5.31 | detail close to DxO, visibly grainier |

The current experimental setting (4 000-step model, blend 50% of the original Bayer plane,
post-demosaic luminance sharpening) restores detail close to DxO but keeps noticeably more
grain, and LibRaw's default rendering is flatter than DxO's tone curve. It is a working
research path, not yet a quality replacement for the sRGB Pro mode.

## Known limits

- `DSC09286.ARW` cannot be opened by LibRaw master (I/O error); the CLI reports this and
  the app must keep CIRAWFilter as fallback.
- The Bayer model is trained on Sony/Olympus Bayer planes, not per-camera fine-tuned.
- No GUI control yet; preview is not wired (LibRaw full decode + demosaic is too slow for a
  slider, so the UI will need a half-size decode and a progress state).
- LGPL/CDDL: vendored static LibRaw + licence/attribution included; a distributed build
  must provide source/relinking options.

## Next

1. Improve the 4 000-step model / add a texture-preserving loss and pick the checkpoint by
   visual/DxO comparison, then bundle it.
2. Add tone/colour calibration against CIRAWFilter (white balance, exposure, contrast).
3. Wire into the app as a RAW-only experimental quality with half-size preview + fallback.

## UI (1.7.0)

For RAW files in **AI 模式**, the Denoise section now shows **“RAW Bayer AI（实验）”**.
Turning it on routes preview/export through:

1. LibRaw decode (full Bayer + metadata),
2. bundled 4 000-step Bayer CNN (tiled, 50% original Bayer blended back),
3. LibRaw demosaic + camera colour,
4. the normal preset/tone pipeline + restrained luminance sharpening.

Preview caches the decoded/denoised base per document; the first RAW Bayer render takes a
few seconds (debug slower), later slider edits are fast. If LibRaw cannot open the file
(e.g. `DSC09286.ARW`) or the model is missing, PixBird falls back to the standard
CIRAWFilter AI path automatically. QA hook: `PIXBIRD_UI_QA=ai:clean:pro:rawbayer`.
