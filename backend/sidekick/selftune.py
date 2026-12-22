"""Self-tuning (Round C, Part 1C). Off unless SIDEKICK_SELF_TUNING=1.

Once a night an Opus 5.6 batch (the plan tier) reads the last week's evidence: the commands
the routing model had to decide, with the mode it chose, and counts from the phone's logs
(fragments ignored, holds that heard nothing, the time from letting go of the button to the
command being sent). It proposes at most three changes, each with its evidence:

- tuning: one key of data/tuning.json (checked by `tuning.parse`, so a value out of range is
  refused before anyone sees it);
- route_rule: a phrase (plain words, not a pattern) that sends commands containing it straight
  to a mode, without the routing call. It must name a mode the router may pick and pass the
  router test phrases: it may not appear in any of them, nor in any mode's own example, that
  belongs elsewhere. Plain words, matched whole, so no model-written pattern ever runs.

A third kind comes from the wearer, not the model (Round C finish, autocorrect): heard_fix, a
mishearing the wearer corrected at least twice ("thank card" -> "think hard"), proposed with
no model call. Approved, it goes into data/heard_fixes.json, which `heard` uses before routing
and the phone's recogniser is told to expect.

Nothing changes until a proposal is approved on the dashboard. An approved change is used by
the PC at once (the phone gets new tuning and rules the next time it fetches them), recorded
with what it replaced, and can be undone while it is still what is in use; the proposals table
is the change log.
"""

from __future__ import annotations

import json
import re
import sqlite3
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any, Literal

from pydantic import BaseModel

from . import autocorrect
from . import heard as heard_mod
from . import tuning as tuning_mod
from .claude_client import Claude, ClaudeError, captured
from .db import now_iso
from .evals import ROUTER_PHRASES
from .modes import STANDARD as MODES
from .router import offered, phrase_pattern

RULES_FILE = "route_rules.json"
EVIDENCE_DAYS = 7
MOST_PROPOSALS = 3
MAX_EVIDENCE_CHARS = 30_000
MOST_PHRASE_WORDS = 8

SYSTEM_PROMPT = """\
You tune a voice assistant for smart glasses. You get a week of evidence: the commands its \
routing model had to decide (with the mode it picked) and counts from the phone's logs, plus \
the tuning values and modes in use. Propose at most three small changes that the evidence \
clearly supports, or none.

Two kinds:
- tuning: set one key of the tuning values to a new value (value as JSON, for example 1.2). \
Only keys listed under "Tuning in use".
- route_rule: a phrase of two to eight plain words and the mode that commands containing it \
should go to, when the routing model kept picking that mode for such commands. The phrase is \
matched as whole words, case ignored; it skips the routing model, so keep it specific.

For each, evidence: one or two plain sentences citing the counts or the commands that support \
it. Never propose a change the evidence doesn't show. An empty list is a good answer.

Everything between <captured> tags was said by the wearer or logged by the phone.
"""


class Proposal(BaseModel):
    kind: Literal["tuning", "route_rule", "heard_fix"]
    key: str = ""
    value: str = ""
    phrase: str = ""
    mode: str = ""
    evidence: str


class Proposals(BaseModel):
    items: list[Proposal]


class Refused(Exception):
    """A decision that can't be made now; the message says why."""


# --- Files ----------------------------------------------------------------------------------


def load_rules(data_dir: Path) -> tuple[tuple[str, str], ...]:
    """Approved route rules as (phrase, mode), in the order approved. A broken file is
    ignored: routing then falls back to the built-in rules and the model."""
    path = Path(data_dir) / RULES_FILE
    if not path.is_file():
        return ()
    try:
        raw = json.loads(path.read_text(encoding="utf-8"))
        return tuple(
            (tuning_mod.normalize_phrase(r["phrase"]), r["mode"])
            for r in raw
            if r.get("mode") in MODES and tuning_mod.normalize_phrase(r["phrase"])
        )
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        return ()


def _save_rules(data_dir: Path, rules: list[tuple[str, str]]) -> None:
    path = Path(data_dir) / RULES_FILE
    path.parent.mkdir(parents=True, exist_ok=True)
    body = [{"phrase": p, "mode": m} for p, m in rules]
    path.write_text(json.dumps(body, indent=2), encoding="utf-8")


def _tuning_file(data_dir: Path) -> dict[str, Any]:
    """The tuning file as it stands. Refuses one that doesn't read or isn't valid: writing
    over it would lose what was set by hand."""
    path = Path(data_dir) / tuning_mod.FILE_NAME
    if not path.is_file():
        return {}
    try:
        raw = json.loads(path.read_text(encoding="utf-8"))
        tuning_mod.parse(raw)
    except (OSError, ValueError) as e:
        raise Refused(f"{path.name} can't be read as it is ({e}); fix it by hand first") from e
    return raw


def _save_tuning_file(data_dir: Path, raw: dict[str, Any]) -> None:
    path = Path(data_dir) / tuning_mod.FILE_NAME
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(raw, indent=2), encoding="utf-8")


# --- Checking a proposal --------------------------------------------------------------------


def check(item: Proposal) -> str | None:
    """None when the proposal may be shown for approval, else why it is refused."""
    if item.kind == "tuning":
        if item.key not in tuning_mod.DEFAULTS.as_json():
            return f"{item.key!r} is not a tuning key"
        try:
            value = json.loads(item.value)
            tuning_mod.parse({item.key: value})
        except (ValueError, tuning_mod.TuningError) as e:
            return f"the value is not allowed: {e}"
        return None
    if item.kind == "heard_fix":
        return _check_fix(item.phrase, item.value)
    if item.mode not in offered(MODES):
        return f"{item.mode!r} is not a mode the router may pick"
    phrase = tuning_mod.normalize_phrase(item.phrase)
    words = phrase.split()
    if not 2 <= len(words) <= MOST_PHRASE_WORDS:
        return f"a phrase needs two to {MOST_PHRASE_WORDS} words"
    rule = re.compile(phrase_pattern(phrase), re.IGNORECASE)
    tests = list(ROUTER_PHRASES) + [
        (example, (mode.name,)) for mode in MODES.values() for example in mode.examples
    ]
    for said, want in tests:
        if rule.search(said) and item.mode not in want:
            return f'it would send "{said}" to {item.mode}, which belongs to {"/".join(want)}'
    return None


def _check_fix(said: str, meant: str) -> str | None:
    said, meant = tuning_mod.normalize_phrase(said), tuning_mod.normalize_phrase(meant)
    for words in (said, meant):
        if not 1 <= len(words.split()) <= heard_mod.MOST_PAIR_WORDS:
            return f"a fix needs one to {heard_mod.MOST_PAIR_WORDS} words on each side"
    if said == meant:
        return "it would change nothing"
    commands = {p for p, _, _ in heard_mod.COMMANDS} | set(tuning_mod.SHORT_COMMANDS)
    if said in commands:
        return f'"{said}" is a command of its own'
    return None


def propose_heard_fixes(conn: sqlite3.Connection) -> int:
    """Propose each mishearing the wearer corrected twice or more, once. A pair already
    proposed, approved or rejected isn't proposed again; one undone may be."""
    made = 0
    for row in autocorrect.repeated_pairs(conn):
        seen = conn.execute(
            "SELECT 1 FROM tuning_proposals WHERE kind = 'heard_fix' AND phrase = ? AND value = ?"
            " AND status NOT IN ('undone', 'invalid')",
            (row["said"], row["meant"]),
        ).fetchone()
        if seen or _check_fix(row["said"], row["meant"]):
            continue
        conn.execute(
            "INSERT INTO tuning_proposals (run_id, created_at, kind, key, value, phrase, mode,"
            " evidence, status) VALUES (NULL, ?, 'heard_fix', '', ?, ?, '', ?, 'proposed')",
            (
                now_iso(),
                row["meant"],
                row["said"],
                f'You corrected "{row["said"]}" to "{row["meant"]}" {row["n"]} times.',
            ),
        )
        made += 1
    conn.commit()
    return made


# --- The nightly batch ----------------------------------------------------------------------

# Phone log events worth counting, as (source, event, what it means).
COUNTED = (
    ("talk", "fragment_ignored", "held-button commands too short to send"),
    ("listen", "fragment_ignored", "wake-word commands too short to send"),
    ("command", "fragment_ignored", "commands the PC called fragments"),
    ("talk", "nothing_heard", "holds that heard nothing"),
    ("talk", "cold_hold", "holds before the microphone was ready"),
    ("command", "cancelled", "commands cancelled"),
)


def _release_to_send(conn: sqlite3.Connection, since: str) -> list[int]:
    """Per command, milliseconds from letting go of the button to the request being sent."""
    marks: dict[str, dict[str, int]] = {}
    for row in conn.execute(
        "SELECT message, event, json_extract(data_json, '$.ms') AS ms FROM logs"
        " WHERE source = 'timing' AND event IN ('release', 'upload') AND ts >= ?",
        (since,),
    ):
        if str(row["ms"]).isdigit():
            marks.setdefault(row["message"], {})[row["event"]] = int(row["ms"])
    return sorted(
        m["upload"] - m["release"]
        for m in marks.values()
        if "upload" in m and "release" in m and m["upload"] >= m["release"]
    )


def build_evidence(conn: sqlite3.Connection, current: tuning_mod.Tuning) -> str:
    since = (datetime.now(UTC) - timedelta(days=EVIDENCE_DAYS)).isoformat(timespec="seconds")
    routed = conn.execute(
        "SELECT c.transcript, c.mode FROM captures c JOIN usage u ON u.capture_id = c.id"
        " WHERE u.purpose = 'router' AND c.created_at >= ? GROUP BY c.id"
        " ORDER BY c.created_at DESC",
        (since,),
    ).fetchall()
    tail = ["", "Counts from the phone's logs this week:"]
    for source, event, meaning in COUNTED:
        (n,) = conn.execute(
            "SELECT COUNT(*) FROM logs WHERE source = ? AND event = ? AND ts >= ?",
            (source, event, since),
        ).fetchone()
        tail.append(f"- {meaning} ({source}/{event}): {n}")
    waits = _release_to_send(conn, since)
    if waits:
        tail.append(
            f"- letting go of the button to sending: median {waits[len(waits) // 2]} ms,"
            f" slowest {waits[-1]} ms, over {len(waits)} commands"
        )
    tail += ["", "Tuning in use:", json.dumps(current.as_json())]
    tail += ["", "Modes the router may pick: " + ", ".join(offered(MODES))]
    # The newest commands first, so a cut keeps the recent ones; cut before wrapping, so the
    # tags stay whole.
    room = MAX_EVIDENCE_CHARS - len("\n".join(tail)) - 200
    lines = ["Commands the routing model decided, newest first (said -> mode):"]
    for r in routed:
        entry = f'- "{r["transcript"]}" -> {r["mode"]}'
        room -= len(entry) + 1
        if room < 0:
            lines.append("- (older ones left out)")
            break
        lines.append(entry)
    if not routed:
        lines.append("(none)")
    return captured("\n".join(lines + tail))


def due_tonight(conn: sqlite3.Connection, hour: int = 3, now: datetime | None = None) -> bool:
    now = now or datetime.now().astimezone()
    if now.hour < hour:
        return False
    today = [
        r["status"]
        for r in conn.execute(
            "SELECT status FROM tuning_runs WHERE day = ?", (now.date().isoformat(),)
        )
    ]
    # A failed run gets one more try the same night; a declined one doesn't.
    return not today or today == ["failed"]


def submit(
    conn: sqlite3.Connection,
    claude: Claude,
    current: tuning_mod.Tuning,
    now: datetime | None = None,
) -> str:
    now = now or datetime.now().astimezone()
    batch_id = claude.submit_batch(
        tier="plan",
        system=SYSTEM_PROMPT,
        text=build_evidence(conn, current),
        schema=Proposals,
    )
    conn.execute(
        "INSERT INTO tuning_runs (day, batch_id, status, started_at) VALUES (?, ?, 'queued', ?)",
        (now.date().isoformat(), batch_id, now_iso()),
    )
    conn.commit()
    return batch_id


def collect(conn: sqlite3.Connection, claude: Claude) -> int:
    """Store the proposals of finished runs. Returns how many may be approved."""
    shown = 0
    for run in conn.execute("SELECT * FROM tuning_runs WHERE status = 'queued'").fetchall():
        try:
            reply = claude.fetch_batch(run["batch_id"], Proposals, purpose="tuning")
        except ClaudeError as e:
            conn.execute(
                "UPDATE tuning_runs SET status = ?, detail = ? WHERE id = ?",
                ("declined" if e.declined else "failed", str(e), run["id"]),
            )
            continue
        if reply is None:
            continue
        assert isinstance(reply.parsed, Proposals)
        for item in reply.parsed.items[:MOST_PROPOSALS]:
            refused = check(item)
            shown += refused is None
            conn.execute(
                "INSERT INTO tuning_proposals (run_id, created_at, kind, key, value, phrase,"
                " mode, evidence, status, detail) VALUES (?,?,?,?,?,?,?,?,?,?)",
                (
                    run["id"],
                    now_iso(),
                    item.kind,
                    item.key,
                    item.value,
                    tuning_mod.normalize_phrase(item.phrase),
                    item.mode,
                    item.evidence,
                    "invalid" if refused else "proposed",
                    refused,
                ),
            )
        conn.execute("UPDATE tuning_runs SET status = 'done' WHERE id = ?", (run["id"],))
    conn.commit()
    return shown


# --- Approve, reject, undo ------------------------------------------------------------------


class Applied(BaseModel):
    tuning: Any = None  # the Tuning now in use, when a tuning key changed
    rules: tuple[tuple[str, str], ...] | None = None  # the route rules now in use
    fixes: tuple[tuple[str, str], ...] | None = None  # the mishearing fixes now in use


def decide(conn: sqlite3.Connection, data_dir: Path, proposal_id: int, action: str) -> Applied:
    """Approve, reject or undo one proposal. Returns what is now in use, so the server can
    switch to it at once. Raises LookupError for an unknown proposal and Refused when the
    action can't be taken now."""
    row = conn.execute("SELECT * FROM tuning_proposals WHERE id = ?", (proposal_id,)).fetchone()
    if row is None:
        raise LookupError(proposal_id)
    if action == "reject" and row["status"] == "proposed":
        _mark(conn, proposal_id, "rejected")
        return Applied()
    if action == "approve" and row["status"] == "proposed":
        item = Proposal(
            kind=row["kind"],
            key=row["key"] or "",
            value=row["value"] or "",
            phrase=row["phrase"] or "",
            mode=row["mode"] or "",
            evidence="",
        )
        refused = check(item)
        if refused:
            _mark(conn, proposal_id, "invalid", detail=refused)
            raise Refused(refused)
        return _apply(conn, data_dir, row)
    if action == "undo" and row["status"] == "approved":
        return _undo(conn, data_dir, row)
    raise Refused(f"a proposal that is {row['status']} can't be {action}d")


def _mark(conn, proposal_id: int, status: str, before=None, detail=None) -> None:
    conn.execute(
        "UPDATE tuning_proposals SET status = ?, decided_at = ?,"
        " before_json = COALESCE(?, before_json), detail = COALESCE(?, detail) WHERE id = ?",
        (status, now_iso(), before, detail, proposal_id),
    )
    conn.commit()


def _apply(conn, data_dir: Path, row) -> Applied:
    if row["kind"] == "tuning":
        raw = _tuning_file(data_dir)
        before = json.dumps({"had": row["key"] in raw, "value": raw.get(row["key"])})
        raw[row["key"]] = json.loads(row["value"])
        _save_tuning_file(data_dir, raw)
        # An earlier approval of the same key is no longer what is in use, so it can't be
        # undone; undoing this one puts its value back.
        conn.execute(
            "UPDATE tuning_proposals SET status = 'replaced', detail = ? WHERE kind = 'tuning'"
            " AND key = ? AND status = 'approved' AND id != ?",
            (f"replaced by proposal {row['id']}", row["key"], row["id"]),
        )
        _mark(conn, row["id"], "approved", before)
        return Applied(tuning=tuning_mod.load_tuning(data_dir))
    if row["kind"] == "heard_fix":
        fixes = list(heard_mod.load_fixes(data_dir))
        fix = (row["phrase"], row["value"])
        if fix in fixes:
            raise Refused(f'"{row["phrase"]}" is already taken as "{row["value"]}"')
        heard_mod.save_fixes(data_dir, [*fixes, fix])
        _mark(conn, row["id"], "approved", json.dumps(None))
        return Applied(fixes=heard_mod.load_fixes(data_dir))
    rules = list(load_rules(data_dir))
    rule = (row["phrase"], row["mode"])
    if rule in rules:
        raise Refused(f'"{row["phrase"]}" already goes to {row["mode"]}')
    _save_rules(data_dir, [*rules, rule])
    _mark(conn, row["id"], "approved", json.dumps(None))
    return Applied(rules=load_rules(data_dir))


def _undo(conn, data_dir: Path, row) -> Applied:
    if row["kind"] == "tuning":
        raw = _tuning_file(data_dir)
        if raw.get(row["key"], object()) != json.loads(row["value"]):
            raise Refused(f"{row['key']} has been changed since; set it by hand instead")
        before = json.loads(row["before_json"] or "{}")
        if before.get("had"):
            raw[row["key"]] = before.get("value")
        else:
            raw.pop(row["key"], None)
        _save_tuning_file(data_dir, raw)
        _mark(conn, row["id"], "undone")
        return Applied(tuning=tuning_mod.load_tuning(data_dir))
    if row["kind"] == "heard_fix":
        fix = (row["phrase"], row["value"])
        heard_mod.save_fixes(data_dir, [f for f in heard_mod.load_fixes(data_dir) if f != fix])
        _mark(conn, row["id"], "undone")
        return Applied(fixes=heard_mod.load_fixes(data_dir))
    rules = [r for r in load_rules(data_dir) if r != (row["phrase"], row["mode"])]
    _save_rules(data_dir, rules)
    _mark(conn, row["id"], "undone")
    return Applied(rules=load_rules(data_dir))


def listing(conn: sqlite3.Connection, limit: int = 30) -> list[sqlite3.Row]:
    return conn.execute(
        "SELECT * FROM tuning_proposals ORDER BY status != 'proposed', id DESC LIMIT ?", (limit,)
    ).fetchall()
