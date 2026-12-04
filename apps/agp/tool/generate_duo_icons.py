#!/usr/bin/env python3
"""Generate Duo's app icons from the quote-pair logo geometry.

The source of truth is docs/design/duo/logo/quote-pair/duo-app-icon.svg. This
script redraws the same shapes with Pillow (no SVG renderer needed) at 8x
supersampling, so every size is drawn for its pixel grid:

* 16 px: the two marks only (no face), on a 100-unit tile.
* 24 px and below: larger eyes, no smile (the sheet's `logoSmall`).
* 32 px and above: the full face, as in duo-app-icon.svg.

OS icons cannot follow the app theme, so they use fixed Avocado colours: a
brown #6B3E23 rounded square, a cream #FBFCF5 "you" and a green #A9C45A Duo.

Usage (from apps/agp):  python3 tool/generate_duo_icons.py
Needs Pillow.
"""

from __future__ import annotations

import io
import math
import struct
from pathlib import Path

from PIL import Image, ImageDraw

TILE = (0x6B, 0x3E, 0x23, 255)
YOU = (0xFB, 0xFC, 0xF5, 255)
DUO = (0xA9, 0xC4, 0x5A, 255)
INK = (0x3B, 0x24, 0x15, 255)
SUPERSAMPLE = 8

APP = Path(__file__).resolve().parent.parent
WINDOWS_ICO = APP / "windows" / "runner" / "resources" / "app_icon.ico"
WINDOWS_SIZES = (16, 24, 32, 48, 64, 256)
LINUX_RUNTIME_PNG = APP / "linux" / "runner" / "resources" / "app_icon.png"
LINUX_HICOLOR = APP / "linux" / "packaging" / "icons" / "hicolor"
LINUX_SIZES = (16, 24, 32, 48, 64, 128, 256)
LINUX_ICON_NAME = "org.agp.notebook.png"


def _quote_mark(steps: int = 48) -> list[tuple[float, float]]:
    """Flatten `M -15 0 A 15 15 0 1 1 15 0 C 15 22 2 38 -17 45
    C -6 35 1 25 0 15 A 15 15 0 0 1 -15 0 Z` into a polygon."""
    pts: list[tuple[float, float]] = []
    # Top half of the head: centre (0, 0), from 180 deg over the top to 360.
    for i in range(steps + 1):
        a = math.pi + math.pi * i / steps
        pts.append((15 * math.cos(a), 15 * math.sin(a)))

    def cubic(p0, p1, p2, p3):
        for i in range(1, steps + 1):
            t = i / steps
            u = 1 - t
            pts.append(
                (
                    u**3 * p0[0] + 3 * u * u * t * p1[0] + 3 * u * t * t * p2[0] + t**3 * p3[0],
                    u**3 * p0[1] + 3 * u * u * t * p1[1] + 3 * u * t * t * p2[1] + t**3 * p3[1],
                )
            )

    cubic((15, 0), (15, 22), (2, 38), (-17, 45))
    cubic((-17, 45), (-6, 35), (1, 25), (0, 15))
    # Close the head: centre (0, 0), clockwise from 90 deg (bottom) to 180.
    for i in range(1, steps + 1):
        a = math.pi / 2 + math.pi / 2 * i / steps
        pts.append((15 * math.cos(a), 15 * math.sin(a)))
    return pts


def _place(points, dx, dy, sx=1.0):
    return [(dx + sx * x, dy + y) for x, y in points]


def _render(size: int, detail: str) -> Image.Image:
    """detail is 'full', 'small' or 'marks'."""
    px = size * SUPERSAMPLE
    img = Image.new("RGBA", (px, px), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)

    if detail == "marks":
        box, radius, offset, scale = 100.0, 20.0, (0.0, 0.0), 1.0
    elif detail == "small":
        box, radius, offset, scale = 112.0, 24.0, (4.0, 6.0), 1.04
    else:
        box, radius, offset, scale = 112.0, 26.0, (10.0, 12.0), 0.92
    k = px / box

    def tx(x, y):
        return ((offset[0] + x * scale) * k, (offset[1] + y * scale) * k)

    draw.rounded_rectangle((0, 0, px - 1, px - 1), radius=radius * k, fill=TILE)
    mark = _quote_mark()
    draw.polygon([tx(*p) for p in _place(mark, 33, 36, -1)], fill=YOU)
    draw.polygon([tx(*p) for p in _place(mark, 67, 36)], fill=DUO)

    def ellipse(cx, cy, rx, ry, fill):
        x0, y0 = tx(67 + cx - rx, 36 + cy - ry)
        x1, y1 = tx(67 + cx + rx, 36 + cy + ry)
        draw.ellipse((x0, y0, x1, y1), fill=fill)

    if detail == "small":
        ellipse(-5.5, -3, 3.2, 4, INK)
        ellipse(4, -3, 3.2, 4, INK)
    elif detail == "full":
        ellipse(-5.5, -3, 2.3, 3.1, INK)
        ellipse(3, -3, 2.3, 3.1, INK)
        # Smile: M-5 4 q3.5 3 7 0, stroke 1.6 with round caps.
        width = 1.6 * scale * k
        smile = []
        for i in range(33):
            t = i / 32
            u = 1 - t
            x = u * u * -5 + 2 * u * t * -1.5 + t * t * 2
            y = u * u * 4 + 2 * u * t * 7 + t * t * 4
            smile.append(tx(67 + x, 36 + y))
        draw.line(smile, fill=INK, width=max(1, round(width)), joint="curve")
        for cx, cy in (smile[0], smile[-1]):
            r = width / 2
            draw.ellipse((cx - r, cy - r, cx + r, cy + r), fill=INK)

    return img.resize((size, size), Image.LANCZOS)


def _detail_for(size: int) -> str:
    if size <= 16:
        return "marks"
    if size <= 24:
        return "small"
    return "full"


def icon(size: int) -> Image.Image:
    return _render(size, _detail_for(size))


def _png_bytes(img: Image.Image) -> bytes:
    buf = io.BytesIO()
    img.save(buf, format="PNG", optimize=True)
    return buf.getvalue()


def write_ico(path: Path, sizes) -> None:
    """Write an ICO whose entries are PNG images, one per size."""
    blobs = [_png_bytes(icon(s)) for s in sizes]
    header = struct.pack("<HHH", 0, 1, len(sizes))
    offset = 6 + 16 * len(sizes)
    entries = b""
    for size, blob in zip(sizes, blobs):
        dim = 0 if size >= 256 else size
        entries += struct.pack("<BBBBHHII", dim, dim, 0, 0, 1, 32, len(blob), offset)
        offset += len(blob)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(header + entries + b"".join(blobs))


def main() -> None:
    write_ico(WINDOWS_ICO, WINDOWS_SIZES)
    LINUX_RUNTIME_PNG.parent.mkdir(parents=True, exist_ok=True)
    icon(256).save(LINUX_RUNTIME_PNG, optimize=True)
    for size in LINUX_SIZES:
        out = LINUX_HICOLOR / f"{size}x{size}" / "apps" / LINUX_ICON_NAME
        out.parent.mkdir(parents=True, exist_ok=True)
        icon(size).save(out, optimize=True)
    print(f"wrote {WINDOWS_ICO.relative_to(APP)} ({', '.join(map(str, WINDOWS_SIZES))})")
    print(f"wrote {LINUX_RUNTIME_PNG.relative_to(APP)} and {len(LINUX_SIZES)} hicolor PNGs")


if __name__ == "__main__":
    main()
