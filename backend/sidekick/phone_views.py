"""What the phone's Brain and Glance tabs show, as JSON. Everything here is read from the
database: no model is called, so these cost nothing.

- timeline: the things saved on purpose, grouped by day, with a seven-day count.
- reminders: open ones (soonest first) and the last few done ones.
- days: spending and saved things per day, for the Status tab's small chart.
- now: the "now" card (time, next reminder, today's spend).
"""

from __future__ import annotations

import re
import sqlite3
from datetime import UTC, datetime, timedelta

from . import budget
from .config import Settings
from .db import now_iso
from .modes.receipt import money
from .modes.util import day_words, local, tidy

# Modes whose captures are things the wearer chose to keep. Questions, live lookups, games,
# cards and memory-mode frames are not part of the timeline.
SAVED_MODES = ("receipt", "find", "note", "inventory", "plant", "pet", "compare")
MAX_DAYS = 60
MAX_ITEMS = 200


def _short(text: str, limit: int = 140) -> str:
    text = " ".join((text or "").split())
    return text if len(text) <= limit else text[: limit - 1].rstrip() + "…"


def _headline(conn: sqlite3.Connection, row: sqlite3.Row) -> tuple[str, str]:
    """(headline, detail) for one saved thing, by mode."""
    mode, cid = row["mode"], row["id"]
    if mode == "receipt":
        r = conn.execute(
            "SELECT merchant, total_cents, category FROM receipts WHERE capture_id = ?", (cid,)
        ).fetchone()
        if r is not None and r["total_cents"] is not None:
            where = f" at {r['merchant']}" if r["merchant"] else ""
            return (
                f"{money(r['total_cents'])}{where}",
                f"Receipt, {r['category'] or 'uncategorised'}",
            )
    if mode == "find":
        r = conn.execute(
            "SELECT name, place FROM items WHERE capture_id = ? ORDER BY id LIMIT 1", (cid,)
        ).fetchone()
        if r is not None:
            return tidy(r["name"]).capitalize(), _short(r["place"])
    if mode == "note":
        return "Saved note", _short(row["display"] or row["transcript"])
    if mode == "compare":
        r = conn.execute(
            "SELECT product, best_price_cents, best_store FROM watchlist WHERE capture_id = ?",
            (cid,),
        ).fetchone()
        if r is not None and r["best_price_cents"] is not None:
            return _short(
                r["product"], 60
            ), f"Best: {money(r['best_price_cents'])} at {r['best_store']}"
    return _short(row["speech"], 70) or mode.capitalize(), _short(row["transcript"])


def _match(q: str) -> str | None:
    """Words typed in the search box as a full-text query. Each word is quoted, so nothing
    typed can be read as search syntax."""
    words = re.findall(r"[\w']+", q)[:8]
    return " ".join(f'"{w}"*' for w in words) if words else None


def timeline(
    conn: sqlite3.Connection, days: int = 14, q: str | None = None, now: datetime | None = None
) -> dict:
    now = now or datetime.now().astimezone()
    days = max(1, min(days, MAX_DAYS))
    marks = ",".join("?" * len(SAVED_MODES))
    args: list = [*SAVED_MODES]
    sql = f"SELECT * FROM captures WHERE mode IN ({marks}) AND speech != ''"
    match = _match(q) if q else None
    if q and match is None:
        return {"days": [], "week": week(conn, now), "query": q}
    if match:
        sql += " AND id IN (SELECT capture_id FROM search WHERE search MATCH ?)"
        args.append(match)
    else:
        sql += " AND created_at >= ?"
        args.append(_utc(_midnight(now, days)))
    rows = conn.execute(sql + " ORDER BY created_at DESC, rowid DESC LIMIT ?", [*args, MAX_ITEMS])
    groups: dict[str, list[dict]] = {}
    for row in rows.fetchall():
        when = local(row["created_at"])
        headline, detail = _headline(conn, row)
        groups.setdefault(when.date().isoformat(), []).append(
            {
                "id": row["id"],
                "mode": row["mode"],
                "headline": headline,
                "detail": detail,
                "time": when.strftime("%I:%M %p").lstrip("0"),
                "display": _short(row["display"], 900),
                "has_image": bool(row["image_path"]),
            }
        )
    return {
        "days": [
            {"date": d, "label": day_label(d, now), "items": items} for d, items in groups.items()
        ],
        "week": week(conn, now),
        "query": q or "",
    }


def day_label(iso_date: str, now: datetime) -> str:
    day = datetime.fromisoformat(iso_date).date()
    ago = (now.date() - day).days
    if ago == 0:
        return "Today"
    if ago == 1:
        return "Yesterday"
    return f"{day.strftime('%a, %b')} {day.day}"


def _saved_by_day(conn: sqlite3.Connection, since: datetime) -> dict[str, int]:
    marks = ",".join("?" * len(SAVED_MODES))
    rows = conn.execute(
        f"SELECT created_at FROM captures WHERE mode IN ({marks}) AND speech != ''"
        " AND created_at >= ?",
        [*SAVED_MODES, _utc(since)],
    ).fetchall()
    counts: dict[str, int] = {}
    for row in rows:
        day = local(row["created_at"]).date().isoformat()
        counts[day] = counts.get(day, 0) + 1
    return counts


def _utc(moment: datetime) -> str:
    return moment.astimezone(UTC).isoformat(timespec="seconds")


def _midnight(now: datetime, days_ago: int) -> datetime:
    return (now - timedelta(days=days_ago)).replace(hour=0, minute=0, second=0, microsecond=0)


def week(conn: sqlite3.Connection, now: datetime | None = None) -> list[dict]:
    """Saved things per day for the seven days ending today."""
    now = now or datetime.now().astimezone()
    counts = _saved_by_day(conn, _midnight(now, 6))
    out = []
    for ago in range(6, -1, -1):
        day = (now - timedelta(days=ago)).date()
        out.append(
            {
                "date": day.isoformat(),
                "letter": day.strftime("%a")[0],
                "count": counts.get(day.isoformat(), 0),
            }
        )
    return out


def days(conn: sqlite3.Connection, n: int = 14, now: datetime | None = None) -> list[dict]:
    """Dollars spent and things saved on each of the last `n` days, oldest first."""
    now = now or datetime.now().astimezone()
    n = max(1, min(n, MAX_DAYS))
    since = _midnight(now, n - 1)
    saved = _saved_by_day(conn, since)
    spent: dict[str, float] = {}
    for row in conn.execute(
        "SELECT ts, cost_usd FROM usage WHERE ts >= ?", (_utc(since),)
    ).fetchall():
        day = local(row["ts"]).date().isoformat()
        spent[day] = spent.get(day, 0.0) + row["cost_usd"]
    out = []
    for ago in range(n - 1, -1, -1):
        day = (now - timedelta(days=ago)).date().isoformat()
        out.append(
            {"date": day, "spend_usd": round(spent.get(day, 0.0), 4), "saved": saved.get(day, 0)}
        )
    return out


def _reminder(row: sqlite3.Row, now: datetime) -> dict:
    due = row["due"]
    left = (datetime.fromisoformat(due).date() - now.date()).days if due else None
    return {
        "id": row["id"],
        "text": row["text"],
        "due": due,
        "due_words": day_words(due, now.date()) if due else None,
        "days_left": left,
        # Found by the nightly review, as opposed to asked for.
        "found": row["source"] == "brain",
        "done": row["done_at"] is not None,
    }


def reminders(conn: sqlite3.Connection, now: datetime | None = None) -> dict:
    now = now or datetime.now().astimezone()
    open_rows = conn.execute(
        "SELECT * FROM reminders WHERE done_at IS NULL ORDER BY due IS NULL, due, created_at, id"
    ).fetchall()
    done_rows = conn.execute(
        "SELECT * FROM reminders WHERE done_at IS NOT NULL ORDER BY done_at DESC LIMIT 20"
    ).fetchall()
    return {
        "open": [_reminder(r, now) for r in open_rows],
        "done": [_reminder(r, now) for r in done_rows],
    }


def set_done(conn: sqlite3.Connection, reminder_id: int, done: bool) -> bool:
    """Tick a reminder off, or put it back. False if there is no such reminder."""
    changed = conn.execute(
        "UPDATE reminders SET done_at = ? WHERE id = ?", (now_iso() if done else None, reminder_id)
    ).rowcount
    conn.commit()
    return changed > 0


def now_card(conn: sqlite3.Connection, settings: Settings, now: datetime | None = None) -> dict:
    """The "now" card: the time, the next open reminder and today's spending. Built from
    saved data; no model is called."""
    now = now or datetime.now().astimezone()
    state = budget.status(conn, settings, now)
    nxt = conn.execute(
        "SELECT * FROM reminders WHERE done_at IS NULL"
        " ORDER BY due IS NULL, due, created_at, id LIMIT 1"
    ).fetchone()
    clock = now.strftime("%I:%M").lstrip("0")
    reminder = _reminder(nxt, now) if nxt is not None else None
    speech = f"It's {clock}."
    if reminder is not None:
        when = f" is due {reminder['due_words']}" if reminder["due_words"] else " is still open"
        speech += f" {reminder['text'].rstrip('.')}{when}."
    card = {
        "type": "now",
        "title": "Now",
        "time": clock,
        "ampm": now.strftime("%p"),
        "date": f"{now.strftime('%a, %b')} {now.day}",
        "hour": now.hour,
        "reminder": reminder["text"] if reminder else None,
        "reminder_due": reminder["due_words"] if reminder else None,
        "spend_today_usd": round(state.today_usd, 4),
        "budget_percent": round(state.ratio * 100),
    }
    return {"speech": speech, "cards": [card], "card_size": 600}
