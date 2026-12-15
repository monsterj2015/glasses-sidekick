"""Draw the 10 synthetic receipts and expected.json. Every merchant and number is made up.

Run from the repo root:  .venv\\Scripts\\python backend/tests/fixtures/receipts/make_receipts.py
The output is committed, so tests and the eval never need to run this.
"""

from __future__ import annotations

import json
import random
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

HERE = Path(__file__).parent
W = 640
PAD = 36


def font(size: int) -> ImageFont.FreeTypeFont:
    # Pillow's built-in font, so the result does not depend on fonts installed on the PC.
    return ImageFont.load_default(size=size)


def cents(value: int) -> str:
    return f"{value / 100:,.2f}"


# Each receipt: merchant, header lines, printed date text and its ISO form, items as
# (name, qty, cents), tax rate, tip in cents, payment lines, and how the photo is degraded.
RECEIPTS = [
    {
        "merchant": "Green Basket Market",
        "header": ["412 Orchard Lane", "Store #0117"],
        "date_text": "12/03/2026  4:12 PM",
        "date": "2026-12-03",
        "items": [
            ("Whole milk 1 gal", 1, 389),
            ("Eggs large dozen", 1, 349),
            ("Bananas 2.1 lb", 1, 124),
            ("Sourdough loaf", 1, 499),
            ("Cheddar block", 2, 798),
        ],
        "tax": 0.0,
        "payment": ["VISA DEBIT ************4417", "APPROVED"],
        "category": "groceries",
        "effect": "clean",
    },
    {
        "merchant": "Corner Brew Cafe",
        "header": ["88 Mill Street"],
        "date_text": "2026-11-28 08:47",
        "date": "2026-11-28",
        "items": [("Latte 12oz", 1, 475), ("Blueberry muffin", 1, 350)],
        "tax": 0.08,
        "tip": 150,
        "payment": ["Mastercard xxxx 2290"],
        "category": "dining",
        "effect": "tilt",
    },
    {
        "merchant": "Pump & Go Fuel",
        "header": ["Station 42", "1900 Highway 9"],
        "date_text": "Dec 5, 2026 17:30",
        "date": "2026-12-05",
        "items": [("Unleaded 10.412 gal @ 3.199", 1, 3331)],
        "tax": 0.0,
        "payment": ["CREDIT  AMEX ...1008", "AUTH 55172"],
        "category": "gas",
        "effect": "dim",
    },
    {
        "merchant": "Maple Street Pharmacy",
        "header": ["27 Maple Street"],
        "date_text": "11/30/26 10:05",
        "date": "2026-11-30",
        "items": [
            ("Ibuprofen 200mg 100ct", 1, 899),
            ("Toothpaste mint", 2, 758),
            ("Bandages assorted", 1, 429),
        ],
        "tax": 0.0625,
        "payment": ["CASH TENDERED   30.00"],
        "extra": ["Return by 12/30/2026 with receipt"],
        "category": "pharmacy",
        "effect": "noise",
    },
    {
        "merchant": "Hammer & Nail Hardware",
        "header": ["5 Foundry Road"],
        "date_text": "12-07-2026 13:22",
        "date": "2026-12-07",
        "items": [
            ("Wood screws #8 box", 1, 649),
            ("Paint roller 9in", 1, 899),
            ("Interior paint 1 gal", 1, 3498),
            ("Drop cloth", 1, 599),
            ("Sandpaper 120 grit", 3, 1047),
            ("Painter's tape", 2, 1198),
        ],
        "tax": 0.07,
        "payment": ["DEBIT CARD ****7731"],
        "category": "household",
        "effect": "blur",
    },
    {
        "merchant": "Sunrise Diner",
        "header": ["Table 12   Server: R"],
        "date_text": "12/01/2026 9:15 AM",
        "date": "2026-12-01",
        "items": [
            ("Pancake stack", 1, 1095),
            ("Two eggs any style", 1, 695),
            ("Coffee", 2, 590),
            ("Orange juice", 1, 395),
        ],
        "tax": 0.0825,
        "tip": 600,
        "payment": ["VISA 3306"],
        "category": "dining",
        "effect": "tilt",
    },
    {
        "merchant": "Bright Pixel Electronics",
        "header": ["Northgate Mall, Unit 14"],
        "date_text": "06 DEC 2026 15:48",
        "date": "2026-12-06",
        "items": [
            ("USB-C cable 2m", 1, 1299),
            ("Wireless mouse", 1, 2499),
            ("AA batteries 8pk", 1, 899),
        ],
        "tax": 0.0725,
        "payment": ["Apple Pay", "MC CONTACTLESS 9042"],
        "extra": ["Returns within 30 days"],
        "category": "electronics",
        "effect": "clean",
    },
    {
        # The total line is covered by a stain: the right answer is a null total.
        "merchant": "Harbor Fresh Foods",
        "header": ["301 Dock Street"],
        "date_text": "12/08/2026 18:02",
        "date": "2026-12-08",
        "items": [
            ("Salmon fillet 1.2 lb", 1, 1438),
            ("Lemons 3ct", 1, 199),
            ("Asparagus bunch", 1, 349),
            ("Olive oil 500ml", 1, 899),
        ],
        "tax": 0.02,
        "payment": [],
        "category": "groceries",
        "effect": "stain_total",
        "expect_total_null": True,
    },
    {
        # No date is printed anywhere: the right answer is a null date.
        "merchant": "Thread & Needle",
        "header": ["Outlet Store"],
        "date_text": None,
        "date": None,
        "items": [
            ("Crew socks 6pk", 1, 1200),
            ("Plain tee M", 2, 1800),
            ("Denim jeans 32x32", 1, 3999),
        ],
        "tax": 0.06,
        "payment": ["VISA CREDIT ************5521"],
        "category": "clothing",
        "effect": "noise",
    },
    {
        "merchant": "City Books & Paper",
        "header": ["14 Library Row"],
        "date_text": "12/10/2026 11:41",
        "date": "2026-12-10",
        "items": [
            ("Notebook A5 dotted", 2, 1198),
            ("Gel pens 5pk", 1, 749),
            ("Paperback fiction", 1, 1699),
            ("MEMBER DISCOUNT", 1, -365),
        ],
        "tax": 0.065,
        "payment": ["GIFT CARD", "BALANCE 12.33"],
        "category": "other",
        "effect": "dim",
    },
]


def draw_receipt(spec: dict, seed: int) -> tuple[Image.Image, dict]:
    rng = random.Random(seed)
    img = Image.new("RGB", (W, 2000), (250, 249, 244))
    d = ImageDraw.Draw(img)
    ink = (28, 28, 30)
    y = PAD

    def center(text: str, size: int) -> None:
        nonlocal y
        f = font(size)
        d.text(((W - d.textlength(text, font=f)) / 2, y), text, font=f, fill=ink)
        y += int(size * 1.45)

    def row(left: str, right: str = "", size: int = 22) -> int:
        nonlocal y
        f = font(size)
        top = y
        d.text((PAD, y), left, font=f, fill=ink)
        if right:
            d.text((W - PAD - d.textlength(right, font=f), y), right, font=f, fill=ink)
        y += int(size * 1.5)
        return top

    def rule() -> None:
        nonlocal y
        d.line((PAD, y + 4, W - PAD, y + 4), fill=ink, width=1)
        y += 18

    center(spec["merchant"].upper(), 34)
    for line in spec["header"]:
        center(line, 20)
    if spec["date_text"]:
        center(spec["date_text"], 22)
    y += 8
    rule()
    subtotal = 0
    for name, qty, price in spec["items"]:
        subtotal += price
        row(f"{qty} x {name}" if qty > 1 else name, cents(price))
    rule()
    tax = round(subtotal * spec["tax"])
    tip = spec.get("tip", 0)
    total = subtotal + tax + tip
    row("SUBTOTAL", cents(subtotal))
    row("TAX", cents(tax))
    if tip:
        row("TIP", cents(tip))
    total_top = row("TOTAL", f"${cents(total)}", size=30)
    total_bottom = y
    y += 6
    for line in spec["payment"]:
        row(line, size=20)
    for line in spec.get("extra", []):
        row(line, size=20)
    y += 10
    center("THANK YOU", 20)
    img = img.crop((0, 0, W, y + PAD))

    effect = spec["effect"]
    if effect == "stain_total":
        blot = ImageDraw.Draw(img)
        blot.ellipse((W - 330, total_top - 14, W - 6, total_bottom + 10), fill=(58, 40, 26))
        blot.ellipse((W - 380, total_top + 6, W - 250, total_bottom + 26), fill=(66, 46, 30))
    if effect == "tilt":
        img = img.rotate(
            rng.choice([-3.5, 3]),
            expand=True,
            fillcolor=(120, 112, 100),
            resample=Image.Resampling.BICUBIC,
        )
    if effect == "blur":
        img = img.filter(ImageFilter.GaussianBlur(1.1))
    if effect == "dim":
        img = Image.eval(img, lambda v: int(v * 0.62 + 18))
    if effect == "noise":
        px = img.load()
        for _ in range(img.width * img.height // 28):
            x, yy = rng.randrange(img.width), rng.randrange(img.height)
            shade = rng.randrange(90, 200)
            px[x, yy] = (shade, shade, shade)

    # A margin of "table" around the paper, as in a real photo.
    photo = Image.new("RGB", (img.width + 80, img.height + 80), (120, 112, 100))
    photo.paste(img, (40, 40))
    expected = {
        "merchant": spec["merchant"],
        "date": spec["date"],
        "total": None if spec.get("expect_total_null") else cents(total),
        "subtotal": cents(subtotal),
        "tax": cents(tax),
        "tip": cents(tip) if tip else None,
        "category": spec["category"],
        "item_count": len(spec["items"]),
    }
    return photo, expected


def main() -> None:
    expected = {}
    for n, spec in enumerate(RECEIPTS, start=1):
        photo, want = draw_receipt(spec, seed=n)
        name = f"receipt_{n:02d}.jpg"
        photo.save(HERE / name, format="JPEG", quality=82)
        expected[name] = want
    (HERE / "expected.json").write_text(json.dumps(expected, indent=2) + "\n", encoding="utf-8")
    print(f"Wrote {len(expected)} receipts to {HERE}")


if __name__ == "__main__":
    main()
