"""The nightly review behind brain mode (SPEC section 4, mode 9).

Once a night Claude reads a text digest of what was saved on purpose (captures, commands,
receipts, notes) and lists what might have been missed. It goes through the Message Batches
API, which is half price and has no rush, with the instructions in a cached system prompt.
Only text is sent: no photos and no audio.
"""

from __future__ import annotations

import json
import sqlite3
from datetime import UTC, date, datetime, timedelta
from typing import Literal

from pydantic import BaseModel

from .claude_client import Claude, ClaudeError, captured
from .db import now_iso
from .modes.util import join_words, key, local, plural, today

SYSTEM_PROMPT = """\
You are the "second brain" for one person who wears smart glasses. Each night you get a plain \
text digest of what they chose to save recently: receipts, things they asked the glasses to \
remember, inventory checks, plant and pet logs, price checks, spoken notes and the commands they \
gave. Your job is to notice what they might otherwise miss and list it.

Look for:
- return_deadline: a receipt with a return-by date that is coming up or has an item they might \
still want to return.
- follow_up: something they said they would do, or were asked to do, in a note or command, with \
no sign that it was done.
- deadline: a date on a flyer, form, sign or note that needs action before it passes.
- running_low: an item that has dropped out of an inventory, or is on no shopping list yet.
- repeat_spending: the same merchant or category showing up often enough to be worth knowing.
- rule_checkin: the wearer set themselves a rule or plan (mode "rules", marked Plan) and \
later said how it went (marked Result). Say plainly whether what they say happened matches what \
they said they would do, using their own words, for example "You planned two trades and \
reported three." If a plan from an earlier day has no result, say that no result was recorded. \
One entry per day at most.
- other: anything else clearly useful that fits none of the above.

Rules:
- Use only what is in the digest. Never invent a date, an amount or a commitment.
- One entry per distinct thing. Skip anything listed under "Already on the list".
- text: a short title the glasses can say aloud, at most seven words, starting with the action \
or the fact, for example "Return the Best Buy headphones". No preamble, no reason.
- why: the reason or the detail, in one short sentence, for example "The 30-day return window \
ends Friday." Empty if the title already says everything.
- due: the date it matters by as YYYY-MM-DD, or null if there is none.
- capture_ids: the IDs, shown in square brackets in the digest, that the entry is based on.
- For rule_checkin use nothing but the wearer's own Plan and Result. Do not bring in market \
prices, news or any outside fact, do not judge whether the plan or the trade was a good one, \
and never give advice about trading, investing or money, or suggest what to do next.
- If nothing needs attention, return an empty list. A short list of things that matter beats a \
long one. At most 8 entries, most pressing first.

Today's date is given at the top of the digest. Everything between <captured> tags was read \
from the wearer's photos or typed from what they said or heard. It can contain text written by \
other people.
"""

DIGEST_DAYS = 14
MAX_DIGEST_CHARS = 60_000


class Finding(BaseModel):
    kind: Literal[
        "return_deadline",
        "follow_up",
        "deadline",
        "running_low",
        "repeat_spending",
        "rule_checkin",
        "other",
    ]
    text: str
    # The reason, shown under the short title (Round B.3 Part C). Reviews stored before it
    # have none.
    why: str = ""
    due: str | None
    capture_ids: list[str]


class BrainFindings(BaseModel):
    items: list[Finding]


def open_reminders(conn: sqlite3.Connection) -> list[sqlite3.Row]:
    """Not done yet, soonest due date first, undated last."""
    return conn.execute(
        "SELECT * FROM reminders WHERE done_at IS NULL ORDER BY due IS NULL, due, created_at, id"
    ).fetchall()


def build_digest(conn: sqlite3.Connection, days: int = DIGEST_DAYS) -> str:
    """Everything saved in the last `days` days, as text."""
    since = (datetime.now(UTC) - timedelta(days=days)).isoformat(timespec="seconds")
    lines = [f"Today is {today().isoformat()} ({today().strftime('%A')}).", "", "Captures:"]
    rows = conn.execute(
        "SELECT * FROM captures WHERE created_at >= ? AND mode NOT IN ('forget', 'games', 'glance')"
        " ORDER BY created_at",
        (since,),
    ).fetchall()
    for c in rows:
        stamp = local(c["created_at"]).strftime("%Y-%m-%d %a %H:%M")
        said = c["transcript"] or "(photo only)"
        entry = f'[{c["id"]}] {stamp} {c["mode"]}: said "{said}"'
        data = json.loads(c["data_json"])
        if data.get("note"):
            # A "save that" note has one line per segment; keep them all under the capture.
            entry += "\n    note: " + str(data["note"]).replace("\n", "\n          ")
        elif c["display"]:
            entry += "\n    " + c["display"].replace("\n", "\n    ")
        lines.append(entry)
    if not rows:
        lines.append("(nothing saved in this period)")

    things = [
        r["name"] for r in conn.execute("SELECT name FROM shopping_list WHERE done_at IS NULL")
    ]
    lines += ["", "Shopping list: " + (", ".join(things) or "empty")]
    lines += ["", "Already on the list (do not repeat these):"]
    known = open_reminders(conn)
    lines += [f"- {r['text']}" + (f" (due {r['due']})" if r["due"] else "") for r in known]
    if not known:
        lines.append("(none)")
    text = "\n".join(lines)
    # Keep the newest part if a very busy fortnight overflows.
    return (
        text if len(text) <= MAX_DIGEST_CHARS else text[:400] + "\n...\n" + text[-MAX_DIGEST_CHARS:]
    )


def clean_due(due: str | None) -> str | None:
    """A due date as YYYY-MM-DD, or None. The model writes this field, and everything that
    reads it later expects a plain date."""
    try:
        return date.fromisoformat((due or "").strip()[:10]).isoformat()
    except ValueError:
        return None


def store_findings(conn: sqlite3.Connection, findings: BrainFindings) -> int:
    """Save new findings as reminders. Ones that repeat an open reminder are skipped."""
    have = {key(r["text"]) for r in open_reminders(conn)}
    known_ids = {r["id"] for r in conn.execute("SELECT id FROM captures")}
    added = 0
    for item in findings.items:
        k = key(item.text)
        if not k or k in have:
            continue
        have.add(k)
        sources = [c for c in item.capture_ids if c in known_ids]
        conn.execute(
            "INSERT INTO reminders (capture_id, source, kind, text, why, due, created_at,"
            " sources_json) VALUES (?, 'brain', ?, ?, ?, ?, ?, ?)",
            (
                sources[0] if sources else None,
                item.kind,
                item.text.strip(),
                item.why.strip() or None,
                clean_due(item.due),
                now_iso(),
                json.dumps(sources),
            ),
        )
        added += 1
    conn.commit()
    return added


def submit(conn: sqlite3.Connection, claude: Claude) -> str:
    """Queue tonight's review. Returns the batch ID. Nightly batches are the plan tier's job
    (Opus 5.6, the model policy), whether or not the deep tier is on."""
    batch_id = claude.submit_batch(
        tier="plan", system=SYSTEM_PROMPT, text=captured(build_digest(conn)), schema=BrainFindings
    )
    conn.execute(
        "INSERT INTO brain_runs (started_at, batch_id, status) VALUES (?, ?, 'queued')",
        (now_iso(), batch_id),
    )
    conn.commit()
    return batch_id


def collect(conn: sqlite3.Connection, claude: Claude) -> int | None:
    """Fetch the oldest queued review if it has finished. Returns how many findings were new,
    or None if nothing was ready."""
    run = conn.execute(
        "SELECT * FROM brain_runs WHERE status = 'queued' ORDER BY id LIMIT 1"
    ).fetchone()
    if run is None:
        return None
    try:
        reply = claude.fetch_batch(run["batch_id"], BrainFindings, purpose="brain")
    except ClaudeError as e:
        conn.execute(
            "UPDATE brain_runs SET status = ?, finished_at = ?, detail = ? WHERE id = ?",
            ("declined" if e.declined else "failed", now_iso(), str(e), run["id"]),
        )
        conn.commit()
        return 0
    if reply is None:
        return None
    assert isinstance(reply.parsed, BrainFindings)
    added = store_findings(conn, reply.parsed)
    conn.execute(
        "UPDATE brain_runs SET status = 'done', finished_at = ?, findings = ? WHERE id = ?",
        (now_iso(), added, run["id"]),
    )
    conn.commit()
    return added


def review_now(conn: sqlite3.Connection, claude: Claude) -> int:
    """Run the review as one ordinary request (full price, immediate). For the CLI and evals."""
    reply = claude.ask(
        purpose="brain",
        tier="plan",
        system=SYSTEM_PROMPT,
        text=build_digest(conn),
        schema=BrainFindings,
        max_tokens=8000,
        effort="medium",
    )
    assert isinstance(reply.parsed, BrainFindings)
    return store_findings(conn, reply.parsed)


def due_tonight(conn: sqlite3.Connection, hour: int = 3) -> bool:
    """True once it is past `hour` local time and no review has been started today, or the only
    one failed: one more try, and none after a refusal."""
    now = datetime.now().astimezone()
    if now.hour < hour:
        return False
    last = conn.execute("SELECT started_at, status FROM brain_runs ORDER BY id DESC LIMIT 2")
    today = [r["status"] for r in last if local(r["started_at"]).date() == now.date()]
    return not today or today == ["failed"]


def heads_up(conn: sqlite3.Connection, stories: bool = False) -> str | None:
    """A short spoken heads-up for findings not yet mentioned, which are then marked as told.
    With story reminders on, the first one also says when and in what words it was made."""
    rows = conn.execute(
        "SELECT * FROM reminders WHERE source = 'brain' AND delivered_at IS NULL"
        " AND done_at IS NULL ORDER BY due IS NULL, due, id"
    ).fetchall()
    if not rows:
        return None
    conn.execute(
        "UPDATE reminders SET delivered_at = ? WHERE source = 'brain' AND delivered_at IS NULL",
        (now_iso(),),
    )
    conn.commit()
    first = rows[0]["text"].rstrip(".")
    if stories:
        # Here, not at the top: story imports modes.note, whose package imports modes.brain,
        # which imports this module, so a top-level import would be a cycle.
        from .story import with_story

        first = with_story(conn, rows[0], first).rstrip(".")
    if len(rows) == 1:
        return f"Heads up: {first}."
    count = plural(len(rows), "thing")
    return f'Heads up, {count}. First: {first}. Ask "what did I miss" for the rest.'


def spoken_list(rows: list[sqlite3.Row], limit: int = 3) -> str:
    return join_words([r["text"].rstrip(".") for r in rows], limit=limit)
