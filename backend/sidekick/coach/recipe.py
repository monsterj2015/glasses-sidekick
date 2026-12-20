"""A recipe: read the ingredients, then scale them exactly ("make this for six", "halve it").

Amounts are fractions, never floats, and come out in kitchen sizes: to the nearest eighth,
with teaspoons, tablespoons and cups moved up or down when that reads better (3 tsp is 1 tbsp,
4 tbsp is 1/4 cup). Eggs round to a whole one, and the answer says so.
"""

from __future__ import annotations

import re
from fractions import Fraction

from pydantic import BaseModel

from .draw import table
from .engine import Outcome, Puzzle, Session


class Ingredient(BaseModel):
    amount: str  # as printed: "1 1/2", "0.5", "2", "" for "a pinch of salt"
    unit: str  # "cup", "tbsp", "g", "" for "2 eggs"
    name: str


class RecipeReading(BaseModel):
    recipe_in_view: bool
    title: str
    serves: int | None
    ingredients: list[Ingredient]


READER = """\
You read a recipe's ingredient list from a photo, for a calculator that scales it.

Give the recipe's title, how many it serves (null if it doesn't say), and each ingredient: its \
amount exactly as printed ("1 1/2", "½", "0.25"; empty for "a pinch"), its unit as printed \
("cup", "tbsp", "tsp", "g", "ml", "oz", "lb"; empty for a count like "2 eggs"), and its name. \
Copy; never convert. If no recipe is in view, say recipe_in_view false.
"""

VULGAR = {"½": "1/2", "⅓": "1/3", "⅔": "2/3", "¼": "1/4", "¾": "3/4", "⅛": "1/8"}
WORDS = {"half": Fraction(1, 2), "double": Fraction(2), "triple": Fraction(3)}
FOR_N = re.compile(r"\b(?:for|to|serves?|feed|feeds)\s+(\d+)\b", re.I)
# A number scales only with x, times or batches after it ("1.5 times", "2 and a half times",
# "3 batches"), so "make it 18 percent" or "1/2 cup" never does.
TIMES = re.compile(
    r"\b(\d+(?:\.\d+)?)\s*(and a half)?\s*(?:x|times|batch(?:es)?)\b|"
    r"\bx\s*(\d+(?:\.\d+)?)\b",
    re.I,
)
HALVE = re.compile(r"\bhalve\b|\bhalf (?:the|this) recipe\b|\bhalf (?:of )?it\b|\bin half\b", re.I)
NUMBER_WORDS = {
    "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8,
    "nine": 9, "ten": 10, "eleven": 11, "twelve": 12,
}  # fmt: skip
TSP_PER = {"tsp": 1, "tbsp": 3, "cup": 48}  # teaspoons in each
UNIT_NAMES = {
    "teaspoon": "tsp", "teaspoons": "tsp", "tsp": "tsp", "t": "tsp",
    "tablespoon": "tbsp", "tablespoons": "tbsp", "tbsp": "tbsp", "tbs": "tbsp", "T": "tbsp",
    "cup": "cup", "cups": "cup", "c": "cup",
}  # fmt: skip


def amount(text: str) -> Fraction | None:
    """ "1 1/2" -> 3/2; "" -> None (to taste)."""
    text = text.strip()
    for glyph, plain in VULGAR.items():
        text = text.replace(glyph, " " + plain)
    if not text:
        return None
    total = Fraction(0)
    for part in text.split():
        try:
            total += Fraction(part)
        except (ValueError, ZeroDivisionError):
            return None
    return total


def kitchen(value: Fraction) -> str:
    """To the nearest eighth: 3/2 -> "1 1/2", 1/3 stays "1/3"."""
    if value.denominator == 3:
        rounded = value
    else:
        rounded = Fraction(round(value * 8), 8)
    if rounded == 0:
        return "a pinch"
    whole, part = divmod(rounded.numerator, rounded.denominator)
    frac = Fraction(part, rounded.denominator)
    if not frac:
        return str(whole)
    return f"{whole} {frac}" if whole else str(frac)


def spoon_or_cup(value: Fraction, unit: str) -> tuple[Fraction, str]:
    """Move teaspoons, tablespoons and cups to the size that reads best."""
    key = UNIT_NAMES.get(unit.strip().rstrip("."), UNIT_NAMES.get(unit.strip().lower()))
    if key is None:
        return value, unit
    tsp = value * TSP_PER[key]
    cups = tsp / 48
    # Cups only from a quarter cup up, and only when exact in eighths or thirds of a cup, so
    # 4 1/2 tbsp stays tablespoons instead of becoming a quarter cup (11% short).
    if tsp >= 12 and ((cups * 8).denominator == 1 or (cups * 3).denominator == 1):
        return cups, "cup"
    if tsp >= 3 and (tsp / 3 * 2).denominator == 1:
        return tsp / 3, "tbsp"
    if tsp >= 12:
        return tsp / 3, "tbsp"
    return tsp, "tsp"


def factor(said: str, serves: int | None) -> tuple[Fraction | None, str]:
    """How much to scale by, and how to say it; None with the reason when it can't tell."""
    lowered = said.lower()
    for word, n in NUMBER_WORDS.items():
        lowered = re.sub(rf"\b{word}\b", str(n), lowered)
    target = FOR_N.search(lowered)
    if target:
        if not serves:
            return (
                None,
                "The recipe doesn't say how many it serves, so say: double it, or times 1.5.",
            )
        n = int(target.group(1))
        return Fraction(n, serves), f"for {n} instead of {serves}"
    times = TIMES.search(lowered)
    if times:
        word, half = times.group(1) or times.group(3), times.group(2)
        value = (WORDS.get(word) or Fraction(word)) + (Fraction(1, 2) if half else 0)
        if value > 0:
            return value, f"times {kitchen(value)}"
    if HALVE.search(lowered):
        return Fraction(1, 2), "halved"
    if re.search(r"\bdouble\b", lowered):
        return Fraction(2), "doubled"
    if re.search(r"\btriple\b", lowered):
        return Fraction(3), "tripled"
    return None, "Say how to scale it, like: make this for six, or halve it."


class Recipe(Puzzle):
    kind = "recipe"
    title = "Recipe"
    words = r"\b(?:recipe|servings?|halve|scale)\b"
    schema = RecipeReading
    reader_prompt = READER
    needs_photo_speech = "Show me the recipe and say how to scale it, like: make this for six."

    def problems(self, reading: BaseModel, session: Session) -> list[str]:
        assert isinstance(reading, RecipeReading)
        if not reading.recipe_in_view:
            return []
        if not reading.ingredients:
            return ["no ingredients were read"]
        bad = [i.amount for i in reading.ingredients if i.amount and amount(i.amount) is None]
        return [f"the amount {b!r} is not a number" for b in bad[:3]]

    def advance(self, reading: BaseModel | None, session: Session, said: str) -> Outcome:
        state = session.state
        if reading is not None:
            assert isinstance(reading, RecipeReading)
            if not reading.recipe_in_view:
                return Outcome("I can't see a recipe. " + self.needs_photo_speech, "No recipe.")
            state["recipe"] = reading.model_dump()
        if "recipe" not in state:
            return Outcome(self.needs_photo_speech, self.needs_photo_speech)
        recipe = RecipeReading(**state["recipe"])
        by, how = factor(said, recipe.serves)
        if by is None:
            return Outcome(how, how)
        rows, eggs = [], False
        for item in recipe.ingredients:
            value = amount(item.amount)
            if value is None:
                rows.append((item.name, "to taste"))
                continue
            new, unit = spoon_or_cup(value * by, item.unit)
            if not item.unit and re.search(r"\beggs?\b", item.name, re.I):
                whole = max(1, int(new + Fraction(1, 2)))  # a half rounds up, always
                eggs = eggs or whole != new
                rows.append((item.name, str(whole)))
                continue
            shown = kitchen(new)
            rows.append((item.name, shown if shown == "a pinch" else f"{shown} {unit}".strip()))
        say = f"Here's {recipe.title or 'the recipe'} {how}: {len(rows)} ingredients on the screen."
        if eggs:
            say += " The eggs are rounded to whole ones."
        display = say + "\n" + "\n".join(f"{a}: {b}" for a, b in rows)
        return Outcome(say, display, table(f"{recipe.title or 'Recipe'}, {how}", rows), "Recipe")
