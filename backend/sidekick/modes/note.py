"""note: "Sidekick, save that" keeps the words of the last two minutes (SPEC sections 3 and 6).

The phone sends the transcript it made on-device: who spoke ("Speaker 1"), when, and what
sounds it heard. That text is all that is kept. No audio is uploaded, stored or sent to Claude.

The buffer comes as one line per segment, each starting with the phone's local clock time:

    [12:03:41] Speaker 1: the dentist moved to Thursday
    [12:03:47] (sound: door)

The times are kept in the note, so it reads like a short transcript.
"""

from __future__ import annotations

import re

from pydantic import BaseModel

from .base import CommandContext, Mode, Reply

MAX_NOTE_CHARS = 6000

# "[12:03:41]", "[0:05]", "[9:03 PM]" at the start of a line.
_STAMP = re.compile(r"^\[\s*\d{1,2}(?::\d{2}){1,2}(?:\s*[AaPp]\.?[Mm]\.?)?\s*\]\s*")
_SPEAKER = re.compile(r"^Speaker\s+\d+\s*:\s*", re.IGNORECASE)
_SOUND = re.compile(r"^\(.*\)$")


def _words_of(line: str) -> str:
    """A line without its time and speaker label: what was actually said."""
    return _SPEAKER.sub("", _STAMP.sub("", line)).strip()


def clean_buffer(raw: str | None, limit: int = MAX_NOTE_CHARS) -> str:
    """The buffer as a tidy note: one segment per line, blank or word-less lines dropped.
    If it is too long, the oldest lines go, so the note always ends with the newest words."""
    lines = []
    for line in (raw or "").splitlines():
        line = " ".join(line.split())
        if re.search(r"\w", _STAMP.sub("", line)) and _words_of(line):
            lines.append(line)
    kept: list[str] = []
    size = 0
    for line in reversed(lines):
        if size + len(line) + 1 > limit:
            if not kept:  # one huge line: keep its time and its end
                stamp = _STAMP.match(line)
                head = stamp.group(0) if stamp else ""
                kept.append(head + line[len(head) :][-(limit - len(head)) :])
            break
        kept.append(line)
        size += len(line) + 1
    return "\n".join(reversed(kept))


def spoken_text(note: str) -> str:
    """The words of a note, without times, speaker labels or sound lines."""
    said = [_words_of(line) for line in note.splitlines()]
    return " ".join(w for w in said if w and not _SOUND.match(w))


def note_title(note: str) -> str:
    """What a saved note is called on the Brain timeline: its first words, never a time."""
    return spoken_text(note) or "Note"


def _span(note: str) -> str:
    """ "12:03 to 12:05" from the first and last times in the note, if it has any."""
    stamps = [m.group(0) for line in note.splitlines() if (m := _STAMP.match(line))]
    if not stamps:
        return ""
    first, last = (s.strip(" []") for s in (stamps[0], stamps[-1]))
    first, last = (re.sub(r"^(\d{1,2}:\d{2}):\d{2}", r"\1", t) for t in (first, last))
    return f", {first}" if first == last else f", {first} to {last}"


class Nothing(BaseModel):
    pass


class NoteMode(Mode):
    camera = "none"
    name = "note"
    offline = "keep"
    examples = ["save that", "save what I just said", "keep that"]
    keywords = [r"^\W*(?:sidekick\W+)?(?:save|keep)\s+that\b"]
    system_prompt = ""
    output_schema = Nothing
    essential = True

    def free(self, transcript: str) -> bool:
        return True

    def handle(self, ctx: CommandContext) -> Reply:
        text = clean_buffer(ctx.buffer)
        said = spoken_text(text)
        if not said:
            # Empty, blank, or only sounds such as "(sound: door)": nobody said anything.
            return Reply(
                "I had nothing to save.",
                "I didn't hear anything to save, so no note was saved.",
                {"saved": False},
            )
        words = len(said.split())
        return Reply(
            "Saved.",
            f"Note saved ({words} words{_span(text)}):\n\n{text}",
            {"saved": True, "note": text},
            search_text=said,
        )
