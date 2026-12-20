"""The Rubik's cube: scan six faces, check them, solve exactly (kociemba), coach move by move.

Scanning is a fixed walk the coach talks the wearer through, so each photo's face and its
orientation are known: front, then a quarter turn of the whole cube to the left three times
(right, back, left), then back to the front and tilted toward the wearer (top), then tilted
away (bottom). The reader only has to say the nine colours it sees.
"""

from __future__ import annotations

from typing import Literal

from pydantic import BaseModel

from . import cubemodel as cm
from .draw import colours_of, cube_net
from .engine import Outcome, Puzzle, Session

Colour = Literal["white", "yellow", "red", "orange", "blue", "green"]
COLOURS = ("white", "yellow", "red", "orange", "blue", "green")

# (face, what to say to get it in view)
SCAN = (
    ("F", "Hold the cube with any face toward me: that's the front. Keep the same face on top "
          "the whole time, and say: next face."),
    ("R", "Turn the whole cube a quarter to the left, so the right side faces me, and say: "
          "next face."),
    ("B", "Another quarter to the left, so the back faces me: next face."),
    ("L", "Another quarter to the left, so the left side faces me: next face."),
    ("U", "Turn it back to the first front, then tilt the top toward me: next face."),
    ("D", "Back to the front again, then tilt the bottom toward me: next face."),
)  # fmt: skip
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


READER = """\
You read one face of a 3x3 Rubik's cube from a photo, for a solving coach.

Give the colour of each of the nine stickers on the face that most squarely faces the camera, \
row by row from the top left as the photo shows them: top row left to right, then the middle \
row, then the bottom row. Colours are white, yellow, red, orange, blue or green; orange is the \
one between red and yellow, so tell them apart by the other stickers of the same face and the \
lighting. If no cube is in view, say cube_in_view false and give no stickers.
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
        faces = session.state.get("faces", {})
        centre = reading.stickers[4]
        want = _next_face(session)
        taken = {f: s[4] for f, s in faces.items() if f != want}
        if want and centre in taken.values():
            other = next(f for f, c in taken.items() if c == centre)
            out.append(
                f"the centre is {centre}, but the {cm.FACE_WORDS[other]} face already has a "
                f"{centre} centre (each centre colour is on one face only)"
            )
        return out

    def advance(self, reading: BaseModel | None, session: Session, said: str) -> Outcome:
        state = session.state
        if reading is not None:
            assert isinstance(reading, CubeFace)
            if not reading.cube_in_view:
                return Outcome("I can't see the cube. " + _ask_for(session), "No cube in view.")
            if state.get("solution") is not None:
                return self._track(reading, session)
            want = _next_face(session)
            state.setdefault("faces", {})[want] = list(reading.stickers)
            if _next_face(session):
                n = len(state["faces"])
                step = f"Got the {cm.FACE_WORDS[want]} face ({n} of 6). " + _ask_for(session)
                return Outcome(
                    step, step, cube_net(_partial(state)), "Scanning", caption=f"Face {n} of 6"
                )
            return self._solve(session)
        # No photo: a hint, or the answer, or how to go on.
        if state.get("solution") is None:
            return Outcome(_ask_for(session), _ask_for(session))
        return self._hint(session)

    # --- Solving and coaching ------------------------------------------------------------

    def _solve(self, session: Session) -> Outcome:
        state = session.state
        faces = state["faces"]
        letter = {faces[f][4]: f for f in cm.FACES}
        stickers = "".join(letter.get(c, "?") for f in cm.FACES for c in faces[f])
        if len(letter) != 6 or not cm.counts_ok(stickers):
            off = [c for c in COLOURS if sum(s.count(c) for s in faces.values()) != 9]
            state.pop("faces")
            say = (
                "The colours don't add up: "
                + ", ".join(f"{c} {sum(s.count(c) for s in faces.values())}" for c in off)
                + ", where each should be 9. Let's scan again. "
                + SCAN[0][1]
            )
            return Outcome(say, say, None, "Scan again")
        solver = _solver()
        if solver is None:
            say = "I've got all six faces, but the cube solver isn't installed on the PC yet."
            return Outcome(say, say + ' Install it with: pip install -e "backend[coach]".')
        try:
            moves = solver.solve(stickers).split()
        except ValueError:
            state.pop("faces")
            say = (
                "That isn't a cube that can be solved as read, usually one sticker misread or "
                "the cube turned between photos. Let's scan again. " + SCAN[0][1]
            )
            return Outcome(say, say, None, "Scan again")
        state.update(start=stickers, solution=moves, done=0)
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
        return self._show(session, say, 1)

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


def _ask_for(session: Session) -> str:
    if session.state.get("solution") is not None:
        return SHOW_FRONT
    want = _next_face(session)
    return next(say for f, say in SCAN if f == want)


def _centres(state: dict) -> dict[str, str]:
    return {f: s[4] for f, s in state.get("faces", {}).items()}


def _net(state: dict, stickers: str, moves: list[str] | None = None):
    return cube_net(colours_of(stickers, _centres(state)), moves)


def _partial(state: dict) -> list[str | None]:
    """The colours scanned so far (None for the rest), for the scanning diagram."""
    faces = state.get("faces", {})
    return [c for f in cm.FACES for c in faces.get(f, [None] * 9)]
