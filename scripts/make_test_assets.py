#!/usr/bin/env python3
"""Generate realistic PixBird test assets from the local macOS wallpaper.

Source: "/System/Library/Desktop Pictures/.wallpapers/Sonoma Horizon/Sonoma Horizon.heic"
(3840 x 2160, a real photograph of a Sonoma vineyard at golden hour).

Output (test-assets/generated/, git-ignored):
    daylight.jpg      clean source photo, JPEG q92, 3840x2160
    highiso.jpg       simulated ISO ~12800: gaussian luminance + chroma noise,
                      stronger in the shadows, fine detail kept
    lowlight.jpg      ~2 stops darker with heavy low-frequency chroma blotches
    detail-crop.jpg   1600x1200 crop of the vineyard rows for 1:1 denoise inspection
    color-chart.png   synthetic 24-patch colour chart + neutral grey ramp

The primary implementation uses Pillow. If Pillow is not available, the script falls back to
`sips` for HEIC decode/encode plus the Python standard library for the pixel work, so the
suite can still be generated on a bare developer machine (the noisy variants are then
approximations, not gaussian).

Usage:
    python3 scripts/make_test_assets.py                 # build into test-assets/generated
    python3 scripts/make_test_assets.py --check         # only verify existing dimensions
    python3 scripts/make_test_assets.py --stdlib        # force the no-Pillow fallback
    python3 scripts/make_test_assets.py --source <img>  # use another source photo

The shell wrapper `scripts/make_test_assets.sh` finds a suitable Python and runs this file.
"""
from __future__ import annotations

import argparse
import random
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

try:
    from PIL import Image, ImageChops, ImageDraw, ImageStat  # type: ignore

    HAS_PILLOW = True
except ImportError:  # pragma: no cover - exercised by the sips/stdlib fallback
    HAS_PILLOW = False

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_SOURCE = Path(
    "/System/Library/Desktop Pictures/.wallpapers/Sonoma Horizon/Sonoma Horizon.heic"
)
DEFAULT_OUT = ROOT / "test-assets" / "generated"
WIDTH, HEIGHT = 3840, 2160

# Standard 24-patch colour-checker sRGB values.
COLOR_CHECKER = [
    (115, 82, 68), (194, 150, 130), (98, 122, 157), (87, 108, 67), (133, 128, 177), (103, 189, 170),
    (214, 126, 44), (80, 91, 166), (193, 90, 99), (94, 60, 108), (157, 188, 64), (224, 163, 46),
    (56, 61, 150), (70, 148, 73), (175, 54, 60), (231, 199, 31), (187, 86, 149), (8, 133, 161),
    (243, 243, 242), (200, 200, 200), (160, 160, 160), (122, 122, 121), (85, 85, 85), (52, 52, 52),
]

EXPECTED = {
    "daylight.jpg": (WIDTH, HEIGHT),
    "highiso.jpg": (WIDTH, HEIGHT),
    "lowlight.jpg": (WIDTH, HEIGHT),
    "detail-crop.jpg": (1600, 1200),
    "color-chart.png": (1600, 1200),
}

# The crop keeps the vineyard rows and the tree line: fine, regular texture is exactly what
# makes denoise / sharpening artefacts visible at 1:1.
CROP_BOX = (960, 648, 2560, 1848)


def log(message: str) -> None:
    print(f"[make_test_assets] {message}", flush=True)


def require(condition: bool, message: str) -> None:
    if not condition:
        print(f"[make_test_assets] error: {message}", file=sys.stderr)
        raise SystemExit(1)


def sips(*arguments: str) -> None:
    """Run sips quietly; used only for HEIC decode/encode in the fallback path."""
    subprocess.run(
        ["sips", *arguments],
        check=True,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )


# --------------------------------------------------------------------------------------
# Pillow implementation (preferred)
# --------------------------------------------------------------------------------------


def decode_with_pillow(source: Path, tmpdir: Path):
    try:
        image = Image.open(source)
        image.load()
        return image.convert("RGB")
    except Exception:
        # Pillow has no built-in HEIF decoder; sips always can.
        log("Pillow cannot decode the source directly; converting with sips first")
        png = tmpdir / "source.png"
        sips("-s", "format", "png", str(source), "--out", str(png))
        image = Image.open(png)
        image.load()
        return image.convert("RGB")


def _add_gaussian_noise(image, luma_sigma: float, chroma_sigma: float):
    size = image.size
    luma_noise = Image.effect_noise(size, luma_sigma)
    out = ImageChops.add(
        image,
        Image.merge("RGB", (luma_noise, luma_noise, luma_noise)),
        1.0,
        -128,
    )
    chroma_noise = Image.merge(
        "RGB", tuple(Image.effect_noise(size, chroma_sigma) for _ in range(3))
    )
    return ImageChops.add(out, chroma_noise, 1.0, -128)


def _scale_noise(noise, amount: float):
    """Scale a noise image that is centred on 128 around that centre."""
    return noise.point(lambda value: int(round(128 + (value - 128) * amount)))


def make_high_iso_pillow(daylight):
    luma = daylight.convert("L")
    # 0.24 noise in the highlights, full strength in the deepest shadows.
    shadow_weight = luma.point(lambda value: int(61 + (255 - value) * 0.76))
    strong = _add_gaussian_noise(daylight, luma_sigma=18, chroma_sigma=16)
    gentle = _add_gaussian_noise(daylight, luma_sigma=9, chroma_sigma=8)
    return Image.composite(strong, gentle, shadow_weight)


def make_lowlight_pillow(daylight):
    # About -1.5 stops, with a slightly cool cast in the shadows.
    dark = daylight.point(lambda value: int(round(value * 0.36)))
    red, green, blue = dark.split()
    blue = blue.point(lambda value: min(255, int(value * 1.12)))
    dark = Image.merge("RGB", (red, green, blue))

    size = dark.size
    small = (max(1, size[0] // 14), max(1, size[1] // 14))
    blotches = [
        _scale_noise(
            Image.effect_noise(small, 26).resize(size, Image.Resampling.BICUBIC), 0.55
        )
        for _ in range(3)
    ]
    grain = [_scale_noise(Image.effect_noise(size, 8), 0.7) for _ in range(3)]
    channels = []
    for channel, blotch, grain_noise in zip(dark.split(), blotches, grain):
        channel = ImageChops.add(channel, blotch, 1.0, -128)
        channels.append(ImageChops.add(channel, grain_noise, 1.0, -128))
    return Image.merge("RGB", tuple(channels))


def make_detail_crop_pillow(daylight):
    return daylight.crop(CROP_BOX)


def make_color_chart_pillow(path: Path) -> None:
    canvas_w, canvas_h = 1600, 1200
    image = Image.new("RGB", (canvas_w, canvas_h), (24, 24, 26))
    draw = ImageDraw.Draw(image)

    patch, gap = 200, 24
    columns, rows = 6, 4
    chart_w = columns * patch + (columns - 1) * gap
    chart_h = rows * patch + (rows - 1) * gap
    x0 = (canvas_w - chart_w) // 2
    y0 = 60

    for index, rgb in enumerate(COLOR_CHECKER):
        column = index % columns
        row = index // columns
        x = x0 + column * (patch + gap)
        y = y0 + row * (patch + gap)
        draw.rectangle((x, y, x + patch - 1, y + patch - 1), fill=rgb)
    draw.rectangle(
        (x0 - 1, y0 - 1, x0 + chart_w, y0 + chart_h),
        outline=(90, 90, 92),
        width=2,
    )

    # Continuous neutral grey ramp from black to white.
    ramp_y = y0 + chart_h + 46
    ramp_h = canvas_h - ramp_y - 36
    for x in range(canvas_w):
        value = int(round(255 * x / (canvas_w - 1)))
        draw.line((x, ramp_y, x, ramp_y + ramp_h), fill=(value, value, value))
    image.save(path, "PNG")


def generate_with_pillow(source: Path, out_dir: Path) -> None:
    tmpdir = Path(tempfile.mkdtemp(prefix="pixbird-assets-"))
    try:
        log("decoding source photo")
        daylight = decode_with_pillow(source, tmpdir)
        require(daylight.size == (WIDTH, HEIGHT), f"unexpected source size {daylight.size}")

        log("writing daylight.jpg (JPEG q92)")
        daylight.save(out_dir / "daylight.jpg", "JPEG", quality=92, subsampling=0)

        log("simulating ISO ~12800 -> highiso.jpg")
        high_iso = make_high_iso_pillow(daylight)
        high_iso.save(out_dir / "highiso.jpg", "JPEG", quality=92, subsampling=0)

        log("simulating low light -> lowlight.jpg")
        lowlight = make_lowlight_pillow(daylight)
        lowlight.save(out_dir / "lowlight.jpg", "JPEG", quality=92, subsampling=0)

        log("cropping 1600x1200 detail region -> detail-crop.jpg")
        make_detail_crop_pillow(daylight).save(
            out_dir / "detail-crop.jpg", "JPEG", quality=95, subsampling=0
        )

        log("drawing 24-patch colour chart -> color-chart.png")
        make_color_chart_pillow(out_dir / "color-chart.png")

        report_noise(daylight, high_iso, lowlight)
    finally:
        shutil.rmtree(tmpdir, ignore_errors=True)


def report_noise(daylight, high_iso, lowlight) -> None:
    """Print measured noise so the assets can be sanity-checked from the log."""
    patch = (2600, 150, 2900, 450)  # sky area in the source photo
    for name, image in (("daylight", daylight), ("highiso", high_iso), ("lowlight", lowlight)):
        stats = ImageStat.Stat(image.crop(patch))
        print(f"  {name:8s} mean RGB {[round(v, 1) for v in stats.mean]}")


# --------------------------------------------------------------------------------------
# sips + standard-library fallback (no Pillow)
# --------------------------------------------------------------------------------------


def _clamp(value: int) -> int:
    return 0 if value < 0 else (255 if value > 255 else value)


def read_bmp(path: Path):
    """Decode a bottom-up or top-down uncompressed 24/32-bit BMP into (w, h, RGB bytes)."""
    data = path.read_bytes()
    require(len(data) > 54 and data[:2] == b"BM", f"{path} is not a BMP file")
    offset = int.from_bytes(data[10:14], "little")
    header_size = int.from_bytes(data[14:18], "little")
    width = int.from_bytes(data[18:22], "little", signed=True)
    height = int.from_bytes(data[22:26], "little", signed=True)
    bpp = int.from_bytes(data[28:30], "little")
    compression = int.from_bytes(data[30:34], "little")
    require(header_size >= 40 and compression == 0, "unsupported BMP header")
    require(bpp in (24, 32), f"unsupported BMP depth {bpp}")
    top_down = height < 0
    height = abs(height)
    row_stride = ((width * bpp // 8) + 3) & ~3
    bytes_per_pixel = bpp // 8
    rgb = bytearray(width * height * 3)
    for row in range(height):
        source_row = row if top_down else height - 1 - row
        start = offset + source_row * row_stride
        for column in range(width):
            pixel = start + column * bytes_per_pixel
            target = (row * width + column) * 3
            rgb[target] = data[pixel + 2]
            rgb[target + 1] = data[pixel + 1]
            rgb[target + 2] = data[pixel]
    return width, height, rgb


def write_bmp(path: Path, width: int, height: int, rgb: bytes) -> None:
    row_stride = (width * 3 + 3) & ~3
    pixel_data = bytearray()
    padding = b"\x00" * (row_stride - width * 3)
    for row in range(height):
        start = row * width * 3
        # BMP stores BGR; negative height makes the file top-down.
        stride = bytearray(width * 3)
        for column in range(width):
            source = start + column * 3
            target = column * 3
            stride[target] = rgb[source + 2]
            stride[target + 1] = rgb[source + 1]
            stride[target + 2] = rgb[source]
        pixel_data += stride + padding
    header = bytearray(54)
    header[0:2] = b"BM"
    header[2:6] = (54 + len(pixel_data)).to_bytes(4, "little")
    header[10:14] = (54).to_bytes(4, "little")
    header[14:18] = (40).to_bytes(4, "little")
    header[18:22] = width.to_bytes(4, "little", signed=True)
    header[22:26] = (-height).to_bytes(4, "little", signed=True)
    header[26:28] = (1).to_bytes(2, "little")
    header[28:30] = (24).to_bytes(2, "little")
    header[34:38] = len(pixel_data).to_bytes(4, "little")
    path.write_bytes(bytes(header) + bytes(pixel_data))


def decode_to_bmp(source: Path, tmpdir: Path) -> tuple[int, int, bytearray]:
    bmp = tmpdir / "source.bmp"
    log("decoding source with sips -> BMP (fallback path)")
    sips("-s", "format", "bmp", str(source), "--out", str(bmp))
    width, height, rgb = read_bmp(bmp)
    require((width, height) == (WIDTH, HEIGHT), f"unexpected source size {width}x{height}")
    return width, height, rgb


def _noisy_rgb(width: int, height: int, rgb, strength: float, seed: int) -> bytearray:
    noise = random.Random(seed).randbytes(width * height * 3)
    out = bytearray(len(rgb))
    for i in range(width * height):
        base = i * 3
        red, green, blue = rgb[base], rgb[base + 1], rgb[base + 2]
        luma = (red * 299 + green * 587 + blue * 114) // 1000
        shadow = 0.35 + 0.65 * (1.0 - luma / 255.0)
        amplitude = strength * shadow
        out[base] = _clamp(red + int((noise[base] - 128) * amplitude))
        out[base + 1] = _clamp(green + int((noise[base + 1] - 128) * amplitude))
        out[base + 2] = _clamp(blue + int((noise[base + 2] - 128) * amplitude))
    return out


def _darken(width: int, height: int, rgb) -> bytearray:
    out = bytearray(len(rgb))
    for i in range(len(rgb)):
        out[i] = int(rgb[i] * 0.34)
    return out


def _lowlight_noise(width: int, height: int, rgb, seed: int) -> bytearray:
    """Heavy, low-frequency chroma noise, approximated with an upscaled random grid."""
    grid_w, grid_h = max(1, width // 14), max(1, height // 14)
    rnd = random.Random(seed)
    grid = rnd.randbytes(grid_w * grid_h * 3)
    grain = random.Random(seed + 1).randbytes(width * height * 3)
    out = bytearray(len(rgb))
    for row in range(height):
        grid_row = (row * grid_h // height) * grid_w
        for column in range(width):
            grid_index = (grid_row + column * grid_w // width) * 3
            base = (row * width + column) * 3
            for channel in range(3):
                blotch = (grid[grid_index + channel] - 128) * 0.42
                fine = (grain[base + channel] - 128) * 0.13
                out[base + channel] = _clamp(rgb[base + channel] + int(blotch + fine))
    return out


def make_color_chart_stdlib(path: Path) -> None:
    width, height = 1600, 1200
    rgb = bytearray([24, 24, 26] * (width * height))
    patch, gap = 200, 24
    columns, rows = 6, 4
    chart_w = columns * patch + (columns - 1) * gap
    chart_h = rows * patch + (rows - 1) * gap
    x0 = (width - chart_w) // 2
    y0 = 60
    for index, color in enumerate(COLOR_CHECKER):
        column = index % columns
        row = index // columns
        start_x = x0 + column * (patch + gap)
        start_y = y0 + row * (patch + gap)
        for y in range(start_y, start_y + patch):
            line = (y * width + start_x) * 3
            for x in range(start_x, start_x + patch):
                offset = line + (x - start_x) * 3
                rgb[offset : offset + 3] = bytes(color)
    ramp_y = y0 + chart_h + 46
    ramp_h = height - ramp_y - 36
    for x in range(width):
        value = int(round(255 * x / (width - 1)))
        for y in range(ramp_y, ramp_y + ramp_h):
            offset = (y * width + x) * 3
            rgb[offset : offset + 3] = bytes((value, value, value))
    bmp = path.with_suffix(".bmp")
    write_bmp(bmp, width, height, rgb)
    sips("-s", "format", "png", str(bmp), "--out", str(path))
    bmp.unlink(missing_ok=True)


def generate_with_stdlib(source: Path, out_dir: Path) -> None:
    tmpdir = Path(tempfile.mkdtemp(prefix="pixbird-assets-"))
    try:
        width, height, rgb = decode_to_bmp(source, tmpdir)

        log("writing daylight.jpg via sips")
        sips("-s", "format", "jpeg", "-s", "formatOptions", "92", str(source),
             "--out", str(out_dir / "daylight.jpg"))

        log("simulating ISO ~12800 (stdlib fallback)")
        noisy = _noisy_rgb(width, height, rgb, strength=0.42, seed=20240601)
        noisy_bmp = tmpdir / "highiso.bmp"
        write_bmp(noisy_bmp, width, height, noisy)
        sips("-s", "format", "jpeg", "-s", "formatOptions", "92", str(noisy_bmp),
             "--out", str(out_dir / "highiso.jpg"))

        log("simulating low light (stdlib fallback)")
        dark = _darken(width, height, rgb)
        low = _lowlight_noise(width, height, dark, seed=20240602)
        low_bmp = tmpdir / "lowlight.bmp"
        write_bmp(low_bmp, width, height, low)
        sips("-s", "format", "jpeg", "-s", "formatOptions", "92", str(low_bmp),
             "--out", str(out_dir / "lowlight.jpg"))

        log("cropping detail region with sips")
        sips("-s", "format", "jpeg", "-s", "formatOptions", "95",
             "-c", "1200", "1600", "--cropOffset", "648", "960", str(source),
             "--out", str(out_dir / "detail-crop.jpg"))

        log("drawing colour chart (stdlib fallback)")
        make_color_chart_stdlib(out_dir / "color-chart.png")
    finally:
        shutil.rmtree(tmpdir, ignore_errors=True)


# --------------------------------------------------------------------------------------
# Verification + CLI
# --------------------------------------------------------------------------------------


def image_size(path: Path) -> tuple[int, int]:
    if HAS_PILLOW:
        with Image.open(path) as image:
            return image.size
    result = subprocess.run(
        ["sips", "-g", "pixelWidth", "-g", "pixelHeight", str(path)],
        check=True,
        capture_output=True,
        text=True,
    )
    width = height = 0
    for line in result.stdout.splitlines():
        if "pixelWidth:" in line:
            width = int(line.split(":")[1])
        elif "pixelHeight:" in line:
            height = int(line.split(":")[1])
    return width, height


def verify(out_dir: Path) -> bool:
    ok = True
    print("")
    print(f"verifying {out_dir}")
    for name, expected in EXPECTED.items():
        path = out_dir / name
        if not path.exists():
            print(f"  FAIL  {name:16s} missing")
            ok = False
            continue
        size = image_size(path)
        kib = path.stat().st_size / 1024
        dimension_ok = size == expected
        print(
            f"  {'PASS' if dimension_ok else 'FAIL'}  {name:16s} {size[0]}x{size[1]}"
            f" ({size[0]}x{size[1]} expected), {kib:.0f} KiB"
        )
        if not dimension_ok:
            ok = False
    return ok


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--source", type=Path, default=DEFAULT_SOURCE)
    parser.add_argument("--out", type=Path, default=DEFAULT_OUT)
    parser.add_argument("--check", action="store_true", help="only verify the existing generated assets")
    parser.add_argument("--stdlib", action="store_true", help="force the sips + stdlib fallback")
    parser.add_argument("--force", action="store_true", help="regenerate even if assets already exist")
    args = parser.parse_args()

    out_dir: Path = args.out
    if args.check:
        return 0 if verify(out_dir) else 1

    use_pillow = HAS_PILLOW and not args.stdlib
    if not use_pillow and not HAS_PILLOW:
        log("Pillow not found: using the sips + standard-library fallback")

    existing = [name for name in EXPECTED if (out_dir / name).exists()]
    if len(existing) == len(EXPECTED) and not args.force:
        log("all assets already exist (use --force to regenerate)")
        return 0 if verify(out_dir) else 1

    if not args.source.exists():
        print(f"error: source photo not found: {args.source}", file=sys.stderr)
        return 1
    if not shutil.which("sips"):
        print("error: sips is required (macOS only)", file=sys.stderr)
        return 1

    out_dir.mkdir(parents=True, exist_ok=True)
    if use_pillow:
        generate_with_pillow(args.source, out_dir)
    else:
        generate_with_stdlib(args.source, out_dir)
    return 0 if verify(out_dir) else 1


if __name__ == "__main__":
    raise SystemExit(main())
