#!/usr/bin/env python3
"""
Calibrate a sensor noise model from real (CC0) camera RAW files.

Output: JSON with per-camera, per-channel Poisson-Gaussian noise parameters measured from the
RAW Bayer data, used by tools/train_denoiser.py to synthesise realistic high-ISO training noise.

Model: variance(linear signal L) = shot * L + read
  * shot: signal-dependent (photon) noise coefficient
  * read: signal-independent (read/amplifier) noise variance
Channels follow the Bayer order of the file (R, G1, G2, B as reported by rawpy).

Usage:
  .build/ml/venv/bin/python tools/calibrate_raw_noise.py \
      --samples .build/raw/samples --out .build/raw/noise_profiles.json
"""

import argparse
import json
import os
import sys

import numpy as np


def channel_planes(raw):
    """Return (planes[4] of 2D float32 normalised arrays, channel names, metadata)."""
    visible = raw.raw_image_visible.astype(np.float32)
    black = np.array(raw.black_level_per_channel, dtype=np.float32)
    white = float(raw.white_level)
    pattern = np.array(raw.raw_pattern)  # 2x2, color indices 0..3
    height, width = visible.shape
    if height % 2:
        visible = visible[:-1]
        height -= 1
    if width % 2:
        visible = visible[:, :-1]
        width -= 1

    planes = []
    for color in range(4):
        mask = np.zeros((height, width), dtype=bool)
        for dy in range(2):
            for dx in range(2):
                if pattern[dy, dx] == color:
                    mask[dy::2, dx::2] = True
        values = visible[mask]
        # Bayer channels live on interleaved grids; reshape to (h/2, w/2) in raster order.
        if values.size != (height // 2) * (width // 2):
            # G1/G2 may share the same color index in some files; fall back to full samples.
            planes.append(None)
            continue
        plane = values.reshape(height // 2, width // 2)
        plane = (plane - black[color]) / max(white - black[color], 1.0)
        planes.append(np.clip(plane, 0.0, 1.0))
    return planes, black, white, pattern


def median3(plane: np.ndarray) -> np.ndarray:
    """3x3 median filter via shifted stack (robust edge-preserving smoother)."""
    height, width = plane.shape
    padded = np.pad(plane, 1, mode="reflect")
    stack = np.stack([
        padded[dy:dy + height, dx:dx + width]
        for dy in range(3) for dx in range(3)
    ])
    return np.median(stack, axis=0)


def noise_curve(plane: np.ndarray, block: int = 16):
    """Robust noise curve: local sigma vs local mean, from median-filter residuals.

    Median filtering keeps edges but removes fine noise; the residual is dominated by noise in
    flat areas and by texture near edges. Per mean-bin we keep a low percentile of the residual
    sigma, which biases the estimate towards flat (noise-only) blocks.
    """
    if plane is None:
        return None
    height, width = plane.shape
    if height < block * 3 or width < block * 3:
        return None
    smooth = median3(plane)
    residual = plane - smooth
    sigma = 1.4826 * np.abs(residual)  # per-pixel robust sigma proxy

    rows = height // block
    cols = width // block
    means = np.empty(rows * cols, dtype=np.float32)
    sigmas = np.empty(rows * cols, dtype=np.float32)
    index = 0
    for i in range(rows):
        for j in range(cols):
            y = i * block
            x = j * block
            means[index] = float(np.median(smooth[y:y + block, x:x + block]))
            sigmas[index] = float(np.median(sigma[y:y + block, x:x + block]))
            index += 1

    valid = (means > 0.004) & (means < 0.95) & np.isfinite(sigmas) & (sigmas > 1e-6)
    means = means[valid]
    sigmas = sigmas[valid]
    if means.size < 30:
        return None

    # Log-spaced mean bins; low percentile of sigma per bin prefers flat blocks.
    edges = np.geomspace(0.006, 0.9, 11)
    curve = []
    for low, high in zip(edges[:-1], edges[1:]):
        mask = (means >= low) & (means < high)
        if mask.sum() < 6:
            continue
        x = float(np.median(means[mask]))
        y = float(np.percentile(sigmas[mask], 25))
        curve.append([x, y])
    if len(curve) < 4:
        return None
    # Ensure the curve is sorted and monotone non-decreasing (noise grows with signal).
    curve.sort(key=lambda point: point[0])
    monotone = []
    for point in curve:
        if monotone and point[1] < monotone[-1][1]:
            point[1] = monotone[-1][1]
        monotone.append(point)
    return {"curve": [[round(x, 6), round(y, 7)] for x, y in monotone]}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--samples", default=".build/raw/samples")
    parser.add_argument("--out", default=".build/raw/noise_profiles.json")
    args = parser.parse_args()

    try:
        import rawpy
    except ImportError:
        print("error: rawpy is required (pip install rawpy)", file=sys.stderr)
        return 1

    profiles = []
    for name in sorted(os.listdir(args.samples)):
        if not name.lower().endswith((".arw", ".orf", ".dng", ".cr2", ".cr3", ".nef", ".raf", ".rw2")):
            continue
        path = os.path.join(args.samples, name)
        try:
            with rawpy.imread(path) as raw:
                planes, black, white, pattern = channel_planes(raw)
                iso = getattr(raw, "iso_speed", None)
                meta = {
                    "file": name,
                    "camera": getattr(raw, "model", os.path.splitext(name)[0]),
                    "iso": float(iso) if iso else 0.0,
                    "width": int(raw.sizes.width),
                    "height": int(raw.sizes.height),
                    "black": [float(x) for x in black],
                    "white": float(white),
                    "pattern": np.array(pattern).tolist(),
                }
        except Exception as error:  # noqa: BLE001
            print(f"skip {name}: {error}", file=sys.stderr)
            continue

        channels = []
        for plane in planes:
            curve = noise_curve(plane) if plane is not None else None
            channels.append(curve or {"curve": []})
        if not any(channel["curve"] for channel in channels):
            print(f"skip {name}: no usable noise curve", file=sys.stderr)
            continue
        meta["channels"] = channels
        profiles.append(meta)
        summary = []
        for channel in channels:
            curve = channel["curve"]
            if curve:
                summary.append(f"{curve[0][1]:.5f}..{curve[-1][1]:.5f}")
            else:
                summary.append("n/a")
        print(f"{name}: {meta['camera']} ISO {meta['iso']:.0f} sigma {summary}")

    if not profiles:
        print("error: no noise profiles produced", file=sys.stderr)
        return 1
    os.makedirs(os.path.dirname(args.out) or ".", exist_ok=True)
    with open(args.out, "w") as handle:
        json.dump(profiles, handle, indent=2)
    print(f"wrote {args.out} ({len(profiles)} profiles)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
