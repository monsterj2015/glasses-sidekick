"""Draws Sidekick's app icon: the lens mark. Run by CI before the app is built, so no
hand-made image is committed.

    python scripts/make_icon.py ios/Sidekick/Assets.xcassets/AppIcon.appiconset/icon-1024.png

The mark is a plain ring with tick marks and a centre dot on a dark radial background. It is
drawn at four times the size and scaled down, which smooths the edges. Needs Pillow.
"""

from __future__ import annotations

import math
import sys
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter

SIZE = 1024
SCALE = 4
TOP = (0x16, 0x26, 0x3F)
EDGE = (0x07, 0x0B, 0x14)
ACCENT = (0x4F, 0xE3, 0xD2)
TICKS = 48
RING = 0.54  # the ring's diameter as a share of the icon's width


def background(side: int) -> Image.Image:
    """Lighter at the top centre, falling off to the app's background colour."""
    small = 256
    image = Image.new("RGB", (small, small))
    pixels = image.load()
    for y in range(small):
        for x in range(small):
            t = min(1.0, math.hypot(x - small / 2, y - small * 0.08) / (small * 0.95))
            pixels[x, y] = tuple(
                round(a + (b - a) * t) for a, b in zip(TOP, EDGE, strict=True)
            )
    return image.resize((side, side), Image.Resampling.BICUBIC)


def draw_icon(size: int = SIZE) -> Image.Image:
    side = size * SCALE
    centre = side / 2
    radius = side * RING / 2
    image = background(side)

    # A soft fill inside the ring, and the glow around it.
    glow = Image.new("RGB", (side, side), (0, 0, 0))
    pen = ImageDraw.Draw(glow)
    box = [centre - radius, centre - radius, centre + radius, centre + radius]
    pen.ellipse(box, fill=tuple(round(c * 0.16) for c in ACCENT))
    pen.ellipse(
        box, outline=tuple(round(c * 0.55) for c in ACCENT), width=round(side * 0.03)
    )
    glow = glow.filter(ImageFilter.GaussianBlur(side * 0.018))
    image = ImageChops.add(image, glow)

    pen = ImageDraw.Draw(image)
    pen.ellipse(box, outline=ACCENT, width=round(side * 0.022))
    for index in range(TICKS):
        angle = index / TICKS * 2 * math.pi - math.pi / 2
        major = index % 6 == 0
        inner = radius + side * 0.055
        outer = inner + side * (0.05 if major else 0.028)
        pen.line(
            [
                (centre + math.cos(angle) * inner, centre + math.sin(angle) * inner),
                (centre + math.cos(angle) * outer, centre + math.sin(angle) * outer),
            ],
            fill=ACCENT if major else (0x5A, 0x6A, 0x8C),
            width=round(side * (0.012 if major else 0.008)),
        )
    dot = side * 0.034
    pen.ellipse(
        [centre - dot, centre - dot, centre + dot, centre + dot], fill=(255, 255, 255)
    )
    # No transparency: iOS wants an opaque square and rounds the corners itself.
    return image.resize((size, size), Image.Resampling.LANCZOS).convert("RGB")


def main() -> None:
    out = Path(sys.argv[1] if len(sys.argv) > 1 else "icon-1024.png")
    out.parent.mkdir(parents=True, exist_ok=True)
    draw_icon().save(out, "PNG")
    print(f"wrote {out}")


if __name__ == "__main__":
    main()
