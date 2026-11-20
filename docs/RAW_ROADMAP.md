# RAW-domain roadmap: from post-demosaic AI to joint demosaic

PixBird 1.4 added a larger neural denoiser trained with real-camera noise calibration and made
the AI path RAW-aware: in AI modes the RAW decoder's built-in noise reduction is bypassed so the
network sees the sensor's actual noise instead of a pre-cleaned image. PixBird 1.5 adds the
**AI pro** quality (pretrained NAFNet-SIDD, MIT — see [THIRD_PARTY.md](THIRD_PARTY.md)), which
preserves fur/feather detail much better, but it is still fed the same demosaiced image. This
document explains where we are, why true **joint demosaic + denoise** is not implemented (1.4 or
1.5), and how to get there.

## What 1.4/1.5 actually do (honest description)

* RAW files are decoded by macOS **Core Image** (`CIRAWFilter`): black level, white balance,
  demosaic, colour matrix and tone mapping are Apple's.
* In AI modes we set the decoder's luminance/chroma noise reduction, detail and sharpening
  amounts to zero, so the neural denoiser receives a minimally processed, demosaiced image.
* The neural step therefore runs **post-demosaic** in linear/toned sRGB space, not on the Bayer
  sensor data.
* The local standard/max models are trained on synthetic noise whose Poisson-Gaussian parameters
  are calibrated from real CC0 RAW files (`tools/calibrate_raw_noise.py`, samples from
  raw.pixls.us); the pro model is the third-party NAFNet-SIDD network (trained on SIDD real
  sRGB noise, not on RAW). None of the three models sees Bayer data.
* Fast (bilateral) mode and default exports are unchanged.

This is a real improvement for RAW files (the network is no longer fighting Apple's NR and sees
more realistic noise), and the 1.5 pro model adds better real-world detail preservation, but this
is **not** DxO-style joint demosaic + denoise: a true joint model must consume the Bayer mosaic
before demosaicing. The pro model cannot change that.

## Why joint demosaic is blocked on the current architecture

macOS public APIs do not expose raw Bayer samples:

* `CIRAWFilter.outputImage` is already demosaiced; `linearSpaceFilter` runs inside the decoder's
  linear pipeline but after demosaic, and only accepts a `CIFilter` (no arbitrary CPU/Core ML
  inference with per-tile control).
* `ImageIO` exposes metadata and a decoded image, not the CFA plane.
* There is no public Core Image `CIRAWFilter` option to return the mosaic.

So joint demosaic requires a custom RAW decoder in the app. That is a new subsystem, not a tweak.

## Option A (recommended next milestone): vendor LibRaw + Bayer-domain model

LibRaw already decodes 1000+ camera formats and runs on this machine (verified locally, and it
is available through Homebrew). The plan:

1. **Vendor LibRaw** as a C++ target (source from libraw.org, currently 0.21/0.22,
   LGPL-2.1/CDDL dual licence). Build a small `raw_bridge` target exposing:
   `open`, CFA dimensions, `raw_image` (uint16 Bayer), black/white levels, CFA pattern, camera
   WB multipliers, camera→XYZ/sRGB matrices, and a "process" call for reference comparisons.
2. **Bayer-domain AI denoise** (lower risk): model input 1-channel CFA (H×W), output denoised
   CFA (H×W), trained on synthetic mosaics with calibrated real noise + PRNU. Feed the denoised
   Bayer back into LibRaw's demosaic/colour pipeline (or a Swift colour pipeline using the
   matrices), then reuse the existing tone/colour stages. This preserves LibRaw's colour science
   and gives raw-domain denoise without learning colour transforms.
3. **Joint demosaic + denoise** (higher risk): model input CFA → output linear RGB. Training
   targets require camera-specific colour handling; options: (a) train per camera-family with
   the camera matrix as input conditioning, (b) train in a fixed "camera-like" space and apply
   the camera matrix after the network, or (c) generate synthetic training data by mosaicing
   images transformed with each target camera's matrix. This needs a representative set of real
   camera matrices and careful colour validation (colour charts, deltaE) — the main quality risk.
4. **Integration**: new `RAW source` abstraction in the engine; choose between Core Image path
   (current) and LibRaw path; AI modes use the Bayer model for RAW; non-RAW files keep the
   existing sRGB model. Cache and tile inference are reusable.
5. **Distribution/build**: vendor LibRaw sources in the repo, add a C++ target in `Package.swift`,
   bundle the licence and source attribution (LGPL compliance for a locally built app; dynamic
   linking or relinkable objects if distributed). Adds roughly 2–4 MB and a few minutes of build
   time. Alternatively use the system Homebrew libraw for local builds only, with LibRaw as a
   documented build dependency (not acceptable for a standalone app).

Estimated effort: 1–2 weeks of focused work for steps 1–2 and 3–5 weeks for a quality joint
demosaic model with colour validation. Main risks: colour accuracy per camera, RAW compression
coverage, memory for 45–100 MP mosaics, licence/build complexity, and slower exports.

## Option B (not recommended): DNG-only parser

Implement a TIFF/DNG reader for uncompressed/lossless-JPEG DNGs, get Bayer + DNG tags, and run a
joint model. Narrow camera coverage (most camera RAW formats are proprietary), duplicated colour
science, and no advantage over LibRaw. Only sensible as a research prototype.

## What we would need to validate a joint model

* A set of CC0 RAW files covering several sensors/ISOs (raw.pixls.us), including low-ISO
  "clean" references and high-ISO files from the same camera where possible.
* Per-camera colour matrices and white balance (LibRaw provides them).
* Colour-chart shots for ΔE validation, plus visual checks for colour fringing at high-contrast
  edges (the typical joint-demosaic failure mode).
* A reference comparison against both `CIRAWFilter` and LibRaw's `dcraw_process` output.
* Performance targets: ≤ 1.5 s preview at 2400 px, ≤ 5 s for a 24 MP RAW export.

## Interim guidance for users

Use **AI max** for high-ISO RAW/JPEG files: it is slower but keeps more detail than the standard
model. Because the AI stage is post-demosaic, extremely high-ISO chroma blotches and colour
artefacts are still partly handled by Apple's demosaic; the network handles luminance grain,
residual chroma speckle (with the AI-only cleanup pass) and detail preservation.
