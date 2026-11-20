#!/usr/bin/env python3
"""Generate the PixBird app icon and Resources/AppIcon.icns.

Design: a dark squircle with a warm amber flying-bird silhouette whose wings break a
thin lens ring — "bird + lens", matching the app's dark UI and amber accent.

Draws every icon size at 4x and downsamples with LANCZOS so edges and the 16/32 px
variants stay crisp. Small sizes use a simplified composition (no lens ring, bolder
bird) so the mark still reads at 16 px.

Usage:
    python3 scripts/make_icon.py                 # build Resources/AppIcon.icns
    python3 scripts/make_icon.py --out <dir>     # keep the generated iconset + master here

Requires Pillow and `iconutil` (macOS). The committed artifacts are
Resources/AppIcon.icns plus Resources/icon/AppIcon-1024.png.
"""
from __future__ import annotations

import argparse
import math
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

try:
    from PIL import Image, ImageDraw, ImageFilter
except ImportError:  # pragma: no cover - friendly message for a missing dependency
    sys.exit(
        "make_icon.py requires Pillow.\n"
        "Use a Python that has Pillow (e.g. the bundled runtime), or rerun the build\n"
        "with an existing Resources/AppIcon.icns in place."
    )

ROOT = Path(__file__).resolve().parent.parent
RESOURCES = ROOT / "Resources"
ICONSET_DIR = RESOURCES / "icon" / "AppIcon.iconset"
MASTER_DIR = RESOURCES / "icon"
ICNS = RESOURCES / "AppIcon.icns"

SUPERSAMPLE = 4

# Palette -------------------------------------------------------------------
BG_TOP = (34, 34, 38)
BG_BOTTOM = (11, 11, 13)
AMBER_LIGHT = (255, 205, 112)
AMBER_MID = (245, 166, 60)
AMBER_DEEP = (214, 126, 30)
RING_AMBER = (247, 178, 82)


def _lerp(a: float, b: float, t: float) -> float:
    return a + (b - a) * t


def _mix(c1, c2, t: float):
    return tuple(int(round(_lerp(c1[i], c2[i], t))) for i in range(3))


def _vertical_gradient(size: int, top, bottom) -> Image.Image:
    column = Image.new("RGB", (1, size))
    px = column.load()
    for y in range(size):
        px[0, y] = _mix(top, bottom, y / max(1, size - 1))
    return column.resize((size, size), Image.Resampling.NEAREST)


def _radial_glow(size: int, center, radius: float, color, peak_alpha: int) -> Image.Image:
    """Soft radial glow on an RGBA layer."""
    glow = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    draw = ImageDraw.Draw(glow)
    steps = 48
    cx, cy = center
    for i in range(steps, 0, -1):
        t = i / steps
        r = radius * t
        alpha = int(peak_alpha * (1 - t) ** 2)
        draw.ellipse(
            (cx - r, cy - r, cx + r, cy + r),
            fill=(color[0], color[1], color[2], alpha),
        )
    return glow.filter(ImageFilter.GaussianBlur(size * 0.02))


def _squircle_mask(size: int) -> Image.Image:
    """Rounded-rect mask with macOS-like continuous corners, antialiased."""
    scale = 4
    big = size * scale
    radius = int(big * 0.225)
    mask = Image.new("L", (big, big), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, big - 1, big - 1), radius=radius, fill=255)
    return mask.resize((size, size), Image.Resampling.LANCZOS)


def _cubic(points, p0, c1, c2, p3, steps=40):
    for i in range(1, steps + 1):
        t = i / steps
        it = 1 - t
        x = it**3 * p0[0] + 3 * it**2 * t * c1[0] + 3 * it * t**2 * c2[0] + t**3 * p3[0]
        y = it**3 * p0[1] + 3 * it**2 * t * c1[1] + 3 * it * t**2 * c2[1] + t**3 * p3[1]
        points.append((x, y))


def _mirror(pts):
    """Mirror a design-space point list around the vertical centre line."""
    return [(1024 - x, y) for (x, y) in reversed(pts)]


def _design_points(size: int, scale: float = 1.0):
    """Bird parts (body + two wings) in a 1024-unit design space, scaled for `size`."""
    u = size / 1024.0

    def p(x, y):
        return (x * u * scale + size * (1 - scale) * 0.5, y * u * scale + size * (1 - scale) * 0.5)

    body = []
    _cubic(body, (512, 504), (536, 512), (550, 534), (556, 566))
    _cubic(body, (556, 566), (558, 600), (556, 625), (556, 650))
    _cubic(body, (556, 650), (558, 680), (552, 696), (548, 714))
    _cubic(body, (548, 714), (550, 760), (550, 790), (552, 820))
    _cubic(body, (552, 820), (540, 800), (528, 772), (512, 756))
    _cubic(body, (512, 756), (496, 772), (484, 800), (472, 820))
    _cubic(body, (472, 820), (474, 790), (474, 760), (476, 714))
    _cubic(body, (476, 714), (472, 696), (468, 680), (468, 650))
    _cubic(body, (468, 650), (468, 625), (466, 600), (468, 566))
    _cubic(body, (468, 566), (474, 534), (490, 512), (512, 504))

    wing = []
    _cubic(wing, (500, 548), (400, 500), (250, 380), (152, 288))
    _cubic(wing, (152, 288), (140, 280), (134, 292), (150, 304))
    _cubic(wing, (150, 304), (290, 420), (410, 530), (505, 628))

    parts = [body, wing, _mirror(wing)]
    return [[p(x, y) for (x, y) in part] for part in parts]


def _amber_bird(size: int, simplified: bool) -> Image.Image:
    """Bird silhouette (body + swept wings) filled with a warm amber gradient."""
    layer = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    scale = 1.12 if simplified else 1.0

    mask = Image.new("L", (size, size), 0)
    mask_draw = ImageDraw.Draw(mask)
    for part in _design_points(size, scale):
        mask_draw.polygon(part, fill=255)

    gradient = _vertical_gradient(size, AMBER_LIGHT, AMBER_DEEP)
    # Slightly warmer towards the centre so the mark has depth.
    glow = _radial_glow(
        size,
        (size * 0.5, size * 0.55),
        size * 0.44,
        AMBER_MID,
        90 if not simplified else 40,
    )
    gradient = gradient.convert("RGBA")
    gradient.alpha_composite(glow)
    layer.paste(gradient.convert("RGB"), (0, 0), mask)
    return layer


def _lens_ring(size: int, simplified: bool) -> Image.Image:
    """Thin amber lens ring behind the bird, with a soft specular glint."""
    layer = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer)
    cx = cy = size / 2
    radius = size * 0.298
    width = max(2, int(round(size * (0.026 if not simplified else 0.020))))
    box = (cx - radius, cy - radius, cx + radius, cy + radius)
    draw.ellipse(box, outline=(RING_AMBER[0], RING_AMBER[1], RING_AMBER[2], 120), width=width)

    glint = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    glint_draw = ImageDraw.Draw(glint)
    glint_draw.arc(box, start=200, end=320, fill=(255, 224, 160, 150), width=max(2, width - 1))
    glint = glint.filter(ImageFilter.GaussianBlur(radius=max(1.0, width * 0.6)))
    layer.alpha_composite(glint)
    return layer


def _lens_disc(size: int, simplified: bool) -> Image.Image:
    """Very subtle darker disc inside the ring, like polished lens glass."""
    layer = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer)
    cx = cy = size / 2
    radius = size * 0.272
    draw.ellipse(
        (cx - radius, cy - radius, cx + radius, cy + radius),
        fill=(24, 24, 27, 150),
    )
    return layer


def render_icon(size: int, simplified: bool = False) -> Image.Image:
    """Render one icon at `size` pixels (drawn supersampled, then downscaled)."""
    big = size * SUPERSAMPLE
    # Background squircle with a vertical gradient and a soft amber glow.
    background = _vertical_gradient(big, BG_TOP, BG_BOTTOM).convert("RGBA")
    glow = _radial_glow(big, (big * 0.5, big * 0.5), big * 0.55, AMBER_DEEP, 34)
    background.alpha_composite(glow)

    if not simplified:
        background.alpha_composite(_lens_disc(big, simplified))
        background.alpha_composite(_lens_ring(big, simplified))
        background.alpha_composite(_amber_bird(big, simplified))
    else:
        # Simplified: bigger bird, thin ring only, no disc.
        background.alpha_composite(_lens_ring(big, simplified))
        background.alpha_composite(_amber_bird(big, simplified))

    icon = Image.new("RGBA", (big, big), (0, 0, 0, 0))
    icon.paste(background, (0, 0), _squircle_mask(big))
    return icon.resize((size, size), Image.Resampling.LANCZOS)


ICON_ENTRIES = [
    ("icon_16x16.png", 16, True),
    ("icon_16x16@2x.png", 32, True),
    ("icon_32x32.png", 32, True),
    ("icon_32x32@2x.png", 64, True),
    ("icon_128x128.png", 128, False),
    ("icon_128x128@2x.png", 256, False),
    ("icon_256x256.png", 256, False),
    ("icon_256x256@2x.png", 512, False),
    ("icon_512x512.png", 512, False),
    ("icon_512x512@2x.png", 1024, False),
]


def build_iconset(iconset_dir: Path) -> Path:
    if iconset_dir.exists():
        shutil.rmtree(iconset_dir)
    iconset_dir.mkdir(parents=True)
    for name, size, simplified in ICON_ENTRIES:
        render_icon(size, simplified=simplified).save(iconset_dir / name, "PNG")
    return iconset_dir


def build_icns(out_dir: Path) -> None:
    """Build Resources/AppIcon.icns; `out_dir` must be a directory we may own fully."""
    iconset = build_iconset(out_dir / "AppIcon.iconset")
    ICNS.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(
        ["iconutil", "-c", "icns", str(iconset), "-o", str(ICNS)],
        check=True,
    )
    print(f"wrote {ICNS}")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--out",
        type=Path,
        default=ROOT / ".build" / "icon",
        help="scratch directory for the generated .iconset and previews (default: .build/icon)",
    )
    args = parser.parse_args()

    out_dir = args.out
    out_dir.mkdir(parents=True, exist_ok=True)
    build_icns(out_dir)

    master = MASTER_DIR / "AppIcon-1024.png"
    master.parent.mkdir(parents=True, exist_ok=True)
    render_icon(1024).save(master, "PNG")
    print(f"wrote {master}")

    # When asked for an explicit preview directory, drop the master + small sizes there too.
    if args.out != ROOT / ".build" / "icon":
        shutil.copy2(master, out_dir / "AppIcon-1024.png")
        for size in (16, 32, 64, 128, 256, 512):
            render_icon(size, simplified=size <= 64).save(out_dir / f"AppIcon-{size}.png", "PNG")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
