"""The phone's glasses check, read back from its log lines (`python -m sidekick logs --check`).

The app runs the hardware test step by step and logs one line per step through POST /v1/logs:
source "glasses_check", event = the step ("registration", "photo", "stream", ...), message = a
short text, and data with "result" ("pass", "fail" or "skipped"), "run" (shared by every line
of one run) and "seconds". The "facts" line carries what the glasses and SDK report, such as
"device", "compatibility", "sdk", "min_app" and "min_firmware". A "summary" line ends a run.
"""

from __future__ import annotations

import json
import sqlite3

SOURCE = "glasses_check"
NOT_STEPS = {"facts", "summary"}
# Shown first, in this order, under Facts. Anything else the phone sends follows.
FACT_LABELS = {
    "device": "Device",
    "compatibility": "Compatibility",
    "firmware": "Glasses firmware",
    "min_firmware": "Minimum firmware",
    "app_version": "Meta AI app",
    "min_app": "Minimum Meta AI app",
    "sdk": "DAT SDK",
    "photo_path": "Photo path",
}
# Bookkeeping fields, not facts.
_META = {"result", "run", "seconds"}


def _data(row: sqlite3.Row) -> dict:
    try:
        data = json.loads(row["data_json"] or "{}")
    except ValueError:
        return {}
    return data if isinstance(data, dict) else {}


def latest_run(conn: sqlite3.Connection) -> list[sqlite3.Row]:
    """Every line of the newest glasses check run, oldest first. Empty if there is none."""
    last = conn.execute(
        "SELECT * FROM logs WHERE source = ? ORDER BY id DESC LIMIT 1", (SOURCE,)
    ).fetchone()
    if last is None:
        return []
    run = _data(last).get("run")
    if run is None:
        return [last]
    # Compared in Python, so a run id sent as a number matches as well as one sent as text.
    rows = conn.execute("SELECT * FROM logs WHERE source = ? ORDER BY id", (SOURCE,)).fetchall()
    return [r for r in rows if _data(r).get("run") == run]


def _seconds(value) -> str:
    try:
        return f"{float(value):.1f}"
    except (TypeError, ValueError):
        return str(value or "")


def render(rows: list[sqlite3.Row]) -> str:
    """The run as a table, its facts and a one-line verdict."""
    if not rows:
        return (
            "No glasses check yet. Run it from the Status tab on the phone "
            "(Glasses check), then try again."
        )
    steps: dict[str, tuple[str, str, str]] = {}  # a step logged twice keeps its last line
    facts: dict = {}
    facts_note = ""
    summary = None
    for r in rows:
        data = _data(r)
        if r["event"] == "facts":
            facts.update({k: v for k, v in data.items() if k not in _META})
            facts_note = r["message"] or ""
        elif r["event"] == "summary":
            summary = r
        else:
            result = str(data.get("result") or "?").lower()
            steps[r["event"]] = (result, _seconds(data.get("seconds")), r["message"] or "")
    first = rows[0]
    run = _data(first).get("run")
    when = first["ts"] or first["received_at"]
    out = [f"Glasses check {run}, {when}" if run else f"Glasses check, {when}", ""]
    width = max([len("Step")] + [len(s) for s in steps])
    out.append(f"{'Step':<{width}}  {'Result':<7}  {'Secs':>6}  Message")
    out.append(f"{'-' * width}  {'-' * 7}  {'-' * 6}  {'-' * 7}")
    for step, (result, secs, message) in steps.items():
        out.append(f"{step:<{width}}  {result.upper():<7}  {secs:>6}  {message}")
    if not steps:
        out.append("(no steps logged)")
    out += ["", "Facts:"]
    if facts:
        ordered = [k for k in FACT_LABELS if k in facts] + [
            k for k in facts if k not in FACT_LABELS
        ]
        label_width = max(len(FACT_LABELS.get(k, k)) for k in ordered)
        for k in ordered:
            out.append(f"  {FACT_LABELS.get(k, k):<{label_width}}  {facts[k]}")
    else:
        out.append("  (none logged)")
    if facts_note:
        out.append(f"  {facts_note}")
    counts = {"pass": 0, "fail": 0, "skipped": 0}
    other = 0
    for result, _, _ in steps.values():
        if result in counts:
            counts[result] += 1
        else:
            other += 1
    verdict = f"{counts['pass']} passed, {counts['fail']} failed, {counts['skipped']} skipped"
    if other:
        verdict += f", {other} unknown"
    out += ["", verdict]
    if summary is None:
        out.append("No summary line: the check may still be running, or it was stopped.")
    elif summary["message"]:
        out.append(f"Phone: {summary['message']}")
    return "\n".join(out)
