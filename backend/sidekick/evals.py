"""Accuracy check against the real model. Costs money, so it never runs in tests or CI.

SPEC section 4, mode 1: total and date exactly right on at least 9 of 10 receipts.
"""

from __future__ import annotations

import json
from dataclasses import dataclass
from pathlib import Path

from .claude_client import Claude, ClaudeError
from .config import REPO_ROOT
from .images import load_image
from .modes.receipt import extract, parse_cents, parse_date

RECEIPT_FIXTURES = REPO_ROOT / "backend" / "tests" / "fixtures" / "receipts"
PASS_MARK = 9


@dataclass
class ReceiptResult:
    file: str
    expected_total: int | None
    got_total: int | None
    expected_date: str | None
    got_date: str | None
    cost_usd: float
    error: str = ""

    @property
    def ok(self) -> bool:
        return (
            not self.error
            and self.got_total == self.expected_total
            and self.got_date == self.expected_date
        )


def run_receipt_eval(claude: Claude, folder: Path = RECEIPT_FIXTURES) -> list[ReceiptResult]:
    """Read every fixture receipt with the real model and compare total and date."""
    expected = json.loads((folder / "expected.json").read_text(encoding="utf-8"))
    results = []
    for name, want in sorted(expected.items()):
        want_total = parse_cents(want["total"])
        result = ReceiptResult(name, want_total, None, want["date"], None, 0.0)
        try:
            got, reply = extract(claude, load_image((folder / name).read_bytes()), purpose="eval")
            result.got_total = parse_cents(got.total) if got.is_receipt else None
            result.got_date = parse_date(got.date)
            result.cost_usd = reply.cost_usd
        except ClaudeError as e:
            result.error = str(e)
        results.append(result)
    return results


# Routing and the nightly review: text only, so each run costs about a cent.

# Phrases with no keyword rule, so the router model has to choose. Two answers are accepted
# where either mode would do the job.
ROUTER_PHRASES: list[tuple[str, tuple[str, ...]]] = [
    ("what kind of bird is that", ("ask",)),
    ("how tall is that building", ("ask",)),
    ("translate this sign for me", ("ask",)),
    ("is my monstera getting too much sun", ("plant",)),
    ("why are the leaves on this one turning yellow", ("plant", "ask")),
    ("is she limping or is it just me", ("pet", "ask")),
    ("what do other shops charge for this", ("compare",)),
    ("have I lost track of anything this week", ("brain",)),
    ("what's in the pantry right now", ("inventory",)),
    ("put this on the screen so I can read it", ("glance",)),
    ("ask me some capital cities", ("games",)),
    ("file this bill from lunch under dining", ("receipt",)),
    ("did I leave my charger at the office", ("find",)),
    ("how many calories are in this", ("ask",)),
]


@dataclass
class RouterResult:
    phrase: str
    want: tuple[str, ...]
    got: str

    @property
    def ok(self) -> bool:
        return self.got in self.want


def run_router_eval(claude: Claude) -> list[RouterResult]:
    from .router import match_keywords, route

    results = []
    for phrase, want in ROUTER_PHRASES:
        assert match_keywords(phrase) is None, f"{phrase!r} has a keyword rule; pick another"
        results.append(RouterResult(phrase, want, route(phrase, claude)))
    return results


# What the review should and should not find in the made-up fortnight below.
BRAIN_PLANTED = {
    "return window": ("best buy", "headphone", "return"),
    "promise to Priya": ("priya", "lab report"),
    "gym sign-up deadline": ("gym", "sign up", "sign-up"),
}
BRAIN_DECOYS = ("dinner", "oat milk", "passport")


def seed_brain_fixture(folder: Path):
    """Ten synthetic captures with three follow-ups planted in them. Uses no real model."""
    import io
    from datetime import timedelta

    from PIL import Image

    from .config import Settings
    from .fake_claude import FakeBackend
    from .modes.inventory import InventoryScan, SeenItem
    from .modes.receipt import ReceiptExtraction, ReceiptItem
    from .modes.util import today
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


def run_brain_eval(claude: Claude) -> tuple[dict[str, bool], list[str], list[str]]:
    """Run one review at full price. Returns (planted item -> found, decoys raised, findings)."""
    import tempfile

    from . import brain_job

    with tempfile.TemporaryDirectory() as tmp:
        conn = seed_brain_fixture(Path(tmp))
        try:
            brain_job.review_now(conn, claude)
            found = [r["text"] for r in brain_job.open_reminders(conn) if r["source"] == "brain"]
        finally:
            conn.close()
    lowered = [t.lower() for t in found]
    planted = {
        name: any(any(w in t for w in words) for t in lowered)
        for name, words in BRAIN_PLANTED.items()
    }
    decoys = [d for d in BRAIN_DECOYS if any(d in t for t in lowered)]
    return planted, decoys, found


# --- real photos -------------------------------------------------------------------------------

# Collan's own photos, kept under data/ (gitignored, never committed). Each is run through its
# mode with the real model, in a scratch database so nothing lands in the real one. There is no
# answer key: the replies are printed for a person to judge.
PHOTO_DIR_NAME = "eval_photos"
PHOTO_CHECKS: list[tuple[str, list[tuple[str, bool]]]] = [
    ("fridge", [("inventory the fridge", True)]),
    ("shelf", [("inventory the pantry", True)]),
    ("keys", [("remember my keys are here", True), ("where are my keys?", False)]),
    ("plant", [("check my plant", True)]),
    ("pet", [("check on my pet", True)]),
]
PHOTO_TYPES = (".jpg", ".jpeg", ".png", ".heic")


@dataclass
class PhotoResult:
    name: str
    command: str
    speech: str
    display: str
    mode: str
    cost_usd: float


def find_photos(folder: Path) -> tuple[dict[str, Path], list[str]]:
    """The photos that are there, by name, and the names that are missing."""
    found: dict[str, Path] = {}
    for name, _ in PHOTO_CHECKS:
        for kind in PHOTO_TYPES:
            matches = [p for p in folder.glob(f"{name}*") if p.suffix.lower() == kind]
            if matches:
                found[name] = sorted(matches)[0]
                break
    return found, [name for name, _ in PHOTO_CHECKS if name not in found]


def run_photo_eval(settings, backend, folder: Path) -> tuple[list[PhotoResult], list[str]]:
    import tempfile
    from dataclasses import replace

    from .pipeline import build_deps, handle_command

    found, missing = find_photos(folder)
    results: list[PhotoResult] = []
    with tempfile.TemporaryDirectory() as tmp:
        deps = build_deps(replace(settings, data_dir=Path(tmp)), backend)
        try:
            for name, steps in PHOTO_CHECKS:
                if name not in found:
                    continue
                photo = found[name].read_bytes()
                for command, with_photo in steps:
                    reply = handle_command(deps, command, [photo] if with_photo else [])
                    results.append(
                        PhotoResult(
                            name=name,
                            command=command,
                            speech=reply.speech,
                            display=reply.display,
                            mode=str(reply.data.get("mode", "")),
                            cost_usd=float(reply.data.get("cost_usd") or 0),
                        )
                    )
        finally:
            deps.conn.close()
    return results, missing
