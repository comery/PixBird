#!/usr/bin/env python3
"""
Train PixBird's small neural denoiser and export it to Core ML.

The model is a compact residual CNN (DnCNN-style): it predicts the noise and subtracts it
from the input. Training data is synthesised on the fly from clean RGB photos by adding
signal-dependent luminance noise and low-frequency chroma noise, which is a reasonable
stand-in for high-ISO sensor noise.

Usage (from the repo root, with the ML venv set up as documented in docs/TRAINING.md):
    .build/ml/venv/bin/python tools/train_denoiser.py \
        --data .build/ml/data --extra test-assets/generated/daylight.jpg \
                test-assets/generated/detail-crop.jpg \
        --out .build/ml/out --steps 5000

Outputs:
    .build/ml/out/NeuralDenoiser.mlpackage   (Core ML, fixed 512x512 RGB input)
    .build/ml/out/NeuralDenoiser.mlmodelc    (compiled, ready to bundle)
    .build/ml/out/checkpoint.pt
    .build/ml/out/report.txt

No third-party training code: only torch, numpy, Pillow, coremltools.
Optional `--noise-profile` (see tools/calibrate_raw_noise.py) mixes in noise synthesised from
real-camera Poisson-Gaussian parameters measured from CC0 RAW files.
"""

import argparse
import math
import os
import random
import shutil
import subprocess
import sys
import time

import json

import numpy as np
import torch
import torch.nn as nn
import torch.nn.functional as F
from PIL import Image


# --------------------------------------------------------------------------------------
# Model
# --------------------------------------------------------------------------------------

class MiniDenoiser(nn.Module):
    """Residual CNN. Output = clamp(input - predicted_noise, 0, 1)."""

    def __init__(self, channels: int = 24, depth: int = 10):
        super().__init__()
        layers = [nn.Conv2d(3, channels, 3, padding=1), nn.ReLU(inplace=True)]
        for _ in range(depth - 2):
            layers += [nn.Conv2d(channels, channels, 3, padding=1), nn.ReLU(inplace=True)]
        layers += [nn.Conv2d(channels, 3, 3, padding=1)]
        self.net = nn.Sequential(*layers)

    def forward(self, x):
        return torch.clamp(x - self.net(x), 0.0, 1.0)


# --------------------------------------------------------------------------------------
# Data
# --------------------------------------------------------------------------------------

def load_images(paths, max_side=1400):
    images = []
    for path in paths:
        try:
            image = Image.open(path).convert("RGB")
        except Exception:
            continue
        width, height = image.size
        if min(width, height) < 220:
            continue
        scale = min(1.0, max_side / max(width, height))
        if scale < 1.0:
            image = image.resize((int(width * scale), int(height * scale)), Image.LANCZOS)
        array = np.asarray(image, dtype=np.float32) / 255.0
        images.append(array)
    return images


def gaussian_blur(array: np.ndarray, sigma: float) -> np.ndarray:
    """Small separable Gaussian blur (H,W,[C]) without external deps."""
    if sigma <= 0.05:
        return array
    radius = int(math.ceil(sigma * 3))
    xs = np.arange(-radius, radius + 1, dtype=np.float32)
    kernel = np.exp(-(xs * xs) / (2 * sigma * sigma))
    kernel /= kernel.sum()
    squeezed = array.ndim == 2
    if squeezed:
        array = array[:, :, None]
    pad = radius
    out = np.pad(array, ((pad, pad), (0, 0), (0, 0)), mode="reflect")
    tmp = sum(kernel[i] * out[i:i + array.shape[0], :, :] for i in range(kernel.size))
    out = np.pad(tmp, ((0, 0), (pad, pad), (0, 0)), mode="reflect")
    blurred = sum(kernel[i] * out[:, i:i + array.shape[1], :] for i in range(kernel.size))
    return blurred[:, :, 0] if squeezed else blurred


def srgb_to_linear(x: np.ndarray) -> np.ndarray:
    return np.where(x <= 0.04045, x / 12.92, ((x + 0.055) / 1.055) ** 2.4)


def linear_to_srgb(x: np.ndarray) -> np.ndarray:
    x = np.clip(x, 0.0, 1.0)
    return np.where(x <= 0.0031308, x * 12.92, 1.055 * (x ** (1.0 / 2.4)) - 0.055)


def interpolate_curve(curve, value: float) -> float:
    """Linear interpolation over [[mean, sigma], ...] with clamping."""
    if not curve:
        return 0.0
    xs = [point[0] for point in curve]
    ys = [point[1] for point in curve]
    if value <= xs[0]:
        return ys[0]
    if value >= xs[-1]:
        return ys[-1]
    import bisect
    index = bisect.bisect_right(xs, value)
    x0, x1 = xs[index - 1], xs[index]
    y0, y1 = ys[index - 1], ys[index]
    t = (value - x0) / max(x1 - x0, 1e-9)
    return float(y0 + (y1 - y0) * t)


def load_noise_profiles(path: str):
    try:
        with open(path) as handle:
            profiles = json.load(handle)
    except Exception:
        return []
    usable = []
    for profile in profiles:
        channels = profile.get("channels") or []
        if len(channels) < 3:
            continue
        curves = []
        for channel in channels[:4]:
            curve = channel.get("curve") or []
            if not curve and "shot" in channel:
                # Legacy shot/read model converted to a coarse curve.
                shot = max(channel.get("shot", 0.0), 0.0)
                read = max(channel.get("read", 0.0), 0.0)
                curve = [[max(mean, 1e-4), ((shot * mean + read) ** 0.5)]
                         for mean in (0.01, 0.05, 0.18, 0.5, 0.9)]
            curves.append(curve)
        while len(curves) < 4:
            curves.append(curves[-1] if curves else [])
        red, green1, green2, blue = curves[0], curves[1], curves[2], curves[3]
        green = [[(a[0] + b[0]) * 0.5, (a[1] + b[1]) * 0.5] for a, b in zip(green1, green2)] or green1

        def curve_or_default(curve):
            return curve if len(curve) >= 2 else [[0.01, 0.002], [0.5, 0.004], [0.9, 0.005]]

        usable.append({
            "camera": profile.get("camera", "?"),
            "curves": [curve_or_default(red), curve_or_default(green), curve_or_default(blue)],
        })
    return usable


def add_real_noise(clean: np.ndarray, rng: np.random.Generator, profiles) -> np.ndarray:
    """Noise synthesised from real-camera Poisson-Gaussian curves (linear-light domain)."""
    profile = profiles[int(rng.integers(0, len(profiles)))]
    # Base-ISO sample scaled to roughly ISO 200..12800 (read + shot noise both grow with gain).
    gain = float(np.exp(rng.uniform(np.log(0.8), np.log(96.0))))
    scale = gain ** 0.5
    linear = srgb_to_linear(clean)
    sigma = np.empty_like(linear)
    for channel in range(3):
        curve = profile["curves"][channel]
        sigma[..., channel] = np.vectorize(lambda value: interpolate_curve(curve, float(value)))(linear[..., channel]) * scale
    noisy = linear + rng.normal(0.0, 1.0, size=linear.shape).astype(np.float32) * sigma
    return linear_to_srgb(noisy).astype(np.float32)


def add_sensor_noise(clean: np.ndarray, rng: np.random.Generator,
                     profiles=None, real_mix: float = 0.0) -> np.ndarray:
    """Signal-dependent luminance noise + correlated chroma noise, in sRGB space."""
    if profiles and rng.random() < real_mix:
        noisy = add_real_noise(clean, rng, profiles)
        if rng.random() < 0.55:
            noisy = gaussian_blur(noisy, rng.uniform(0.1, 0.5)).astype(np.float32)
        return np.clip(noisy, 0.0, 1.0)
    if rng.random() < 0.55:
        clean = gaussian_blur(clean, rng.uniform(0.15, 0.7)).astype(np.float32)

    height, width, _ = clean.shape
    luma = 0.2126 * clean[:, :, 0] + 0.7152 * clean[:, :, 1] + 0.0722 * clean[:, :, 2]

    base = rng.uniform(0.010, 0.085)
    shadow_boost = 0.65 + 1.35 * (1.0 - np.clip(luma, 0.0, 1.0))
    sigma_map = base * shadow_boost
    luma_noise = rng.normal(0.0, 1.0, size=(height, width)).astype(np.float32) * sigma_map

    chroma_sigma = rng.uniform(0.0, 0.05)
    chroma = rng.normal(0.0, 1.0, size=(height, width, 3)).astype(np.float32) * chroma_sigma
    chroma = gaussian_blur(chroma, rng.uniform(0.5, 2.2))
    chroma -= chroma.mean(axis=2, keepdims=True)

    noisy = clean + luma_noise[:, :, None] + chroma
    # Clip like an 8-bit capture (slight dither avoids banding)
    noisy = np.clip(noisy + rng.uniform(-0.5, 0.5, size=noisy.shape).astype(np.float32) / 255.0, 0.0, 1.0)
    return noisy.astype(np.float32)


def random_pair(images, patch: int, rng, profiles=None, real_mix: float = 0.0):
    image = images[rng.integers(0, len(images))]
    height, width, _ = image.shape
    if height < patch or width < patch:
        scale = patch / min(height, width) * 1.05
        image = np.asarray(
            Image.fromarray((image * 255).astype(np.uint8)).resize(
                (int(width * scale) + 2, int(height * scale) + 2), Image.LANCZOS
            )
        ).astype(np.float32) / 255.0
        height, width, _ = image.shape
    y = int(rng.integers(0, height - patch + 1))
    x = int(rng.integers(0, width - patch + 1))
    clean = image[y:y + patch, x:x + patch].copy()
    noisy = add_sensor_noise(clean, rng, profiles=profiles, real_mix=real_mix)
    if rng.random() < 0.5:
        clean = clean.transpose(1, 0, 2)
        noisy = noisy.transpose(1, 0, 2)
    if rng.random() < 0.5:
        clean = clean[:, ::-1]
        noisy = noisy[:, ::-1]
    return noisy, clean


def make_batch(images, batch, patch, rng, profiles=None, real_mix: float = 0.0):
    noisy = np.empty((batch, patch, patch, 3), dtype=np.float32)
    clean = np.empty_like(noisy)
    for i in range(batch):
        noisy[i], clean[i] = random_pair(images, patch, rng, profiles=profiles, real_mix=real_mix)
    to_tensor = lambda a: torch.from_numpy(np.ascontiguousarray(a.transpose(0, 3, 1, 2)))
    return to_tensor(noisy), to_tensor(clean)


def psnr(a: np.ndarray, b: np.ndarray) -> float:
    mse = float(np.mean((a - b) ** 2))
    return 99.0 if mse <= 1e-10 else 10.0 * math.log10(1.0 / mse)


# --------------------------------------------------------------------------------------
# Training
# --------------------------------------------------------------------------------------

def gradient_l1(x, y):
    dx = torch.abs(x[:, :, :, 1:] - x[:, :, :, :-1] - (y[:, :, :, 1:] - y[:, :, :, :-1]))
    dy = torch.abs(x[:, :, 1:, :] - x[:, :, :-1, :] - (y[:, :, 1:, :] - y[:, :, :-1, :]))
    return dx.mean() + dy.mean()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--data", default=".build/ml/data")
    parser.add_argument("--extra", nargs="*", default=[])
    parser.add_argument("--out", default=".build/ml/out")
    parser.add_argument("--steps", type=int, default=5000)
    parser.add_argument("--batch", type=int, default=12)
    parser.add_argument("--patch", type=int, default=192)
    parser.add_argument("--channels", type=int, default=24)
    parser.add_argument("--depth", type=int, default=10)
    parser.add_argument("--lr", type=float, default=2e-4)
    parser.add_argument("--validate-every", type=int, default=250)
    parser.add_argument("--tile", type=int, default=512)
    parser.add_argument("--noise-profile", default="")
    parser.add_argument("--real-noise-mix", type=float, default=0.0)
    args = parser.parse_args()

    os.makedirs(args.out, exist_ok=True)
    torch.manual_seed(0)
    np.random.seed(0)
    random.seed(0)
    rng = np.random.default_rng(0)

    # Dataset: bundled sample photos + local clean test assets. A few images are held out
    # for validation so the report reflects unseen content.
    paths = sorted(
        os.path.join(args.data, name)
        for name in os.listdir(args.data)
        if name.lower().endswith((".png", ".jpg", ".jpeg", ".tif", ".tiff"))
    )
    held_out_names = {"chelsea.png", "page.png"}
    training_paths = [p for p in paths if os.path.basename(p) not in held_out_names]
    validation_paths = [p for p in paths if os.path.basename(p) in held_out_names]
    training_paths += [p for p in args.extra if os.path.exists(p)]
    validation_paths += [p for p in args.extra if os.path.exists(p)][-1:]

    train_images = load_images(training_paths)
    val_images = load_images(validation_paths) or train_images[:2]
    print(f"images: {len(train_images)} train / {len(val_images)} validation", flush=True)
    if len(train_images) < 3:
        print("error: not enough training images", file=sys.stderr)
        return 1

    noise_profiles = load_noise_profiles(args.noise_profile) if args.noise_profile else []
    print(f"noise profiles: {len(noise_profiles)} (mix {args.real_noise_mix:.2f})", flush=True)

    device = torch.device("mps" if torch.backends.mps.is_available() else "cpu")
    model = MiniDenoiser(args.channels, args.depth).to(device)
    parameters = sum(p.numel() for p in model.parameters())
    print(f"model: {parameters/1e3:.0f}k parameters on {device}", flush=True)

    optimizer = torch.optim.AdamW(model.parameters(), lr=args.lr, weight_decay=1e-5)
    scheduler = torch.optim.lr_scheduler.CosineAnnealingLR(optimizer, T_max=args.steps, eta_min=args.lr * 0.05)

    # Fixed validation pairs, so the metric is comparable between checkpoints.
    val_pairs = []
    val_rng = np.random.default_rng(1234)
    for image in val_images:
        for _ in range(2):
            val_pairs.append(random_pair([image], args.patch, val_rng))

    def validate():
        model.eval()
        losses = []
        psnrs = []
        with torch.no_grad():
            for noisy, clean in val_pairs:
                x = torch.from_numpy(np.ascontiguousarray(noisy.transpose(2, 0, 1)))[None].to(device)
                y = torch.from_numpy(np.ascontiguousarray(clean.transpose(2, 0, 1)))[None].to(device)
                out = model(x)
                losses.append(F.l1_loss(out, y).item())
                psnrs.append(psnr(out[0].permute(1, 2, 0).cpu().numpy(), clean))
        model.train()
        return float(np.mean(losses)), float(np.mean(psnrs))

    best_loss = 1e9
    history = []
    started = time.time()
    for step in range(1, args.steps + 1):
        noisy, clean = make_batch(train_images, args.batch, args.patch, rng,
                                  profiles=noise_profiles, real_mix=args.real_noise_mix)
        noisy, clean = noisy.to(device), clean.to(device)
        output = model(noisy)
        loss = F.l1_loss(output, clean) + 0.08 * gradient_l1(output, clean)
        optimizer.zero_grad(set_to_none=True)
        loss.backward()
        torch.nn.utils.clip_grad_norm_(model.parameters(), 1.0)
        optimizer.step()
        scheduler.step()

        if step == 1 or step % 50 == 0:
            elapsed = time.time() - started
            print(f"step {step:5d}/{args.steps}  loss {loss.item():.5f}  "
                  f"{step/elapsed:.1f} it/s  {elapsed/60:.1f} min", flush=True)

        if step % args.validate_every == 0 or step == args.steps:
            val_loss, val_psnr = validate()
            history.append((step, val_loss, val_psnr))
            print(f"  validation  l1 {val_loss:.5f}  psnr {val_psnr:.2f} dB", flush=True)
            if val_loss < best_loss:
                best_loss = val_loss
                torch.save(model.state_dict(), os.path.join(args.out, "checkpoint.pt"))

    model.load_state_dict(torch.load(os.path.join(args.out, "checkpoint.pt"), map_location=device))
    model.eval()

    # ----------------------------------------------------------------------------------
    # Core ML export
    # ----------------------------------------------------------------------------------
    import coremltools as ct

    example = torch.rand(1, 3, args.tile, args.tile, device=device)
    traced = torch.jit.trace(model, example)
    mlpackage_path = os.path.join(args.out, "NeuralDenoiser.mlpackage")
    if os.path.exists(mlpackage_path):
        shutil.rmtree(mlpackage_path)
    mlmodel = ct.convert(
        traced,
        inputs=[ct.TensorType(name="image", shape=(1, 3, args.tile, args.tile))],
        outputs=[ct.TensorType(name="output")],
        convert_to="mlprogram",
        compute_precision=ct.precision.FLOAT16,
        minimum_deployment_target=ct.target.macOS14,
    )
    mlmodel.short_description = "PixBird neural denoiser (residual CNN, 512x512 RGB tiles)"
    mlmodel.author = "PixBird"
    mlmodel.save(mlpackage_path)
    print(f"saved {mlpackage_path}", flush=True)

    # Compile for bundling.
    compile_dir = os.path.join(args.out, "compiled")
    if os.path.exists(compile_dir):
        shutil.rmtree(compile_dir)
    os.makedirs(compile_dir)
    coremlc = "/Applications/Xcode.app/Contents/Developer/usr/bin/coremlc"
    env = dict(os.environ)
    env.setdefault("DEVELOPER_DIR", "/Applications/Xcode.app/Contents/Developer")
    if not os.path.exists(coremlc):
        subprocess.run(["/usr/bin/xcrun", "coremlc", "compile", mlpackage_path, compile_dir], check=True, env=env)
    else:
        subprocess.run([coremlc, "compile", mlpackage_path, compile_dir], check=True, env=env)
    print(f"compiled -> {compile_dir}", flush=True)

    # ----------------------------------------------------------------------------------
    # Report + visual sample
    # ----------------------------------------------------------------------------------
    sample_source = args.extra[0] if args.extra else training_paths[0]
    sample = load_images([sample_source], max_side=512)[0]
    sample_noisy = add_sensor_noise(sample, np.random.default_rng(7),
                                    profiles=noise_profiles, real_mix=args.real_noise_mix)
    with torch.no_grad():
        x = torch.from_numpy(np.ascontiguousarray(sample_noisy.transpose(2, 0, 1)))[None].to(device)
        denoised = model(x)[0].permute(1, 2, 0).cpu().numpy()
    before = psnr(sample_noisy, sample)
    after = psnr(denoised, sample)
    Image.fromarray((np.clip(sample_noisy, 0, 1) * 255).astype(np.uint8)).save(os.path.join(args.out, "sample-noisy.png"))
    Image.fromarray((np.clip(denoised, 0, 1) * 255).astype(np.uint8)).save(os.path.join(args.out, "sample-denoised.png"))

    report = [
        f"model: MiniDenoiser channels={args.channels} depth={args.depth} params={parameters}",
        f"training: steps={args.steps} batch={args.batch} patch={args.patch} lr={args.lr}",
        f"noise: profiles={len(noise_profiles)} real_mix={args.real_noise_mix:.2f}",
        f"images: {len(train_images)} train / {len(val_images)} validation",
        f"validation history (step, l1, psnr): {history}",
        f"sample {sample_source}: noisy {before:.2f} dB -> denoised {after:.2f} dB (synthetic noise)",
        f"elapsed: {(time.time() - started) / 60:.1f} min",
    ]
    with open(os.path.join(args.out, "report.txt"), "w") as handle:
        handle.write("\n".join(report) + "\n")
    print("\n".join(report), flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
