"""A Rubik's cube as 54 stickers, in the facelet order the kociemba solver uses.

Faces in order U, R, F, D, L, B, nine stickers each, read row by row as on the usual net:

          U
        L F R B
          D

U is read with B at the top of the picture, D with F at the top, and the four side faces
with U at the top. Moves are worked out from each sticker's place in space (no hand-typed
tables), so a quarter turn is a real rotation: four of them change nothing.
"""

from __future__ import annotations

import random
from functools import cache

FACES = "URFDLB"
SOLVED = "".join(f * 9 for f in FACES)

# Axes: x to the right (R), y up (U), z toward the viewer (F). Positions are doubled so they
# stay whole numbers: a cubie's centre is at -2, 0 or 2, a sticker sits on the face at 3.
NORMALS = {
    "U": (0, 1, 0),
    "R": (1, 0, 0),
    "F": (0, 0, 1),
    "D": (0, -1, 0),
    "L": (-1, 0, 0),
    "B": (0, 0, -1),
}


def _place(face: str, row: int, col: int) -> tuple[int, int, int]:
    a, b = 2 * (row - 1), 2 * (col - 1)  # -2, 0, 2 down the rows and across the columns
    return {
        "U": (b, 3, a),  # B at the top (row 0 is z = -2), L on the left
        "R": (3, -a, -b),  # U at the top, F on the left
        "F": (b, -a, 3),  # U at the top, L on the left
        "D": (b, -3, -a),  # F at the top, L on the left
        "L": (-3, -a, b),  # U at the top, B on the left
        "B": (-b, -a, -3),  # U at the top, R on the left
    }[face]


@cache
def _places() -> tuple[tuple[int, int, int], ...]:
    return tuple(_place(f, i // 3, i % 3) for f in FACES for i in range(9))


def _turn(v: tuple[int, int, int], axis: tuple[int, int, int]) -> tuple[int, int, int]:
    """A quarter turn clockwise as seen from outside, looking at the face `axis` points to.
    Rodrigues with a = axis, angle -90 degrees: v' = a(a.v) - a x v."""
    ax, ay, az = axis
    vx, vy, vz = v
    dot = ax * vx + ay * vy + az * vz
    cross = (ay * vz - az * vy, az * vx - ax * vz, ax * vy - ay * vx)
    return (ax * dot - cross[0], ay * dot - cross[1], az * dot - cross[2])


@cache
def _quarter(face: str) -> tuple[int, ...]:
    """For a clockwise quarter turn of `face`: where each sticker comes from."""
    axis = NORMALS[face]
    places = _places()
    index = {p: i for i, p in enumerate(places)}
    source = list(range(54))
    for i, p in enumerate(places):
        if sum(a * c for a, c in zip(axis, p, strict=True)) >= 2:  # in the turning layer
            source[index[_turn(p, axis)]] = i
    return tuple(source)


MOVES = tuple(f + s for f in FACES for s in ("", "'", "2"))


def apply(state: str, moves: list[str] | str) -> str:
    """The stickers after `moves` (a list, or a string like "R U R' U'")."""
    if isinstance(moves, str):
        moves = moves.split()
    for move in moves:
        if move not in MOVES:
            raise ValueError(f"not a cube move: {move!r}")
        turns = {"": 1, "2": 2, "'": 3}[move[1:]]
        perm = _quarter(move[0])
        for _ in range(turns):
            state = "".join(state[perm[i]] for i in range(54))
    return state


def inverse(moves: list[str]) -> list[str]:
    flip = {"": "'", "'": "", "2": "2"}
    return [m[0] + flip[m[1:]] for m in reversed(moves)]


def scramble(n: int = 20, seed: int | None = None) -> list[str]:
    rng = random.Random(seed)
    out: list[str] = []
    while len(out) < n:
        move = rng.choice(MOVES)
        if out and out[-1][0] == move[0]:
            continue
        out.append(move)
    return out


def face(state: str, name: str) -> str:
    i = FACES.index(name) * 9
    return state[i : i + 9]


def counts_ok(state: str) -> bool:
    return all(state.count(f) == 9 for f in FACES)


FACE_WORDS = {"U": "top", "D": "bottom", "F": "front", "B": "back", "L": "left", "R": "right"}


def say(move: str) -> str:
    """ "R'" -> "right face counter-clockwise"."""
    turn = {"": "clockwise", "'": "counter-clockwise", "2": "twice"}[move[1:]]
    return f"{FACE_WORDS[move[0]]} face {turn}"
