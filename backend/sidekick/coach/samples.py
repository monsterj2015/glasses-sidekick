"""Synthetic photos for the Visual Coach's readers, with what each should be read as.

Drawn here with Pillow (no real receipts, signs or people), slightly turned and unevenly lit
so they are not perfectly flat scans. Used by `sidekick eval coach` (the real model, a few
cents) and nothing else.
"""

from __future__ import annotations

import random
from dataclasses import dataclass
from fractions import Fraction

from PIL import Image, ImageDraw, ImageFilter, ImageFont

from .draw import RGB


@dataclass
class Sample:
    name: str
    kind: str  # the puzzle that reads it
    image: Image.Image
    truth: dict


def _font(size: int) -> ImageFont.FreeTypeFont:
    return ImageFont.load_default(size=size)


def _as_photo(img: Image.Image, seed: int, angle: float = 4.0) -> Image.Image:
    """A little turn, a soft blur and a light falling off to one side."""
    rng = random.Random(seed)
    turned = img.rotate(rng.uniform(-angle, angle), expand=True, fillcolor=(120, 116, 108))
    shade = Image.linear_gradient("L").rotate(90).resize(turned.size)
    dark = Image.new("RGB", turned.size, (40, 38, 34))
    lit = Image.composite(turned, dark, shade.point(lambda v: 170 + v // 3))
    return lit.filter(ImageFilter.GaussianBlur(0.6))


def cube_face() -> Sample:
    colours = ["red", "white", "blue", "orange", "green", "yellow", "green", "red", "white"]
    img = Image.new("RGB", (900, 900), (120, 116, 108))
    draw = ImageDraw.Draw(img)
    draw.rounded_rectangle((150, 150, 750, 750), radius=40, fill=(18, 18, 18))
    for i, name in enumerate(colours):
        x, y = 175 + (i % 3) * 190, 175 + (i // 3) * 190
        draw.rounded_rectangle((x, y, x + 170, y + 170), radius=22, fill=RGB[name])
    return Sample("cube face", "cube", _as_photo(img, 1), {"stickers": colours})


# A warm indoor bulb: red kept, green and blue cut. White comes out yellowish and red drifts
# toward orange, as on Collan's real cube on Dec 19.
WARM = (1.0, 0.72, 0.38)


# A real cube's plastic, not ideal colours: its red leans orange (the review's case).
REAL_CUBE = {**RGB, "red": (235, 95, 45), "orange": (250, 150, 40), "white": (230, 228, 220)}


def cube_photo(
    colours: list[str],
    warm: tuple[float, float, float] = WARM,
    exposure: float = 1.0,
    palette: dict[str, tuple[int, int, int]] | None = None,
) -> tuple[Image.Image, list[list[float]]]:
    """A face of nine stickers under a coloured light, and where its corners are (fractions of
    the photo, top left, top right, bottom right, bottom left)."""
    img = Image.new("RGB", (900, 900), (120, 116, 108))
    draw = ImageDraw.Draw(img)
    draw.rounded_rectangle((150, 150, 750, 750), radius=40, fill=(18, 18, 18))
    for i, name in enumerate(colours):
        x, y = 175 + (i % 3) * 190, 175 + (i // 3) * 190
        draw.rounded_rectangle((x, y, x + 170, y + 170), radius=22, fill=(palette or RGB)[name])
    lit = Image.merge(
        "RGB",
        [
            band.point(lambda v, k=k: min(255, int(v * k * exposure)))
            for band, k in zip(img.split(), warm, strict=True)
        ],
    )
    side = [150 / 900, 750 / 900]
    corners = [[side[0], side[0]], [side[1], side[0]], [side[1], side[1]], [side[0], side[1]]]
    return lit.filter(ImageFilter.GaussianBlur(1.0)), corners


def bill() -> Sample:
    lines = [
        ("CORNER BISTRO", ""),
        ("", ""),
        ("Burger", "14.50"),
        ("Caesar salad", "12.00"),
        ("2 Iced tea", "7.00"),
        ("", ""),
        ("Subtotal", "33.50"),
        ("Tax", "2.76"),
        ("Total", "36.26"),
    ]
    img = Image.new("RGB", (700, 900), (245, 243, 236))
    draw = ImageDraw.Draw(img)
    y = 60
    for left, right in lines:
        draw.text((60, y), left, font=_font(40), fill=(30, 30, 30))
        if right:
            draw.text((640, y), right, font=_font(40), fill=(30, 30, 30), anchor="ra")
        y += 80
    truth = {"subtotal_cents": 3350, "tax_cents": 276, "total_cents": 3626}
    return Sample("bill", "bill", _as_photo(img, 2), truth)


def recipe() -> Sample:
    rows = [
        ("1 1/2", "cups", "flour"),
        ("2", "tsp", "baking powder"),
        ("3", "tbsp", "sugar"),
        ("1 1/4", "cups", "milk"),
        ("1", "", "egg"),
    ]
    img = Image.new("RGB", (900, 760), (252, 248, 232))
    draw = ImageDraw.Draw(img)
    draw.text((60, 50), "Pancakes", font=_font(64), fill=(60, 40, 30))
    draw.text((60, 140), "Serves 4", font=_font(36), fill=(90, 70, 60))
    y = 230
    for amount, unit, name in rows:
        draw.text(
            (60, y), f"{amount} {unit} {name}".replace("  ", " "), font=_font(40), fill=(30, 30, 30)
        )
        y += 80
    amounts = {
        "flour": Fraction(3, 2),
        "baking powder": Fraction(2),
        "sugar": Fraction(3),
        "milk": Fraction(5, 4),
        "egg": Fraction(1),
    }
    truth = {"serves": 4, "amounts": amounts}
    return Sample("recipe card", "recipe", _as_photo(img, 3), truth)


def parking_sign() -> Sample:
    img = Image.new("RGB", (620, 900), (150, 156, 160))
    draw = ImageDraw.Draw(img)
    draw.rectangle((60, 40, 560, 860), fill=(250, 250, 248), outline=(30, 30, 30), width=6)
    red, green = (200, 30, 36), (24, 120, 60)
    draw.text((310, 110), "NO PARKING", font=_font(58), fill=red, anchor="mm")
    draw.text((310, 190), "4PM - 6PM", font=_font(52), fill=red, anchor="mm")
    draw.text((310, 260), "MON - FRI", font=_font(52), fill=red, anchor="mm")
    draw.line((90, 330, 530, 330), fill=(30, 30, 30), width=4)
    draw.text((310, 420), "2 HOUR", font=_font(64), fill=green, anchor="mm")
    draw.text((310, 500), "PARKING", font=_font(64), fill=green, anchor="mm")
    draw.text((310, 590), "8AM - 6PM", font=_font(52), fill=green, anchor="mm")
    draw.text((310, 670), "EXCEPT SUNDAY", font=_font(44), fill=green, anchor="mm")
    truth = {
        "no_parking": ("16:00", "18:00", {"mon", "tue", "wed", "thu", "fri"}),
        "time_limit": ("08:00", "18:00", 120),
    }
    return Sample("parking sign", "parking", _as_photo(img, 4, 3.0), truth)


SUDOKU_ROWS = [
    "53..7....",
    "6..195...",
    ".98....6.",
    "8...6...3",
    "4..8.3..1",
    "7...2...6",
    ".6....28.",
    "...419..5",
    "....8..79",
]


def sudoku() -> Sample:
    cell = 90
    img = Image.new("RGB", (cell * 9 + 80, cell * 9 + 80), (248, 248, 244))
    draw = ImageDraw.Draw(img)
    for i in range(10):
        w = 6 if i % 3 == 0 else 2
        draw.line((40, 40 + i * cell, 40 + 9 * cell, 40 + i * cell), fill=(20, 20, 20), width=w)
        draw.line((40 + i * cell, 40, 40 + i * cell, 40 + 9 * cell), fill=(20, 20, 20), width=w)
    for r, row in enumerate(SUDOKU_ROWS):
        for c, ch in enumerate(row):
            if ch != ".":
                centre = (40 + c * cell + cell // 2, 40 + r * cell + cell // 2)
                draw.text(centre, ch, font=_font(58), fill=(20, 20, 20), anchor="mm")
    return Sample("sudoku", "sudoku", _as_photo(img, 5, 2.0), {"rows": SUDOKU_ROWS})


def all_samples() -> list[Sample]:
    return [cube_face(), bill(), recipe(), parking_sign(), sudoku()]


# --- The check -----------------------------------------------------------------------------


@dataclass
class Checked:
    name: str
    ok: bool
    detail: str
    cost: float


def _compare(sample: Sample, parsed) -> tuple[bool, str]:
    from .recipe import amount

    t = sample.truth
    if sample.kind == "cube":
        ok = list(parsed.stickers) == t["stickers"]
        return ok, f"read {parsed.stickers}"
    if sample.kind == "bill":
        got = {k: getattr(parsed, k) for k in t}
        return got == t, f"read {got}"
    if sample.kind == "recipe":
        got = {i.name.lower(): amount(i.amount) for i in parsed.ingredients}
        wrong = [n for n, v in t["amounts"].items() if got.get(n) != v]
        ok = parsed.serves == t["serves"] and not wrong
        return ok, f"serves {parsed.serves}; wrong: {wrong or 'none'}"
    if sample.kind == "parking":
        rules = {r.kind: r for r in parsed.rules}
        ban, limit = rules.get("no_parking"), rules.get("time_limit")
        ok = bool(
            ban
            and (ban.start, ban.end) == t["no_parking"][:2]
            and set(ban.days) == t["no_parking"][2]
            and limit
            and (limit.start, limit.end) == t["time_limit"][:2]
            and limit.limit_minutes == t["time_limit"][2]
        )
        return (
            ok,
            f"read {[(r.kind, r.start, r.end, r.days, r.limit_minutes) for r in parsed.rules]}",
        )
    got = [r.replace("0", ".") for r in parsed.rows]
    wrong = [i + 1 for i, (a, b) in enumerate(zip(got, t["rows"], strict=False)) if a != b]
    return not wrong and len(got) == 9, f"rows wrong: {wrong or 'none'}"


def run_coach_eval(claude) -> list[Checked]:
    """Each synthetic photo through its puzzle's reader on the real smart model."""
    from ..images import encode_for_claude
    from . import PUZZLES
    from .engine import NEVER_PEOPLE

    out = []
    for sample in all_samples():
        puzzle = PUZZLES[sample.kind]
        reply = claude.ask(
            purpose="eval",
            tier="smart",
            system=puzzle.reader_prompt + "\n\n" + NEVER_PEOPLE,
            text="The wearer said: help me with this",
            images=[encode_for_claude(sample.image, claude.settings.detail_image_px)],
            schema=puzzle.schema,
            max_tokens=3000,
            effort="low",
        )
        ok, detail = _compare(sample, reply.parsed)
        out.append(Checked(sample.name, ok, detail, reply.cost_usd))
    return out
