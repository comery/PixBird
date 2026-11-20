# Third-party notices

PixBird bundles one third-party neural network in addition to its own models.

## NAFNet-SIDD width32 (AI 专业 / AI Pro denoiser)

* **Project**: NAFNet — *Simple Baselines for Image Restoration*, Liangyu Chen, Xiaojie Chu,
  Xiangyu Zhang, Jian Sun (CVPR 2022). https://github.com/megvii-research/NAFNet
* **Licence**: MIT License, Copyright (c) 2022 megvii-model.
* **Weights**: official `NAFNet-SIDD-width32.pth` checkpoint trained on the SIDD real-noise
  dataset; mirrored at https://hf-mirror.com/nyanko7/nafnet-models for download convenience.
* **Bundled artifact**: `Sources/PixBird/Resources/NeuralDenoiserPro.mlmodelc` — converted by
  `tools/convert_nafnet.py` to a Core ML mlprogram (float16, fixed 512×512 RGB tiles, input
  `image`, output `denoised`). The conversion uses the architecture copy in
  `tools/nafnet/nafnet_arch.py` with a plain-op `LayerNorm2d`; the network itself is unchanged.
* **How PixBird uses it**: optional "AI 专业" quality in the Denoise section; inference is tiled
  at 512×512 with feathering. The model runs entirely on-device; no image data leaves the Mac.
* **What it is not**: the model is a general real-world sRGB denoiser trained on SIDD, **not** a
  wildlife/bird-specific model and not a RAW joint-demosaic network. It is used because no
  mature open bird/animal denoiser exists; its detail preservation on fur/feather textures was
  validated on real photos during development.

### MIT License (NAFNet)

Copyright (c) 2022 megvii-model

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and
associated documentation files (the "Software"), to deal in the Software without restriction,
including without limitation the rights to use, copy, modify, merge, publish, distribute,
sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or
substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT
NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND
NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM,
DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
