"""`sidekick report` and the phone test (Round B.3, Part B), on made-up log rows."""

import json
from datetime import UTC, datetime, timedelta

from sidekick import phone_test, report

T0 = datetime(2026, 12, 19, 9, 0, tzinfo=UTC)

STEPS = """# Phone test: Round B.3

Lines before the steps are ignored.

1. Say "Sidekick, save that" twice.
   The second says "Nothing new since you last saved."
2. With the PC off, ask "what's the capital of Australia".

## Notes for me
3. Not a step.
"""


def log(conn, minutes, src, ev, message="", level="info", **data):
    when = (T0 + timedelta(minutes=minutes)).isoformat(timespec="seconds")
    conn.execute(
        "INSERT INTO logs (received_at, ts, level, source, event, message, data_json) "
        "VALUES (?,?,?,?,?,?,?)",
        (when, when, level, src, ev, message, json.dumps(data)),
    )


def spend(conn, minutes, capture_id, model, cost, purpose="ask", reason=None):
    when = (T0 + timedelta(minutes=minutes)).isoformat(timespec="seconds")
    conn.execute(
        "INSERT INTO usage (ts, capture_id, purpose, model, input_tokens, output_tokens, "
        "cache_write_tokens, cache_read_tokens, cost_usd, reason) VALUES (?,?,?,?,0,0,0,0,?,?)",
        (when, capture_id, purpose, model, cost, reason),
    )


def test_since_reads_minutes_hours_days_and_times():
    assert report.parse_since("30m", T0) == T0 - timedelta(minutes=30)
    assert report.parse_since("2h", T0) == T0 - timedelta(hours=2)
    assert report.parse_since("1d", T0) == T0 - timedelta(days=1)
    # A time with no zone is Central time (CST is six hours behind UTC in December).
    assert report.parse_since("2026-12-19T02:00:00", T0) == T0 - timedelta(hours=1)
    assert report.parse_since("2026-12-19T08:00:00Z", T0) == T0 - timedelta(hours=1)


def test_every_time_in_the_report_is_central_and_twelve_hour(deps):
    """Dec 19 phone test: the report printed UTC, "21:05:07"."""
    log(deps.conn, 13, "app", "launch", "")
    text = report.render(deps.conn, T0, T0 + timedelta(minutes=30))
    assert text.startswith("Report Dec 19, 3:00 AM to Dec 19, 3:30 AM (Central time)")
    assert "21:" not in text and "09:13" not in text


def test_a_command_shows_how_length_route_cost_and_timings_never_words(deps):
    conn = deps.conn
    log(conn, 1, "command", "start", "31 characters", id="CMD-ONE-1", source="talkButton")
    log(conn, 1, "timing", "release", "CMD-ONE-1", ms="120")
    log(conn, 1, "timing", "first_audio", "CMD-ONE-1", ms="2300")
    log(conn, 1, "command", "reply", "40 characters", id="CMD-ONE-1", mode="ask")
    spend(conn, 1, "CMD-ONE-1", "claude-haiku-5-5", 0.0003, reason="a quick answer")
    log(conn, 2, "command", "start", "20 characters", id="CMD-TWO-2", source="wakeWord")
    log(conn, 2, "command", "queued", "PC not reachable", level="warning", id="CMD-TWO-2")
    text = report.render(conn, T0, T0 + timedelta(minutes=10))
    lines = [line for line in text.splitlines() if "CMD-" in line]
    assert len(lines) == 2
    assert "talkButton" in lines[0] and "31 characters" in lines[0] and "ask" in lines[0]
    # The model policy's reason for the model (Round C).
    assert "claude-haiku-5-5 $0.0003 (a quick answer)" in lines[0]
    assert "release=120 first_audio=2300" in lines[0]
    assert "queued" in lines[1] and "no model" in lines[1]


def test_warnings_and_errors_are_grouped_with_counts_errors_first(deps):
    conn = deps.conn
    for minute in range(3):
        log(conn, minute, "listen", "start_failed", "Session activation failed", level="error")
    log(conn, 4, "brain", "offline_deferred", "needs_pc_rule", level="warning")
    log(conn, 5, "app", "launch", "")
    text = report.render(conn, T0, T0 + timedelta(minutes=10))
    problems = text.split("## Warnings and errors")[1].split("##")[0].strip().splitlines()
    assert problems[0].startswith("ERROR   listen/start_failed  x3")
    assert problems[1].startswith("WARNING brain/offline_deferred  x1")
    assert "app/launch  x1" in text


def test_memory_lines_show_the_holders(deps):
    log(
        deps.conn,
        1,
        "app",
        "background",
        "",
        footprint_mb="41",
        before_mb="88",
        image_classifier="no",
    )
    text = report.render(deps.conn, T0, T0 + timedelta(minutes=10))
    assert "background     before_mb=88 footprint_mb=41 image_classifier=no" in text


def test_a_background_line_shows_the_footprint_once_settled(deps):
    """Dec 19: 67 MB at the moment of going to the background, 30 MB a minute later. The
    settled number is the last "alive" line before the app came back."""
    conn = deps.conn
    log(conn, 1, "app", "background", "", footprint_mb="67")
    log(conn, 2, "app", "background_alive", "13 s", footprint_mb="36")
    log(conn, 3, "app", "background_alive", "63 s", footprint_mb="30")
    log(conn, 4, "app", "launch", "")
    log(conn, 5, "app", "background_alive", "1 s", footprint_mb="99")
    log(conn, 6, "app", "background", "", footprint_mb="80")
    text = report.render(conn, T0, T0 + timedelta(minutes=10))
    section = text.split("## Memory")[1].split("##")[0].strip().splitlines()
    assert section[0].endswith("footprint_mb=67 settled_mb=30 (63 s)")
    assert section[1].endswith("footprint_mb=80")


def test_new_kinds_are_those_never_seen_before_the_last_report(deps):
    conn = deps.conn
    log(conn, 1, "app", "launch")
    first = report.render(conn, T0, T0 + timedelta(minutes=10))
    assert "(first report: everything is new)" in first
    report.remember(conn, T0)
    log(conn, 2, "app", "launch")
    log(conn, 3, "brain", "offline_deferred", level="warning")
    second = report.render(conn, T0, T0 + timedelta(minutes=10))
    fresh = second.split("## New since the last report")[1].split("##")[0]
    assert "brain/offline_deferred" in fresh and "app/launch" not in fresh


def test_cost_totals_the_window_in_cents(deps):
    spend(deps.conn, 1, "a", "claude-haiku-5-5", 0.004)
    spend(deps.conn, 2, "b", "claude-fable-5-2", 0.05, purpose="deep")
    spend(deps.conn, 90, "c", "claude-fable-5-2", 1.0, purpose="deep")
    lines = report.cost(deps.conn, T0, T0 + timedelta(minutes=10))
    assert lines[0].startswith("deep") and lines[-1] == "Total $0.05"


def test_the_steps_are_the_numbered_lines_under_the_heading():
    plan = phone_test.parse(STEPS)
    assert plan["round"] == "Round B.3"
    assert [s["n"] for s in plan["steps"]] == [1, 2]
    assert plan["steps"][0]["text"].endswith('The second says "Nothing new since you last saved."')


def test_the_newest_answer_for_each_step_of_this_round_is_shown(deps, tmp_path):
    steps = tmp_path / "PHONE_TEST.md"
    steps.write_text(STEPS, encoding="utf-8")
    conn = deps.conn
    log(
        conn,
        1,
        "phone_test",
        "result",
        round="Round B.3",
        step="1",
        result="fail",
        note="said it once",
    )
    log(conn, 2, "phone_test", "result", round="Round B.3", step="1", result="pass", note="")
    log(
        conn,
        3,
        "phone_test",
        "result",
        round="Round B.2",
        step="2",
        result="fail",
        note="old round",
    )
    lines = phone_test.results(conn, T0, T0 + timedelta(minutes=10), steps)
    assert lines[0] == "Round: Round B.3"
    assert lines[1].startswith(" 1. PASS")
    assert lines[2].startswith(" 2. -")
    assert lines[-1] == "1 of 2 answered, 0 failed"


def test_no_steps_file_means_no_steps(tmp_path):
    assert phone_test.load(tmp_path / "missing.md") == {"round": "", "steps": []}


def test_eval_spend_is_kept_outside_the_throwaway_database(tmp_path):
    report.note_eval_spend(tmp_path, "router", 0.0042, now=T0)
    report.note_eval_spend(tmp_path, "review", 0.003, now=T0 + timedelta(days=2))
    lines = report.eval_spend(tmp_path, T0 - timedelta(hours=1), T0 + timedelta(hours=1))
    assert lines == ["Dec 19, 3:00 AM  eval router     $0.0042", "Total $0.00"]


def test_an_eval_run_adds_its_model_spend_to_the_ledger(tmp_path, monkeypatch):
    from sidekick import __main__ as cli
    from sidekick import claude_client

    monkeypatch.setenv("SIDEKICK_DATA_DIR", str(tmp_path))

    def fake_eval(args):
        claude_client.spent_in_process += 0.25
        return 0

    monkeypatch.setattr(cli, "_run_eval", fake_eval)
    assert cli.cmd_eval(type("Args", (), {"what": "router"})()) == 0
    lines = report.eval_spend(tmp_path, datetime(2000, 1, 1, tzinfo=UTC), datetime.now(UTC))
    assert lines[-1] == "Total $0.25"


def test_an_eval_whose_rows_reached_the_real_database_is_not_counted_twice(tmp_path, monkeypatch):
    from sidekick import __main__ as cli
    from sidekick import claude_client
    from sidekick.config import load_settings
    from sidekick.db import connect

    monkeypatch.setenv("SIDEKICK_DATA_DIR", str(tmp_path))
    conn = connect(load_settings().db_path)

    def fake_eval(args):
        claude_client.spent_in_process += 0.25
        spend(conn, 1, "e", "claude-haiku-5-5", 0.25, purpose="eval")
        conn.commit()
        return 0

    monkeypatch.setattr(cli, "_run_eval", fake_eval)
    assert cli.cmd_eval(type("Args", (), {"what": "router"})()) == 0
    conn.close()
    assert not (tmp_path / report.EVAL_SPEND).exists()
