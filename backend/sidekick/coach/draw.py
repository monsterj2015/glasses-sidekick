"""Glance diagrams for the coach: plain PNGs the phone shows as an image card.

Drawn on the PC with Pillow, in the Glance screen's night colours, large enough to read at a
glance. No people, no photos: only what the coach worked out.
"""

from __future__ import annotations

from PIL import Image, ImageDraw, ImageFont

from . import cubemodel as cm

NIGHT = (11, 14, 20)
TEXT = (235, 238, 245)
DIM = (150, 156, 170)
ACCENT = (96, 220, 205)
LINE = (60, 66, 80)
UNKNOWN = (52, 56, 66)

RGB = {
    "white": (240, 240, 236),
    "yellow": (250, 214, 40),
    "red": (214, 40, 46),
    "orange": (250, 134, 30),
    "blue": (30, 92, 220),
    "green": (40, 170, 80),
}
# The usual scheme, for a cube given as face letters with no colours of its own.
STANDARD = {"U": "white", "R": "red", "F": "green", "D": "yellow", "L": "orange", "B": "blue"}

# Where each face sits on the net, in sticker-sized cells (column, row of its top left).
NET = {"U": (3, 0), "L": (0, 3), "F": (3, 3), "R": (6, 3), "B": (9, 3), "D": (3, 6)}


def font(size: int) -> ImageFont.FreeTypeFont:
    return ImageFont.load_default(size=size)


def colours_of(stickers: str, centres: dict[str, str] | None = None) -> list[str | None]:
    """Face letters ("U", "R", ...; "?" unknown) as colour names, by each face's centre."""
    scheme = centres or STANDARD
    return [scheme.get(s) for s in stickers]


def cube_net(colours: list[str | None], moves: list[str] | None = None) -> Image.Image:
    """The cube unfolded on the left, the next moves in words on the right."""
    cell, gap, apart = 44, 4, 34  # a sticker, between stickers, between faces
    width, height = 1200, 720
    img = Image.new("RGB", (width, height), NIGHT)
    draw = ImageDraw.Draw(img)
    left, top = 36, 70
    block = 3 * (cell + gap) + apart
    for f, (col, row) in NET.items():
        base = cm.FACES.index(f) * 9
        fx, fy = left + (col // 3) * block, top + (row // 3) * block
        for i in range(9):
            x = fx + (i % 3) * (cell + gap)
            y = fy + (i // 3) * (cell + gap)
            name = colours[base + i]
            fill = RGB.get(name, UNKNOWN) if name else UNKNOWN
            draw.rounded_rectangle((x, y, x + cell, y + cell), radius=7, fill=fill)
        centre_x = fx + (3 * (cell + gap) - gap) // 2
        draw.text((centre_x, fy - 16), cm.FACE_WORDS[f], font=font(22), fill=DIM, anchor="mm")
    if moves:
        x, y = 4 * block + 60, top
        draw.text((x, y), "Next", font=font(30), fill=DIM)
        y += 50
        for move in moves[:5]:
            draw.text((x, y), move, font=font(64), fill=ACCENT)
            draw.text((x + 130, y + 18), cm.say(move), font=font(30), fill=TEXT)
            y += 84
        if len(moves) > 5:
            draw.text((x, y + 6), f"…then {len(moves) - 5} more", font=font(30), fill=DIM)
    return img


def table(title: str, rows: list[tuple[str, str]], footer: str = "") -> Image.Image:
    """A titled two-column table (what, amount), for bills, recipes and signs."""
    width = 1200
    row_h = 64
    height = max(320, 160 + row_h * len(rows) + (90 if footer else 0))
    img = Image.new("RGB", (width, height), NIGHT)
    draw = ImageDraw.Draw(img)
    draw.text((40, 36), title, font=font(48), fill=TEXT)
    y = 120
    for what, amount in rows:
        draw.text((40, y), what, font=font(38), fill=TEXT)
        draw.text((width - 40, y), amount, font=font(38), fill=ACCENT, anchor="ra")
        y += row_h
        draw.line((40, y - 10, width - 40, y - 10), fill=LINE, width=2)
    if footer:
        draw.text((40, y + 20), footer, font=font(34), fill=DIM)
    return img


def grid(
    title: str,
    cells: list[list[int]],
    given: list[list[bool]],
    mark: tuple[int, int] | None = None,
) -> Image.Image:
    """A 9x9 grid (Sudoku): given digits in white, the coach's in the accent colour."""
    size, cell = 1000, 96
    img = Image.new("RGB", (size, size + 100), NIGHT)
    draw = ImageDraw.Draw(img)
    draw.text((40, 30), title, font=font(42), fill=TEXT)
    left, top = (size - 9 * cell) // 2, 100
    if mark:
        r, c = mark
        x, y = left + c * cell, top + r * cell
        draw.rectangle((x, y, x + cell, y + cell), fill=(30, 60, 66))
    for i in range(10):
        w = 5 if i % 3 == 0 else 1
        draw.line((left, top + i * cell, left + 9 * cell, top + i * cell), fill=DIM, width=w)
        draw.line((left + i * cell, top, left + i * cell, top + 9 * cell), fill=DIM, width=w)
    for r in range(9):
        for c in range(9):
            if cells[r][c]:
                colour = TEXT if given[r][c] else ACCENT
                center = (left + c * cell + cell // 2, top + r * cell + cell // 2)
                draw.text(center, str(cells[r][c]), font=font(58), fill=colour, anchor="mm")
    return img
