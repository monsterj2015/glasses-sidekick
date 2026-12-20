"""The Visual Coach's bills, recipes and parking signs: the exact part, with readings made up
here (no model, no photo)."""

from __future__ import annotations

from datetime import datetime
from fractions import Fraction

from sidekick import clock
from sidekick.coach.bill import Bill, BillReading, Line
from sidekick.coach.engine import Session
from sidekick.coach.parking import Parking, Rule, SignReading
from sidekick.coach.recipe import Ingredient, Recipe, RecipeReading, amount, kitchen, spoon_or_cup
from sidekick.coach.sudoku import Sudoku, SudokuReading, clashes, next_cell, parse, solve

# --- Bills ---------------------------------------------------------------------------------

LUNCH = BillReading(
    bill_in_view=True,
    items=[
        Line(name="Burger", cents=1450),
        Line(name="Salad", cents=1200),
        Line(name="Tea", cents=350),
    ],
    subtotal_cents=3000,
    tax_cents=248,
    service_cents=None,
    total_cents=3248,
)


def test_a_bill_split_with_a_tip_on_the_subtotal():
    out = Bill().advance(LUNCH, Session(None, "bill"), "split this three ways with 20 percent tip")
    # 20% of $30.00 is $6.00; $32.48 + $6.00 = $38.48; three ways is $12.82 with 2 cents over.
    assert "tip of $6.00, the total is $38.48" in out.speech
    assert "Each of 3 pays $12.82, and 2 of you pay a cent more" in out.speech
    assert out.diagram is not None


def test_a_follow_up_changes_only_what_was_said():
    session = Session(None, "bill")
    Bill().advance(LUNCH, session, "split this four ways")
    out = Bill().advance(None, session, "make it 18 percent")
    assert "18 percent tip of $5.40" in out.speech and "Each of 4" in out.speech


def test_a_service_charge_means_no_tip_unless_asked():
    bill = LUNCH.model_copy(update={"service_cents": 540, "total_cents": 3788})
    out = Bill().advance(bill, Session(None, "bill"), "split this two ways")
    assert "already on it, so no tip added" in out.speech and "$18.94" in out.speech


def test_a_bill_that_doesnt_add_up_is_read_again():
    wrong = LUNCH.model_copy(update={"subtotal_cents": 3100})
    problems = Bill().problems(wrong, Session(None, "bill"))
    assert any("add up to $30.00" in p for p in problems)
    assert Bill().problems(LUNCH, Session(None, "bill")) == []


# --- Recipes -------------------------------------------------------------------------------

PANCAKES = RecipeReading(
    recipe_in_view=True,
    title="Pancakes",
    serves=4,
    ingredients=[
        Ingredient(amount="1 1/2", unit="cups", name="flour"),
        Ingredient(amount="2", unit="tsp", name="baking powder"),
        Ingredient(amount="3", unit="tbsp", name="sugar"),
        Ingredient(amount="1", unit="", name="egg"),
        Ingredient(amount="", unit="", name="salt"),
    ],
)


def test_amounts_are_exact_fractions_in_kitchen_sizes():
    assert amount("1 1/2") == Fraction(3, 2) and amount("½") == Fraction(1, 2)
    assert amount("") is None and amount("some") is None
    assert kitchen(Fraction(9, 4)) == "2 1/4" and kitchen(Fraction(1, 3)) == "1/3"
    assert spoon_or_cup(Fraction(3), "tsp") == (Fraction(1), "tbsp")
    assert spoon_or_cup(Fraction(4), "tbsp") == (Fraction(1, 4), "cup")
    assert spoon_or_cup(Fraction(1, 2), "tbsp") == (Fraction(3, 2), "tsp")
    assert spoon_or_cup(Fraction(9, 2), "tbsp") == (Fraction(9, 2), "tbsp")
    assert spoon_or_cup(Fraction(16, 3), "tbsp") == (Fraction(1, 3), "cup")


def test_a_recipe_scaled_for_six():
    out = Recipe().advance(PANCAKES, Session(None, "recipe"), "make this for six")
    rows = dict(line.split(": ") for line in out.display.splitlines()[1:])
    assert rows["flour"] == "2 1/4 cup"
    assert rows["baking powder"] == "1 tbsp"
    assert rows["sugar"] == "4 1/2 tbsp"  # not "1/4 cup", which is 11% short
    assert rows["egg"] == "2" and "rounded to whole ones" in out.speech
    assert rows["salt"] == "to taste"


def test_halving_and_a_recipe_that_doesnt_say_how_many():
    out = Recipe().advance(PANCAKES, Session(None, "recipe"), "halve it")
    assert "halved" in out.speech
    unknown = PANCAKES.model_copy(update={"serves": None})
    out = Recipe().advance(unknown, Session(None, "recipe"), "make it for 8")
    assert "doesn't say how many it serves" in out.speech


# --- Parking signs -------------------------------------------------------------------------

SIGN = SignReading(
    sign_in_view=True,
    rules=[
        Rule(kind="time_limit", days=[], start="08:00", end="18:00", limit_minutes=120,
             permit=None, words="2 hour parking 8am-6pm"),
        Rule(kind="no_parking", days=["mon", "tue", "wed", "thu", "fri"], start="16:00",
             end="18:00", limit_minutes=None, permit=None, words="No parking 4-6pm Mon-Fri"),
    ],
)  # fmt: skip


def at(day: int, hour: int, minute: int = 0) -> datetime:
    # Dec 2026: the 21st is a Monday, the 26th a Saturday.
    return datetime(2026, 12, day, hour, minute, tzinfo=clock.ZONE)


def check(said: str, when: datetime) -> str:
    return Parking().check_at(SIGN, Session(None, "parking"), said, when).speech


def test_a_time_limit_says_until_when():
    assert check("can I park here", at(21, 10)) == "Yes, for 2 hours: until 12:00 PM."


def test_a_ban_starting_soon_says_when_to_move():
    assert (
        check("can I park here", at(21, 15))
        == "Yes, but move by 4:00 PM: No parking 4-6pm Mon-Fri."
    )


def test_inside_the_ban_it_says_no_and_until_when():
    assert (
        check("can I park here", at(21, 16, 30)) == "No: No parking 4-6pm Mon-Fri, until 6:00 PM."
    )


def test_the_weekend_and_the_evening_are_free():
    assert check("can I park here", at(26, 16, 30)).startswith("Yes, for 2 hours")
    assert check("can I park here", at(21, 19)) == "Yes, nothing on the sign stops you now."


def test_a_sign_read_with_a_bad_time_is_read_again():
    bad = SIGN.model_copy(deep=True)
    bad.rules[1].start = "4pm"
    assert any("not a 24-hour time" in p for p in Parking().problems(bad, Session(None, "parking")))


# --- Sudoku --------------------------------------------------------------------------------

PUZZLE = [
    "53..7....",
    "6..195...",
    ".98....6.",
    "8...6...3",
    "4..8.3..1",
    "7...2...6",
    ".6....28.",
    "...419..5",
    "....8..79",
]
NONE_BY_HAND = ["." * 9] * 9


def sudoku(rows=PUZZLE, hand=NONE_BY_HAND) -> SudokuReading:
    return SudokuReading(grid_in_view=True, rows=rows, handwritten=hand)


def test_the_grid_is_solved_exactly_and_uniquely():
    found = solve(parse(PUZZLE))
    assert len(found) == 1
    assert "".join(map(str, found[0][0])) == "534678912"
    assert clashes(found[0]) == []


def test_hints_climb_from_where_to_look_to_the_whole_grid():
    session = Session(None, "sudoku", help_ok=True)
    first = Sudoku().advance(sudoku(), session, "help me with this sudoku")
    assert first.speech.startswith("Look at row ")
    second = Sudoku().advance(None, session, "hint")
    r, c, d, why = next_cell(parse(PUZZLE))
    assert second.speech == f"Row {r + 1}, column {c + 1} is a {d}: {why}."
    third = Sudoku().advance(None, session, "hint")
    assert third.speech == "The whole grid is on the screen."


def test_a_wrong_handwritten_digit_is_pointed_out():
    rows = list(PUZZLE)
    rows[0] = "531.7...."  # the 1 in row 1, column 3 is the wearer's, and wrong (it's a 4)
    hand = list(NONE_BY_HAND)
    hand[0] = "..h......"
    out = Sudoku().advance(sudoku(rows, hand), Session(None, "sudoku", help_ok=True), "check it")
    assert out.speech == "The 1 in row 1, column 3 doesn't fit."


def test_a_grid_read_with_a_repeat_is_read_again():
    rows = list(PUZZLE)
    rows[0] = "53..7...5"  # two 5s in row 1, both printed
    problems = Sudoku().problems(sudoku(rows), Session(None, "sudoku"))
    assert "row 1 has two 5s" in problems


def test_sudoku_asks_once_whether_outside_help_is_ok(deps, fake, photo):
    from dataclasses import replace

    from sidekick.claude_client import Claude
    from sidekick.pipeline import Deps, handle_command

    settings = replace(deps.settings, coach=True)
    coach = Deps(settings=settings, conn=deps.conn, claude=Claude(fake, settings, deps.conn))
    asked = handle_command(coach, "help me with this sudoku", [photo])
    assert asked.speech.startswith("Is outside help OK here?") and fake.calls == []
    fake.answers = [sudoku()]
    helped = handle_command(coach, "help is OK, here's the sudoku", [photo])
    assert helped.speech.startswith("Look at row ")
    fake.answers = [sudoku()]
    again = handle_command(coach, "check my sudoku", [photo])
    assert not again.speech.startswith("Is outside help OK")


def test_the_coach_eval_scores_right_readings_as_passes(deps, fake):
    """The real-model check's comparisons, with FakeClaude reading each sample perfectly."""
    from sidekick.coach import samples
    from sidekick.coach.cube import CubeFace

    right = [
        CubeFace(cube_in_view=True, stickers=samples.cube_face().truth["stickers"]),
        BillReading(
            bill_in_view=True, items=[], subtotal_cents=3350, tax_cents=276,
            service_cents=None, total_cents=3626,
        ),
        RecipeReading(
            recipe_in_view=True, title="Pancakes", serves=4,
            ingredients=[
                Ingredient(amount="1 1/2", unit="cups", name="flour"),
                Ingredient(amount="2", unit="tsp", name="baking powder"),
                Ingredient(amount="3", unit="tbsp", name="sugar"),
                Ingredient(amount="1 1/4", unit="cups", name="milk"),
                Ingredient(amount="1", unit="", name="egg"),
            ],
        ),
        SignReading(sign_in_view=True, rules=[
            Rule(kind="no_parking", days=["mon", "tue", "wed", "thu", "fri"], start="16:00",
                 end="18:00", limit_minutes=None, permit=None, words="No parking"),
            Rule(kind="time_limit", days=["mon", "tue", "wed", "thu", "fri", "sat"],
                 start="08:00", end="18:00", limit_minutes=120, permit=None, words="2 hour"),
        ]),
        sudoku(samples.SUDOKU_ROWS),
    ]  # fmt: skip
    fake.answers = list(right)
    checked = samples.run_coach_eval(deps.claude)
    assert [c.ok for c in checked] == [True] * 5, [c.detail for c in checked if not c.ok]
    # And a wrong one fails: the bill's total misread.
    fake.answers = [right[0], right[1].model_copy(update={"total_cents": 3662}), *right[2:]]
    assert [c.ok for c in samples.run_coach_eval(deps.claude)][1] is False
