"""The Rubik's cube: scan six faces, check them, solve exactly (kociemba), coach move by move.

Scanning is a fixed walk the coach talks the wearer through, held the standard way (green
centre toward the camera, white on top), so each photo's face, its orientation and its centre
colour are known: front, then a quarter turn of the whole cube to the left three times (right,
back, left), then the top and the bottom. The reader says the nine colours and where the
face's corners are; the photo's own pixels then decide each colour under the room's light
(colour.py), and a tap on the phone fixes any square that's still wrong.
"""

from __future__ import annotations

import logging
from typing import Literal

from PIL import Image
from pydantic import BaseModel

from . import colour as px
from . import cubemodel as cm
from .draw import STANDARD, colours_of, cube_net
from .engine import Outcome, Puzzle, Session

log = logging.getLogger(__name__)

Colour = Literal["white", "yellow", "red", "orange", "blue", "green"]
COLOURS = ("white", "yellow", "red", "orange", "blue", "green")

# (face, what to say to get it in view), in scanning order. Held the standard way, so each
# face's centre colour is known: green front, red right, blue back, orange left, white top.
SCAN = (
    ("F", "Hold the cube with the green centre facing me and white on top, and say: next face."),
    ("R", "Turn it a quarter to the left, so red faces me, white still on top: next face."),
    ("B", "Another quarter left, so blue faces me: next face."),
    ("L", "Another quarter left, so orange faces me: next face."),
    ("U", "Green toward me again, then tilt the white top toward me: next face."),
    ("D", "Green toward me again, then tilt the yellow bottom toward me: next face."),
)  # fmt: skip
# The same, said on its own (a rescan of one face, not in the walk).
ALONE = {
    "F": "Show me the green side, white on top, and say: next face.",
    "R": "Show me the red side, white on top, and say: next face.",
    "B": "Show me the blue side, white on top, and say: next face.",
    "L": "Show me the orange side, white on top, and say: next face.",
    "U": "Show me the white top, with the green side nearest you, and say: next face.",
    "D": "Show me the yellow bottom, with the green side farthest from you, and say: next face.",
}
# A centre read as one of these instead of the expected colour is the light, not the wrong side.
NEIGHBOURS = {frozenset(("red", "orange")), frozenset(("white", "yellow"))}
SHOW_FRONT = (
    "Hold it with the front toward me and the same top up, as when we scanned, and say: check "
    "my cube."
)
SHOW_TOP = (
    "From the front alone I can't tell how far you are. Tilt the top toward me, as when we "
    "scanned, and say: check my cube."
)


class CubeFace(BaseModel):
    """One face of a cube, as it faces the camera."""

    cube_in_view: bool
    stickers: list[Colour]  # nine, row by row from the top left, as seen in the photo
    # The face's corners as fractions of the photo's width and height: top left, top right,
    # bottom right, bottom left. Empty if unsure; the colours above are used as they are.
    corners: list[list[float]] = []


READER = """\
You read one face of a 3x3 Rubik's cube from a photo, for a solving coach.

Give the colour of each of the nine stickers on the face that most squarely faces the camera, \
row by row from the top left as the photo shows them: top row left to right, then the middle \
row, then the bottom row. Colours are white, yellow, red, orange, blue or green; orange is the \
one between red and yellow, so tell them apart by the other stickers of the same face and the \
lighting. Give the face's four outer corners as [x, y] fractions of the photo's width and \
height (0 to 1, from the top left of the photo), in the order top left, top right, bottom \
right, bottom left; give none if you can't place them. If no cube is in view, say \
cube_in_view false and give no stickers.
"""


def _solver():
    try:
        import kociemba  # optional: `pip install -e "backend[coach]"` (needs a C compiler)
    except ImportError:
        return None
    return kociemba


class Cube(Puzzle):
    kind = "cube"
    title = "Rubik's cube"
    words = r"\b(?:rubik'?s?|cube)\b"
    schema = CubeFace
    reader_prompt = READER
    needs_photo_speech = SCAN[0][1]

    def reader_text(self, session: Session, said: str) -> str:
        return f"The wearer said: {said}"

    def problems(self, reading: BaseModel, session: Session) -> list[str]:
        assert isinstance(reading, CubeFace)
        if not reading.cube_in_view:
            return []  # nothing to check; advance says to show the cube
        out = []
        if len(reading.stickers) != 9:
            out.append(f"a face has nine stickers, not {len(reading.stickers)}")
            return out
        return out

    def look(self, reading: BaseModel, image: Image.Image, session: Session) -> None:
        """Keep the photo's own colours of the face's nine stickers, for the light correction
        once all six faces are in."""
        assert isinstance(reading, CubeFace)
        session.state.pop("photo", None)
        if reading.cube_in_view and px.corners_ok(reading.corners):
            try:
                session.state["photo"] = px.face_samples(image, reading.corners)
            except (ValueError, OSError) as e:
                # The reader's colours are used as they are; the command goes on.
                log.warning("cube face not sampled: %s", e)

    def advance(self, reading: BaseModel | None, session: Session, said: str) -> Outcome:
        state = session.state
        if reading is not None:
            assert isinstance(reading, CubeFace)
            photo = state.pop("photo", None)
            if not reading.cube_in_view:
                return Outcome("I can't see the cube. " + _ask_for(session), "No cube in view.")
            if state.get("solution") is not None:
                return self._track(reading, session)
            want = _wanted(session)
            if want is None:
                return self._solve(session)
            expected = STANDARD[want]
            seen = list(reading.stickers)
            if seen[4] != expected and frozenset((seen[4], expected)) not in NEIGHBOURS:
                say = f"That's the {seen[4]} side. " + _ask_for(session)
                return Outcome(say, say, caption="Wrong side")
            seen[4] = expected  # known by how the cube is held
            state.setdefault("faces", {})[want] = seen
            raw = state.setdefault("raw", {})
            if photo is not None:
                raw[want] = photo
            else:
                raw.pop(want, None)
            if want in state.get("rescan", []):
                state["rescan"].remove(want)
            for i in range(9):
                state.get("fixed", {}).pop(str(cm.FACES.index(want) * 9 + i), None)
            if _wanted(session):
                n = len(state["faces"])
                step = f"Got the {cm.FACE_WORDS[want]}, {n} of 6. " + _ask_for(session)
                return Outcome(
                    step, step, cube_net(_partial(state)), "Scanning",
                    caption=f"Face {n} of 6", card=_card(state),
                )  # fmt: skip
            return self._solve(session)
        # No photo: a hint, or the answer, or how to go on.
        if state.get("solution") is None:
            return Outcome(_ask_for(session), _ask_for(session))
        return self._hint(session)

    # --- Solving and coaching ------------------------------------------------------------

    def fix(self, session: Session, index: int, colour: str) -> Outcome:
        """A square tapped on the phone: it becomes `colour`, and the cube is checked (and
        solved, once all six faces are in) with it."""
        state = session.state
        state.setdefault("fixed", {})[str(index)] = colour
        for key in ("start", "solution", "done", "track_face", "maybe"):
            state.pop(key, None)
        if _next_face(session) is not None:
            say = "Fixed. " + _ask_for(session)
            return Outcome(say, say, cube_net(_partial(state)), "Scanning", card=_card(state))
        return self._solve(session)

    def _solve(self, session: Session) -> Outcome:
        state = session.state
        pair = px.swapped({f: v for f, v in state.get("raw", {}).items()})
        if pair:
            a, b = pair[0]
            state["rescan"] = [a, b]
            for f in (a, b):
                state["faces"].pop(f, None)
                state.get("raw", {}).pop(f, None)
            say = (
                f"The {cm.FACE_WORDS[a]} and {cm.FACE_WORDS[b]} look swapped, so the cube was "
                "probably turned the other way. " + ALONE[a]
            )
            return Outcome(say, say, cube_net(_partial(state)), "Scan again", card=_card(state))
        colours, unsure = _colours(state)
        state["unsure"] = unsure
        faces = {f: colours[k * 9 : k * 9 + 9] for k, f in enumerate(cm.FACES)}
        letter = {faces[f][4]: f for f in cm.FACES}
        stickers = "".join(letter.get(c, "?") for f in cm.FACES for c in faces[f])
        if len(letter) != 6 or not cm.counts_ok(stickers):
            counts = {c: colours.count(c) for c in COLOURS}
            off = [c for c in COLOURS if counts[c] != 9]
            again = _suspects(faces, unsure, off)
            state["rescan"] = again
            say = (
                "The colours don't add up: "
                + ", ".join(f"{c} {counts[c]}" for c in off)
                + ". Tap the cube on Glance to fix a square, or "
                + ALONE[again[0]][0].lower()
                + ALONE[again[0]][1:]
            )
            return Outcome(
                say, say, cube_net(colours), "Check the colours",
                caption="Tap to fix a square", card=_card(state),
            )  # fmt: skip
        solver = _solver()
        if solver is None:
            say = "I've got all six faces, but the cube solver isn't installed on the PC yet."
            return Outcome(say, say + ' Install it with: pip install -e "backend[coach]".')
        try:
            moves = solver.solve(stickers).split()
        except ValueError:
            say = (
                "That can't be solved as read: usually a sticker misread, or the cube turned "
                "between photos. Tap the cube on Glance to fix a square, or say start over."
            )
            return Outcome(
                say, say, cube_net(colours), "Check the colours",
                caption="Tap to fix a square", card=_card(state),
            )  # fmt: skip
        state.update(start=stickers, solution=moves, done=0)
        state.pop("rescan", None)
        session.hint_level = 1
        if not moves:
            return Outcome(
                "It's already solved.", "Already solved.", _net(state, stickers), "Solved"
            )
        first = moves[0]
        say = (
            f"Got it: {len(moves)} moves to solve. Start with the {cm.say(first)}, "
            "turning it as you look at that face. Say hint for more."
        )
        shown = self._show(session, say, 1)
        shown.card = _card(state)  # a square still wrong can be fixed before any move
        return shown

    def _hint(self, session: Session) -> Outcome:
        level = session.hint_level = min(session.hint_level + 1, 3)
        moves, done = session.state["solution"], session.state["done"]
        left = moves[done:]
        if level == 2:
            nxt = left[:3]
            say = "Next: " + ", then ".join(cm.say(m) for m in nxt) + "."
            return self._show(session, say, len(nxt))
        say = f"The whole answer is on the screen: {len(left)} moves, in groups of five."
        return self._show(session, say, len(left))

    def _show(self, session: Session, say: str, count: int) -> Outcome:
        state = session.state
        done = state["done"]
        moves = state["solution"][done : done + count]
        now = cm.apply(state["start"], state["solution"][:done])
        steps = [" ".join(moves[i : i + 5]) for i in range(0, len(moves), 5)]
        return Outcome(
            say,
            say + "\n" + "\n".join(steps),
            _net(state, now, moves),
            "Next moves",
            steps,
            caption="Next: " + " ".join(moves[:5]),
        )

    def _track(self, reading: CubeFace, session: Session) -> Outcome:
        """A photo while solving: how far along the plan the cube is. The front usually tells;
        when it can't (a back-face turn leaves the front as it was), the top is asked for,
        since no single move leaves both the front and the top unchanged."""
        state = session.state
        start, moves, done = state["start"], state["solution"], state["done"]
        letter = {state["faces"][f][4]: f for f in cm.FACES}
        seen = "".join(letter.get(c, "?") for c in reading.stickers)
        looking = state.pop("track_face", "F")
        maybe = state.pop("maybe", None) if looking == "U" else None
        candidates = maybe if maybe is not None else range(done, len(moves) + 1)
        matches = [k for k in candidates if cm.face(cm.apply(start, moves[:k]), looking) == seen]
        if not matches:
            say = (
                "That doesn't match the plan. If a move slipped, say start over and we'll scan "
                "again. " + SHOW_FRONT
            )
            return Outcome(say, say, None, "Off the plan", caption="Off the plan")
        if len(matches) > 1 and looking == "F":
            state.update(track_face="U", maybe=matches)
            return Outcome(SHOW_TOP, SHOW_TOP, None, "Show the top", caption="Show the top")
        k = matches[0]
        state["done"] = k
        session.hint_level = 1
        if k == len(moves):
            return Outcome(
                "Solved. Nice work.", "Solved.", _net(state, cm.SOLVED), "Solved", caption="Solved"
            )
        made = k - done
        lead = (
            f"You've done {made} more move{'s' if made != 1 else ''}. "
            if made
            else "Same as before. "
        )
        return self._show(session, lead + f"Next: the {cm.say(moves[k])}.", 1)


def _next_face(session: Session) -> str | None:
    faces = session.state.get("faces", {})
    return next((f for f, _ in SCAN if f not in faces), None)


def _wanted(session: Session) -> str | None:
    """The face the next photo is of: one asked to be rescanned, else the next in the walk."""
    again = session.state.get("rescan") or []
    return again[0] if again else _next_face(session)


def _ask_for(session: Session) -> str:
    if session.state.get("solution") is not None:
        return SHOW_FRONT
    if session.state.get("rescan"):
        return ALONE[session.state["rescan"][0]]
    want = _next_face(session)
    return next(say for f, say in SCAN if f == want)


def _colours(state: dict) -> tuple[list[str], list[int]]:
    """All 54 colours (U R F D L B, nine each, as kociemba orders them) and the squares still
    unsure: the photos' pixels under the shared light where they are sure, the reader's colour
    where they aren't, and the wearer's taps over both."""
    faces = state["faces"]
    raw = state.get("raw", {})
    seen = px.read_all({f: raw[f] for f in raw if f in faces}, STANDARD)
    out: list[str] = []
    unsure: list[int] = []
    for k, f in enumerate(cm.FACES):
        merged, doubts = px.merge(faces[f], seen.get(f))
        out.extend(merged)
        unsure.extend(k * 9 + i for i in doubts)
    for k, f in enumerate(cm.FACES):
        out[k * 9 + 4] = STANDARD[f]  # known from how the cube is held
    for key, colour in state.get("fixed", {}).items():
        out[int(key)] = colour
        if int(key) in unsure:
            unsure.remove(int(key))
    return out, unsure


def _suspects(faces: dict[str, list[str]], unsure: list[int], off: list[str]) -> list[str]:
    """The faces most likely misread, most likely first: those with unsure squares, then those
    with the most stickers of a colour there are too many or too few of."""

    def score(f: str) -> tuple[int, int]:
        k = cm.FACES.index(f)
        doubts = sum(1 for i in unsure if k * 9 <= i < k * 9 + 9)
        return doubts, sum(1 for c in faces[f] if c in off)

    ranked = sorted((f for f, _ in SCAN), key=score, reverse=True)
    return ranked[:2]


def _card(state: dict) -> dict:
    """What the phone needs to fix squares: the 54 colours so far (None where not scanned)
    and the ones still unsure."""
    if all(f in state.get("faces", {}) for f in cm.FACES):
        colours, unsure = _colours(state)
    else:
        colours, unsure = _partial(state), []
        for key, colour in state.get("fixed", {}).items():
            colours[int(key)] = colour
    return {"stickers": colours, "unsure": unsure}


def _centres(state: dict) -> dict[str, str]:
    return {f: s[4] for f, s in state.get("faces", {}).items()}


def _net(state: dict, stickers: str, moves: list[str] | None = None):
    return cube_net(colours_of(stickers, _centres(state)), moves)


def _partial(state: dict) -> list[str | None]:
    """The colours scanned so far (None for the rest), for the scanning diagram."""
    faces = state.get("faces", {})
    return [c for f in cm.FACES for c in faces.get(f, [None] * 9)]
