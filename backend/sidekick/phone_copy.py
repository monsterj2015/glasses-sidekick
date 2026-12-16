"""The small copy of my own notes that the phone keeps for when the PC can't be reached.

Three things only: where I said things are, reminders that are still open, and the shopping
list. The phone stores it encrypted and answers "where are my keys?" from it when the backend
is unreachable (SPEC section 3). Nothing here was read by a model for this purpose, and no
photos or transcripts are included.
"""

from __future__ import annotations

import sqlite3

from .db import now_iso

# Enough for daily use, small enough to fetch on every refresh.
MAX_SPOTS = 300
MAX_REMINDERS = 100
MAX_SHOPPING = 200


def snapshot(conn: sqlite3.Connection) -> dict:
    spots = conn.execute(
        # The newest place for each thing.
        "SELECT name, name_key, place, created_at FROM items WHERE id IN"
        " (SELECT MAX(id) FROM items GROUP BY name_key) ORDER BY created_at DESC LIMIT ?",
        (MAX_SPOTS,),
    ).fetchall()
    reminders = conn.execute(
        "SELECT text, due, kind FROM reminders WHERE done_at IS NULL"
        " ORDER BY due IS NULL, due, id LIMIT ?",
        (MAX_REMINDERS,),
    ).fetchall()
    shopping = conn.execute(
        "SELECT name FROM shopping_list WHERE done_at IS NULL ORDER BY id LIMIT ?",
        (MAX_SHOPPING,),
    ).fetchall()
    return {
        "made_at": now_iso(),
        "spots": [
            {
                "item": r["name"],
                "key": r["name_key"],
                "place": r["place"],
                "saved_at": r["created_at"],
            }
            for r in spots
        ],
        "reminders": [{"text": r["text"], "due": r["due"], "kind": r["kind"]} for r in reminders],
        "shopping": [r["name"] for r in shopping],
    }
