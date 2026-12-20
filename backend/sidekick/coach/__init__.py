"""The Visual Coach (Round C, Part 2): puzzles in view, solved exactly, coached step by step.

To add a puzzle: write coach/<name>.py with a `Puzzle` subclass and add it to PUZZLES. Order
matters: the first puzzle whose words are in the command wins.
"""

from __future__ import annotations

from .bill import Bill
from .cube import Cube
from .engine import Puzzle
from .parking import Parking
from .recipe import Recipe
from .sudoku import Sudoku

# Narrow words first: "split" and "tip" (the bill) come last.
PUZZLES: dict[str, Puzzle] = {p.kind: p for p in (Cube(), Sudoku(), Parking(), Recipe(), Bill())}

__all__ = ["PUZZLES", "Puzzle"]
