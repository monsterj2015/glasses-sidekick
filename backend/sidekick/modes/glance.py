"""glance: "show me X" puts cards on the phone's full-screen view (SPEC section 4, mode 10).

Gen 2 glasses have no display, so the phone is the screen. Each card is sized for a 600x600
in-lens display so the same layouts can move to Meta Ray-Ban Display later. Cards built from
saved data need no model call.
"""

from __future__ import annotations

import re
from typing import Literal

from pydantic import BaseModel

from .. import brain_job
from .base import VOICE, CommandContext, Mode, Reply
from .find import lookup
from .inventory import shopping_list
from .receipt import money
from .util import plural, tidy, when_words

SYSTEM_PROMPT = """\
You fill a small glanceable screen (600 by 600 points) for someone wearing smart glasses. They \
asked to be shown something. Answer with one to three cards. A card must be readable in two \
seconds, so keep every line short.

Card types:
- text: a title and a short body, at most 40 words. For facts, definitions, short answers.
- list: a title and up to 8 items of a few words each. For steps, options, checklists.
- map: a title and `query`, a place name or address the phone can look up. Use it when they ask \
where something is or how to get somewhere.
- timer: a title and `seconds`. Use it when they ask for a timer or countdown.

Fill only the fields a card type uses and leave the others null or empty. `speech` is one short \
sentence said aloud while the card appears, in this voice: {voice} \
If a photo is attached, the request is about it. \
Never show song lyrics: say they need a licensed lyrics service that isn't set up.
""".replace("{voice}", VOICE)

CARD_SIZE = 600
SHOW = re.compile(r"^\W*(?:sidekick\W+)?show\s+me\s+(?P<what>.+?)\W*$", re.IGNORECASE)
TIMER = re.compile(
    r"\b(?:a\s+)?(?:timer|countdown)\b.*?(?P<n>\d+|a|an|one|two|three|five|ten)\s*-?\s*(?P<unit>second|minute|hour)",
    re.IGNORECASE,
)
MAP = re.compile(r"\b(?:a\s+)?(?:map|directions)\s+(?:of|to|for)\s+(?P<place>.+)$", re.IGNORECASE)
WORDS = {"a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "five": 5, "ten": 10}
UNITS = {"second": 1, "minute": 60, "hour": 3600}


class Card(BaseModel):
    type: Literal["text", "list", "image", "map", "timer", "lyrics"]
    title: str
    body: str | None = None
    items: list[str] = []
    capture_id: str | None = None  # image card: the phone loads this capture's photo
    query: str | None = None  # map card
    seconds: int | None = None  # timer card
    attribution: str | None = None  # lyrics card: required by the lyrics licence


class ModelCard(BaseModel):
    type: Literal["text", "list", "map", "timer"]
    title: str
    body: str | None
    items: list[str]
    query: str | None
    seconds: int | None


class GlanceAnswer(BaseModel):
    speech: str
    cards: list[ModelCard]


def local_cards(ctx: CommandContext, what: str) -> tuple[str, list[Card]] | None:
    """Cards built from saved data or the request itself. None if the model is needed."""
    conn = ctx.conn
    low = what.lower()
    if "lyric" in low:
        return (
            "Lyrics aren't set up.",
            [
                Card(
                    type="text",
                    title="Lyrics",
                    body="Lyrics need a licensed lyrics service, and none is connected yet. "
                    "Sidekick never copies lyrics from websites.",
                )
            ],
        )
    m = TIMER.search(low)
    if m:
        n = int(m.group("n")) if m.group("n").isdigit() else WORDS[m.group("n")]
        seconds = n * UNITS[m.group("unit")]
        label = f"{plural(n, m.group('unit'))}"
        return f"Timer for {label}.", [Card(type="timer", title=f"{label} timer", seconds=seconds)]
    m = MAP.search(what)
    if m:
        place = tidy(m.group("place"))
        return f"Here's {place}.", [Card(type="map", title=place, query=place)]
    if "shopping list" in low:
        things = shopping_list(conn)
        said = f"{plural(len(things), 'thing')} on your list." if things else "Your list is empty."
        return said, [Card(type="list", title="Shopping list", items=things or ["Nothing yet"])]
    if "reminder" in low or "what i missed" in low:
        rows = brain_job.open_reminders(conn)
        items = [r["text"] + (f" ({r['due']})" if r["due"] else "") for r in rows[:8]]
        said = plural(len(rows), "reminder") + "."
        return said, [Card(type="list", title="Reminders", items=items or ["All caught up"])]
    if "receipt" in low:
        rows = conn.execute(
            "SELECT * FROM receipts ORDER BY id DESC LIMIT ?", (1 if "last" in low else 6,)
        ).fetchall()
        if not rows:
            return "No receipts yet.", [Card(type="text", title="Receipts", body="None saved yet.")]
        if "last" in low:
            r = rows[0]
            body = (
                f"{money(r['total_cents'])}\n{r['date'] or 'date unknown'}\n{r['category'] or ''}"
            )
            return (
                f"{money(r['total_cents'])} at {r['merchant'] or 'unknown'}.",
                [
                    Card(type="text", title=r["merchant"] or "Last receipt", body=body.strip()),
                    Card(type="image", title="Receipt", capture_id=r["capture_id"]),
                ],
            )
        items = [
            f"{money(r['total_cents'])}  {r['merchant'] or '?'}  {r['date'] or ''}" for r in rows
        ]
        return "Your latest receipts.", [Card(type="list", title="Receipts", items=items)]
    where = re.search(
        r"\bwhere\s+(?:my|the|our)?\s*(?P<item>.+?)\s+(?:is|are)\b|^(?:my|the|our)\s+(?P<item2>.+)$",
        what,
        re.IGNORECASE,
    )
    if where:
        row = lookup(conn, where.group("item") or where.group("item2"))
        if row is not None:
            return (
                f"{row['name'].capitalize()}: {row['place']}.",
                [
                    Card(
                        type="text",
                        title=row["name"].capitalize(),
                        body=f"{row['place']}\nSaved {when_words(row['created_at'])}",
                    ),
                    Card(
                        type="image", title=row["name"].capitalize(), capture_id=row["capture_id"]
                    ),
                ],
            )
    return None


class GlanceMode(Mode):
    name = "glance"
    examples = [
        "show me my shopping list",
        "show me a timer for ten minutes",
        "show me how to tie a bowline",
    ]
    keywords = [r"^\W*(?:sidekick\W+)?show\s+me\b"]
    system_prompt = SYSTEM_PROMPT
    output_schema = GlanceAnswer
    camera = "none"
    tier = "fast"

    def free(self, transcript: str) -> bool:
        m = SHOW.search(transcript)
        low = (m.group("what") if m else "").lower()
        words = ("lyric", "timer", "countdown", "shopping list", "reminder", "receipt", "map of")
        return any(w in low for w in words)

    def handle(self, ctx: CommandContext) -> Reply:
        m = SHOW.search(ctx.transcript)
        what = m.group("what") if m else ctx.transcript
        made = local_cards(ctx, what)
        if made is None:
            from ..images import encode_for_claude

            reply = ctx.claude.ask(
                purpose=self.name,
                tier=self.tier,
                system=SYSTEM_PROMPT,
                text=f"Show me {what}",
                images=[encode_for_claude(i, ctx.settings.quick_image_px) for i in ctx.images[:1]],
                schema=GlanceAnswer,
                max_tokens=4000,
                effort="low",
                capture_id=ctx.capture_id,
            )
            answer = reply.parsed
            assert isinstance(answer, GlanceAnswer)
            made = (answer.speech, [Card(**c.model_dump()) for c in answer.cards[:3]])
        speech, cards = made
        # A card with a photo that has since been deleted would be an empty frame.
        cards = [
            c
            for c in cards
            if c.type != "image"
            or (
                c.capture_id
                and ctx.conn.execute(
                    "SELECT image_path FROM captures WHERE id = ?", (c.capture_id,)
                ).fetchone()["image_path"]
            )
        ]
        shown = []
        for c in cards:
            shown.append(c.title)
            if c.body:
                shown.append(c.body)
            shown += [f"  {item}" for item in c.items]
        return Reply(
            speech,
            "\n".join(shown),
            {"cards": [c.model_dump() for c in cards], "card_size": CARD_SIZE},
        )
