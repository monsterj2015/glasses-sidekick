"""The Visual Coach (Round C, Part 2): the cube. FakeClaude reads a made-up scrambled cube,
so nothing costs anything. The exact solver (kociemba) needs a C compiler to install; where
it isn't installed (Windows without one) the tests that need it are skipped, and CI runs them.
"""

from __future__ import annotations

from dataclasses import replace

import pytest
from fastapi.testclient import TestClient

from sidekick.app import create_app
from sidekick.claude_client import Claude
from sidekick.coach import cube as cube_mod
from sidekick.coach import cubemodel as cm
from sidekick.coach import engine as eng
from sidekick.coach.cube import CubeFace
from sidekick.coach.draw import STANDARD
from sidekick.modes import active
from sidekick.modes.coach import follows_up
from sidekick.pipeline import Deps, handle_command
from sidekick.router import match_keywords

try:
    import kociemba
except ImportError:  # no C compiler on this PC: the solver tests run in CI
    kociemba = None
needs_solver = pytest.mark.skipif(kociemba is None, reason="kociemba isn't installed here")

SCRAMBLE = cm.scramble(18, seed=7)
STATE = cm.apply(cm.SOLVED, SCRAMBLE)


class Unscramble:
    """Stands in for kociemba where it isn't installed: plays the scramble backwards."""

    @staticmethod
    def solve(stickers: str) -> str:
        if stickers != STATE:
            raise ValueError("not the test cube")
        return " ".join(cm.inverse(SCRAMBLE))


@pytest.fixture
def solver(monkeypatch):
    if kociemba is None:
        monkeypatch.setattr(cube_mod, "_solver", lambda: Unscramble)


def on(deps, fake) -> Deps:
    settings = replace(deps.settings, coach=True)
    return Deps(settings=settings, conn=deps.conn, claude=Claude(fake, settings, deps.conn))


def reading(state: str, face: str) -> CubeFace:
    return CubeFace(cube_in_view=True, stickers=[STANDARD[s] for s in cm.face(state, face)])


def scan(coach: Deps, fake, photo, state: str = STATE):
    reply = None
    for f, _ in cube_mod.SCAN:
        fake.answers = [reading(state, f)]
        reply = handle_command(coach, "help me solve this cube", [photo])
    return reply


# --- The cube model ------------------------------------------------------------------------


def test_each_move_turns_the_right_stickers():
    after_u = cm.apply(cm.SOLVED, "U")
    assert cm.face(after_u, "F") == "RRRFFFFFF" and cm.face(after_u, "L") == "FFFLLLLLL"
    after_r = cm.apply(cm.SOLVED, "R")
    assert cm.face(after_r, "U") == "UUFUUFUUF" and cm.face(after_r, "B") == "UBBUBBUBB"
    after_f = cm.apply(cm.SOLVED, "F")
    assert cm.face(after_f, "U") == "UUUUUULLL" and cm.face(after_f, "R") == "URRURRURR"
    for f in cm.FACES:
        assert cm.apply(cm.SOLVED, [f] * 4) == cm.SOLVED
        assert cm.apply(cm.SOLVED, [f, f + "'"]) == cm.SOLVED
    assert cm.apply(STATE, cm.inverse(SCRAMBLE)) == cm.SOLVED


@needs_solver
def test_the_solver_and_the_model_agree_on_how_moves_turn():
    """kociemba's answer, played on our model, solves the cube: the two share conventions."""
    for seed in range(5):
        state = cm.apply(cm.SOLVED, cm.scramble(25, seed=seed))
        assert cm.apply(state, kociemba.solve(state).split()) == cm.SOLVED


# --- Coaching ------------------------------------------------------------------------------


def test_six_photos_are_scanned_then_solved_with_a_diagram(deps, fake, photo, solver):
    coach = on(deps, fake)
    fake.answers = [reading(STATE, "F")]
    first = handle_command(coach, "help me solve this cube", [photo])
    assert "front face (1 of 6)" in first.speech and "quarter to the left" in first.speech
    assert fake.calls[0].model == coach.settings.smart_model
    assert eng.NEVER_PEOPLE in fake.calls[0].system
    for f, _ in cube_mod.SCAN[1:]:
        fake.answers = [reading(STATE, f)]
        reply = handle_command(coach, "next face", [photo])
    assert "moves to solve" in reply.speech
    session = eng.current(coach.conn, "cube")
    plan = session.state["solution"]
    assert cm.apply(STATE, plan) == cm.SOLVED
    assert cm.say(plan[0]) in reply.speech
    # A Glance image card that the phone loads like a photo.
    card = reply.data["cards"][0]
    assert card["type"] == "image" and card["capture_id"].startswith("diagram-")
    web = TestClient(create_app(coach))
    png = web.get(
        f"/v1/captures/{card['capture_id']}/image",
        headers={"Authorization": "Bearer test-token"},
    )
    assert png.status_code == 200 and png.headers["content-type"] == "image/png"
    assert png.content[:8] == b"\x89PNG\r\n\x1a\n"


def test_the_hint_ladder_then_tracking_moves_from_a_front_photo(deps, fake, photo, solver):
    coach = on(deps, fake)
    scan(coach, fake, photo)
    plan = eng.current(coach.conn, "cube").state["solution"]
    calls = len(fake.calls)
    more = handle_command(coach, "give me a hint")
    assert more.speech.startswith("Next: ") and cm.say(plan[0]) in more.speech
    whole = handle_command(coach, "give me the whole answer")
    assert f"{len(plan)} moves" in whole.speech
    assert whole.data["cards"][1]["items"][0] == " ".join(plan[:5])
    assert len(fake.calls) == calls  # hints are worked out, not asked of a model

    # Two moves made: a photo of the front shows where the cube is on the plan (and when the
    # front alone can't tell, the top is asked for).
    fake.answers = [reading(cm.apply(STATE, plan[:2]), "F")]
    tracked = handle_command(coach, "check my cube", [photo])
    if "can't tell" in tracked.speech:
        fake.answers = [reading(cm.apply(STATE, plan[:2]), "U")]
        tracked = handle_command(coach, "check my cube", [photo])
    assert "done 2 more moves" in tracked.speech and cm.say(plan[2]) in tracked.speech


def test_a_back_face_turn_is_told_apart_by_the_top(deps, fake, photo, monkeypatch):
    """The review's catch: a back-face turn leaves the front as it was, so a front photo
    can't say whether it was made; the coach asks for the top instead of guessing."""
    scramble = ["R", "U", "B'"]
    state = cm.apply(cm.SOLVED, scramble)
    plan = cm.inverse(scramble)  # B, U', R'
    assert plan[0] == "B"
    monkeypatch.setattr(
        cube_mod,
        "_solver",
        lambda: type("S", (), {"solve": staticmethod(lambda _: " ".join(plan))}),
    )
    coach = on(deps, fake)
    scan(coach, fake, photo, state)
    fake.answers = [reading(cm.apply(state, plan[:1]), "F")]
    asked = handle_command(coach, "check my cube", [photo])
    assert asked.speech == cube_mod.SHOW_TOP
    fake.answers = [reading(cm.apply(state, plan[:1]), "U")]
    told = handle_command(coach, "check my cube", [photo])
    assert "done 1 more move" in told.speech and cm.say("U'") in told.speech


def test_follow_ups_reach_the_coach_only_while_a_session_is_live(deps, fake, photo, solver):
    """The review's catch: "hint", "the answer" and "next move" used to be keywords, so with the
    coach on they took ordinary commands and ended a trivia game."""
    coach = on(deps, fake)
    assert not follows_up(coach.conn, "give me a hint")
    assert match_keywords("what's the next move in chess", active(coach.settings)) != "coach"
    assert match_keywords("give me a hint", active(coach.settings)) != "coach"
    scan(coach, fake, photo)
    assert follows_up(coach.conn, "give me a hint")
    assert follows_up(coach.conn, "make it 18 percent")
    assert not follows_up(coach.conn, "where are my keys")


def test_a_failed_rules_check_is_read_again_by_fable(deps, fake, photo):
    coach = on(deps, fake)
    fake.answers = [reading(STATE, "F")]
    handle_command(coach, "help me solve this cube", [photo])
    front_centre = STANDARD[cm.face(STATE, "F")[4]]
    bad = reading(STATE, "F")  # the front again, where the right face was wanted
    fake.answers = [bad, reading(STATE, "R")]
    reply = handle_command(coach, "next face", [photo])
    assert fake.calls[-2].model == coach.settings.smart_model
    assert fake.calls[-1].model == coach.settings.deep_model
    assert "broke these rules" in fake.calls[-1].text and front_centre in fake.calls[-1].text
    assert "right face (2 of 6)" in reply.speech
    reasons = [r[0] for r in coach.conn.execute("SELECT reason FROM usage ORDER BY id")]
    assert reasons[-1] == "a second read after a failed rules check"


def test_colours_that_dont_add_up_start_the_scan_again(deps, fake, photo):
    coach = on(deps, fake)
    broken = list(STATE)
    broken[0] = "U" if broken[0] != "U" else "R"  # one sticker read wrong
    reply = scan(coach, fake, photo, "".join(broken))
    assert "don't add up" in reply.speech and "each should be 9" in reply.speech
    assert "faces" not in eng.current(coach.conn, "cube").state


def test_without_the_solver_it_says_so(deps, fake, photo, monkeypatch):
    monkeypatch.setattr(cube_mod, "_solver", lambda: None)
    reply = scan(on(deps, fake), fake, photo)
    assert "solver isn't installed" in reply.speech


def test_no_live_help_in_rated_games_exams_or_betting(deps, fake, photo):
    coach = on(deps, fake)
    for said in (
        "help me solve this cube, it's a rated tournament",
        "solve this cube for my exam",
        "help me with this cube, we have a bet on it",
        "help me with this sudoku, it's for money",
    ):
        reply = handle_command(coach, said, [photo])
        assert reply.speech == eng.NO_HELP_SPEECH
    assert fake.calls == []
    # Everyday words aren't a bet or a test.
    for said in ("I bet the next face is blue", "let me test this cube", "quiz me later"):
        assert eng.NO_HELP.search(said) is None


def test_the_coach_is_off_unless_switched_on(deps, fake):
    assert "coach" not in active(deps.settings)
    assert match_keywords("help me solve this cube", active(deps.settings)) != "coach"
    coach = on(deps, fake)
    assert match_keywords("help me solve this cube", active(coach.settings)) == "coach"


def test_forget_that_removes_the_diagram(deps, fake, photo):
    coach = on(deps, fake)
    fake.answers = [reading(STATE, "F")]
    reply = handle_command(coach, "help me solve this cube", [photo])
    path = eng.diagram_path(coach.settings.data_dir, reply.data["diagram"])
    assert path.is_file()
    handle_command(coach, "forget that")
    assert not path.is_file()


def test_a_diagram_name_cannot_reach_outside_its_folder(tmp_path):
    assert eng.diagram_path(tmp_path, "diagram-../../sidekick") is None
    assert eng.diagram_path(tmp_path, "abc") is None
    assert eng.diagram_path(tmp_path, "diagram-ok_1").name == "ok_1.png"


def test_a_hint_in_a_trivia_game_stays_the_games_with_the_coach_on(deps, fake, photo, solver):
    """The review's catch: mid-trivia, "give me a hint" was taken by the coach and ended the
    game. Even with a coach session live, a game in progress keeps its own turns."""
    from sidekick.modes.games import GameTurn

    coach = on(deps, fake)
    scan(coach, fake, photo)

    def turn(speech: str) -> GameTurn:
        return GameTurn(speech=speech, answered_correctly=None, game_over=False, secret=None)

    fake.answers = [turn("What is the capital of France?")]
    handle_command(coach, "let's play trivia")
    fake.answers = [turn("It starts with P.")]
    reply = handle_command(coach, "give me a hint")
    assert reply.data["mode"] == "games" and "game_ended" not in reply.data
