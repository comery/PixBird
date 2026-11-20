#!/usr/bin/env python3
"""Apply the experimental Bayer denoiser to a raw16 Bayer plane dumped by raw_tool."""
import argparse, numpy as np, coremltools as ct
from PIL import Image

ap = argparse.ArgumentParser()
ap.add_argument('--bayer', required=True)
ap.add_argument('--model', required=True)
ap.add_argument('--width', type=int, required=True)
ap.add_argument('--height', type=int, required=True)
ap.add_argument('--out', required=True)
ap.add_argument('--tile', type=int, default=512)
ap.add_argument('--overlap', type=int, default=64)
args = ap.parse_args()
raw = np.fromfile(args.bayer, dtype=np.uint16).astype(np.float32).reshape(args.height, args.width)
raw /= 65535.0
model = ct.models.MLModel(args.model)
tile = args.tile; step = tile - args.overlap
def positions(n):
    p = list(range(0, n - tile + 1, step))
    if not p or p[-1] != n - tile: p.append(n - tile)
    return p
def ramp(n, e):
    w = np.ones(n, np.float32); r = np.linspace(0, 1, e, endpoint=False, dtype=np.float32)
    w[:e] = r; w[-e:] = r[::-1]; return w
out = np.zeros_like(raw); weight = np.zeros_like(raw)
for y in positions(args.height):
    for x in positions(args.width):
        patch = raw[y:y+tile, x:x+tile][None, None].astype(np.float32)
        den = model.predict({'image': patch})['denoised'][0, 0].astype(np.float32)
        w = np.outer(ramp(tile, args.overlap), ramp(tile, args.overlap))
        out[y:y+tile, x:x+tile] += den * w
        weight[y:y+tile, x:x+tile] += w
out /= np.maximum(weight, 1e-6)
(out * 65535).astype(np.uint16).tofile(args.out)
print('wrote', args.out)
