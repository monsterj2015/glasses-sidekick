"""Getting the spoken part of a reply out early, one sentence at a time.

Claude's answer for a quick question is JSON: {"speech": "...", "full": "..."}. The speech
field comes first, so its sentences can be picked out of the stream while the rest is still
being written, and the first one can be turned into audio straight away.
"""

from __future__ import annotations

import re

# A sentence ends at . ! or ? followed by a space. Short fragments are joined to what follows,
# so "Dr. Smith" or "No. 5" is not cut into pieces that sound wrong on their own.
_END = re.compile(r"(?<=[.!?])[\"')\]]*\s+")
MIN_SENTENCE = 12
# The first thing said may be shorter ("It's blue."): a short first sentence is the quickest
# audio to make, and the model is told to start with one. Abbreviations ("Dr.", "Mrs.") are
# still too short to stand alone.
MIN_FIRST = 5
# Titles and short forms that end with a full stop but never end a sentence.
_ABBREV = re.compile(
    r"(?:^|\s)(?:dr|mr|mrs|ms|prof|capt|col|gen|lt|sgt|st|mt|ft|no|vs|etc|approx|dept|est|inc|jr|sr)\.$",
    re.IGNORECASE,
)
# The voice model takes about a third as long to make audio as the audio lasts, so a long first
# sentence means a long silence. The first thing said is therefore cut at a comma or dash if
# the sentence runs on, and the rest follows while that is playing.
_CLAUSE = re.compile(r"(?<=[,;:\u2014\u2013])\s+")
LONG_START = 48


def first_clause(text: str) -> tuple[str, str] | None:
    """A short opening clause of a long sentence, and the rest. None if there is no good cut."""
    if len(text) < LONG_START:
        return None
    for match in _CLAUSE.finditer(text):
        if match.start() >= MIN_SENTENCE and len(text) - match.end() >= MIN_SENTENCE:
            return text[: match.start()].strip(), text[match.end() :].strip()
    return None


def split_sentences(text: str) -> list[str]:
    """Split finished text into pieces for speaking, with a short first piece."""
    done, rest = _take(text.strip(), final=True, first=True)
    pieces = [*done, rest] if rest else done
    if pieces:
        cut = first_clause(pieces[0])
        if cut:
            pieces[:1] = list(cut)
    return pieces


def _take(text: str, final: bool, first: bool = False) -> tuple[list[str], str]:
    """Complete sentences at the start of `text`, and what is left over. `first`: nothing has
    been said yet, so the first sentence may be as short as MIN_FIRST."""
    out: list[str] = []
    start = 0
    for match in _END.finditer(text):
        piece = text[start : match.start()].strip()
        shortest = MIN_FIRST if first and not out else MIN_SENTENCE
        if len(piece) < shortest or _ABBREV.search(piece):
            continue
        out.append(piece)
        start = match.end()
    rest = text[start:].strip()
    if final and rest and len(rest) < MIN_SENTENCE and out:
        # A short tail ("Saved.") goes with the sentence before it.
        out[-1] = f"{out[-1]} {rest}"
        rest = ""
    return out, rest


_ESCAPES = {'"': '"', "\\": "\\", "/": "/", "b": "\b", "f": "\f", "n": "\n", "r": "\r", "t": "\t"}


class SpeechExtractor:
    """Feed it the JSON text as it streams in; it hands back finished sentences of one field."""

    def __init__(self, field: str = "speech") -> None:
        self._start = re.compile(r'"' + re.escape(field) + r'"\s*:\s*"')
        self._raw = ""  # everything received so far
        self._pos: int | None = None  # where the next unread character of the value is
        self._value = ""  # the decoded value so far
        self._spoken = 0  # how much of the value has been handed back
        self.finished = False
        self.sentences: list[str] = []

    def feed(self, delta: str) -> list[str]:
        if self.finished:
            return []
        self._raw += delta
        if self._pos is None:
            found = self._start.search(self._raw)
            if found is None:
                return []
            self._pos = found.end()
        self._decode()
        first = not self.sentences
        done, _ = _take(self._value[self._spoken :], final=False, first=first)
        if not done and not self.sentences and not self.finished:
            # Nothing said yet and the first sentence is running long: start with a clause.
            cut = first_clause(self._value[self._spoken :])
            if cut:
                done = [cut[0]]
        if self.finished:
            done, rest = _take(self._value[self._spoken :], final=True, first=first)
            if rest:
                done.append(rest)
            self._spoken = len(self._value)
        elif done:
            # Move past what was handed back, wherever it sat in the text.
            last = self._value.index(done[-1], self._spoken) + len(done[-1])
            self._spoken = last
        self.sentences.extend(done)
        return done

    def _decode(self) -> None:
        raw, i = self._raw, self._pos
        assert i is not None
        while i < len(raw):
            ch = raw[i]
            if ch == '"':
                self.finished = True
                i += 1
                break
            if ch != "\\":
                self._value += ch
                i += 1
                continue
            # An escape. Wait for the rest of it if it has not all arrived.
            if i + 1 >= len(raw):
                break
            code = raw[i + 1]
            if code == "u":
                if i + 6 > len(raw):
                    break
                try:
                    self._value += chr(int(raw[i + 2 : i + 6], 16))
                except ValueError:
                    self._value += "?"
                i += 6
            else:
                self._value += _ESCAPES.get(code, code)
                i += 2
        self._pos = i


def leftover(final_speech: str, spoken: list[str]) -> str:
    """What still has to be said once `spoken` has been: the rest of the final speech.

    The pipeline may add to the speech after the model is done (a budget warning). Something
    said that is not part of the final speech ("Thinking hard, this takes a bit", said before
    the answer) is left out of the comparison. If the final speech does not start with what was
    spoken, nothing more is said rather than repeating it.
    """
    if not spoken:
        return final_speech.strip()
    squash = lambda s: " ".join(s.split())  # noqa: E731
    whole = squash(final_speech)
    kept = [s for s in spoken if squash(s) in whole]
    if not kept:
        return ""
    said = squash(" ".join(kept))
    return whole[len(said) :].strip() if whole.startswith(said) else ""
