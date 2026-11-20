#!/usr/bin/env python3
"""Convert the pretrained NAFNet-SIDD width32 model to Core ML (fp16, fixed 512x512).

Provenance / licence:
  * NAFNet: "Simple Baselines for Image Restoration", Chen et al., CVPR 2022.
    https://github.com/megvii-research/NAFNet — MIT License (see docs/THIRD_PARTY.md).
  * Weights: NAFNet-SIDD-width32.pth (official SIDD checkpoint, distributed by the authors;
    mirrored on Hugging Face as nyanko7/nafnet-models for convenience).
  * The model is used as the optional "AI 专业 / AI Pro" denoiser in PixBird. It was trained on
    the SIDD real-noise dataset (smartphone sRGB), not on wildlife-specific data; it is a mature
    general real-world denoiser rather than a bird/animal-specific model.

Usage:
  # 1. Download the weights (117 MB) next to this script, e.g. via the HF mirror:
  #    curl -L -o NAFNet-SIDD-width32.pth \
  #      https://hf-mirror.com/nyanko7/nafnet-models/resolve/main/NAFNet-SIDD-width32.pth
  # 2. Run:
  .build/ml/venv/bin/python tools/convert_nafnet.py \
      --weights .build/models/nafnet/NAFNet-SIDD-width32.pth \
      --out .build/models/nafnet/NAFNetSIDD32.mlpackage

The conversion uses the standalone architecture copy in tools/nafnet/nafnet_arch.py (BasicSR
LayerNorm replaced by an equivalent plain-op implementation so the graph exports).
"""

import argparse
import os
import sys

import torch
import coremltools as ct

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "nafnet"))
from nafnet_arch import NAFNet  # noqa: E402


def build_model(weights: str) -> NAFNet:
    model = NAFNet(
        img_channel=3,
        width=32,
        middle_blk_num=12,
        enc_blk_nums=[2, 2, 4, 8],
        dec_blk_nums=[2, 2, 2, 2],
    )
    state = torch.load(weights, map_location="cpu")
    if isinstance(state, dict) and "params" in state:
        state = state["params"]
    model.load_state_dict(state)
    model.eval()
    return model


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--weights", required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument("--tile", type=int, default=512)
    args = parser.parse_args()

    model = build_model(args.weights)
    example = torch.rand(1, 3, args.tile, args.tile)
    traced = torch.jit.trace(model, example)
    mlmodel = ct.convert(
        traced,
        inputs=[ct.TensorType(name="image", shape=(1, 3, args.tile, args.tile))],
        outputs=[ct.TensorType(name="denoised")],
        convert_to="mlprogram",
        compute_precision=ct.precision.FLOAT16,
        minimum_deployment_target=ct.target.macOS14,
    )
    mlmodel.save(args.out)
    print(f"saved {args.out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
