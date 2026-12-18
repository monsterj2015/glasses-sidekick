"""find: "remember my keys are here" and "where are my keys?" (SPEC section 4, mode 2)."""

from __future__ import annotations

import re

from pydantic import BaseModel

from ..db import now_iso
from ..images import encode_for_claude
from .base import CommandContext, Mode, Reply
from .util import key, tidy, when_words

SYSTEM_PROMPT = """\
You help a smart-glasses wearer remember where they put things. They said where an item is \
and sent a photo taken from their point of view. Describe the spot in one short phrase that \
would let them walk straight to it later, such as "on the kitchen counter, left of the toaster" \
or "top shelf of the hall closet". Name the surface or furniture and one nearby landmark. \
Do not mention people. If the photo is too dark or blurred to tell, answer "unclear".
"""

REMEMBER = re.compile(
    r"\bremember\s+(?:that\s+)?(?:where\s+)?(?P<item>.+?)\s+(?:is|are)\s+(?P<place>.+)$",
    re.IGNORECASE,
)
REMEMBER_HERE = re.compile(
    r"\bremember\s+(?:where\s+)?(?:i\s+(?:put|left)\s+)?(?P<item>.+?)$", re.IGNORECASE
)
WHERE = re.compile(
    r"\bwhere(?:'s|\s+is|\s+are|\s+did\s+i\s+(?:put|leave))\s+(?P<item>.+?)\W*$", re.IGNORECASE
)
THAT = re.compile(r"\bremember\s+that\s+(?P<fact>.+)$", re.IGNORECASE)
HERE = re.compile(r"^(?:right\s+)?(?:here|there)\b", re.IGNORECASE)

# Saying where something is, without "remember": "I left my keys on the desk", "I put my wallet
# in the car", "my keys are on the counter", "I parked on level 3". A statement only: a
# question ("are my keys on the counter?") never saves. These strings go to the phone in the
# keyword rules, so they stay ICU-compatible (no named groups, no lookbehind).
LEAD = r"^\W*(?:sidekick\W+)?"
# Not "set": "I set the timer on the oven" is not where something is.
PUT_VERB = r"(?:left|put|placed|dropped|stashed|hid|hung|stuck|kept|parked)"
PREP = r"(?:on top of|in front of|next to|on|in|inside|under|underneath|behind|beside|by|near|at)"
# Things that are not places: "I put eggs on the shopping list" belongs to inventory.
NOT_PLACE = (
    r"(?![^?]*\b(?:list|calendar|schedule|budget|hold)\b)"
    # People and events are not things to find: "my mom is in the kitchen", "my flight is at
    # the airport".
    r"(?![^?]*\b(?:my|our|the)\s+(?:mom|mum|dad|mother|father|parents?|sister|brother|wife|"
    r"husband|partner|son|daughter|kids?|children|baby|friends?|boss|family|grandma|grandpa|"
    r"meeting|flight|appointment|class|party|train|bus|game|shift|interview|lunch|dinner)\b)"
    # Times are not places: "in an hour", "at 5".
    r"(?![^?]*\b(?:in|at)\s+(?:an?|\d+|a few|two|three)\s+(?:hours?|minutes?|days?|weeks?)\b)"
    r"(?![^?]*\bat\s+\d)"
)
SAID_LEFT = (
    LEAD + NOT_PLACE + r"i(?:'ve| have)?\s+(?:just\s+)?" + PUT_VERB + r"\s+(?:my|the|our)\s+"
    r"[^?]+?\s+" + PREP + r"\s+[^?]+$"
)
SAID_IS = (
    LEAD
    + NOT_PLACE
    + r"(?:my|our)\s+[^?]{1,40}?\s+(?:is|are)\s+(?:still\s+)?"
    + PREP
    + r"\s+(?:the|my|our|a|an)\s+[^?]+$"
)
SAID_PARKED = LEAD + r"i(?:'ve| have)?\s+(?:just\s+)?parked\s+(?:on|in|at|by|near|outside)\b[^?]*$"
SAID_SPOT = re.compile(
    LEAD + r"i(?:'ve| have)?\s+(?:just\s+)?" + PUT_VERB + r"\s+(?P<item>(?:my|the|our)\s+.+?)\s+"
    r"(?P<place>" + PREP + r"\s+.+?)\W*$"
    r"|" + LEAD + r"(?P<item2>(?:my|our)\s+.+?)\s+(?:is|are)\s+(?:still\s+)?"
    r"(?P<place2>" + PREP + r"\s+.+?)\W*$"
    r"|" + LEAD + r"i(?:'ve| have)?\s+(?:just\s+)?parked\s+(?P<place3>(?:on|in|at|by|near|"
    r"outside)\b.+?)\W*$",
    re.IGNORECASE,
)


def said_spot(transcript: str) -> tuple[str, str] | None:
    """The item and the place from "I left my keys on the desk", or None."""
    if "?" in transcript or not any(
        re.search(p, transcript, re.IGNORECASE) for p in (SAID_LEFT, SAID_IS, SAID_PARKED)
    ):
        return None
    m = SAID_SPOT.search(transcript)
    if m is None:
        return None
    if m.group("place3"):
        return "car", m.group("place3").strip(" .!")
    item = m.group("item") or m.group("item2")
    place = m.group("place") or m.group("place2")
    return tidy(item), place.strip(" .!")


class Spot(BaseModel):
    place: str


def lookup(conn, name: str):
    """The newest saved spot for an item: exact name first, then a partial match."""
    k = key(name)
    if not k:
        return None
    row = conn.execute(
        "SELECT * FROM items WHERE name_key = ? ORDER BY created_at DESC, id DESC LIMIT 1", (k,)
    ).fetchone()
    if row is None:
        row = conn.execute(
            "SELECT * FROM items WHERE name_key LIKE ? OR ? LIKE '%' || name_key || '%'"
            " ORDER BY created_at DESC, id DESC LIMIT 1",
            (f"%{k}%", k),
        ).fetchone()
    return row


def seen_in_frames(conn, name: str):
    """The newest memory-mode frame whose on-device labels mention the item."""
    words = key(name).split()
    if not words:
        return None
    query = " AND ".join(f'"{w}"*' for w in words)
    return conn.execute(
        "SELECT c.* FROM search s JOIN captures c ON c.id = s.capture_id"
        " WHERE s.text MATCH ? AND c.mode = 'memory' AND c.image_path IS NOT NULL"
        " ORDER BY c.created_at DESC LIMIT 1",
        (query,),
    ).fetchone()


class FindMode(Mode):
    name = "find"
    offline = "keep"
    examples = [
        "remember my keys are here",
        "I left my keys on the desk",
        "where are my keys?",
        "where did I leave my wallet?",
    ]
    keywords = [
        r"\bremember\b.+\b(?:is|are|here)\b",
        r"\bremember\s+that\b",
        r"\bwhere(?:'s| is| are| did i)\b.+",
        SAID_LEFT,
        SAID_IS,
        SAID_PARKED,
    ]
    system_prompt = SYSTEM_PROMPT
    output_schema = Spot
    camera = "stream"
    no_photo = [
        r"\bwhere(?:'s| is| are| did i)\b",
        r"\bremember\s+that\b",
        # The place is in the words, so no photo is needed.
        SAID_LEFT,
        SAID_IS,
        SAID_PARKED,
    ]
    tier = "fast"

    def free(self, transcript: str) -> bool:
        return bool(WHERE.search(transcript) or THAT.search(transcript) or said_spot(transcript))

    def handle(self, ctx: CommandContext) -> Reply:
        where = WHERE.search(ctx.transcript)
        if where:
            return self._where(ctx, tidy(where.group("item")))
        m = REMEMBER.search(ctx.transcript)
        if m:
            return self._remember(ctx, tidy(m.group("item")), m.group("place").strip(" .!"))
        m = THAT.search(ctx.transcript)
        if m:
            # "Remember that the gym sign-up closes on the 20th": a fact, not a place.
            fact = m.group("fact").strip(" .!")
            fact = fact[0].upper() + fact[1:]
            return Reply(
                "Noted.", f"Noted:\n{fact}", {"saved": True, "note": fact}, search_text=fact
            )
        spot = said_spot(ctx.transcript)
        if spot:
            # "I left my keys on the desk": saved like "remember my keys are on the desk".
            return self._remember(ctx, *spot)
        m = REMEMBER_HERE.search(ctx.transcript)
        if m:
            return self._remember(ctx, tidy(m.group("item")), "here")
        hint = 'Say "remember my keys are here" or "where are my keys?".'
        return Reply(hint, hint)

    def _remember(self, ctx: CommandContext, item: str, place: str) -> Reply:
        if HERE.match(place):
            said = HERE.sub("", place).strip(" ,")
            if said:
                place = said
            elif ctx.images:
                reply = ctx.claude.ask(
                    purpose=self.name,
                    tier=self.tier,
                    system=SYSTEM_PROMPT,
                    text=f"The wearer said: {ctx.transcript}",
                    images=[encode_for_claude(ctx.images[0], ctx.settings.quick_image_px)],
                    schema=Spot,
                    max_tokens=2000,
                    effort="low",
                    capture_id=ctx.capture_id,
                )
                assert isinstance(reply.parsed, Spot)
                place = reply.parsed.place.strip(" .")
                if place.lower() == "unclear":
                    place = ctx.place or "where the photo was taken (it came out unclear)"
            else:
                place = ctx.place or "where you were, with no photo to show it"
        ctx.conn.execute(
            "INSERT INTO items (capture_id, name, name_key, place, created_at) VALUES (?,?,?,?,?)",
            (ctx.capture_id, item, key(item), place, now_iso()),
        )
        ctx.conn.commit()
        return Reply(
            f"Got it. {item.capitalize()}: {place}.",
            f"{item.capitalize()}\nWhere: {place}",
            {"saved": True, "item": item, "place": place},
            search_text=f"{item} {place}",
        )

    def _where(self, ctx: CommandContext, item: str) -> Reply:
        row = lookup(ctx.conn, item)
        if row is None:
            frame = seen_in_frames(ctx.conn, item)
            if frame is not None:
                when = when_words(frame["created_at"])
                where = f" at {frame['place']}" if frame["place"] else ""
                return Reply(
                    f"I last saw {item} {when}{where}. The photo is on your phone.",
                    f"{item.capitalize()}\nLast seen in a memory frame {when}{where}.",
                    {
                        "found": 1,
                        "item": item,
                        "place": frame["place"],
                        "saved_at": frame["created_at"],
                        "photo_capture_id": frame["id"],
                        "from_memory_frame": True,
                    },
                )
            said = f"I don't have a spot saved for {item}."
            return Reply(said, f'{said} Say "remember my {item} are here" next time.', {"found": 0})
        when = when_words(row["created_at"])
        has_photo = ctx.conn.execute(
            "SELECT image_path FROM captures WHERE id = ?", (row["capture_id"],)
        ).fetchone()["image_path"]
        return Reply(
            f"{row['name'].capitalize()}: {row['place']}, saved {when}.",
            f"{row['name'].capitalize()}\nWhere: {row['place']}\nSaved: {when}",
            {
                "found": 1,
                "item": row["name"],
                "place": row["place"],
                "saved_at": row["created_at"],
                # The phone shows this capture's photo.
                "photo_capture_id": row["capture_id"] if has_photo else None,
            },
        )
