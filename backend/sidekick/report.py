"""`sidekick report`: one readable digest of the phone's logs for a window (Round B.3, Part B).

Phone tests and reviews read this instead of raw log rows. It shows:
- each command: how it started, its length (never its words), route, models, cost, timings;
- every warning and error, grouped, with counts;
- the background memory lines, each with the footprint once settled in the background;
- App health and the glasses check;
- kinds of log line never seen before the last report;
- with --test, the phone-test results; with --cost, the model spend.

Everything it prints already came from the logs and usage tables, which hold no transcript
text, place names or coordinates.
"""

from __future__ import annotations

import json
import re
import sqlite3
from collections import Counter
from datetime import UTC, datetime, timedelta

from . import clock

LAST_KEY = "report_last_id"
# The timing stages, in the order a command goes through them.
STAGES = ["photo", "release", "upload", "first_byte", "first_audio", "playback_done"]
MEMORY_KEYS = [
    "before_mb",
    "footprint_mb",
    "freed",
    "photos_dropped",
    "photos_kept_queued",
    "cards_dropped",
    "recent_cards",
    "recent_photos",
    "recent_photo_kb",
    "image_classifier",
    "image_classifier_mb",
    # What the kernel tags the footprint as (Round C): views and GPU, camera and video, models.
    "graphics_mb",
    "media_mb",
    "neural_mb",
    "limit_left_mb",
]


def parse_since(text: str, now: datetime | None = None) -> datetime:
    """ "30m", "2h", "1d", or an ISO time. A time with no zone is Central time, like every time
    shown ("--since 2026-12-19" is from midnight in Central time)."""
    now = now or datetime.now(UTC)
    match = re.fullmatch(r"(\d+)\s*([mhd])", text.strip())
    if match:
        size = int(match.group(1))
        unit = {"m": "minutes", "h": "hours", "d": "days"}[match.group(2)]
        return now - timedelta(**{unit: size})
    when = datetime.fromisoformat(text)
    return when if when.tzinfo else when.replace(tzinfo=clock.ZONE)


def _iso(when: datetime) -> str:
    return when.astimezone(UTC).isoformat(timespec="seconds")


def _data(row) -> dict:
    try:
        data = json.loads(row["data_json"] or "{}")
    except json.JSONDecodeError:
        return {}
    return data if isinstance(data, dict) else {}


def _clock(row) -> str:
    """The row's time as Central time, "3:13 PM"."""
    stamp = row["ts"] or row["received_at"] or ""
    try:
        return clock.short(stamp.replace("Z", "+00:00"))
    except ValueError:
        return stamp


def _rows(conn: sqlite3.Connection, since: datetime, until: datetime) -> list:
    query = "SELECT * FROM logs WHERE received_at >= ? AND received_at <= ? ORDER BY id"
    return conn.execute(query, (_iso(since), _iso(until))).fetchall()


def commands(conn: sqlite3.Connection, rows: list) -> list[str]:
    starts = [r for r in rows if r["source"] == "command" and r["event"] == "start"]
    if not starts:
        return ["(none)"]
    by_id: dict[str, list] = {}
    for r in rows:
        key = r["message"] if r["source"] == "timing" else _data(r).get("id")
        if key:
            by_id.setdefault(key, []).append(r)
    out = []
    for start in starts:
        data = _data(start)
        cid = data.get("id", "?")
        mine = by_id.get(cid, [])
        route = "-"
        state = "no reply"
        for r in mine:
            if r["source"] == "command" and r["event"] == "reply":
                route = _data(r).get("mode") or "-"
                state = "replied"
            elif r["source"] == "command" and r["event"] in {"queued", "cancelled", "expired"}:
                state = r["event"]
            elif r["source"] == "extras" and r["event"] == "local_reply":
                route, state = "on phone", "replied"
            elif r["source"] == "brain" and r["event"].startswith("offline_"):
                route, state = "offline brain", r["event"].removeprefix("offline_")
        spend = conn.execute(
            "SELECT model, SUM(cost_usd) AS cost,"
            " (SELECT u2.reason FROM usage u2 WHERE u2.capture_id = usage.capture_id"
            "  AND u2.model = usage.model ORDER BY u2.id DESC LIMIT 1) AS reason"
            " FROM usage WHERE capture_id = ? GROUP BY model",
            (cid,),
        ).fetchall()
        # Each model with its cost and, from Round C, the policy's reason for it.
        models = (
            ", ".join(
                f"{s['model']} ${s['cost']:.4f}" + (f" ({s['reason']})" if s["reason"] else "")
                for s in spend
            )
            or "no model"
        )
        marks = {r["event"]: _data(r).get("ms") for r in mine if r["source"] == "timing"}
        timing = " ".join(f"{s}={marks[s]}" for s in STAGES if marks.get(s) is not None)
        how = data.get("source", "?")
        length = start["message"]
        out.append(
            f"{_clock(start)}  {cid[:8]}  {how:<10} {length:<15} {route:<14} {state:<9} "
            f"{models}  {timing}".rstrip()
        )
    return out


def problems(rows: list) -> list[str]:
    counts: Counter = Counter()
    last: dict = {}
    for r in rows:
        if r["level"] in {"warning", "error"}:
            key = (r["level"], r["source"], r["event"])
            counts[key] += 1
            last[key] = r
    if not counts:
        return ["(none)"]
    order = sorted(counts, key=lambda k: (k[0] != "error", -counts[k], k))
    out = []
    for key in order:
        level, source, event = key
        sample = last[key]["message"][:80]
        out.append(
            f"{level.upper():7} {source}/{event}  x{counts[key]}  "
            f"last {_clock(last[key])}  {sample}"
        )
    return out


def memory(rows: list) -> list[str]:
    """Each background and memory-warning line, with `settled_mb`: the footprint the last
    "still alive in the background" line gave before the app came back. The Dec 19 phone test
    read 67 MB at the moment of going to the background, before the microphone had stopped;
    a minute later the same launch was at 30 MB. The settled number is the one to judge."""
    out: list[list[str]] = []
    for r in rows:
        if r["source"] != "app":
            continue
        if r["event"] in {"background", "memory_warning"}:
            data = _data(r)
            parts = " ".join(f"{k}={data[k]}" for k in MEMORY_KEYS if k in data)
            out.append([f"{_clock(r)}  {r['event']:<14} {parts}", ""])
        elif r["event"] == "background_alive" and out:
            settled = _data(r).get("footprint_mb")
            if settled is not None:
                out[-1][1] = f" settled_mb={settled} ({r['message'] or 'later'})"
        elif r["event"] in {"launch", "foreground"} and out:
            out.append(["", ""])  # the app came back: later alive lines are a new stay
    lines = [head + tail for head, tail in out if head]
    return lines or ["(none)"]


def health(rows: list) -> list[str]:
    counts = Counter(
        (r["source"], r["event"])
        for r in rows
        if r["source"] in {"health", "glasses_check"}
        or (r["source"], r["event"]) == ("app", "launch")
    )
    if not counts:
        return ["(none)"]
    return [f"{source}/{event}  x{n}" for (source, event), n in sorted(counts.items())]


def new_kinds(conn: sqlite3.Connection, rows: list) -> list[str]:
    """Kinds of line (source/event) in the window never seen at or before the last report."""
    mark = last_mark(conn)
    if mark is None:
        return ["(first report: everything is new)"]
    seen = {
        (r["source"], r["event"])
        for r in conn.execute("SELECT DISTINCT source, event FROM logs WHERE id <= ?", (mark,))
    }
    fresh = sorted({(r["source"], r["event"]) for r in rows if r["id"] > mark} - seen)
    return [f"{source}/{event}" for source, event in fresh] or ["(nothing new)"]


def last_mark(conn: sqlite3.Connection) -> int | None:
    row = conn.execute("SELECT value_json FROM settings_kv WHERE key = ?", (LAST_KEY,)).fetchone()
    return json.loads(row["value_json"]) if row else None


def remember(conn: sqlite3.Connection, now: datetime) -> None:
    newest = conn.execute("SELECT COALESCE(MAX(id), 0) FROM logs").fetchone()[0]
    conn.execute(
        "INSERT INTO settings_kv (key, value_json, updated_at) VALUES (?,?,?) "
        "ON CONFLICT(key) DO UPDATE SET value_json = excluded.value_json, "
        "updated_at = excluded.updated_at",
        (LAST_KEY, json.dumps(newest), _iso(now)),
    )
    conn.commit()


def cost(conn: sqlite3.Connection, since: datetime, until: datetime) -> list[str]:
    rows = conn.execute(
        "SELECT purpose, model, COUNT(*) AS calls, SUM(cost_usd) AS cost FROM usage "
        "WHERE ts >= ? AND ts <= ? GROUP BY purpose, model ORDER BY cost DESC",
        (_iso(since), _iso(until)),
    ).fetchall()
    if not rows:
        return ["(no model calls)", "Total $0.00"]
    out = [
        f"{r['purpose']:<16} {r['model']:<22} {r['calls']:>4} calls  ${r['cost']:.4f}" for r in rows
    ]
    out.append(f"Total ${sum(r['cost'] for r in rows):.2f}")
    return out


EVAL_SPEND = "eval_spend.jsonl"


def served_total(db_path) -> float:
    """Everything in the real database's usage table, to tell an eval's own spend apart."""
    if not db_path.is_file():
        return 0.0
    conn = sqlite3.connect(db_path)
    try:
        return conn.execute("SELECT COALESCE(SUM(cost_usd), 0) FROM usage").fetchone()[0]
    except sqlite3.OperationalError:
        return 0.0
    finally:
        conn.close()


def note_eval_spend(data_dir, what: str, cost: float, now: datetime | None = None) -> None:
    """One line per `sidekick eval` run whose model calls went to a throwaway database, so the
    round's cost line still counts them."""
    data_dir.mkdir(parents=True, exist_ok=True)
    line = {"ts": _iso(now or datetime.now(UTC)), "what": what, "cost_usd": round(cost, 6)}
    with (data_dir / EVAL_SPEND).open("a", encoding="utf-8") as out:
        out.write(json.dumps(line) + "\n")


def eval_spend(data_dir, since: datetime, until: datetime) -> list[str]:
    path = data_dir / EVAL_SPEND
    if not path.is_file():
        return ["(no eval runs)", "Total $0.00"]
    runs = []
    for line in path.read_text(encoding="utf-8").splitlines():
        try:
            run = json.loads(line)
            when = datetime.fromisoformat(run["ts"])
        except (json.JSONDecodeError, KeyError, ValueError):
            continue
        if since <= when <= until:
            runs.append(run)
    if not runs:
        return ["(no eval runs)", "Total $0.00"]
    out = [f"{clock.dated(r['ts'])}  eval {r['what']:<10} ${r['cost_usd']:.4f}" for r in runs]
    out.append(f"Total ${sum(r['cost_usd'] for r in runs):.2f}")
    return out


def render(
    conn: sqlite3.Connection,
    since: datetime,
    until: datetime | None = None,
    test: bool = False,
    with_cost: bool = True,
) -> str:
    until = until or datetime.now(UTC)
    rows = _rows(conn, since, until)
    sections: list[tuple[str, list[str]]] = [
        ("Commands (time, id, how, length, route, state, models, ms)", commands(conn, rows)),
        ("Warnings and errors", problems(rows)),
        ("Memory", memory(rows)),
        ("App health", health(rows)),
        ("New since the last report", new_kinds(conn, rows)),
    ]
    if with_cost:
        sections.append(("Model spend", cost(conn, since, until)))
    if test:
        from . import phone_test

        sections.append(("Phone test", phone_test.results(conn, since, until)))
    head = (
        f"Report {clock.dated(since)} to {clock.dated(until)} (Central time): {len(rows)} log lines"
    )
    body = [head]
    for title, lines in sections:
        body += ["", f"## {title}", *lines]
    return "\n".join(body) + "\n"
