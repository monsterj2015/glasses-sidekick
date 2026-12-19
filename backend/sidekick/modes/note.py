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


# Words that carry nothing at the start of a title ("And once it's done...", "So um...").
_FILLER = {
    "and", "so", "but", "um", "uh", "erm", "hmm", "oh", "well", "okay", "ok", "yeah", "yes",
    "right", "anyway", "anyways", "basically", "actually", "literally", "like", "just", "then",
}  # fmt: skip
# Sounds that are never words, wherever they are.
_HESITATION = re.compile(r"\b(?:um+|uh+|erm+|hmm+)\b,?\s*", re.IGNORECASE)
_PHRASES = re.compile(r"\b(?:you know|i mean|kind of|sort of)\b,?\s*", re.IGNORECASE)
# Common words that say little on their own, for picking the sentence with the most in it.
_LIGHT = _FILLER | {
    "a", "an", "the", "it", "it's", "its", "is", "was", "are", "be", "to", "of", "in", "on", "at",
    "for", "with", "that", "this", "there", "i", "i'm", "you", "we", "he", "she", "they", "me",
    "my", "your", "our", "out", "up", "comes", "come", "done", "do", "did", "get", "got", "go",
}  # fmt: skip
TITLE_WORDS = 7


def _title_words(sentence: str) -> list[str]:
    """A sentence's words without hesitations, and without filler at its start."""
    text = _PHRASES.sub("", _HESITATION.sub("", sentence))
    words = re.findall(r"[\w$'’%.:/-]+", text)
    words = [w.strip(".") for w in words if w.strip(".")]
    while words and words[0].lower() in _FILLER:
        words.pop(0)
    return words


def _weight(words: list[str]) -> float:
    """How much a sentence says: words that aren't light ones, numbers and names count more."""
    score = 0.0
    for index, word in enumerate(words):
        lower = word.lower()
        if any(ch.isdigit() for ch in word):
            score += 2
        elif lower not in _LIGHT:
            score += 1.5 if word[:1].isupper() and index > 0 else 1
    return score


def note_title(note: str) -> str:
    """What a saved note is called on the Brain timeline: a few words from the sentence that
    says the most, without filler, never a time (Round B.3 Part C: the first words heard, "And
    once online comes out like it's done for", said nothing). A rule, not a model."""
    said = spoken_text(note)
    sentences = [s for s in re.split(r"(?<=[.!?])\s+", said) if s.strip()]
    candidates = [w for w in (_title_words(s) for s in sentences) if w]
    if not candidates:
        return "Note"
    # The weightiest sentence; the earlier one when two weigh the same.
    best = max(enumerate(candidates), key=lambda pair: (_weight(pair[1]), -pair[0]))[1]
    title = " ".join(best[:TITLE_WORDS]) + ("…" if len(best) > TITLE_WORDS else "")
    # Capitalised, unless the word is already mixed-case ("iPhone" stays as it is).
    first = title.split(" ", 1)[0]
    if first[1:] != first[1:].lower():
        return title
    return title[:1].upper() + title[1:]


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
