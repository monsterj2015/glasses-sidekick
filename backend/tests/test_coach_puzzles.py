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
    session = Session(None, "sudoku")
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
    out = Sudoku().advance(sudoku(rows, hand), Session(None, "sudoku"), "check it")
    assert out.speech == "The 1 in row 1, column 3 doesn't fit."


def test_a_grid_read_with_a_repeat_is_read_again():
    rows = list(PUZZLE)
    rows[0] = "53..7...5"  # two 5s in row 1, both printed
    problems = Sudoku().problems(sudoku(rows), Session(None, "sudoku"))
    assert "row 1 has two 5s" in problems


def _coach(deps, fake, **tuning):
    from dataclasses import replace

    from sidekick.claude_client import Claude
    from sidekick.pipeline import Deps
    from sidekick.tuning import Tuning

    settings = replace(deps.settings, coach=True)
    return Deps(
        settings=settings,
        conn=deps.conn,
        claude=Claude(fake, settings, deps.conn),
        tuning=Tuning(**tuning),
    )


def test_a_misheard_sudoku_after_parking_switches_to_sudoku(deps, fake, photo):
    """Phone test, Dec 19 step 6: "sudoku" was heard as something else three times and the
    open parking session answered each time. The photo now says which puzzle it is."""
    from sidekick.coach.engine import PuzzleKind
    from sidekick.pipeline import handle_command

    coach = _coach(deps, fake)
    fake.answers = [SIGN]
    parked = handle_command(coach, "can I park here", [photo])
    assert parked.data.get("coach") == "parking"
    from sidekick.modes import active
    from sidekick.router import intent_schema

    routed = intent_schema(active(coach.settings))(mode="coach")  # as Haiku routed it that night
    fake.answers = [routed, PuzzleKind(kind="sudoku"), sudoku()]
    switched = handle_command(coach, "help me with this sue doe coo", [photo])
    assert switched.data.get("coach") == "sudoku", switched.speech
    assert switched.speech.startswith("Look at row ")  # no "Is outside help OK?" first
    # Named outright, no look needed: straight back to a new parking session.
    fake.answers = [SIGN]
    assert handle_command(coach, "can I park here", [photo]).data.get("coach") == "parking"
    assert fake.answers == []


def test_stop_coaching_and_the_idle_time_end_a_session(deps, fake, photo):
    from sidekick.coach import engine as eng
    from sidekick.modes.coach import follows_up
    from sidekick.pipeline import handle_command

    coach = _coach(deps, fake, coach_idle_minutes=10.0)
    fake.answers = [LUNCH]
    handle_command(coach, "split this bill three ways", [photo])
    assert follows_up(deps.conn, "make it 18 percent")
    assert handle_command(coach, "stop coaching").speech == "Okay, coaching's off."
    assert not follows_up(deps.conn, "make it 18 percent")
    # A session left alone past coach_idle_minutes is over too.
    fake.answers = [LUNCH]
    handle_command(coach, "split this bill three ways", [photo])
    deps.conn.execute("UPDATE coach_sessions SET updated_at = '2026-01-01T00:00:00+00:00'")
    assert eng.current(deps.conn, None, 10.0) is None


def test_refusals_need_a_clear_phrase():
    from sidekick.coach.engine import NO_HELP

    for refused in (
        "help me, this is my test", "we're playing for money", "it's a rated game",
        "solve this, it's a tournament", "I placed a bet on this", "during the exam",
    ):  # fmt: skip
        assert NO_HELP.search(refused), refused
    for fine in (
        "let me test this cube", "what game is this", "I bet the next face is blue",
        "help me with this sudoku", "a test of my parking skills",
        "what's my final move on this cube", "is this my final answer",
        "this sudoku is rated hard", "our test kitchen recipe, scale it for 6",
        "during the quiz night split the bill 4 ways", "I bet on the red side",
    ):  # fmt: skip
        assert not NO_HELP.search(fine), fine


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


# --- Fixes from the review of the puzzles (Dec 19) -----------------------------------------


def test_a_half_cent_tip_rounds_up_every_time():
    bill = BillReading(
        bill_in_view=True, items=[], subtotal_cents=3350, tax_cents=276, service_cents=None,
        total_cents=3626,
    )  # fmt: skip
    # 15% of $33.50 is $5.025: a cent up, not down to the even $5.02.
    out = Bill().advance(bill, Session(None, "bill"), "split this two ways with a 15 percent tip")
    assert "tip of $5.03" in out.speech


def test_a_bill_with_only_a_total_still_gets_a_tip():
    bill = BillReading(
        bill_in_view=True, items=[], subtotal_cents=None, tax_cents=None, service_cents=None,
        total_cents=5000,
    )  # fmt: skip
    out = Bill().advance(bill, Session(None, "bill"), "split this 2 ways")
    assert "tip of $10.00" in out.speech


def test_a_percent_is_a_tip_only_when_tip_is_said():
    out = Bill().advance(LUNCH, Session(None, "bill"), "the tax was 8 percent, split this two ways")
    assert "20 percent tip" in out.speech
    halves = Bill().advance(LUNCH, Session(None, "bill"), "split the check in half")
    assert "Each of 2" in halves.speech


def test_a_time_limit_ending_before_a_ban_says_the_limit():
    sign = SignReading(sign_in_view=True, rules=[
        Rule(kind="time_limit", days=[], start="08:00", end="18:00", limit_minutes=60,
             permit=None, words="1 hour parking"),
        Rule(kind="no_parking", days=["mon", "tue", "wed", "thu", "fri"], start="16:00",
             end="18:00", limit_minutes=None, permit=None, words="No parking 4-6pm"),
    ])  # fmt: skip
    out = Parking().check_at(sign, Session(None, "parking"), "can I park here", at(21, 14, 30))
    assert out.speech == "Yes, for 1 hour: until 3:30 PM."
    # Staying past the ban's start still says when to move.
    longer = Parking().check_at(sign, Session(None, "parking"), "can I park here", at(21, 15, 30))
    assert longer.speech == "Yes, but move by 4:00 PM: No parking 4-6pm."


def test_half_an_hour_and_bad_clock_times():
    from sidekick.coach.parking import _stay

    assert _stay("can I park here for half an hour").total_seconds() == 1800
    assert _stay("for five hours").total_seconds() == 5 * 3600
    bad = SIGN.model_copy(deep=True)
    bad.rules[0].end = "24:59"
    assert any("not a 24-hour time" in p for p in Parking().problems(bad, Session(None, "parking")))


def test_recipe_scaling_needs_times_or_batches_after_a_number():
    from sidekick.coach.recipe import factor

    assert factor("make it 18 percent", 4)[0] is None
    assert factor("make it 1 and a half times", 4)[0] == Fraction(3, 2)
    assert factor("add half a cup more milk then double it", 4)[0] == 2
    assert factor("make this for seven", 4)[0] == Fraction(7, 4)
    assert factor("halve this recipe", 4)[0] == Fraction(1, 2)
    assert factor("x2", 4)[0] == 2


def test_a_pinch_has_no_unit_and_half_eggs_round_up():
    card = RecipeReading(
        recipe_in_view=True, title="Bake", serves=4,
        ingredients=[
            Ingredient(amount="1/8", unit="tsp", name="salt"),
            Ingredient(amount="5", unit="", name="eggs"),
        ],
    )  # fmt: skip
    out = Recipe().advance(card, Session(None, "recipe"), "make this for one")
    assert "salt: a pinch tsp" not in out.display and "a pinch" in out.display
    halved = Recipe().advance(card, Session(None, "recipe"), "halve this recipe")
    assert "eggs: 3" in halved.display  # 2 1/2 eggs, rounded up


def _hand(rows, r, c, d):
    rows, hand = list(rows), list(NONE_BY_HAND)
    rows[r] = rows[r][:c] + str(d) + rows[r][c + 1 :]
    hand[r] = hand[r][:c] + "h" + hand[r][c + 1 :]
    return rows, hand


def test_a_photo_never_climbs_the_sudoku_ladder():
    session = Session(None, "sudoku")
    assert Sudoku().advance(sudoku(), session, "help").speech.startswith("Look at row ")
    # The same grid again: the same nudge, not the cell.
    assert Sudoku().advance(sudoku(), session, "check it").speech.startswith("Look at row ")
    # The hinted cell filled in by hand: a nudge for the next one, never the whole grid.
    r, c, d, _ = next_cell(parse(PUZZLE))
    filled = Sudoku().advance(sudoku(*_hand(PUZZLE, r, c, d)), session, "check it")
    assert filled.speech.startswith("Look at row "), filled.speech


def test_a_grid_with_two_answers_accepts_either():
    solved = solve(parse(PUZZLE))[0]
    # A rectangle of two digits across two boxes: blanking it leaves two answers.
    for r1 in range(9):
        for r2 in range(r1 + 1, 9):
            for c1 in range(9):
                for c2 in range(c1 + 1, 9):
                    a, b = solved[r1][c1], solved[r1][c2]
                    boxes = {(r // 3, c // 3) for r in (r1, r2) for c in (c1, c2)}
                    if solved[r2][c1] == b and solved[r2][c2] == a and len(boxes) == 2:
                        break
                else:
                    continue
                break
            else:
                continue
            break
        else:
            continue
        break
    rows = ["".join(map(str, row)) for row in solved]
    for r, c in ((r1, c1), (r1, c2), (r2, c1), (r2, c2)):
        rows[r] = rows[r][:c] + "." + rows[r][c + 1 :]
    found = solve(parse(rows))
    assert len(found) == 2
    other = found[1][r1][c1]
    session = Session(None, "sudoku")
    out = Sudoku().advance(sudoku(*_hand(rows, r1, c1, other)), session, "check it")
    assert "doesn't fit" not in out.speech


def test_the_sudoku_search_stops_at_its_step_limit(monkeypatch):
    from sidekick.coach import sudoku as module

    monkeypatch.setattr(module, "MAX_STEPS", 5)
    out = Sudoku().advance(sudoku(), Session(None, "sudoku"), "help")
    assert out.speech.startswith("That grid is too hard for me to check")


def test_follow_ups_are_puzzle_shaped():
    from sidekick.modes.coach import FOLLOW_UP

    for ordinary in (
        "how many people live in Texas", "I waited for 2 hours ago", "double check the stove",
        "there are two ways to do it", "what's 20 percent of 80", "save this for two weeks",
    ):  # fmt: skip
        assert not FOLLOW_UP.search(ordinary), ordinary
    for puzzle in (
        "give me a hint", "split it three ways", "make it 18 percent", "for four of us",
        "double it", "make it for 6", "what's the answer", "next face", "three ways instead",
        "what if I stay for half an hour",
    ):  # fmt: skip
        assert FOLLOW_UP.search(puzzle), puzzle
