"""Sudoku: read the grid, check it, solve it exactly, and coach one cell at a time.

Competitive: puzzles can be contests, so the coach asks once per session whether outside help
is OK. Printed digits are the puzzle; handwritten ones are the wearer's, and a wrong one is
pointed out. Hints climb: where to look, then the cell and why, then the whole grid.
"""

from __future__ import annotations

from pydantic import BaseModel

from .draw import grid
from .engine import Outcome, Puzzle, Session

Grid = list[list[int]]


class SudokuReading(BaseModel):
    grid_in_view: bool
    rows: list[str]  # nine strings of nine: a digit, or "." for an empty cell
    handwritten: list[str]  # nine strings of nine: "h" where the digit is handwritten, else "."


READER = """\
You read a 9x9 Sudoku grid from a photo, for a coach that checks and solves it.

Give the nine rows top to bottom, each as nine characters: the digit in each cell, or "." for \
an empty one. Ignore small pencil marks in a cell's corner; read only full-size digits. In \
`handwritten`, give the same nine rows with "h" where the digit was written by hand rather than \
printed, else ".". If no Sudoku grid is in view, say grid_in_view false.
"""


def parse(rows: list[str]) -> Grid:
    return [[int(ch) if ch.isdigit() else 0 for ch in row] for row in rows]


def _box(r: int, c: int) -> list[tuple[int, int]]:
    br, bc = 3 * (r // 3), 3 * (c // 3)
    return [(br + i, bc + j) for i in range(3) for j in range(3)]


def candidates(g: Grid, r: int, c: int) -> set[int]:
    used = set(g[r]) | {g[i][c] for i in range(9)} | {g[i][j] for i, j in _box(r, c)}
    return set(range(1, 10)) - used


def clashes(g: Grid) -> list[str]:
    """Digits repeated in a row, column or box."""
    out = []
    groups = (
        [(f"row {r + 1}", [(r, c) for c in range(9)]) for r in range(9)]
        + [(f"column {c + 1}", [(r, c) for r in range(9)]) for c in range(9)]
        + [(f"box {b + 1}", _box(3 * (b // 3), 3 * (b % 3))) for b in range(9)]
    )
    for name, cells in groups:
        digits = [g[r][c] for r, c in cells if g[r][c]]
        for d in sorted({d for d in digits if digits.count(d) > 1}):
            out.append(f"{name} has two {d}s")
    return out


class TooHard(Exception):
    """The search ran past its step limit (a request must not hang on one grid)."""


MAX_STEPS = 20_000


def solve(g: Grid, limit: int = 2, max_steps: int | None = None) -> list[Grid]:
    """Up to `limit` solutions, by backtracking on the cell with the fewest candidates.
    Raises TooHard past `max_steps` guesses."""
    work = [row[:] for row in g]
    found: list[Grid] = []
    steps = 0

    def step() -> bool:
        nonlocal steps
        steps += 1
        if steps > (max_steps or MAX_STEPS):
            raise TooHard
        best = None
        for r in range(9):
            for c in range(9):
                if not work[r][c]:
                    options = candidates(work, r, c)
                    if best is None or len(options) < len(best[2]):
                        best = (r, c, options)
        if best is None:
            found.append([row[:] for row in work])
            return len(found) >= limit
        r, c, options = best
        for d in sorted(options):
            work[r][c] = d
            if step():
                return True
        work[r][c] = 0
        return False

    step()
    return found


def next_cell(g: Grid) -> tuple[int, int, int, str] | None:
    """A cell that logic alone fills now: (row, col, digit, why)."""
    for r in range(9):
        for c in range(9):
            if not g[r][c]:
                options = candidates(g, r, c)
                if len(options) == 1:
                    return r, c, next(iter(options)), "it's the only digit that fits there"
    for d in range(1, 10):
        for name, cells in (
            *((f"row {r + 1}", [(r, c) for c in range(9)]) for r in range(9)),
            *((f"column {c + 1}", [(r, c) for r in range(9)]) for c in range(9)),
            *((f"box {b + 1}", _box(3 * (b // 3), 3 * (b % 3))) for b in range(9)),
        ):
            if any(g[r][c] == d for r, c in cells):
                continue
            spots = [(r, c) for r, c in cells if not g[r][c] and d in candidates(g, r, c)]
            if len(spots) == 1:
                r, c = spots[0]
                return r, c, d, f"it's the only place a {d} can go in {name}"
    return None


class Sudoku(Puzzle):
    kind = "sudoku"
    title = "Sudoku"
    words = r"\bsudoku\b"
    schema = SudokuReading
    reader_prompt = READER
    needs_photo_speech = "Show me the Sudoku and ask again."

    def problems(self, reading: BaseModel, session: Session) -> list[str]:
        assert isinstance(reading, SudokuReading)
        if not reading.grid_in_view:
            return []
        if len(reading.rows) != 9 or any(len(r) != 9 for r in reading.rows):
            return ["a Sudoku has nine rows of nine cells"]
        printed = _printed(reading)
        out = clashes(printed)
        if sum(1 for row in printed for d in row if d) < 17:
            out.append("fewer than 17 printed digits were read; a Sudoku has at least 17")
        return out

    def advance(self, reading: BaseModel | None, session: Session, said: str) -> Outcome:
        state = session.state
        if reading is not None:
            assert isinstance(reading, SudokuReading)
            if not reading.grid_in_view:
                return Outcome("I don't see a Sudoku. Point me at it and ask again.", "No grid.")
            printed = _printed(reading)
            if state.get("givens") != printed:
                try:
                    found = solve(printed)
                except TooHard:
                    say = "That grid's too hard to check as I read it. Try another photo?"
                    return Outcome(say, say)
                if not found:
                    say = (
                        "That grid doesn't work out. I probably misread a digit, "
                        "so try another photo?"
                    )
                    return Outcome(say, say)
                state.update(givens=printed, solution=found[0], unique=len(found) == 1)
                session.hint_level = 0
                state.pop("hinted", None)
            state["now"] = parse(reading.rows)
            hinted = state.get("hinted")
            if hinted and state["now"][hinted[0]][hinted[1]]:
                # The hinted cell is filled in: the next hint starts with a nudge again.
                session.hint_level = 0
                state.pop("hinted", None)
        if "solution" not in state:
            return Outcome(self.needs_photo_speech, self.needs_photo_speech)
        now, solution, givens = state["now"], state["solution"], state["givens"]
        if state.get("unique"):
            wrong = [
                (r, c)
                for r in range(9)
                for c in range(9)
                if now[r][c] and now[r][c] != solution[r][c]
            ]
        else:
            # More than one answer: a digit off this one solution may fit another, so only
            # a clash with the row, column or box counts as wrong.
            wrong = [
                (r, c)
                for r in range(9)
                for c in range(9)
                if now[r][c] and now[r][c] not in candidates(_without(now, r, c), r, c)
            ]
        if wrong:
            r, c = wrong[0]
            say = f"The {now[r][c]} in row {r + 1}, column {c + 1} doesn't fit."
            if len(wrong) > 1:
                say += f" {len(wrong) - 1} more don't either."
            return Outcome(say, say, _grid(givens, now, (r, c)), "Check")
        if all(all(row) for row in now):
            return Outcome("Solved. Every digit fits.", "Solved.", _grid(givens, now), "Solved")
        if reading is None or session.hint_level == 0:
            # Asked for a hint (or the first look at a grid): one rung up. A photo alone
            # repeats the current rung, so checking your work never gives the answer away.
            session.hint_level = min(session.hint_level + 1, 3)
        level = session.hint_level
        hint = next_cell(now)
        if hint is not None:
            state["hinted"] = [hint[0], hint[1]]
        if level == 3 or hint is None:
            say = "The whole grid is on the screen."
            if not state.get("unique"):
                say += " This puzzle has more than one answer; this is one of them."
            return Outcome(say, say, _grid(givens, solution), "Answer")
        r, c, d, why = hint
        if level == 1:
            say = f"Look at row {r + 1}. Say hint for more."
            return Outcome(say, say, _grid(givens, now, (r, c)), "Hint")
        say = f"Row {r + 1}, column {c + 1} is a {d}: {why}."
        shown = [row[:] for row in now]
        shown[r][c] = d
        return Outcome(say, say, _grid(givens, shown, (r, c)), "Hint")


def _printed(reading: SudokuReading) -> Grid:
    digits = parse(reading.rows)
    marks = reading.handwritten if len(reading.handwritten) == 9 else ["." * 9] * 9
    return [
        [0 if (c < len(marks[r]) and marks[r][c] == "h") else digits[r][c] for c in range(9)]
        for r in range(9)
    ]


def _grid(givens: Grid, cells: Grid, mark: tuple[int, int] | None = None):
    given = [[bool(givens[r][c]) for c in range(9)] for r in range(9)]
    return grid("Sudoku", cells, given, mark)


def _without(g: Grid, r: int, c: int) -> Grid:
    out = [row[:] for row in g]
    out[r][c] = 0
    return out
