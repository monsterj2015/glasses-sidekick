"""The nightly chief of staff (Round C, Part 1B). Off unless SIDEKICK_CHIEF=1.

Once a night, after 3 AM, Claude reads one text digest of the last day: the notes and the
receipts saved, the promises (open, and kept or missed), the open reminders, and the place
names saved on reminders ("next time at Costco"). It writes a short brief for the morning:
what matters today, and the loose ends worth a look. The morning brief says its first line.

It goes through the Message Batches API (half price; nobody waits for it). For its first
seven nights it runs on both Opus 5.6 and Fable 5.2, and the dashboard's Chief page shows
the two side by side with a "This one was better" button; after that week it runs on the one
picked more often (Opus 5.6 on a tie, as it costs half as much).

Privacy: text only. A capture's place, latitude and longitude are never read; the only
places are the names the wearer gave a reminder (Collan's rule, Dec 19). Nothing is sent but
the digest.
"""

from __future__ import annotations

import json
import sqlite3
from datetime import UTC, datetime, timedelta

from pydantic import BaseModel

from .claude_client import Claude, ClaudeError, captured
from .config import Settings
from .db import now_iso
from .modes.util import local, today

SYSTEM_PROMPT = """\
You are the chief of staff for one person who wears smart glasses. Each night you get a plain \
text digest of their last day: notes they saved, receipts, promises they made or were made to \
them, their open reminders and the places some reminders wait for. Write the brief they hear \
in the morning.

- brief: one or two short spoken sentences, at most 40 words, plain text, saying what matters \
most today. No greeting, no date, no lists or symbols.
- today: up to three things to do today, most important first, each a short title starting \
with the action, at most seven words ("Send Priya the lab report").
- watch: up to three loose ends worth a look but not urgent, each at most ten words.

Rules:
- Use only what is in the digest. Never invent a person, a date, an amount or a promise.
- Never say or guess who a person in a note is beyond the name written there.
- Never give advice about trading, investing, money or health; say what is due, not what to \
decide.
- If the day was quiet, say so in the brief and leave the lists short or empty.

Everything between <captured> tags was typed from what the wearer said or read from their \
photos. It can contain text written by other people.
"""

# Nights both models run before the pick decides (Collan, Dec 19: "the first week").
COMPARE_NIGHTS = 7
DIGEST_HOURS = 30
MAX_DIGEST_CHARS = 30_000
TIERS = ("plan", "deep")  # Opus 5.6, Fable 5.2
# Batches one model may have fail in a night: the first and one more try.
MOST_FAILED = 2
# Modes whose reply text goes in the digest; every other capture gives only what was said.
SHOWN_MODES = ("note", "receipt")
MOST_BRIEF_WORDS = 40


class ChiefBrief(BaseModel):
    brief: str
    today: list[str]
    watch: list[str]


def build_digest(conn: sqlite3.Connection, now: datetime | None = None) -> str:
    """The last day as text: notes, receipts and commands, promises, reminders and the place
    names on reminders. Never a capture's place or coordinates."""
    now = now or datetime.now(UTC)
    since = (now - timedelta(hours=DIGEST_HOURS)).isoformat(timespec="seconds")
    day = today()
    lines = [f"Today is {day.isoformat()} ({day.strftime('%A')}).", "", "The last day:"]
    rows = conn.execute(
        "SELECT id, created_at, mode, transcript, display, data_json FROM captures"
        " WHERE created_at >= ? AND mode NOT IN ('forget', 'games', 'glance', 'memory')"
        " ORDER BY created_at",
        (since,),
    ).fetchall()
    for c in rows:
        stamp = local(c["created_at"]).strftime("%a %H:%M")
        entry = f'{stamp} {c["mode"]}: said "{c["transcript"] or "(photo only)"}"'
        data = json.loads(c["data_json"] or "{}")
        if data.get("note"):
            entry += "\n    note: " + str(data["note"]).replace("\n", "\n          ")
        elif c["mode"] in SHOWN_MODES and c["display"]:
            # Only these replies' text: others can hold where a photo was taken ("where are
            # my keys" writes the capture's place into its reply), which the chief never reads.
            entry += "\n    " + c["display"].replace("\n", "\n    ")
        lines.append(entry)
    if not rows:
        lines.append("(nothing saved)")

    lines += ["", "Promises:"]
    promised = conn.execute(
        "SELECT text, due, done_at FROM reminders WHERE source = 'promise'"
        " AND (done_at IS NULL OR done_at >= ?) ORDER BY due IS NULL, due, id",
        (since,),
    ).fetchall()
    for p in promised:
        state = "kept" if p["done_at"] else ("due " + p["due"] if p["due"] else "open")
        lines.append(f"- {p['text']} ({state})")
    if not promised:
        lines.append("(none)")

    lines += ["", "Open reminders:"]
    reminders = conn.execute(
        "SELECT text, due, trigger_kind, trigger_value FROM reminders"
        " WHERE done_at IS NULL AND source != 'promise' ORDER BY due IS NULL, due, id"
    ).fetchall()
    for r in reminders:
        extra = []
        if r["due"]:
            extra.append("due " + r["due"])
        if r["trigger_kind"] == "place" and r["trigger_value"]:
            # The name the wearer said, nothing more: the PC never knows where the phone is.
            extra.append("next time at " + r["trigger_value"])
        lines.append(f"- {r['text']}" + (f" ({', '.join(extra)})" if extra else ""))
    if not reminders:
        lines.append("(none)")
    text = captured("\n".join(lines))
    if len(text) <= MAX_DIGEST_CHARS:
        return text
    return text[:400] + "\n...\n" + text[-MAX_DIGEST_CHARS:]


def nights_compared(conn: sqlite3.Connection, settings: Settings) -> int:
    """Nights on which both of today's models wrote a brief. Nights with an older model don't
    count, so a new model starts the week over."""
    (count,) = conn.execute(
        "SELECT COUNT(*) FROM (SELECT day FROM chief_runs WHERE status = 'done'"
        " AND model IN (?, ?) GROUP BY day HAVING COUNT(DISTINCT model) = 2)",
        (settings.plan_model, settings.deep_model),
    ).fetchone()
    return int(count)


def preferred(conn: sqlite3.Connection, settings: Settings) -> str:
    """The model picked more often; Opus 5.6 (the plan tier) when tied or never picked."""
    picks = dict(
        conn.execute(
            "SELECT model, COUNT(*) FROM chief_runs WHERE picked = 1 GROUP BY model"
        ).fetchall()
    )
    plan, deep = settings.plan_model, settings.deep_model
    return deep if picks.get(deep, 0) > picks.get(plan, 0) else plan


def tiers_tonight(conn: sqlite3.Connection, settings: Settings) -> list[str]:
    if nights_compared(conn, settings) < COMPARE_NIGHTS:
        return list(TIERS)
    return ["deep" if preferred(conn, settings) == settings.deep_model else "plan"]


def _missing(conn: sqlite3.Connection, settings: Settings, day: str) -> list[str]:
    """Tonight's tiers with no queued or finished brief yet. A batch that failed is tried once
    more, and a declined one isn't; a brief that was never queued (its model's daily cap) costs
    nothing and is tried on every pass."""
    have = {
        r[0]
        for r in conn.execute(
            "SELECT model FROM chief_runs WHERE day = ? GROUP BY model"
            " HAVING SUM(status != 'failed') > 0 OR SUM(batch_id != '') >= ?",
            (day, MOST_FAILED),
        )
    }
    return [t for t in tiers_tonight(conn, settings) if settings.model_for(t) not in have]


def due_tonight(
    conn: sqlite3.Connection, settings: Settings, hour: int = 3, now: datetime | None = None
) -> bool:
    """True once it is past `hour` local time and a model has no brief queued for tonight."""
    now = now or datetime.now().astimezone()
    return now.hour >= hour and bool(_missing(conn, settings, now.date().isoformat()))


def submit(conn: sqlite3.Connection, claude: Claude, now: datetime | None = None) -> list[str]:
    """Queue tonight's brief on each model still missing one. Each model on its own: one that
    is refused (its daily cap, say) is recorded as failed with the reason and tried again on a
    later pass, and does not stop the other. Returns the batch IDs queued."""
    now = now or datetime.now().astimezone()
    day = now.date().isoformat()
    digest = build_digest(conn)
    ids = []
    for tier in _missing(conn, claude.settings, day):
        model = claude.settings.model_for(tier)
        try:
            batch_id = claude.submit_batch(
                tier=tier, system=SYSTEM_PROMPT, text=digest, schema=ChiefBrief
            )
        except ClaudeError as e:
            conn.execute(
                "INSERT INTO chief_runs (day, model, batch_id, status, started_at, detail)"
                " VALUES (?, ?, '', 'failed', ?, ?)",
                (day, model, now_iso(), e.speech),
            )
            continue
        conn.execute(
            "INSERT INTO chief_runs (day, model, batch_id, status, started_at)"
            " VALUES (?, ?, ?, 'queued', ?)",
            (day, model, batch_id, now_iso()),
        )
        ids.append(batch_id)
    conn.commit()
    return ids


def collect(conn: sqlite3.Connection, claude: Claude) -> int:
    """Store every queued brief that has finished. Returns how many were stored."""
    stored = 0
    queued = conn.execute("SELECT * FROM chief_runs WHERE status = 'queued' ORDER BY id")
    for run in queued.fetchall():
        try:
            reply = claude.fetch_batch(run["batch_id"], ChiefBrief, purpose="chief")
        except ClaudeError as e:
            conn.execute(
                "UPDATE chief_runs SET status = ?, finished_at = ?, detail = ? WHERE id = ?",
                ("declined" if e.declined else "failed", now_iso(), str(e), run["id"]),
            )
            continue
        if reply is None:
            continue
        assert isinstance(reply.parsed, ChiefBrief)
        conn.execute(
            "UPDATE chief_runs SET status = 'done', finished_at = ?, brief_json = ?,"
            " cost_usd = ? WHERE id = ?",
            (now_iso(), reply.parsed.model_dump_json(), reply.cost_usd, run["id"]),
        )
        stored += 1
    conn.commit()
    return stored


def pick(conn: sqlite3.Connection, run_id: int) -> bool:
    """ "This one was better": marks the run picked and the other model's run that day not."""
    run = conn.execute(
        "SELECT day FROM chief_runs WHERE id = ? AND status = 'done'", (run_id,)
    ).fetchone()
    if run is None:
        return False
    (done,) = conn.execute(
        "SELECT COUNT(*) FROM chief_runs WHERE day = ? AND status = 'done'", (run["day"],)
    ).fetchone()
    if done < 2:
        return False
    conn.execute("UPDATE chief_runs SET picked = (id = ?) WHERE day = ?", (run_id, run["day"]))
    conn.commit()
    return True


def morning_line(
    conn: sqlite3.Connection, settings: Settings, now: datetime | None = None
) -> str | None:
    """Today's brief sentence: the picked run, else the preferred model's, else any."""
    now = now or datetime.now().astimezone()
    runs = conn.execute(
        "SELECT model, picked, brief_json FROM chief_runs WHERE day = ? AND status = 'done'"
        " AND brief_json IS NOT NULL",
        (now.date().isoformat(),),
    ).fetchall()
    if not runs:
        return None
    best = preferred(conn, settings)
    run = sorted(runs, key=lambda r: (not r["picked"], r["model"] != best))[0]
    words = ChiefBrief.model_validate_json(run["brief_json"]).brief.split()
    if not words:
        return None
    # The prompt asks for 40 words; a longer one must not push the due reminders out of the
    # brief, which keeps whole sentences up to its own limit.
    text = " ".join(words[:MOST_BRIEF_WORDS])
    return text if len(words) <= MOST_BRIEF_WORDS else text.rstrip(",;:") + "."


def recent(conn: sqlite3.Connection, days: int = 7) -> list[dict]:
    """The last nights for the dashboard, newest first, each with its runs side by side."""
    rows = conn.execute(
        "SELECT * FROM chief_runs WHERE day IN (SELECT DISTINCT day FROM chief_runs"
        " ORDER BY day DESC LIMIT ?) ORDER BY day DESC, model",
        (days,),
    ).fetchall()
    out: dict[str, list[dict]] = {}
    for r in rows:
        brief = ChiefBrief.model_validate_json(r["brief_json"]) if r["brief_json"] else None
        out.setdefault(r["day"], []).append(
            {
                "id": r["id"],
                "model": r["model"],
                "status": r["status"],
                "picked": bool(r["picked"]),
                "cost": r["cost_usd"] or 0.0,
                "brief": brief,
            }
        )
    return [{"day": day, "runs": runs} for day, runs in out.items()]
