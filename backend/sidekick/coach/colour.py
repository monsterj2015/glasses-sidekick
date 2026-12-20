"""A cube face's colours from the photo's own pixels, corrected for the light.

The reader (Sonnet) gives the face's four corners and its own guess at each colour. Here each
sticker's centre is sampled (a small patch, the median of its pixels, so glare and the black
gaps don't count), the whole face is white-balanced so its centre square comes out as the
colour it is known to be (the scan says which centre faces the camera), and each sticker is
matched to the nearest colour by chromaticity (brightness left out, so shade doesn't matter).

Indoor light is the usual trouble: warm bulbs push white toward yellow and red toward orange.
The scan says which centre faces the camera in each photo, so each centre is a sticker of
known colour under that light. One coloured centre can't show the light's tint (a red sticker
says nothing about how blue the light is), but six of them can: the light is worked out from
all the centres together (the photos are taken a minute apart under the same lamp), allowing
each photo its own brightness. Tried on drawn faces under strong warm light: 24-36 of 54
stickers right by plain matching, 54 of 54 after this.
"""

from __future__ import annotations

import math
from dataclasses import dataclass

from PIL import Image

from .draw import RGB

COLOURS = ("white", "yellow", "red", "orange", "blue", "green")
# Below this margin (in chromaticity) a pixel reading is a guess: the reader's colour is kept.
SURE = 0.035


@dataclass
class Sticker:
    colour: str
    margin: float  # how much nearer the best colour is than the next; bigger is surer


def points(corners: list[list[float]], size: tuple[int, int]) -> list[tuple[float, float]]:
    """The nine sticker centres in pixels, row by row, from the face's corners (fractions of
    the photo: top left, top right, bottom right, bottom left)."""
    (ax, ay), (bx, by), (cx, cy), (dx, dy) = corners
    w, h = size
    out = []
    for v in (1 / 6, 3 / 6, 5 / 6):
        for u in (1 / 6, 3 / 6, 5 / 6):
            top = (ax + (bx - ax) * u, ay + (by - ay) * u)
            bottom = (dx + (cx - dx) * u, dy + (cy - dy) * u)
            x = top[0] + (bottom[0] - top[0]) * v
            y = top[1] + (bottom[1] - top[1]) * v
            out.append((x * w, y * h))
    return out


def _side(corners: list[list[float]], size: tuple[int, int]) -> float:
    (ax, ay), (bx, by), (cx, cy), (dx, dy) = corners
    w, h = size
    across = ((bx - ax) * w) ** 2 + ((by - ay) * h) ** 2
    down = ((dx - ax) * w) ** 2 + ((dy - ay) * h) ** 2
    return (across**0.5 + down**0.5) / 2


# A patch darker than this (its brightest channel) is a gap or a shadow, not a sticker.
DARK = 45


def sample(
    img: Image.Image, at: tuple[float, float], radius: int
) -> tuple[float, float, float] | None:
    """The median colour of a small square around `at` (kept inside the photo); None when
    there's too little of it or it's too dark to say anything."""
    x = min(max(at[0], 0.0), img.width - 1.0)
    y = min(max(at[1], 0.0), img.height - 1.0)
    box = (
        max(0, int(x - radius)),
        max(0, int(y - radius)),
        min(img.width, int(x + radius) + 1),
        min(img.height, int(y + radius) + 1),
    )
    if box[2] - box[0] < 2 or box[3] - box[1] < 2:
        return None
    patch = img.crop(box).convert("RGB")
    # Each band's median, from its histogram (no per-pixel lists; getdata is going away).
    out = []
    for band in patch.split():
        counts = band.histogram()
        half, seen = (patch.width * patch.height) // 2, 0
        out.append(float(next(v for v, n in enumerate(counts) if (seen := seen + n) > half)))
    if max(out) < DARK:
        return None
    return (out[0], out[1], out[2])


def light(centres: list[tuple[tuple[float, float, float], str]]) -> tuple[float, float, float]:
    """Per-channel multipliers that undo the light, from centres of known colour: a list of
    (measured colour, what it is). Least squares in logs: each photo may be brighter or darker
    as a whole, and a channel counts by how much of it the known colour has (red's blue is
    nearly nothing, so it says little about the light's blue)."""
    n = 3 + len(centres)
    ata = [[0.0] * n for _ in range(n)]
    aty = [0.0] * n

    def add(row: dict[int, float], value: float, weight: float) -> None:
        for i, a in row.items():
            aty[i] += weight * a * value
            for j, b in row.items():
                ata[i][j] += weight * a * b

    for f, (measured, known) in enumerate(centres):
        ref = RGB[known]
        for c in range(3):
            value = math.log(max(ref[c], 5)) - math.log(max(measured[c], 1.0))
            add({c: 1.0, 3 + f: -1.0}, value, (ref[c] / 255) ** 2)
    add({0: 1.0, 1: 1.0, 2: 1.0}, 0.0, 100.0)  # the overall level is the photos' business
    for i in range(n):
        ata[i][i] += 1e-6
    solved = _solve(ata, aty)
    return tuple(min(max(math.exp(a), 0.3), 4.0) for a in solved[:3])  # type: ignore[return-value]


def _solve(a: list[list[float]], y: list[float]) -> list[float]:
    """Gaussian elimination; the systems here are 9 by 9 at most."""
    n = len(a)
    m = [row[:] + [y[i]] for i, row in enumerate(a)]
    for i in range(n):
        pivot = max(range(i, n), key=lambda r: abs(m[r][i]))
        m[i], m[pivot] = m[pivot], m[i]
        for r in range(n):
            if r != i and m[i][i]:
                f = m[r][i] / m[i][i]
                for c in range(i, n + 1):
                    m[r][c] -= f * m[i][c]
    return [m[i][n] / m[i][i] if m[i][i] else 0.0 for i in range(n)]


def _chroma(rgb: tuple[float, float, float]) -> tuple[float, float]:
    total = sum(rgb) or 1.0
    return rgb[0] / total, rgb[1] / total


def classify(rgb: tuple[float, float, float]) -> Sticker:
    here = _chroma(rgb)
    dists = sorted(
        (((here[0] - c[0]) ** 2 + (here[1] - c[1]) ** 2) ** 0.5, name)
        for name, c in ((n, _chroma(RGB[n])) for n in COLOURS)
    )
    return Sticker(dists[0][1], dists[1][0] - dists[0][0])


def face_samples(img: Image.Image, corners: list[list[float]]) -> list[list[float] | None]:
    """The nine stickers' raw colours (kept with the scan until all six faces are in); None
    for a square that couldn't be sampled."""
    radius = max(2, int(_side(corners, img.size) * 0.06))
    out: list[list[float] | None] = []
    for p in points(corners, img.size):
        got = sample(img, p, radius)
        out.append(list(got) if got is not None else None)
    return out


def read_all(
    raw: dict[str, list[list[float] | None]], centres: dict[str, str]
) -> dict[str, list[Sticker | None]]:
    """Every sampled face's stickers, under the light worked out from all their centres. Each
    sticker is matched to the nearest of the centres as they look after the correction (the
    real cube's own colours, not ideal ones), falling back to the ideal colour for a centre
    that wasn't sampled. A centre is never re-read: it's known."""
    known = {f: nine for f, nine in raw.items() if nine[4] is not None}
    if not known:
        return {}
    g = light([(tuple(nine[4]), centres[f]) for f, nine in known.items()])  # type: ignore[arg-type,misc]

    def corrected(s: list[float]) -> tuple[float, float, float]:
        return tuple(min(255.0, v * k) for v, k in zip(s, g, strict=True))  # type: ignore[return-value]

    protos = {name: _chroma(RGB[name]) for name in COLOURS}
    for f, nine in known.items():
        protos[centres[f]] = _chroma(corrected(nine[4]))  # type: ignore[arg-type]
    out: dict[str, list[Sticker | None]] = {}
    for f, nine in raw.items():
        row: list[Sticker | None] = []
        for i, s in enumerate(nine):
            if i == 4 or s is None:
                row.append(None)
            else:
                row.append(_nearest(_chroma(corrected(s)), protos))
        out[f] = row
    return out


def _nearest(here: tuple[float, float], protos: dict[str, tuple[float, float]]) -> Sticker:
    dists = sorted(
        (((here[0] - c[0]) ** 2 + (here[1] - c[1]) ** 2) ** 0.5, name) for name, c in protos.items()
    )
    return Sticker(dists[0][1], dists[1][0] - dists[0][0])


def swapped(raw: dict[str, list[list[float] | None]]) -> list[tuple[str, str]]:
    """Opposite faces whose centres look the wrong way round: right (red) and left (orange),
    top (white) and bottom (yellow). Turning the cube the wrong way during the scan gives the
    other face of the pair, and the reader may well call its centre the expected colour under
    warm light. Red has more red in it than orange; white has more blue than yellow."""
    out = []
    for a, b, channel, more in (("R", "L", 0, True), ("U", "D", 2, True)):
        if a in raw and b in raw and raw[a][4] is not None and raw[b][4] is not None:
            ca, cb = raw[a][4], raw[b][4]
            share_a = ca[channel] / (sum(ca) or 1.0)  # type: ignore[index]
            share_b = cb[channel] / (sum(cb) or 1.0)  # type: ignore[index]
            if (share_a < share_b) == more:
                out.append((a, b))
    return out


def corners_ok(corners: list[list[float]]) -> bool:
    """Four points inside the photo, making a face of a sensible size."""
    if len(corners) != 4 or any(len(p) != 2 for p in corners):
        return False
    if not all(-0.05 <= v <= 1.05 for p in corners for v in p):
        return False
    xs, ys = [p[0] for p in corners], [p[1] for p in corners]
    return max(xs) - min(xs) > 0.08 and max(ys) - min(ys) > 0.08


def merge(model: list[str], pixels: list[Sticker] | None) -> tuple[list[str], list[int]]:
    """The colours to use, and the stickers to mark as unsure. The pixel reading wins when it
    is sure; otherwise the reader's colour stays, and a disagreement is marked."""
    if pixels is None:
        return list(model), []
    out, unsure = [], []
    for i, (said, seen) in enumerate(zip(model, pixels, strict=True)):
        if seen is None:
            out.append(said)
        elif seen.margin >= SURE:
            out.append(seen.colour)
        else:
            out.append(said)
            if seen.colour != said:
                unsure.append(i)
    return out, unsure
