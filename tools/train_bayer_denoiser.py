#!/usr/bin/env python3
"""Train the experimental Bayer-domain denoiser for the LibRaw RAW path.

Input:  raw16 Bayer tile (1x512x512, normalised with black/white)
Target: clean Bayer tile from the same camera RAW
Noise:  Poisson-Gaussian curves calibrated from real CC0 RAW samples.

This is a prototype for the RAW-domain milestone; it is not used by the shipping app yet.
"""
import argparse, json, os, random, sys
import numpy as np
import torch
import torch.nn as nn
import torch.nn.functional as F
import coremltools as ct

class BayerDenoiser(nn.Module):
    def __init__(self, channels=24, depth=10):
        super().__init__()
        layers = [nn.Conv2d(1, channels, 3, padding=1), nn.ReLU(inplace=True)]
        for _ in range(depth - 2):
            layers += [nn.Conv2d(channels, channels, 3, padding=1), nn.ReLU(inplace=True)]
        layers += [nn.Conv2d(channels, 1, 3, padding=1)]
        self.net = nn.Sequential(*layers)

    def forward(self, x):
        return (x + self.net(x)).clamp(0, 1)

def load_raw_plane(path):
    import rawpy
    with rawpy.imread(path) as raw:
        img = raw.raw_image_visible.astype(np.float32)
        black = np.array(raw.black_level_per_channel, dtype=np.float32)
        white = float(raw.white_level)
        pattern = np.array(raw.raw_pattern)
        h, w = img.shape
        if h % 2: img = img[:-1]; h -= 1
        if w % 2: img = img[:, :-1]; w -= 1
        plane = (img - black[0]) / max(white - black[0], 1.0)
        return np.clip(plane.astype(np.float32), 0, 1)

def add_noise(clean, rng, shot, read):
    return np.clip(clean + rng.normal(0, 1, clean.shape).astype(np.float32) * np.sqrt(shot * clean + read), 0, 1)

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--samples', nargs='+', required=True)
    ap.add_argument('--out', default='.build/ml/bayer')
    ap.add_argument('--steps', type=int, default=6000)
    ap.add_argument('--batch', type=int, default=8)
    ap.add_argument('--patch', type=int, default=512)
    ap.add_argument('--resume', default='')
    ap.add_argument('--start-step', type=int, default=1)
    args = ap.parse_args()
    device = torch.device('mps' if torch.backends.mps.is_available() else 'cpu')
    planes = [load_raw_plane(p) for p in args.samples]
    print('planes', [p.shape for p in planes], 'device', device, flush=True)
    model = BayerDenoiser().to(device)
    opt = torch.optim.Adam(model.parameters(), lr=2e-4)
    start_step = args.start_step
    if args.resume:
        ck = torch.load(args.resume, map_location='cpu')
        model.load_state_dict(ck['params'])
        print('resumed', args.resume, 'from step', start_step, flush=True)
    rng = np.random.default_rng(7)
    torch.manual_seed(7)
    os.makedirs(args.out, exist_ok=True)
    for step in range(start_step, args.steps + 1):
        noisy = np.empty((args.batch, 1, args.patch, args.patch), np.float32)
        clean = np.empty_like(noisy)
        for i in range(args.batch):
            plane = planes[int(rng.integers(0, len(planes)))]
            h, w = plane.shape
            y = int(rng.integers(0, h - args.patch)); x = int(rng.integers(0, w - args.patch))
            patch = plane[y:y+args.patch, x:x+args.patch]
            gain = float(np.exp(rng.uniform(np.log(1), np.log(40))))
            noisy[i, 0] = add_noise(patch, rng, 0.00002 * gain, 0.000001 * gain)
            clean[i, 0] = patch
        inputs = torch.from_numpy(noisy).to(device)
        targets = torch.from_numpy(clean).to(device)
        pred = model(inputs)
        loss = F.l1_loss(pred, targets)
        # small gradient loss keeps fine texture from being averaged away
        loss = loss + 0.15 * F.l1_loss(pred[:, :, 1:, :] - pred[:, :, :-1, :],
                                      targets[:, :, 1:, :] - targets[:, :, :-1, :])
        loss = loss + 0.15 * F.l1_loss(pred[:, :, :, 1:] - pred[:, :, :, :-1],
                                      targets[:, :, :, 1:] - targets[:, :, :, :-1])
        opt.zero_grad(); loss.backward(); opt.step()
        if step % 250 == 0:
            print(f'step {step}/{args.steps} loss {loss.item():.5f}', flush=True)
            torch.save({'params': model.state_dict()}, os.path.join(args.out, 'checkpoint.pt'))
    model.eval()
    example = torch.rand(1, 1, 512, 512)
    traced = torch.jit.trace(model, example)
    ml = ct.convert(traced, inputs=[ct.TensorType(name='image', shape=(1,1,512,512))],
                    outputs=[ct.TensorType(name='denoised')], convert_to='mlprogram',
                    compute_precision=ct.precision.FLOAT16,
                    minimum_deployment_target=ct.target.macOS14)
    ml.save(os.path.join(args.out, 'BayerDenoiser.mlpackage'))
    print('saved', args.out)

if __name__ == '__main__':
    main()
