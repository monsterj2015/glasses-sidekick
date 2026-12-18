"""inventory: "inventory the fridge", with a diff and a shopping list (SPEC 4, mode 3)."""

from __future__ import annotations

import re

from pydantic import BaseModel

from ..db import now_iso
from ..images import encode_for_claude
from .base import CommandContext, Mode, Reply
from .util import join_words, key, local, plural, tidy

SYSTEM_PROMPT = """\
You take inventory from a photo of a storage place: a fridge, pantry shelf, toolbox, drawer or \
closet. List each distinct item you can clearly see, with a count.

- Use a short everyday name a person would write on a shopping list: "eggs", "milk", "claw \
hammer". Singular or plural as natural. No brand unless it is the only way to tell items apart.
- count: how many you can see. For a carton or pack, count the pack as 1 unless the units inside \
are plainly visible. Use null if you can see the item but cannot count it.
- Only list what is clearly visible. Do not guess at what is hidden behind other things, and do \
not list the shelves, the container itself or anything outside it.
- note: one short sentence if part of the space is hidden, dark or out of frame; otherwise null.
- If the photo does not show a storage place with items, return an empty list and say so in note.
"""

ADD = re.compile(r"\badd\s+(?P<what>.+?)\s+to\s+(?:my|the|our)\s+shopping\s+list\b", re.IGNORECASE)
REMOVE = re.compile(
    r"\b(?:remove|take|cross)\s+(?P<what>.+?)\s+(?:from|off)\s+(?:my|the|our)\s+shopping\s+list\b",
    re.IGNORECASE,
)
CLEAR = re.compile(r"\b(?:clear|empty)\s+(?:my|the|our)\s+shopping\s+list\b", re.IGNORECASE)
LIST = re.compile(r"\bshopping\s+list\b", re.IGNORECASE)
LOCATION = re.compile(
    r"\binventory\s+(?:of\s+)?(?:the|my|our)?\s*(?P<where>.+?)\W*$", re.IGNORECASE
)


class SeenItem(BaseModel):
    name: str
    count: int | None


class InventoryScan(BaseModel):
    items: list[SeenItem]
    note: str | None


def shopping_list(conn) -> list[str]:
    rows = conn.execute("SELECT name FROM shopping_list WHERE done_at IS NULL ORDER BY id")
    return [r["name"] for r in rows]


def add_to_list(conn, name: str, capture_id: str | None = None) -> bool:
    """Add one thing. False if it is already on the list."""
    k = key(name)
    if conn.execute(
        "SELECT 1 FROM shopping_list WHERE name_key = ? AND done_at IS NULL", (k,)
    ).fetchone():
        return False
    conn.execute(
        "INSERT INTO shopping_list (name, name_key, added_at, capture_id) VALUES (?,?,?,?)",
        (name, k, now_iso(), capture_id),
    )
    conn.commit()
    return True


def split_things(text: str) -> list[str]:
    parts = re.split(r"\s*,\s*|\s+and\s+", text)
    return [tidy(p) for p in parts if tidy(p)]


class InventoryMode(Mode):
    name = "inventory"
    offline = "keep"
    examples = [
        "inventory the fridge",
        "inventory my toolbox",
        "add eggs to my shopping list",
        "what's on my shopping list?",
    ]
    keywords = [r"\binventory\b", r"\bshopping list\b"]
    system_prompt = SYSTEM_PROMPT
    output_schema = InventoryScan
    camera = "hq_photo"
    no_photo = [r"\bshopping list\b"]
    tier = "smart"

    def free(self, transcript: str) -> bool:
        return bool(LIST.search(transcript))

    def handle(self, ctx: CommandContext) -> Reply:
        if LIST.search(ctx.transcript):
            return self._list(ctx)
        m = LOCATION.search(ctx.transcript)
        location = tidy(m.group("where")) if m else ""
        if not location:
            said = 'Which place? Say "inventory the fridge", for example.'
            return Reply(said, said)
        if not ctx.images:
            return Reply("I need a photo of it.", "No photo came with that command.")
        reply = ctx.claude.ask(
            purpose=self.name,
            tier=self.tier,
            system=SYSTEM_PROMPT,
            text=f"This is the {location}. List what is in it.",
            images=[encode_for_claude(ctx.images[0], ctx.settings.detail_image_px)],
            schema=InventoryScan,
            max_tokens=6000,
            effort="low",
            capture_id=ctx.capture_id,
        )
        scan = reply.parsed
        assert isinstance(scan, InventoryScan)
        if not scan.items:
            said = f"I couldn't make out anything in the {location}."
            return Reply(said, f"{said} {scan.note or ''}".strip(), {"saved": False})

        previous = ctx.conn.execute(
            "SELECT * FROM inventory_snapshots WHERE location_key = ?"
            " ORDER BY created_at DESC, id DESC LIMIT 1",
            (key(location),),
        ).fetchone()
        cur = ctx.conn.execute(
            "INSERT INTO inventory_snapshots (capture_id, location, location_key, created_at)"
            " VALUES (?,?,?,?)",
            (ctx.capture_id, location, key(location), now_iso()),
        )
        ctx.conn.executemany(
            "INSERT INTO inventory_items (snapshot_id, name, name_key, count) VALUES (?,?,?,?)",
            [(cur.lastrowid, i.name, key(i.name), i.count) for i in scan.items],
        )
        ctx.conn.commit()

        now_keys = {key(i.name): i.name for i in scan.items}
        added: list[str] = []
        removed: list[str] = []
        since = None
        if previous is not None:
            before = {
                r["name_key"]: r["name"]
                for r in ctx.conn.execute(
                    "SELECT name, name_key FROM inventory_items WHERE snapshot_id = ?",
                    (previous["id"],),
                )
            }
            added = [name for k, name in now_keys.items() if k not in before]
            removed = [name for k, name in before.items() if k not in now_keys]
            since = local(previous["created_at"]).strftime("%A")

        speech = f"{plural(len(scan.items), 'item')} in the {location}."
        if removed:
            speech += f" Out of {join_words(removed)} since {since}."
        if added:
            speech += f" New: {join_words(added)}."
        lines = [f"{location.capitalize()}: {plural(len(scan.items), 'item')}"]
        for i in scan.items:
            lines.append(f"  {i.name}" + (f" x{i.count}" if i.count and i.count > 1 else ""))
        if previous is not None:
            lines.append(f"\nSince the last check on {since}:")
            lines.append(f"  Added: {', '.join(added) or 'nothing'}")
            lines.append(f"  Gone: {', '.join(removed) or 'nothing'}")
        if scan.note:
            lines.append(f"\nNote: {scan.note}")
        return Reply(
            speech,
            "\n".join(lines),
            {
                "saved": True,
                "location": location,
                "items": [i.model_dump() for i in scan.items],
                "added": added,
                "removed": removed,
            },
            search_text=" ".join([location, *now_keys.values()]),
        )

    def _list(self, ctx: CommandContext) -> Reply:
        conn = ctx.conn
        m = ADD.search(ctx.transcript)
        if m:
            things = split_things(m.group("what"))
            new = [t for t in things if add_to_list(conn, t, ctx.capture_id)]
            had = [t for t in things if t not in new]
            said = f"Added {join_words(new)}." if new else ""
            if had:
                said = f"{said} {join_words(had).capitalize()} already on the list.".strip()
            return Reply(
                said or "Add what?", self._shown(conn), {"shopping_list": shopping_list(conn)}
            )
        m = REMOVE.search(ctx.transcript)
        if m:
            done = 0
            for thing in split_things(m.group("what")):
                done += conn.execute(
                    "UPDATE shopping_list SET done_at = ? WHERE name_key = ? AND done_at IS NULL",
                    (now_iso(), key(thing)),
                ).rowcount
            conn.commit()
            said = f"Removed {plural(done, 'item')}." if done else "That wasn't on the list."
            return Reply(said, self._shown(conn), {"shopping_list": shopping_list(conn)})
        if CLEAR.search(ctx.transcript):
            conn.execute("UPDATE shopping_list SET done_at = ? WHERE done_at IS NULL", (now_iso(),))
            conn.commit()
            return Reply("Shopping list cleared.", "Shopping list: empty", {"shopping_list": []})
        things = shopping_list(conn)
        said = (
            f"{plural(len(things), 'thing')} on your list: {join_words(things, limit=8)}."
            if things
            else "Your shopping list is empty."
        )
        return Reply(said, self._shown(conn), {"shopping_list": things})

    @staticmethod
    def _shown(conn) -> str:
        things = shopping_list(conn)
        if not things:
            return "Shopping list: empty"
        return "Shopping list:\n" + "\n".join(f"  {t}" for t in things)
