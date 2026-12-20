"""Autocorrect's memory and context (Round C finish): what the database says about the
command just heard, the wearer's own corrections, and the words the phone's recogniser is told
to expect. The rules themselves are in `heard`.
"""

from __future__ import annotations

import hashlib
import json
import re
import sqlite3
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta
from difflib import SequenceMatcher

from .claude_client import Claude
from .db import now_iso
from .heard import (
    ALWAYS,
    COMMANDS,
    MOST_PAIR_WORDS,
    NO_I_SAID,
    PUZZLE_WORDS,
    Context,
    Outcome,
    answer,
    correct,
    key,
    sounds,
)
from .tuning import normalize_phrase

# How long the last reply's mode counts as context for a looser match.
CONTEXT_MINUTES = 5
# How far back "no, I said ..." looks for what it corrects.
SAID_SECONDS = 120
# How alike the changed words of a quick repeat must sound for it to be a correction.
SOUNDS_ALIKE = 0.75

# --- Context from the database ---------------------------------------------------------------


def context(conn: sqlite3.Connection, coach_live: bool, game: bool, fixes=()) -> Context:
    since = (datetime.now(UTC) - timedelta(minutes=CONTEXT_MINUTES)).isoformat(timespec="seconds")
    row = conn.execute(
        "SELECT mode FROM captures WHERE created_at >= ? AND mode != 'memory'"
        " ORDER BY created_at DESC LIMIT 1",
        (since,),
    ).fetchone()
    rows = conn.execute("SELECT said, meant, how FROM heard_pairs").fetchall()
    known = tuple((r["said"], r["meant"]) for r in rows if r["how"] != "keep")
    keep = frozenset(r["said"] for r in rows if r["how"] == "keep")
    return Context(row["mode"] if row else None, coach_live, game, known + tuple(fixes), keep)


def brain_names(conn: sqlite3.Connection) -> tuple[str, ...]:
    """Names and places the Brain holds, one word each: the other person in a promise and
    what a "next time" trigger waits for. Capitalised words of three letters or more."""
    rows = conn.execute(
        "SELECT who AS v FROM reminders WHERE who IS NOT NULL"
        " UNION SELECT trigger_value FROM reminders"
        " WHERE trigger_kind IN ('place', 'person') AND trigger_value IS NOT NULL"
    ).fetchall()
    out: set[str] = set()
    for r in rows:
        for word in re.findall(r"[A-Za-z][A-Za-z'-]*", str(r[0])):
            if word[:1].isupper() and len(word) >= 3:
                out.add(word)
    return tuple(sorted(out))


def before_routing(
    conn: sqlite3.Connection,
    transcript: str,
    modes,
    *,
    game: bool,
    coach_live: bool,
    fixes: tuple[tuple[str, str], ...] = (),
    claude: Claude | None = None,
    capture_id: str | None = None,
) -> Outcome:
    """Everything this module does before a heard command is routed: the answer to a
    question it asked, "no, I said ...", then the rules."""
    answered = answer(conn, transcript)
    if answered is not None:
        return answered
    said = no_i_said(conn, transcript)
    if said is not None:
        meant, learned = said
        return Outcome(
            meant,
            corrects=learned.capture_id,
            pair=learned.pair,
            pair_how="said",
            keep=learned.keep,
            checked=True,
        )
    ctx = context(conn, coach_live, game, fixes)
    return correct(
        transcript,
        modes,
        ctx,
        fixes=fixes,
        names=brain_names(conn),
        claude=claude,
        capture_id=capture_id,
    )


# --- Learning from the wearer's own corrections ----------------------------------------------


def difference(before: str, after: str) -> tuple[str, str] | None:
    """The words that changed between two tries, as (said, meant), when one try replaced a
    few words of the other: "thank card about it" -> "think hard about it" gives ("thank
    card", "think hard"). None for words only added or dropped (a follow-up, not a fix), for
    the same words, and for a rewording longer than MOST_PAIR_WORDS."""
    a = normalize_phrase(before).split()
    b = normalize_phrase(after).split()
    ops = [op for op in SequenceMatcher(a=a, b=b, autojunk=False).get_opcodes() if op[0] != "equal"]
    if not ops or not any(op[0] == "replace" for op in ops):
        return None
    i1, i2 = ops[0][1], ops[-1][2]
    j1, j2 = ops[0][3], ops[-1][4]
    said, meant = a[i1:i2], b[j1:j2]
    if not said or not meant or max(len(said), len(meant)) > MOST_PAIR_WORDS:
        return None
    return " ".join(said), " ".join(meant)


@dataclass
class Learned:
    """What the wearer's own correction teaches: the capture it corrects, the (misheard,
    meant) pair, or, when the wearer said again the very words Sidekick had "corrected", those
    words, never to be corrected again."""

    capture_id: str | None
    pair: tuple[str, str] | None = None
    keep: str | None = None


def _last(conn: sqlite3.Connection, seconds: float, now: datetime | None = None):
    since = ((now or datetime.now(UTC)) - timedelta(seconds=seconds)).isoformat(timespec="seconds")
    return conn.execute(
        "SELECT id, transcript, mode, data_json FROM captures WHERE created_at >= ?"
        " AND mode != 'memory' ORDER BY created_at DESC LIMIT 1",
        (since,),
    ).fetchone()


def _learn(row, new_words: str, undo: bool = False) -> Learned:
    """Compares the new words with what was heard last time, not with what it was taken as:
    the stored transcript has any autocorrect already made."""
    heard_as = row["transcript"] or ""
    fixed = json.loads(row["data_json"] or "{}").get("heard")
    if fixed:
        said, meant = fixed.get("said", ""), fixed.get("meant", "")
        heard_as = re.sub(
            r"(?<![\w'])" + re.escape(meant) + r"(?![\w'])", said, heard_as, count=1, flags=re.I
        )
        new_norm = f" {normalize_phrase(new_words)} " if undo else ""
        if (
            f" {normalize_phrase(said)} " in new_norm
            and f" {normalize_phrase(meant)} " not in new_norm
        ):
            # "call Don" was taken as "call Dan"; "no, I said call Don": Don is right.
            return Learned(row["id"], keep=normalize_phrase(said))
    return Learned(row["id"], difference(heard_as, new_words))


def repeat_of(
    conn: sqlite3.Connection, transcript: str, within_s: float, now: datetime | None = None
) -> Learned | None:
    """What this command teaches when it says the last one again within `within_s` seconds
    with a few words changed, or undoes an autocorrect."""
    row = _last(conn, within_s, now)
    if row is None or row["mode"] in ("games", "translate", "more"):
        return None
    learned = _learn(row, transcript)
    if learned.keep:
        return learned
    # Said again because it was misheard, the changed words sound alike ("Austria" ->
    # "Australia"); a new question asked quickly ("in Austin" -> "in Boston") doesn't.
    return learned if learned.pair and alike(*learned.pair) else None


def alike(said: str, meant: str) -> bool:
    """True when two short spans sound alike: word for word, each sounds near the other; or,
    taken together, the sounds start the same and mostly match."""
    a, b = said.split(), meant.split()
    if len(a) == len(b) and all(
        sounds(x, y) in ("exact", "near") for x, y in zip(a, b, strict=True)
    ):
        return True
    ka = "".join(key(w) for w in a)
    kb = "".join(key(w) for w in b)
    if min(len(ka), len(kb)) < 3 or ka[0] != kb[0]:
        return False
    return SequenceMatcher(a=ka, b=kb, autojunk=False).ratio() >= SOUNDS_ALIKE


def no_i_said(conn: sqlite3.Connection, transcript: str) -> tuple[str, Learned] | None:
    """For "no, I said X": X and what it teaches. None otherwise."""
    found = NO_I_SAID.match(transcript)
    if not found:
        return None
    meant = found.group("rest").strip()
    row = _last(conn, SAID_SECONDS)
    # Only "no, I said" can undo an autocorrect: the same mishearing said again in a hurry is
    # the same mishearing, not the wearer insisting on it.
    return meant, (_learn(row, meant, undo=True) if row is not None else Learned(None))


def remember(conn: sqlite3.Connection, capture_id: str, said: str, meant: str, how: str) -> None:
    """Keep a (misheard, meant) pair: words only, linked to the capture that corrected it, so
    forgetting that capture forgets the pair."""
    said, meant = normalize_phrase(said), normalize_phrase(meant)
    if not said or not meant or said == meant:
        return
    conn.execute(
        "INSERT INTO heard_pairs (created_at, capture_id, said, meant, how) VALUES (?,?,?,?,?)",
        (now_iso(), capture_id, said, meant, how),
    )


def keep_as_said(conn: sqlite3.Connection, capture_id: str, words: str) -> None:
    """Words the wearer said again after Sidekick "corrected" them: never corrected again.
    Linked to the capture, so forgetting it forgets this too."""
    conn.execute(
        "INSERT INTO heard_pairs (created_at, capture_id, said, meant, how) VALUES (?,?,?,?,?)",
        (now_iso(), capture_id, words, words, "keep"),
    )


def mark_corrected(conn: sqlite3.Connection, old_id: str, new_id: str) -> None:
    """The earlier card says it was corrected by this one."""
    row = conn.execute("SELECT data_json FROM captures WHERE id = ?", (old_id,)).fetchone()
    if row is None:
        return
    data = json.loads(row["data_json"] or "{}")
    data["corrected_by"] = new_id
    conn.execute("UPDATE captures SET data_json = ? WHERE id = ?", (json.dumps(data), old_id))


def repeated_pairs(conn: sqlite3.Connection, at_least: int = 2) -> list[sqlite3.Row]:
    """Pairs the wearer corrected at least `at_least` times, most often first."""
    return conn.execute(
        "SELECT said, meant, COUNT(*) AS n FROM heard_pairs WHERE how != 'keep'"
        " GROUP BY said, meant"
        " HAVING COUNT(*) >= ? ORDER BY n DESC, said",
        (at_least,),
    ).fetchall()


# --- The recogniser's vocabulary --------------------------------------------------------------


def vocabulary(conn: sqlite3.Connection, modes, fixes=(), short=()) -> dict:
    """What the phone's recogniser is told to expect: command phrases, puzzle words, the
    Brain's names and places and the fixes approved. The version changes with any of them,
    so the phone knows when to fetch it again."""
    phrases = {p for p, mode, _ in COMMANDS if mode in modes or mode in ALWAYS}
    phrases |= set(PUZZLE_WORDS) | {m for _, m in fixes} | {s for s in short if " " in s}
    body = {"phrases": sorted(phrases), "names": list(brain_names(conn))}
    version = hashlib.sha1(json.dumps(body, sort_keys=True).encode()).hexdigest()[:12]
    return {"version": version, **body}
