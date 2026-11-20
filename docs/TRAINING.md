# Neural denoiser: training and export

PixBird 1.3 added an optional on-device **AI denoise** mode (`Neural`). 1.4 added the larger
**AI max** model trained with real-camera noise calibration, and 1.5 adds **AI pro**, the
pretrained NAFNet-SIDD real-world model (third-party, MIT — see [THIRD_PARTY.md](THIRD_PARTY.md)).
All inference runs on this Mac (Neural Engine / GPU), nothing leaves the machine.

This document is for maintainers: how the model was produced, how to retrain it, and what the
quality/limitations are.

## What ships

| Artifact | Path | Notes |
| --- | --- | --- |
| Standard Core ML model | `Sources/PixBird/Resources/NeuralDenoiser.mlmodelc` | compiled mlprogram, 512×512 RGB tiles, ~43k parameters, float16 |
| Max Core ML model | `Sources/PixBird/Resources/NeuralDenoiserMax.mlmodelc` | larger network, same 512×512 RGB mlprogram contract, trained with real-camera noise calibration (slower, keeps more detail) |
| Pro Core ML model | `Sources/PixBird/Resources/NeuralDenoiserPro.mlmodelc` | pretrained **NAFNet-SIDD width32** (~29M params, MIT, CVPR 2022), converted with `tools/convert_nafnet.py` to a 512×512 fp16 mlprogram (input `image`, output `denoised`); ~56 MB, best fur/feather detail, slowest |
| Training script | `tools/train_denoiser.py` | PyTorch + coremltools, reproducible |
| RAW noise calibration | `tools/calibrate_raw_noise.py` | estimates Poisson-Gaussian noise from CC0 RAW files; writes `.build/raw/noise_profiles.json` |
| Runtime | `Sources/PixBird/Core/NeuralDenoiser.swift` | tiled inference + feather blending |
| UI | editor → Denoise → Off / Fast / AI, quality selector Standard / Max detail / Pro | strength blend, cached per image; Pro is the 1.5 default |

## Environment

Training needs PyTorch and coremltools on Python 3.13 (macOS arm64). The repo keeps them in an
untracked venv under `.build/ml/venv`:

```bash
python3 -m venv .build/ml/venv
.build/ml/venv/bin/pip install --no-cache-dir torch coremltools pillow
```

Xcode 27 supplies `coremlc` for compiling `.mlpackage` → `.mlmodelc`
(`/Applications/Xcode.app/Contents/Developer/usr/bin/coremlc`).

## Training data

* `scikit-image` public sample images (extracted from the PyPI wheel,
  `pip download --no-deps scikit-image`; these are CC0/public-domain sample photos such as
  *astronaut*, *coffee*, *chelsea*, *rocket*, *camera*, *grass*, *gravel*, …).
* Two locally generated test photos (`test-assets/generated/daylight.jpg` and
  `detail-crop.jpg`) for domain coverage. Generated assets are not committed.

Noise is synthesised on the fly from clean images:

* signal-dependent luminance noise: σ = base × (0.65 + 1.35 × (1 − luma)),
  base ∈ [0.010, 0.085] in sRGB units (roughly ISO 1600–25600 territory),
* correlated chroma noise: per-pixel Gaussian colour noise blurred with σ ∈ [0.5, 2.2] px,
  amplitude up to 0.05, projected to be chroma-only,
* optional pre-noise blur (0.15–0.7 px) to imitate lens/demosaic softness,
* occasional horizontal/vertical flips as augmentation.

The model is trained on 192×192 patches (`--patch 192`) and learns to predict the noise itself
(residual learning); inference is fully convolutional, so the exported 512×512 tile size is
independent of the training patch size.

## Real-camera noise calibration (AI max)

The standard model is trained on synthetic noise only. For **AI max**, the noise synthesis is
calibrated from real camera files so the model sees realistic sensor noise:

* CC0 RAW samples from **raw.pixls.us** are downloaded into `.build/raw/samples/` and are **not
  committed** (they are large: the Sony A7V ARW is ~44 MB, the Olympus E-P5 ORF ~14 MB).
  Used for the 1.4 model: `sony_a7v_full_lossless.ARW` (7008×4672, 32.7 MP) and
  `olympus_ep5.ORF` (4608×3456, 15.9 MP).
* `tools/calibrate_raw_noise.py` (rawpy/numpy, runs in the untracked `.build/ml/venv`) measures a
  per-camera, per-Bayer-channel **Poisson-Gaussian** noise model
  (`variance(linear signal) = shot × signal + read`) from each RAW's Bayer planes and writes
  `.build/raw/noise_profiles.json`. (The calibration tool reads Bayer data; the shipped PixBird
  app itself still has no Bayer-domain access — see RAW_ROADMAP.md.)
* `tools/train_denoiser.py --noise-profile .build/raw/noise_profiles.json --real-noise-mix <n>`
  mixes noise synthesised from those calibrated profiles into the synthetic training set for the
  Max run (`--channels/--depth/--steps` set the larger architecture); the run writes
  `.build/ml/out_max/` (`report.txt` with validation metrics, `checkpoint.pt`,
  `NeuralDenoiserMax.mlpackage`, compiled `.mlmodelc`).
* The shipped 1.4 Max model is `MiniDenoiser channels=36 depth=12` → **118,983 parameters**
  (~2.8× the standard model), trained for 6,000 steps with `real_mix=0.60` over 22 training
  images; final validation PSNR ≈ **31.5 dB** (synthetic-noise validation set). The full report
  lives in the untracked `.build/ml/out_max/report.txt`.
* The calibration samples and the training venv stay untracked; only the compiled model is
  committed under `Sources/PixBird/Resources/`.

## AI pro: pretrained NAFNet-SIDD (third-party)

AI pro is **not trained by this project** — it is the official NAFNet model trained on the
**SIDD** real-noise dataset:

* NAFNet: *Simple Baselines for Image Restoration*, Chen et al., CVPR 2022,
  https://github.com/megvii-research/NAFNet — **MIT licence** (copyright 2022 megvii-model).
* Checkpoint: `NAFNet-SIDD-width32.pth` (width 32, ~29M parameters), mirrored at
  https://hf-mirror.com/nyanko7/nafnet-models for download convenience. Provenance and the full
  MIT text are in [THIRD_PARTY.md](THIRD_PARTY.md).
* Conversion: `tools/convert_nafnet.py` traces the architecture copy in
  `tools/nafnet/nafnet_arch.py` (plain-op `LayerNorm2d`) to a Core ML **mlprogram, float16,
  fixed 512×512 RGB tiles**, input `image`, output `denoised`. The bundled compiled artifact is
  ~56 MB and lives at `Sources/PixBird/Resources/NeuralDenoiserPro.mlmodelc`.
* Why it is used: the small locally-trained models over-smoothed real wildlife fur/feather
  detail. NAFNet-SIDD is a mature real-world sRGB denoiser and preserves those textures much
  better. It is a **general SIDD model, not a bird/wildlife-specific network** — no mature open
  animal denoiser exists. SIDD is largely smartphone real noise, so it only approximates other
  cameras' noise.
* Integration: same tiled inference/feather blending as the other models (512×512 tiles, 48 px
  overlap). Pro output gets light **tone matching** (per-channel mean clamp) plus a restrained
  `CISharpenLuminance` (0.3) to restore fur/feather micro-contrast; the old in-engine
  `colourCleanup` hybrid pass is skipped for pro. Fallback chain: pro → max → standard.
* Timing on the test machine (Apple M5, release build): first preview after background preload
  ~1 s; 8.3 MP JPEG export ≈ 5.6 s; 32.7 MP RAW export ≈ 15.5 s (debug binaries are slightly
  slower). The 56 MB model grows the app to ~61 MB.

## Train + export

```bash
# Standard model
.build/ml/venv/bin/python tools/train_denoiser.py \
  --data .build/ml/data \
  --extra test-assets/generated/daylight.jpg test-assets/generated/detail-crop.jpg \
  --out .build/ml/out \
  --steps 6000 --batch 12 --patch 192 --channels 24 --depth 10 --tile 512

# Max model (larger + real-camera noise calibration)
.build/ml/venv/bin/python tools/train_denoiser.py \
  --data .build/ml/data \
  --extra test-assets/generated/daylight.jpg test-assets/generated/detail-crop.jpg \
  --out .build/ml/out_max \
  --steps 6000 --batch 10 --patch 192 --channels 36 --depth 12 --tile 512 \
  --noise-profile .build/raw/noise_profiles.json --real-noise-mix 0.6
```

The script writes:

* `.build/ml/out/checkpoint.pt` — best validation checkpoint,
* `.build/ml/out/NeuralDenoiser.mlpackage` — Core ML package (mlprogram, float16),
* `.build/ml/out/compiled/NeuralDenoiser.mlmodelc` — compiled model,
* `.build/ml/out/report.txt` — validation PSNR history + sample metrics,
* `.build/ml/out/sample-{noisy,denoised}.png` — visual sanity check.

Copy the compiled model into the app (and commit it):

```bash
# standard
rm -rf Sources/PixBird/Resources/NeuralDenoiser.mlmodelc
cp -R .build/ml/out/compiled/NeuralDenoiser.mlmodelc Sources/PixBird/Resources/
# max
rm -rf Sources/PixBird/Resources/NeuralDenoiserMax.mlmodelc
cp -R .build/ml/out_max/compiled/NeuralDenoiser.mlmodelc Sources/PixBird/Resources/NeuralDenoiserMax.mlmodelc
./scripts/build.sh debug
./scripts/build_app.sh release       # copies the SwiftPM resource bundle into the .app
```

## Integration contract

* Core ML mlprogram, input `image` (`MLMultiArray` float32 `[1,3,H,W]`), output `output`
  `[1,3,H,W]` in 0…1 sRGB.
* The loader reads `H`/`W` from the model description; `Core/NeuralDenoiser.swift` tiles the
  image with 48 px overlap, pads edges by clamping, blends tile contributions with a feather
  weight, and returns a `CIImage` of the original extent.
* `ProcessingEngine` caches the neural result per document + source extent, so tone/colour
  slider moves reuse the network output. On the test machine (Apple M5) the first AI render on a
  preview — model load plus the first tiled inference — is well under a second in the release
  build (the debug build is much slower, which is why the GUI test gives it a longer settle); later
  renders are milliseconds. Exports run the network over the full-resolution image in tiles:
  standard 8.3 MP JPEG ≈ 0.9 s, max ≈ 1.0 s, pro ≈ 5.6 s in the release build (32.7 MP RAW with
  pro ≈ 15.5 s; the UI shows its exporting state).
* AI runs **after** RAW demosaic and before white balance/tone/colour. It is a post-demosaic
  denoiser, not DxO-style joint demosaic+denoise.
* `neuralStrength` blends the network output with the original (0 = no effect, 100 = full
  network output); existing fast-mode sliders are ignored while AI mode is active. For the local
  standard/max models, `ProcessingEngine.colourCleanup` applies a light luminance + colour cleanup
  scaled by the AI strength to remove residual speckle/grain the network leaves behind (part of AI
  mode; not used by Fast mode). For **pro** the cleanup is skipped and replaced by tone matching +
  the restrained micro-contrast sharpen described above.
* **Quality selection**: `Adjustments.neuralQuality` is `.standard`, `.max` or `.pro`; the 1.5
  default is `.pro`. The engine loads the three models independently
  (`NeuralDenoiserMax.mlmodelc` / `NeuralDenoiserPro.mlmodelc` next to the standard one), reports
  availability per model, and keys the result cache by document + extent + model identity. Missing
  models fall back pro → max → standard (logged once, no crash); the CLI exposes the same switch
  as `--neural-quality standard|max|pro` (default `pro`).
* **RAW-aware AI**: in AI modes `RAWSupport` does **not** map the fast luminance/chroma NR, detail
  or sharpness amounts into `CIRAWFilter`, so the network sees the decoder's un-pre-denoised
  demosaiced image. Fast mode keeps the old mapping. This is still a **demosaiced** image:
  PixBird has no Bayer-domain access on macOS, so joint demosaic + denoise is **not implemented**
  — the plan (LibRaw + Bayer-domain model) is documented in [RAW_ROADMAP.md](RAW_ROADMAP.md).

## RAW handling

macOS `CIRAWFilter` does not expose raw Bayer samples, so all models (including pro) run
**after demosaic** (post-demosaic, 8-bit sRGB). In AI modes the engine disables the decoder's built-in noise
reduction and detail/sharpening mapping so the network sees the sensor's actual noise. The
joint-demosaic design (LibRaw + Bayer-domain network) is described in
[`docs/RAW_ROADMAP.md`](RAW_ROADMAP.md) and is **not implemented** in 1.5.

## Honest limitations

* The local models are **small, locally trained networks** (standard ~43k parameters, max
  ~119k). Neither is DxO DeepPRIME, and neither matches DeepPRIME/DeepPRIME XD on real high-ISO
  RAW files.
* **Pro is a third-party general real-world model**: NAFNet-SIDD width32 (MIT), trained on
  SIDD real-noise data (largely smartphones) — it is **not bird/wildlife-specific** and only
  approximates other cameras' noise. It is much larger (56 MB, ~29M parameters), makes the app
  ~61 MB and is the slowest option (8.3 MP ≈ 5.6 s, 32.7 MP RAW ≈ 15.5 s release); standard
  remains the fast option. It fixes the over-smoothed fur/feather complaint but does not
  guarantee a better result on every camera/ISO.
* Training data is limited to public sample photos + local test images; AI max adds calibrated
  noise from two CC0 RAW samples (Sony A7V, Olympus E-P5) — real camera noise from other sensors
  is only approximated. The raw samples are not distributed with the repo.
* **AI max is slower** than the standard model (larger network ~119k parameters vs ~43k, same
  tiling), so 45 MP exports can take noticeably longer; with 1.5 the default quality is **pro**
  (slowest), and users who want speed should pick standard.
* **Detail vs grain trade-off**: because Max is trained to preserve detail, on clean (low-ISO)
  RAWs it can keep slightly more high-frequency texture than the no-denoise image (~+6% on the
  Sony A7V sample) — that is detail, not added grain, and the verification only rejects grain in
  flat regions. The Standard model looks cleaner/smoother on those files.
* **No joint demosaic**: RAW files are demosaiced by Core Image first; macOS does not expose Bayer
  data. The AI path is post-demosaic only. See [RAW_ROADMAP.md](RAW_ROADMAP.md) for the
  LibRaw + Bayer-domain plan (not implemented yet).
* Very large exports (45 MP) take noticeably longer than the fast denoiser.
* The 1.5 default quality is **pro**; standard (fastest) and max are still available in the
  quality selector. All three models use the same mlprogram contract (512×512 tiles), so
  replacing one only requires the matching compiled model and consistent input/output names.

## Verification

The model artifact and the neural CLI path are covered by the automated suites (see
[TESTING.md](TESTING.md)):

* `./scripts/verify.sh` checks that all three models (`NeuralDenoiser`, `NeuralDenoiserMax`,
  `NeuralDenoiserPro`) are compiled mlprograms with the expected files and **distinct weights**,
  that pro has the expected `[1,3,512,512]` input / `denoised` output contract, that all are
  copied into the SwiftPM resource bundle and into `dist/PixBird.app`, that
  `--denoise neural --neural-strength 80` / `--neural-quality standard|max|pro` export at full
  resolution and differ from each other, and measures exported pixels against `--denoise fast` and
  `--no-denoise` (high-frequency luma energy, structure retention, tone/brightness — printed in
  the check details). Pro additionally must not invent noise on the clean image, must not show tile
  seams, and is checked in batch mode. It also runs the real CC0 RAW samples under
  `.build/raw/samples/` through off/fast/neural/neural-max/neural-pro and checks full resolution,
  orientation, colour balance, flat-area noise and structure retention (SKIPped when the samples
  are absent). The user-provided wildlife RAWs used for the manual A/B are untracked and never
  referenced by the scripts.
* `./scripts/test_gui.sh` captures the AI editor in English and Chinese (plus the minimum window
  size) via the `PIXBIRD_UI_QA=ai:clean:standard|max|pro` debug hook, including the three-option
  quality selector with pro selected.
* `--selftest` includes model-load / denoise checks for standard, max and pro (17 checks total).

When replacing the model, re-run `./scripts/build.sh debug`, `./scripts/verify.sh` and
`./scripts/test_gui.sh`; the quality check compares against the fast denoiser, so a regression in
the network shows up as a failing measured check rather than a hard-coded PSNR threshold.
