"""Autocorrect for misheard commands (Round C finish). Runs before routing.

The phone's recogniser gets a command close but not right: "thank card" for "think hard",
"next base" for "next face", "Bria" for "Priya". This puts it right before the command is
routed, and says so on the card ("Heard: thank card → think hard").

Cheap rules first, and they decide nearly everything:

- fixes approved on the Tuning page (data/heard_fixes.json), matched as whole words;
- a command phrase at the start that sounds the same as one of Sidekick's (`COMMANDS`): every
  word is the same, sounds the same (`key`) or is one letter off;
- a looser match (only the first sound differs: "bank card" for "think hard") counts only when
  the context points at it: the last reply's mode, an open coach session, a game, or the same
  mishearing corrected before;
- a capitalised word that sounds like a name or place the Brain holds.

The fast model is asked only when two command phrases fit equally well. A correction that
would use the deep model or delete something, and isn't clear, is asked about first ("Think
hard about whether to refinance?"); nothing else is ever asked.

Corrections by the wearer are learned in `autocorrect`: the same command said again within
`repeat_s` seconds with a word or two changed, or "no, I said ...".
"""

from __future__ import annotations

import json
import logging
import re
import sqlite3
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Literal

from pydantic import BaseModel

from .claude_client import Claude, ClaudeError, captured
from .db import now_iso
from .tuning import normalize_phrase

log = logging.getLogger("sidekick")

FIXES_FILE = "heard_fixes.json"
PENDING_KEY = "heard_pending"
# How long "Think hard about ...?" waits for a yes.
PENDING_SECONDS = 90
# A wearer's correction longer than this is a new sentence, not a mishearing.
MOST_PAIR_WORDS = 6

# Sidekick's command phrases, with the mode each belongs to and what may follow it. Only
# phrases of two words or more, matched at the start of the command, so ordinary speech that
# happens to contain a near-miss is left alone. "think hard" takes a question after "about"
# or a colon; the rest stand alone. A phrase is offered only when its mode is on.
STANDS_ALONE = r"\W*$"
COMMANDS: tuple[tuple[str, str, str], ...] = (
    ("think hard", "deep", r"(?:\s+about\b|\s*[,:.?!]|\s*$)"),
    ("save that", "note", STANDS_ALONE),
    ("keep that", "note", STANDS_ALONE),
    ("forget that", "forget", STANDS_ALONE),
    ("forget today", "forget", STANDS_ALONE),
    ("next face", "coach", STANDS_ALONE),
    ("stop coaching", "coach", STANDS_ALONE),
    ("start over", "coach", STANDS_ALONE),
    ("check my cube", "coach", STANDS_ALONE),
    ("give me a hint", "coach", STANDS_ALONE),
    ("help me solve this cube", "coach", STANDS_ALONE),
    ("help me with this sudoku", "coach", STANDS_ALONE),
    ("tell me more", "more", STANDS_ALONE),
    ("keep going", "more", STANDS_ALONE),
    ("stop translating", "translate", STANDS_ALONE),
    ("let's play trivia", "games", STANDS_ALONE),
)
# Puzzle words, corrected anywhere when they sound the same ("soduku", "rubix").
PUZZLE_WORDS: tuple[str, ...] = ("sudoku", "rubik's", "trivia", "kakuro", "crossword")
# A correction into one of these is asked about unless it is clear: the deep model costs
# about four times the smart one, and forgetting can't be undone.
RISKY_MODES = frozenset({"deep", "forget"})
# Modes always available (not switched by settings).
ALWAYS = frozenset({"more"})

_WORD = re.compile(r"[A-Za-z][A-Za-z']*")
_LEAD = re.compile(r"^\W*(?:hey\s+)?(?:sidekick\b\W*)?", re.IGNORECASE)
NO_I_SAID = re.compile(
    r"^\W*(?:hey\s+)?(?:sidekick\W+)?no\W+i\s+(?:said|meant)\W+(?P<rest>.+)$", re.IGNORECASE
)
YES = re.compile(
    r"^\W*(?:sidekick\W+)?(?:yes|yeah|yep|yup|sure|right|correct|do it|go ahead)\b\W*"
    r"(?:please)?\W*$",
    re.IGNORECASE,
)
NO = re.compile(r"^\W*(?:sidekick\W+)?(?:no|nope|nah|no thanks)\b\W*$", re.IGNORECASE)


# --- Sounds ---------------------------------------------------------------------------------

_SOUNDS = (
    ("ph", "f"), ("ck", "k"), ("th", "t"), ("sh", "s"), ("ch", "k"), ("qu", "k"), ("x", "ks"),
    ("c", "k"), ("q", "k"), ("z", "s"), ("b", "p"), ("d", "t"), ("g", "k"), ("v", "f"),
)  # fmt: skip


def key(word: str) -> str:
    """A rough sound key: consonants only, with voiced and unvoiced pairs folded together,
    so "Bria" and "Priya" both give "pr", and "thank" and "think" both "tnk"."""
    w = re.sub(r"[^a-z]", "", word.lower())
    w = re.sub(r"^(?:kn|wr|ps)", lambda m: m.group()[1], w)
    w = re.sub(r"c(?=[eiy])", "s", w)  # a soft c: "face" sounds like "fase"
    for a, b in _SOUNDS:
        w = w.replace(a, b)
    w = re.sub(r"[aeiouyhw]", "", w)
    return re.sub(r"(.)\1+", r"\1", w)


def _one_off(a: str, b: str) -> bool:
    """True when `a` and `b` differ by one letter changed, added or dropped."""
    if abs(len(a) - len(b)) > 1 or a == b:
        return False
    if len(a) == len(b):
        return sum(x != y for x, y in zip(a, b, strict=True)) == 1
    short, long_ = (a, b) if len(a) < len(b) else (b, a)
    return any(long_[:i] + long_[i + 1 :] == short for i in range(len(long_)))


Level = Literal["exact", "near", "loose", "none"]


def _skeleton(word: str) -> str:
    return re.sub(r"[aeiouy]", "", word.lower())


def same_key(heard: str, meant: str, min_key: int = 2) -> bool:
    """The same sound key (and length within a letter), with at least `min_key` sounds. Two
    short names that differ only in a vowel ("Don", "Dan") are different names, not one
    misheard."""
    h, m = heard.lower(), meant.lower()
    hk, mk = key(h), key(m)
    if len(mk) < min_key or hk != mk or abs(len(h) - len(m)) > 1:
        return False
    return not (min(len(h), len(m)) < 5 and _skeleton(h) == _skeleton(m))


def sounds(heard: str, meant: str, min_key: int = 2) -> Level:
    """How close a heard word is to the word meant."""
    h, m = heard.lower(), meant.lower()
    if h == m:
        return "exact"
    hk, mk = key(h), key(m)
    alike = same_key(h, m, min_key)
    if alike or (min(len(h), len(m)) >= 4 and _one_off(h, m)):
        return "near"
    if len(hk) >= 2 and len(mk) >= 2 and hk[1:] == mk[1:]:
        # Only the first sound differs: "bank" and "think".
        return "loose"
    return "none"


# --- The result -----------------------------------------------------------------------------


@dataclass
class Fix:
    said: str  # the words heard, as they were said
    meant: str  # the words put in their place
    how: str  # learned, rule, context, name, model, repeat, said, asked
    sure: bool
    mode: str = ""  # the mode of the command phrase, when one was matched

    def shown(self) -> dict:
        return {"said": self.said, "meant": self.meant, "how": self.how}


@dataclass
class Context:
    last_mode: str | None = None
    coach_live: bool = False
    game: bool = False
    # Words the wearer corrected before (said -> meant), from heard_pairs and approved fixes.
    known: tuple[tuple[str, str], ...] = ()
    # Words the wearer said again after they were "corrected": never corrected again.
    keep: frozenset[str] = frozenset()

    def supports(self, mode: str, said: str, meant: str) -> bool:
        if (normalize_phrase(said), normalize_phrase(meant)) in self.known:
            return True
        return (
            mode == self.last_mode
            or (mode == "coach" and self.coach_live)
            or (mode == "games" and self.game)
        )


@dataclass
class Outcome:
    transcript: str  # what to route
    fix: Fix | None = None
    ask: str | None = None  # a question to ask instead of running anything
    corrects: str | None = None  # the capture a repeat or "no, I said" corrects
    pair: tuple[str, str] | None = None  # (misheard, meant) to keep, from the wearer
    pair_how: str = ""
    keep: str | None = None  # words the wearer said again after a "correction": leave them be
    checked: bool = False  # the wearer answered or corrected: no rule runs on these words


# --- Rules ----------------------------------------------------------------------------------


def load_fixes(data_dir: Path) -> tuple[tuple[str, str], ...]:
    """Approved fixes as (said, meant). A broken file is ignored."""
    path = Path(data_dir) / FIXES_FILE
    if not path.is_file():
        return ()
    try:
        raw = json.loads(path.read_text(encoding="utf-8"))
        return tuple(
            (normalize_phrase(r["said"]), normalize_phrase(r["meant"]))
            for r in raw
            if normalize_phrase(r["said"]) and normalize_phrase(r["meant"])
        )
    except (OSError, ValueError, KeyError, TypeError, AttributeError) as e:
        log.warning("heard fixes file not used: %s", e)
        return ()


def save_fixes(data_dir: Path, fixes: list[tuple[str, str]]) -> None:
    path = Path(data_dir) / FIXES_FILE
    path.parent.mkdir(parents=True, exist_ok=True)
    body = [{"said": s, "meant": m} for s, m in fixes]
    path.write_text(json.dumps(body, indent=2), encoding="utf-8")


def _whole(words: str) -> re.Pattern:
    parts = [re.escape(w) for w in words.split()]
    return re.compile(r"(?<![\w'])" + r"\W+".join(parts) + r"(?![\w'])", re.IGNORECASE)


def _learned(transcript: str, fixes) -> Fix | None:
    for said, meant in fixes:
        found = _whole(said).search(transcript)
        if found:
            fixed = transcript[: found.start()] + meant + transcript[found.end() :]
            return Fix(found.group(), meant, "learned", True, _mode_of(fixed))
    return None


def _mode_of(text: str) -> str:
    words = _WORD.findall(_LEAD.sub("", text).lower())
    for phrase, mode, _ in COMMANDS:
        if words[: len(phrase.split())] == phrase.split():
            return mode
    return ""


@dataclass
class _Candidate:
    phrase: str
    mode: str
    level: Level
    start: int  # where the heard words start and end in the transcript
    end: int


def _phrase_candidates(transcript: str, modes) -> list[_Candidate]:
    lead = _LEAD.match(transcript)
    at = lead.end() if lead else 0
    tokens = list(_WORD.finditer(transcript, at))
    found = []
    for phrase, mode, after in COMMANDS:
        if mode not in modes and mode not in ALWAYS:
            continue
        want = phrase.split()
        if len(tokens) < len(want) or tokens[0].start() != at:
            continue
        pairs = list(zip(tokens, want, strict=False))
        # Three sounds at least for a sound-key match: "hand" and "hint" share "nt".
        levels = [sounds(t.group(), w, min_key=3) for t, w in pairs]
        if "none" in levels or all(level == "exact" for level in levels):
            continue
        end = tokens[len(want) - 1].end()
        if not re.match(after, transcript[end:]):
            continue
        level: Level = "loose" if "loose" in levels else "near"
        found.append(_Candidate(phrase, mode, level, at, end))
    return found


# A puzzle word is looked for only in a command that asks for help with a puzzle or a game.
PUZZLE_ASK = re.compile(r"\b(?:help me (?:with|solve)|solve|let'?s play|play)\b", re.IGNORECASE)


def _puzzle_word(transcript: str, ctx: Context) -> Fix | None:
    """ "help me with this soduku": only in a puzzle request or during a coach session or a
    game, and only for the same sound key of three sounds or more, so "drive" never becomes
    "trivia" in an ordinary sentence."""
    if not (PUZZLE_ASK.search(transcript) or ctx.coach_live or ctx.game):
        return None
    for token in _WORD.finditer(_LEAD.sub("", transcript)):
        heard = token.group()
        if heard.lower() == "sidekick" or heard.lower() in ctx.keep:
            continue
        for word in PUZZLE_WORDS:
            if heard.lower() != word and same_key(heard, word, 3):
                return Fix(heard, word, "rule", True, "coach")
    return None


def _name(transcript: str, names: tuple[str, ...], keep=frozenset()) -> Fix | None:
    """A capitalised word, not the first, that sounds like one name the Brain holds."""
    tokens = list(_WORD.finditer(_LEAD.sub("", transcript)))
    lowered = {n.lower() for n in names}
    for token in tokens[1:]:
        word = token.group().removesuffix("'s")
        if not word[:1].isupper() or len(word) < 3 or word.lower() in lowered | keep:
            continue
        hits = [n for n in names if sounds(word, n) == "near"]
        if len(hits) == 1:
            return Fix(word, hits[0], "name", True)
    return None


# --- The fast model, when the rules can't decide --------------------------------------------


class Pick(BaseModel):
    choice: int  # 0 for "as heard", else the number of the phrase meant


PICK_PROMPT = """\
A voice assistant's speech recogniser may have misheard the start of a command. You get the \
command as heard, what the assistant did last, and numbered phrases it might have been. \
Answer with the number of the phrase the wearer most likely said, or 0 if the command makes \
sense as heard. Everything between <captured> tags was said by the wearer.
"""


def _ask_model(transcript, candidates, ctx: Context, claude: Claude, capture_id) -> int:
    listed = "\n".join(f"{i}. {c.phrase}" for i, c in enumerate(candidates, 1))
    text = (
        captured(transcript)
        + f"\n\nLast reply's mode: {ctx.last_mode or 'none'}."
        + f"\nCoach session open: {'yes' if ctx.coach_live else 'no'}."
        + f"\nGame running: {'yes' if ctx.game else 'no'}."
        + f"\n\nPhrases:\n{listed}"
    )
    try:
        reply = claude.ask(
            purpose="heard",
            tier="fast",
            system=PICK_PROMPT,
            text=text,
            schema=Pick,
            max_tokens=200,
            effort="low",
            capture_id=capture_id,
        )
    except ClaudeError as e:
        log.warning("heard: the fast model couldn't pick (%s); kept as heard", e)
        return 0
    choice = getattr(reply.parsed, "choice", 0)
    return choice if 0 <= choice <= len(candidates) else 0


# --- Fixing one command ---------------------------------------------------------------------


def _fixed(transcript: str, c: _Candidate) -> str:
    return transcript[: c.start] + c.phrase + transcript[c.end :]


def correct(
    transcript: str,
    modes,
    ctx: Context,
    *,
    fixes: tuple[tuple[str, str], ...] = (),
    names: tuple[str, ...] = (),
    claude: Claude | None = None,
    capture_id: str | None = None,
) -> Outcome:
    """The command to route, with the fix made, if any, or a question to ask first."""
    fix = _learned(transcript, fixes)
    if fix is not None:
        return Outcome(_whole(fix.said).sub(fix.meant, transcript, count=1), fix)
    candidates = [
        c
        for c in _phrase_candidates(transcript, modes)
        if normalize_phrase(transcript[c.start : c.end]) not in ctx.keep
    ]
    near = [c for c in candidates if c.level == "near"]
    pool = near or [
        c for c in candidates if ctx.supports(c.mode, transcript[c.start : c.end], c.phrase)
    ]
    picked: _Candidate | None = None
    how = "rule" if near else "context"
    sure = bool(near)
    if len(pool) == 1:
        picked = pool[0]
    elif len(pool) > 1:
        backed = [c for c in pool if ctx.supports(c.mode, transcript[c.start : c.end], c.phrase)]
        if len(backed) == 1:
            picked = backed[0]
        elif claude is not None:
            choice = _ask_model(transcript, pool, ctx, claude, capture_id)
            picked = pool[choice - 1] if choice else None
            how, sure = "model", False
    if picked is not None:
        said = transcript[picked.start : picked.end]
        # A mishearing the wearer has put right before is clear, so it isn't asked again.
        known = (normalize_phrase(said), picked.phrase) in ctx.known
        # Costly or risky: asked about until the wearer has said yes to this very mishearing
        # once ("forgot that" could be a sentence; a delete can't be taken back).
        sure = known or (sure and picked.mode not in RISKY_MODES)
        fix = Fix(said, picked.phrase, how, sure, picked.mode)
        fixed = _fixed(transcript, picked)
        if picked.mode in RISKY_MODES and not sure:
            return Outcome(fixed, fix, ask=question(fixed))
        return Outcome(fixed, fix)
    for found in (_puzzle_word(transcript, ctx), _name(transcript, names, ctx.keep)):
        if found is not None:
            return Outcome(_whole(found.said).sub(found.meant, transcript, count=1), found)
    return Outcome(transcript)


def question(fixed: str) -> str:
    """ "Think hard about whether to refinance?" At most twelve words."""
    words = _LEAD.sub("", fixed).strip().rstrip(".?!").split()
    if len(words) > 12:
        words = words[:12]
    text = " ".join(words)
    return text[:1].upper() + text[1:] + "?"


# --- Asking first ----------------------------------------------------------------------------


def hold(conn: sqlite3.Connection, said: str, meant: str, fix: Fix) -> None:
    """Remember the question just asked, for the yes that may follow."""
    value = json.dumps({"said": said, "meant": meant, "fix": fix.shown(), "mode": fix.mode})
    conn.execute(
        "INSERT OR REPLACE INTO settings_kv (key, value_json, updated_at) VALUES (?,?,?)",
        (PENDING_KEY, value, now_iso()),
    )
    conn.commit()


def answer(conn: sqlite3.Connection, transcript: str) -> Outcome | None:
    """The reply to "Think hard about ...?": yes runs the corrected command, no runs the
    words as heard. Anything else drops the question and returns None."""
    row = conn.execute(
        "SELECT value_json, updated_at FROM settings_kv WHERE key = ?", (PENDING_KEY,)
    ).fetchone()
    if row is None:
        return None
    conn.execute("DELETE FROM settings_kv WHERE key = ?", (PENDING_KEY,))
    conn.commit()
    age = datetime.now(UTC) - datetime.fromisoformat(row["updated_at"])
    if age > timedelta(seconds=PENDING_SECONDS):
        return None
    held = json.loads(row["value_json"])
    if YES.match(transcript):
        shown = held["fix"]
        fix = Fix(shown["said"], shown["meant"], "asked", True, held.get("mode", ""))
        return Outcome(
            held["meant"], fix, pair=(fix.said, fix.meant), pair_how="asked", checked=True
        )
    if NO.match(transcript):
        return Outcome(held["said"], checked=True)
    return None
