"""Synthetic data for tests, the review eval and the screenshot tour. No real model, no real data.

Everything here goes through the real pipeline with a FakeBackend, so it looks like what a
phone would have saved. Nothing in it is a real receipt, person or place.
"""

from __future__ import annotations

from datetime import timedelta
from pathlib import Path

from .modes.util import today


def seed_brain_fixture(folder: Path):
    """Ten synthetic captures with three follow-ups planted in them. Uses no real model."""
    import io

    from PIL import Image

    from .config import Settings
    from .fake_claude import FakeBackend
    from .modes.inventory import InventoryScan, SeenItem
    from .modes.receipt import ReceiptExtraction, ReceiptItem
    from .pipeline import build_deps, handle_command

    def receipt(merchant, item, total, days_ago, category, return_in=None):
        day = today() - timedelta(days=days_ago)
        return ReceiptExtraction(
            is_receipt=True,
            merchant=merchant,
            date=day.isoformat(),
            items=[ReceiptItem(name=item, qty=1, price=total)],
            subtotal=total,
            tax="0.00",
            tip=None,
            total=total,
            payment_type="credit",
            card_last4="0000",
            category=category,
            return_by=(today() + timedelta(days=return_in)).isoformat() if return_in else None,
            unreadable_note=None,
        )

    def scan(*names):
        return InventoryScan(items=[SeenItem(name=n, count=1) for n in names], note=None)

    fake = FakeBackend()
    deps = build_deps(Settings(bearer_token="eval", data_dir=folder), fake)
    buf = io.BytesIO()
    Image.new("RGB", (300, 400), "white").save(buf, format="JPEG")
    photo = [buf.getvalue()]
    fake.answers = [
        receipt("Best Buy", "Wireless headphones", "129.99", 12, "electronics", return_in=2),
        receipt("Corner Brew", "Latte", "5.25", 3, "dining"),
        receipt("Corner Brew", "Latte", "6.10", 1, "dining"),
        scan("eggs", "milk", "butter"),
        scan("milk", "butter"),
    ]
    for _ in range(3):
        handle_command(deps, "log this receipt", photo)
    handle_command(deps, "inventory the fridge", photo)
    handle_command(deps, "inventory the fridge", photo)
    handle_command(
        deps, "save that", buffer="I told Priya I'd send her the lab report by Thursday."
    )
    handle_command(deps, "remember my passport is in the top drawer")
    handle_command(deps, "add oat milk to my shopping list")
    handle_command(deps, "remember that the gym flyer says sign up before the 20th")
    handle_command(deps, "save that", buffer="Nothing much, just thinking about dinner.")
    return deps.conn


# What the nightly review found in the tour's fortnight, worded as the review now writes it: a
# short title and the reason apart, one of them past its date.
# (kind, short title, the reason, days from today until due)
TOUR_FINDINGS = [
    (
        "deadline",
        "Retake the stained receipt photo",
        "The Corner Brew total can't be read.",
        -3,
    ),
    (
        "return_deadline",
        "Return the Best Buy headphones",
        "The return window closes in two days.",
        2,
    ),
    (
        "follow_up",
        "Save a spot for your passport",
        "You mentioned the top drawer.",
        None,
    ),
]


def seed_tour(folder: Path):
    """The review eval's fortnight, plus what a review found and a reminder of my own.

    For `scripts/tour_seed.py`: CI starts a second `serve --fake` on this folder, and the
    screenshot tour photographs it. Returns the open connection.
    """
    from .brain_job import BrainFindings, Finding, store_findings

    conn = seed_brain_fixture(folder)
    findings = [
        Finding(
            kind=kind,
            text=text,
            why=why,
            due=(today() + timedelta(days=days)).isoformat() if days is not None else None,
            capture_ids=[],
        )
        for kind, text, why, days in TOUR_FINDINGS
    ]
    store_findings(conn, BrainFindings(items=findings))
    conn.execute(
        "INSERT INTO reminders (source, kind, text, due, created_at)"
        " VALUES ('me', 'reminder', ?, ?, ?)",
        (
            "Call the dentist about the cleaning",
            (today() + timedelta(days=1)).isoformat(),
            f"{today().isoformat()}T09:00:00+00:00",
        ),
    )
    conn.commit()
    return conn
