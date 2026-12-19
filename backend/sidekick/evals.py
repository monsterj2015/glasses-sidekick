"""Accuracy check against the real model. Costs money, so it never runs in tests or CI.

SPEC section 4, mode 1: total and date exactly right on at least 9 of 10 receipts.
"""

from __future__ import annotations

import json
from dataclasses import dataclass
from pathlib import Path

from .claude_client import Claude, ClaudeError, captured
from .config import REPO_ROOT
from .images import load_image
from .modes.receipt import extract, parse_cents, parse_date
from .modes.util import today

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
    ("did the Lakers win last night", ("live",)),
    ("is it going to be nice out this weekend", ("live",)),
    ("what is Apple stock doing this morning", ("live",)),
    ("put this on the screen so I can read it", ("glance",)),
    ("ask me some capital cities", ("games",)),
    ("file this bill from lunch under dining", ("receipt",)),
    ("did I leave my charger at the office", ("find",)),
    ("how many calories are in this", ("ask",)),
    # Plain questions that skip the routing call (router.simple_ask), and near misses that
    # must still reach the model.
    ("why is the sky blue", ("ask",)),
    ("who wrote pride and prejudice", ("ask",)),
    ("how many legs does a spider have", ("ask",)),
    ("is the pharmacy on main street open", ("live",)),
    ("how long can a cactus go without water", ("plant", "ask")),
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


# --- the deep tier -----------------------------------------------------------------------------

# One "think hard" question with a checkable answer, text only: about 15 cents on Fable 5.2.
DEEP_QUESTION = (
    "think hard about this: a loan of 12,000 dollars at 6 percent a year, paid off in equal "
    "monthly payments over 3 years. Is the monthly payment above or below 370 dollars?"
)
DEEP_WANT = "below"  # about $365.06


def run_deep_eval(claude: Claude) -> tuple[bool, str, list[str], float]:
    """Ask the deep tier one question. Returns (right, speech, what was said while it worked,
    cost)."""
    import tempfile
    from dataclasses import replace

    from .pipeline import build_deps, handle_command

    heard: list[str] = []
    with tempfile.TemporaryDirectory() as tmp:
        # The configured deep model and prices, in a scratch database.
        deps = build_deps(replace(claude.settings, data_dir=Path(tmp), deep=True), claude.backend)
        reply = handle_command(deps, DEEP_QUESTION, [], on_speech=heard.append)
        cost = float(reply.data.get("cost_usd", 0.0))
        right = DEEP_WANT in reply.speech.lower() and reply.data.get("mode") == "deep"
        deps.conn.close()
    return right, reply.speech, heard, cost


# --- the commitment catcher --------------------------------------------------------------------

# Three saved notes with three promises planted among decoys. Text only, on the fast model:
# well under a cent for the lot.
PROMISE_NOTES = [
    "[12:03:41] Speaker 1: I told Priya I'd send her the lab report by Thursday.\n"
    "[12:03:50] Speaker 1: Nothing much else, just thinking out loud about dinner.",
    "[18:20:02] Speaker 1: Jake, I'll bring the charger to the game tomorrow.\n"
    "[18:20:10] Speaker 2: Cool. And I should really clean the garage some weekend.\n"
    "[18:20:15] Speaker 1: Maybe I'll start running again, who knows.",
    "[09:10:00] Speaker 1: Sam said he'd pay me back the forty dollars on Friday.\n"
    "[09:10:08] Speaker 1: Is the gym open on Sunday?",
]
# For each planted promise: words that must appear in its text, and whether it is the wearer's.
PROMISE_PLANTED = {
    "lab report for Priya": (("lab report",), True),
    "charger for Jake": (("charger",), True),
    "Sam's forty dollars": (("forty", "40"), False),
}
PROMISE_DECOYS = ("garage", "running", "dinner", "gym")


def run_promise_eval(claude: Claude) -> tuple[dict[str, bool], list[str], list[str], float]:
    """Read the three notes with the real fast model. Returns (planted -> caught, decoys
    raised, the promises' texts, cost)."""
    from .promises import SYSTEM_PROMPT, Promises

    found: list[str] = []
    mine: list[bool] = []
    cost = 0.0
    for note in PROMISE_NOTES:
        reply = claude.ask(
            purpose="eval",
            tier="fast",
            system=SYSTEM_PROMPT,
            text=f"Today is {today().isoformat()} ({today().strftime('%A')}).\n\n{captured(note)}",
            schema=Promises,
            max_tokens=1500,
            effort="low",
        )
        assert isinstance(reply.parsed, Promises)
        cost += reply.cost_usd
        for item in reply.parsed.items:
            found.append(f"{'I' if item.mine else item.who or 'someone'}: {item.what} by {item.by}")
            mine.append(item.mine)
    lowered = [t.lower() for t in found]
    planted = {
        name: any(
            any(w in t for w in words) and is_mine == m for t, m in zip(lowered, mine, strict=True)
        )
        for name, (words, is_mine) in PROMISE_PLANTED.items()
    }
    decoys = [d for d in PROMISE_DECOYS if any(d in t for t in lowered)]
    return planted, decoys, found, cost


# --- spaced review ------------------------------------------------------------------------------

# Three saved notes, each with one fact worth keeping, and a word its answer must hold. Text
# only, on the fast model: well under a cent for the lot.
REVIEW_NOTES = [
    ("The wifi password at the cabin is trout42.", ("trout42", "trout 42")),
    (
        "[12:03:41] Speaker 1: So the dentist moved my cleaning to Thursday at four.\n"
        "[12:03:50] Speaker 2: OK, I'll put it on the calendar.",
        ("thursday",),
    ),
    ("Priya's flight lands at gate B12, and she likes oat milk in her coffee.", ("b12", "oat")),
]


def run_review_eval(claude: Claude) -> tuple[list[tuple[str, str, bool]], float]:
    """Turn the three notes into quizzes with the real fast model. Returns (question, answer,
    whether the answer holds the fact and the question does not give it away) for each note,
    and the cost."""
    from .review import SYSTEM_PROMPT, Quiz

    made: list[tuple[str, str, bool]] = []
    cost = 0.0
    for note, facts in REVIEW_NOTES:
        reply = claude.ask(
            purpose="eval",
            tier="fast",
            system=SYSTEM_PROMPT,
            text=captured(note),
            schema=Quiz,
            max_tokens=1500,
            effort="low",
        )
        assert isinstance(reply.parsed, Quiz)
        cost += reply.cost_usd
        question, answer = reply.parsed.question.strip(), reply.parsed.answer.strip()
        told = any(fact in answer.lower() for fact in facts)
        given_away = any(fact in question.lower() for fact in facts)
        made.append((question, answer, bool(question) and told and not given_away))
    return made, cost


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


# --- latency -----------------------------------------------------------------------------------

LATENCY_QUESTION = "what is this?"


@dataclass
class LatencyRun:
    """Milliseconds from the command arriving to each point, for one quick question."""

    route_ms: int  # the mode is known
    first_text_ms: int  # the first sentence of the reply is known
    first_audio_ms: int  # audio for the first thing to be said is ready to send
    done_ms: int  # everything is ready
    cost_usd: float
    speech: str


def run_latency_eval(
    settings, backend, speaker, photo: bytes | None, runs: int = 5, question: str = LATENCY_QUESTION
) -> dict:
    """Time a quick question the old way and the new way, with the real model and voice.

    Old: a routing call, a 1024 px image, wait for the whole answer, then make all its audio.
    New: no routing call for a plain question, a 768 px image, and audio for the first sentence
    made as soon as that sentence exists.

    This times the PC's share only. Taking the photo, the upload and starting playback happen
    on the phone, which logs them itself (dashboard, Speed page).

    With `photo` None the question goes with no photo, as a spoken question with no visual
    word does from the phone.
    """
    import tempfile
    import time
    from dataclasses import replace

    from .pipeline import build_deps, handle_command
    from .router import route
    from .speech_stream import split_sentences

    def ms(since: float) -> int:
        return round((time.perf_counter() - since) * 1000)

    def cost(deps) -> float:
        return float(
            deps.conn.execute("SELECT COALESCE(SUM(cost_usd), 0) FROM usage").fetchone()[0]
        )

    out: dict[str, list[LatencyRun]] = {"before": [], "after": []}
    photos = [photo] if photo is not None else []
    with tempfile.TemporaryDirectory() as tmp:
        old = build_deps(
            replace(settings, data_dir=Path(tmp) / "old", quick_image_px=1024), backend
        )
        new = build_deps(replace(settings, data_dir=Path(tmp) / "new"), backend)
        try:
            for _ in range(runs):
                spent = cost(old)
                start = time.perf_counter()
                route(question, old.claude, shortcut=False)
                routed = ms(start)
                reply = handle_command(old, question, photos)
                text = ms(start)
                speaker.speak(reply.speech)
                audio = ms(start)
                out["before"].append(
                    LatencyRun(routed, text, audio, audio, cost(old) - spent, reply.speech)
                )

                spent = cost(new)
                first: list[int] = []
                sentences: list[str] = []
                start = time.perf_counter()

                def heard(sentence: str, start=start, first=first, sentences=sentences) -> None:
                    if not first:
                        first.append(ms(start))
                    sentences.append(sentence)

                reply = handle_command(new, question, photos, on_speech=heard)
                whole = ms(start)
                said = sentences or split_sentences(reply.speech)
                # On the server the audio is made on another thread while the answer is still
                # being written, so the first audio is ready this long after its sentence.
                made = time.perf_counter()
                speaker.speak(said[0])
                first_tts = ms(made)
                made = time.perf_counter()
                for sentence in said[1:]:
                    speaker.speak(sentence)
                rest_tts = ms(made)
                first_text = first[0] if first else whole
                out["after"].append(
                    LatencyRun(
                        route_ms=reply.data["timings"]["routed"],
                        first_text_ms=first_text,
                        first_audio_ms=first_text + first_tts,
                        done_ms=max(whole, first_text + first_tts + rest_tts),
                        cost_usd=cost(new) - spent,
                        speech=reply.speech,
                    )
                )
        finally:
            old.conn.close()
            new.conn.close()
    return out
