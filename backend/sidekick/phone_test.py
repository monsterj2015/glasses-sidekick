"""The phone test of the current round (Round B.3, Part B).

The steps live in PHONE_TEST.md at the top of the repo: a "# Phone test: <round>" heading,
then numbered steps ("1. ..."), lines indented under a step being part of it. The phone shows
them under Status > Phone test (GET /v1/phone-test) with Pass / Fail and a short note for
each, and sends each answer as a log line: source "phone_test", event "result", data
{"round", "step", "result" ("pass" or "fail"), "note"}. `sidekick report --test` prints the
newest answer for each step.
"""

from __future__ import annotations

import json
import re
import sqlite3
from datetime import UTC, datetime
from pathlib import Path

STEPS_FILE = Path(__file__).resolve().parents[2] / "PHONE_TEST.md"
SOURCE = "phone_test"
NOTE_LIMIT = 200


def parse(text: str) -> dict:
    """{"round": str, "steps": [{"n": int, "text": str}]} from the file's text."""
    round_name = ""
    steps: list[dict] = []
    for line in text.splitlines():
        heading = re.match(r"^#\s+Phone test:\s*(.+?)\s*$", line)
        if heading and not round_name:
            round_name = heading.group(1)
            continue
        step = re.match(r"^(\d+)\.\s+(.+?)\s*$", line)
        if step:
            steps.append({"n": int(step.group(1)), "text": step.group(2)})
        elif steps and line.startswith((" ", "\t")) and line.strip():
            steps[-1]["text"] += " " + line.strip()
        elif line.startswith("#"):
            # A later heading ends the steps: notes for me, not for the phone.
            if steps:
                break
    return {"round": round_name, "steps": steps}


def load(path: Path | None = None) -> dict:
    path = path or STEPS_FILE
    if not path.is_file():
        return {"round": "", "steps": []}
    return parse(path.read_text(encoding="utf-8"))


def already_have(conn: sqlite3.Connection, source: str, ts: str, data: dict) -> bool:
    """True for a phone-test answer stored before: the same round, step, answer and note,
    tapped at the same moment."""
    if source != SOURCE or "step" not in data:
        return False
    rows = conn.execute(
        "SELECT data_json FROM logs WHERE source = ? AND ts = ?", (SOURCE, ts)
    ).fetchall()
    return any(_same(row[0], data) for row in rows)


def _same(stored: str, data: dict) -> bool:
    try:
        return json.loads(stored) == data
    except json.JSONDecodeError:
        return False


def _iso(when: datetime) -> str:
    return when.astimezone(UTC).isoformat(timespec="seconds")


def results(
    conn: sqlite3.Connection, since: datetime, until: datetime, path: Path | None = None
) -> list[str]:
    """The newest answer for each step of the current round, in step order."""
    plan = load(path)
    rows = conn.execute(
        "SELECT data_json, ts, received_at FROM logs WHERE source = ? AND received_at >= ? "
        "AND received_at <= ? ORDER BY id",
        (SOURCE, _iso(since), _iso(until)),
    ).fetchall()
    newest: dict[int, dict] = {}
    for row in rows:
        try:
            data = json.loads(row["data_json"])
        except json.JSONDecodeError:
            continue
        if data.get("round") != plan["round"] or not str(data.get("step", "")).isdigit():
            continue
        newest[int(data["step"])] = data
    if not plan["steps"]:
        return ["(PHONE_TEST.md has no steps)"]
    out = [f"Round: {plan['round']}"]
    for step in plan["steps"]:
        got = newest.get(step["n"])
        mark = got["result"].upper() if got else "-"
        note = f"  ({got['note'][:NOTE_LIMIT]})" if got and got.get("note") else ""
        out.append(f"{step['n']:>2}. {mark:<5} {step['text'][:70]}{note}")
    answered = sum(1 for s in plan["steps"] if s["n"] in newest)
    failed = sum(1 for s in plan["steps"] if newest.get(s["n"], {}).get("result") == "fail")
    out.append(f"{answered} of {len(plan['steps'])} answered, {failed} failed")
    return out
