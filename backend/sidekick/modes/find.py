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
    examples = ["remember my keys are here", "where are my keys?", "where did I leave my wallet?"]
    keywords = [
        r"\bremember\b.+\b(?:is|are|here)\b",
        r"\bremember\s+that\b",
        r"\bwhere(?:'s| is| are| did i)\b.+",
    ]
    system_prompt = SYSTEM_PROMPT
    output_schema = Spot
    camera = "stream"
    no_photo = [r"\bwhere(?:'s| is| are| did i)\b", r"\bremember\s+that\b"]
    tier = "fast"

    def free(self, transcript: str) -> bool:
        return bool(WHERE.search(transcript) or THAT.search(transcript))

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
