"""What the phone's Brain and Glance tabs show, as JSON. Everything here is read from the
database: no model is called, so these cost nothing.

- timeline: the things saved on purpose, grouped by day, with a seven-day count.
- reminders: open ones (soonest first) and the last few done ones.
- days: spending and saved things per day, for the Status tab's small chart.
- now: the "now" card (time, next reminder, today's spend).
"""

from __future__ import annotations

import json
import re
import sqlite3
from datetime import UTC, date, datetime, time, timedelta

from . import budget, clock, story, triggers
from .config import Settings
from .db import now_iso
from .modes.note import MAX_NOTE_CHARS, note_title
from .modes.receipt import money
from .modes.util import day_words, local, plural, tidy, when_words

MAX_DAYS = 60
MAX_ITEMS = 300

# What each kind of row is called on the phone.
KINDS = {
    "receipt": "Receipt",
    "find": "Spot",
    "note": "Note",
    "inventory": "Inventory",
    "plant": "Plant",
    "pet": "Pet",
    "compare": "Price check",
    "brain": "Reminder",
    "memory": "Photo",
    "ask": "Question",
    "live": "Live answer",
    "glance": "Glance",
    "spend": "Spending",
}

# A command counts as saved when something was stored from it. A reply such as "That doesn't
# look like a receipt", "Already logged" or "I don't have a spot saved" stores nothing, so it
# is activity, not a saved thing. (The nightly review's findings point at the capture they
# came from; that does not make the capture a reminder.)
_STORED = """
    SELECT capture_id FROM receipts
    UNION SELECT capture_id FROM items
    UNION SELECT capture_id FROM inventory_snapshots
    UNION SELECT capture_id FROM watchlist
    UNION SELECT capture_id FROM plant_logs WHERE capture_id IS NOT NULL
    UNION SELECT capture_id FROM pet_logs WHERE capture_id IS NOT NULL
    UNION SELECT capture_id FROM shopping_list WHERE capture_id IS NOT NULL
    UNION SELECT capture_id FROM reminders WHERE capture_id IS NOT NULL AND source != 'brain'
"""


def _short(text: str, limit: int = 140) -> str:
    text = " ".join((text or "").split())
    return text if len(text) <= limit else text[: limit - 1].rstrip() + "…"


def _data(row: sqlite3.Row) -> dict:
    try:
        data = json.loads(row["data_json"])
    except ValueError:
        return {}
    return data if isinstance(data, dict) else {}


def _is_saved(row: sqlite3.Row, data: dict) -> bool:
    if row["mode"] == "memory":
        # Only a photo kept on purpose with a gesture, not the passive memory frames.
        return "gesture" in (data.get("labels") or [])
    # A note, a fact ("remember that...") or a rule: kept as words in the capture itself.
    if data.get("saved") is True and data.get("note"):
        return True
    return bool(row["stored"])


def _title(conn: sqlite3.Connection, row: sqlite3.Row, data: dict) -> str:
    """The saved thing itself: "Corner Brew Cafe, $10.41", "Passport: top drawer"."""
    mode, one = row["mode"], (row["id"],)
    if mode == "receipt":
        r = conn.execute(
            "SELECT merchant, total_cents FROM receipts WHERE capture_id = ?", one
        ).fetchone()
        if r is not None:
            parts = [r["merchant"] or "Receipt"]
            if r["total_cents"] is not None:
                parts.append(money(r["total_cents"]))
            return ", ".join(parts)
    if mode == "find":
        r = conn.execute(
            "SELECT name, place FROM items WHERE capture_id = ? ORDER BY id LIMIT 1", one
        ).fetchone()
        if r is not None:
            return f"{tidy(r['name']).capitalize()}: {_short(r['place'], 80)}"
    if mode == "note" and data.get("note"):
        # A "save that" transcript: its first words, not the time stamp of its first line.
        return _short(note_title(str(data["note"])), 90)
    if data.get("note"):
        return _short(str(data["note"]), 90)
    if mode == "inventory":
        r = conn.execute(
            "SELECT s.location, COUNT(i.id) AS n FROM inventory_snapshots s"
            " LEFT JOIN inventory_items i ON i.snapshot_id = s.id WHERE s.capture_id = ?"
            " GROUP BY s.id ORDER BY s.id LIMIT 1",
            one,
        ).fetchone()
        if r is not None:
            return f"{r['location'].capitalize()}: {plural(r['n'], 'item')}"
    if mode == "compare":
        r = conn.execute(
            "SELECT product, best_price_cents, best_store FROM watchlist WHERE capture_id = ?", one
        ).fetchone()
        if r is not None:
            title = _short(r["product"], 60)
            if r["best_price_cents"] is not None:
                title += f", {money(r['best_price_cents'])}"
                title += f" at {r['best_store']}" if r["best_store"] else ""
            return title
    if mode == "plant":
        r = conn.execute(
            "SELECT p.name, l.kind FROM plant_logs l JOIN plants p ON p.id = l.plant_id"
            " WHERE l.capture_id = ? ORDER BY l.id LIMIT 1",
            one,
        ).fetchone()
        if r is not None:
            return f"{r['name'].capitalize()}: {'watered' if r['kind'] == 'watered' else 'checked'}"
    if mode == "pet":
        r = conn.execute(
            "SELECT p.name FROM pet_logs l JOIN pets p ON p.id = l.pet_id"
            " WHERE l.capture_id = ? ORDER BY l.id LIMIT 1",
            one,
        ).fetchone()
        if r is not None:
            return f"{r['name'].capitalize()}: checked"
    if mode == "memory":
        return "Photo"
    r = conn.execute(
        "SELECT text FROM reminders WHERE capture_id = ? AND source != 'brain' ORDER BY id LIMIT 1",
        one,
    ).fetchone()
    if r is not None:
        return _short(r["text"], 90)
    return _short(row["speech"], 90)


def _match(q: str) -> str | None:
    """Words typed in the search box as a full-text query. Each word is quoted, so nothing
    typed can be read as search syntax."""
    words = re.findall(r"[\w']+", q)[:8]
    return " ".join(f'"{w}"*' for w in words) if words else None


def _items(
    conn: sqlite3.Connection,
    since: datetime | None = None,
    match: str | None = None,
    saved_only: bool = False,
    limit: int | None = None,
) -> list[dict]:
    """Every command in the period (or matching the search), newest first, each marked as
    saved or not. Repeats of the same thing on one day are folded into one row. `limit` is
    on the rows returned, so a busy day of questions cannot push saved things out."""
    # Memory-mode frames arrive every few seconds; only a photo kept with a gesture is read.
    sql = (
        f"SELECT c.*, (c.id IN ({_STORED})) AS stored FROM captures c"
        " WHERE c.mode != 'forget' AND (c.mode != 'memory' OR c.data_json LIKE '%\"gesture\"%')"
    )
    args: list = []
    if match:
        sql += " AND c.id IN (SELECT capture_id FROM search WHERE search MATCH ?)"
        args.append(match)
    if since is not None:
        sql += " AND c.created_at >= ?"
        args.append(_utc(since))
    rows = conn.execute(sql + " ORDER BY c.created_at DESC, c.rowid DESC", args).fetchall()
    out: list[dict] = []
    seen: dict[tuple, dict] = {}
    for row in rows:
        data = _data(row)
        saved = _is_saved(row, data)
        if row["mode"] == "memory" and not saved:
            continue
        if not saved and (saved_only or not row["speech"]):
            continue
        when = local(row["created_at"])
        day = when.date().isoformat()
        title = _title(conn, row, data) if saved else _short(row["speech"], 90)
        kind = KINDS.get(row["mode"], row["mode"].capitalize())
        if saved and row["mode"] == "brain":
            kind = "Reminder"
        elif row["mode"] == "brain":
            kind = "Review"
        # A saved thing with its own photo is never folded: two photos are two things, and
        # "Forget this" on a folded row removes every copy.
        own = row["id"] if saved and row["image_path"] else None
        key = (day, row["mode"], title.lower(), saved, own)
        if key in seen:
            seen[key]["repeats"] += 1
            seen[key]["ids"].append(row["id"])
            continue
        said = _short(row["transcript"], 80)
        if saved and row["mode"] == "note":
            # A "save that" transcript is shown whole, one line per time stamp.
            display = (row["display"] or "")[: MAX_NOTE_CHARS + 200]
        else:
            display = _short(row["display"], 900)
        item = {
            "id": row["id"],
            "date": day,
            "mode": row["mode"],
            "kind": kind,
            "saved": saved,
            "headline": title,
            "detail": f"{kind} · “{said}”" if said else kind,
            "time": clock.short(when),
            "display": display,
            "has_image": bool(row["image_path"]),
            "repeats": 1,
            # Every command folded into this row, so "Forget this" can remove them all.
            "ids": [row["id"]],
        }
        seen[key] = item
        out.append(item)
        if limit is not None and len(out) >= limit:
            break
    return out


def timeline(
    conn: sqlite3.Connection,
    days: int = 14,
    q: str | None = None,
    now: datetime | None = None,
    everything: bool = False,
) -> dict:
    """Saved things by day. With `everything`, also the commands that saved nothing."""
    now = now or datetime.now().astimezone()
    days = max(1, min(days, MAX_DAYS))
    match = _match(q) if q else None
    if q and match is None:
        return {"days": [], "week": week(conn, now), "query": q}
    since = None if match else _midnight(now, days)
    items = _items(conn, since, match, saved_only=not everything, limit=MAX_ITEMS)
    groups: dict[str, list[dict]] = {}
    for item in items:
        groups.setdefault(item["date"], []).append(item)
    return {
        "days": [
            {
                "date": d,
                "label": day_label(d, now),
                "saved": sum(1 for i in rows if i["saved"]),
                "items": rows,
            }
            for d, rows in groups.items()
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
    counts: dict[str, int] = {}
    for item in _items(conn, since, saved_only=True):
        counts[item["date"]] = counts.get(item["date"], 0) + 1
    return counts


def _utc(moment: datetime) -> str:
    return moment.astimezone(UTC).isoformat(timespec="seconds")


def _midnight(now: datetime, days_ago: int) -> datetime:
    """The start of the local day `days_ago` days back. Built from the date, so the offset is
    the one in force on that day (it differs across a clock change)."""
    day = now.date() - timedelta(days=days_ago)
    return datetime.combine(day, time.min).astimezone()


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


def _due(value: str | None) -> str | None:
    """A stored due date as YYYY-MM-DD, or None if it is missing or is not a date. Findings
    stored before due dates were checked may hold anything the model wrote."""
    try:
        return date.fromisoformat((value or "").strip()[:10]).isoformat()
    except ValueError:
        return None


def _reminder(
    row: sqlite3.Row, now: datetime, conn: sqlite3.Connection | None = None, stories: bool = False
) -> dict:
    due = _due(row["due"])
    left = (date.fromisoformat(due) - now.date()).days if due else None
    return {
        # When, and in what words, it was made (Brain 2.0 story reminders); None when off.
        "story": story.story(conn, row, now) if stories and conn is not None else None,
        "id": row["id"],
        "text": row["text"],
        # Why it matters, for the line under the short title; None when there is no reason.
        "why": row["why"],
        "due": due,
        "due_words": day_words(due, now.date()) if due else None,
        "days_left": left,
        # Found by the nightly review, as opposed to asked for.
        "found": row["source"] == "brain",
        "done": row["done_at"] is not None,
        # Caught in a saved note by the commitment catcher (Brain 2.0), and to whom.
        "promise": row["source"] == "promise",
        "who": row["who"],
        # "Next time at Costco" while a trigger is still waiting (Brain 2.0); None otherwise.
        "trigger": triggers.label(row) if row["trigger_fired_at"] is None else None,
    }


def reminders(conn: sqlite3.Connection, now: datetime | None = None, stories: bool = False) -> dict:
    now = now or datetime.now().astimezone()
    open_rows = conn.execute(
        "SELECT * FROM reminders WHERE done_at IS NULL ORDER BY due IS NULL, due, created_at, id"
    ).fetchall()
    done_rows = conn.execute(
        "SELECT * FROM reminders WHERE done_at IS NOT NULL ORDER BY done_at DESC LIMIT 20"
    ).fetchall()
    last = conn.execute(
        "SELECT finished_at FROM brain_runs WHERE status = 'done' AND finished_at IS NOT NULL"
        " ORDER BY finished_at DESC LIMIT 1"
    ).fetchone()
    return {
        "open": [_reminder(r, now, conn, stories) for r in open_rows],
        "done": [_reminder(r, now, conn, stories) for r in done_rows],
        # When the nightly review last finished, so an empty heads-up card can say so.
        "reviewed": when_words(last["finished_at"], now) if last is not None else None,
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
    upcoming = conn.execute(
        # Not one that still waits for a place or a person: "is still open" would be wrong.
        "SELECT * FROM reminders WHERE done_at IS NULL"
        " AND (trigger_kind IS NULL OR trigger_fired_at IS NOT NULL)"
        " ORDER BY due IS NULL, due, created_at, id LIMIT 3"
    ).fetchall()
    nxt = upcoming[0] if upcoming else None
    face = clock.at(now)  # the clock face is Central time, like every time shown
    hours = clock.hours(face)
    reminder = _reminder(nxt, now) if nxt is not None else None
    speech = f"It's {clock.short(face)}."
    if reminder is not None:
        when = f" is due {reminder['due_words']}" if reminder["due_words"] else " is still open"
        speech += f" {reminder['text'].rstrip('.')}{when}."
    card = {
        "type": "now",
        "title": "Now",
        "time": hours,
        "ampm": clock.ampm(face),
        "date": f"{face.strftime('%a, %b')} {face.day}",
        "hour": face.hour,
        "reminder": reminder["text"] if reminder else None,
        "reminder_due": reminder["due_words"] if reminder else None,
        # The next three, so the card has no empty half.
        "items": [
            f"{r['text']}, due {day_words(_due(r['due']), now.date())}"
            if _due(r["due"])
            else r["text"]
            for r in upcoming
        ],
        "spend_today_usd": round(state.today_usd, 4),
        "budget_percent": round(state.ratio * 100),
    }
    return {"speech": speech, "cards": [card], "card_size": 600}
