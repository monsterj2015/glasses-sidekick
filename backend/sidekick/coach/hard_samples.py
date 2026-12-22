"""Five harder made-up photos for `sidekick eval models`: the light, angle and wear a photo from
the glasses has. Every value is still readable by eye, so a miss is the model's."""

from __future__ import annotations

import math
import random

from PIL import Image, ImageChops, ImageDraw, ImageFilter

from .samples import REAL_CUBE, WARM, Sample, bill, cube_photo, parking_sign, recipe

TABLE = (120, 116, 108)


def _perspective(img: Image.Image, corners: list[tuple[float, float]]) -> Image.Image:
    """The photo with its corners (top left, top right, bottom right, bottom left) moved to
    `corners`, as fractions of its size."""
    w, h = img.size
    source = [(0, 0), (w, 0), (w, h), (0, h)]
    rows, wanted = [], []
    for (fx, fy), (u, v) in zip(corners, source, strict=True):
        x, y = fx * w, fy * h
        rows += [[x, y, 1, 0, 0, 0, -u * x, -u * y], [0, 0, 0, x, y, 1, -v * x, -v * y]]
        wanted += [u, v]
    n = len(rows)
    table = [[*r, b] for r, b in zip(rows, wanted, strict=True)]
    for i in range(n):  # Gauss-Jordan
        pivot = max(range(i, n), key=lambda r: abs(table[r][i]))
        table[i], table[pivot] = table[pivot], table[i]
        table[i] = [v / table[i][i] for v in table[i]]
        for r in range(n):
            if r != i:
                table[r] = [a - table[r][i] * b for a, b in zip(table[r], table[i], strict=True)]
    return img.transform(
        img.size,
        Image.Transform.PERSPECTIVE,
        [row[-1] for row in table],
        Image.Resampling.BICUBIC,
        fillcolor=TABLE,
    )


def warm_cube() -> Sample:
    """A real cube's plastic under a warm bulb, a little dark: red and orange nearly meet."""
    colours = ["orange", "red", "white", "yellow", "green", "red", "blue", "orange", "yellow"]
    img, _ = cube_photo(colours, warm=WARM, exposure=0.85, palette=REAL_CUBE)
    return Sample("cube, warm light", "cube", img, {"stickers": colours})


def tilted_cube() -> Sample:
    """The face turned well away from the camera, in cooler light."""
    colours = ["blue", "yellow", "red", "green", "white", "orange", "white", "blue", "green"]
    img, _ = cube_photo(colours, warm=(0.9, 0.95, 1.0), palette=REAL_CUBE)
    img = _perspective(img, [(0.12, 0.2), (0.74, 0.02), (0.8, 0.92), (0.2, 0.74)])
    return Sample("cube, tilted", "cube", img, {"stickers": colours})


def glare_bill() -> Sample:
    """A lamp's glare over the amounts, which still show through."""
    plain = bill()
    img = plain.image.convert("RGB")
    glare = Image.new("L", img.size, 0)
    w, h = img.size
    ImageDraw.Draw(glare).ellipse((w * 0.5, h * 0.5, w * 1.05, h * 0.92), fill=205)
    glare = glare.filter(ImageFilter.GaussianBlur(45))
    img = Image.composite(Image.new("RGB", img.size, (255, 254, 248)), img, glare)
    img = _perspective(img, [(0.06, 0.02), (0.92, 0.08), (0.97, 0.98), (0.02, 0.9)])
    return Sample("receipt, glare", "bill", img, plain.truth)


def small_sign() -> Sample:
    """The sign across the street: about a fifth of the photo's width."""
    plain = parking_sign()
    scene = Image.linear_gradient("L").resize((1500, 1125))
    scene = Image.merge("RGB", [scene.point(lambda v, k=k: k + v // 4) for k in (120, 128, 140)])
    draw = ImageDraw.Draw(scene)
    draw.rectangle((0, 820, 1500, 1125), fill=(86, 86, 88))
    draw.rectangle((180, 260, 620, 820), fill=(150, 104, 84))
    for x in (230, 370, 510):
        draw.rectangle((x, 330, x + 70, 450), fill=(60, 74, 92))
    draw.rectangle((978, 560, 992, 900), fill=(96, 98, 100))
    sign = plain.image.resize((290, round(290 * plain.image.height / plain.image.width)))
    scene.paste(sign, (840, 210))
    return Sample("parking sign, small", "parking", scene, plain.truth)


def crumpled_recipe() -> Sample:
    """A card that was folded and flattened again: the lines wander and the folds shade."""
    plain = recipe()
    img = plain.image.convert("RGB")
    rng = random.Random(7)
    w, h = img.size
    cols, rows = 7, 6
    grid = {
        (i, j): (
            i * w / cols + (rng.uniform(-13, 13) if 0 < i < cols else 0),
            j * h / rows + (rng.uniform(-13, 13) if 0 < j < rows else 0),
        )
        for i in range(cols + 1)
        for j in range(rows + 1)
    }
    mesh, shade = [], Image.new("L", (w, h), 255)
    draw = ImageDraw.Draw(shade)
    for i in range(cols):
        for j in range(rows):
            box = (i * w // cols, j * h // rows, (i + 1) * w // cols, (j + 1) * h // rows)
            corners = (grid[i, j], grid[i, j + 1], grid[i + 1, j + 1], grid[i + 1, j])
            mesh.append((box, [v for point in corners for v in point]))
            # Each facet catches the light its own way.
            light = int(205 + 50 * math.sin(i * 2.1 + j * 1.3 + rng.uniform(-0.6, 0.6)))
            draw.rectangle(box, fill=min(255, light))
    img = img.transform((w, h), Image.Transform.MESH, mesh, Image.Resampling.BICUBIC)
    shade = shade.filter(ImageFilter.GaussianBlur(9))
    return Sample(
        "recipe, crumpled",
        "recipe",
        ImageChops.multiply(img, Image.merge("RGB", [shade] * 3)),
        plain.truth,
    )


def hard_samples() -> list[Sample]:
    return [warm_cube(), tilted_cube(), glare_bill(), small_sign(), crumpled_recipe()]
