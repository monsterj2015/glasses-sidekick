"""Self-tuning (Round C, Part 1C): proposals are checked, nothing changes until approved, and
an approved change is logged and can be undone. FakeClaude only."""

from __future__ import annotations

import json
from dataclasses import replace

import pytest
from fastapi.testclient import TestClient

from sidekick import selftune
from sidekick.app import create_app
from sidekick.claude_client import Claude
from sidekick.db import now_iso
from sidekick.pipeline import Deps
from sidekick.router import learned_mode, needs_photo, photo_rules, route
from sidekick.selftune import Proposal, Proposals, Refused
from sidekick.tuning import DEFAULTS


def on(deps, fake) -> Deps:
    settings = replace(deps.settings, self_tuning=True)
    return Deps(settings=settings, conn=deps.conn, claude=Claude(fake, settings, deps.conn))


def proposals(*items: Proposal) -> Proposals:
    return Proposals(items=list(items))


GOOD_TUNING = Proposal(kind="tuning", key="end_silence_s", value="1.2", evidence="cut off 9 times")
BAD_TUNING = Proposal(kind="tuning", key="end_silence_s", value="99", evidence="x")
GOOD_RULE = Proposal(kind="route_rule", phrase="How much is a", mode="compare", evidence="12/12")
# "is my monstera getting too much sun" is a router test phrase for plant.
BAD_RULE = Proposal(kind="route_rule", phrase="my monstera", mode="ask", evidence="x")


def propose(tuned, fake, *items: Proposal) -> dict[str, int]:
    selftune.submit(tuned.conn, tuned.claude, tuned.tuning)
    fake.answers = [proposals(*items)]
    selftune.collect(tuned.conn, tuned.claude)
    rows = tuned.conn.execute("SELECT id, kind FROM tuning_proposals ORDER BY id").fetchall()
    return {f"{r['kind']}{i}": r["id"] for i, r in enumerate(rows)}


def signed_in(tuned) -> TestClient:
    web = TestClient(create_app(tuned))
    web.post("/login", data={"token": "test-token"})
    return web


def test_a_proposal_out_of_range_or_against_the_test_phrases_is_refused():
    assert selftune.check(GOOD_TUNING) is None
    assert "not allowed" in selftune.check(BAD_TUNING)
    assert selftune.check(GOOD_RULE) is None
    assert "monstera" in selftune.check(BAD_RULE)
    one_word = Proposal(kind="route_rule", phrase="this", mode="ask", evidence="")
    assert "two to" in selftune.check(one_word)
    unknown = Proposal(kind="route_rule", phrase="zz top", mode="nope", evidence="")
    assert "not a mode" in selftune.check(unknown)


def test_a_phrase_is_plain_words_never_a_pattern(tmp_path):
    """The review's catch: a model-written regex could backtrack for ever on a long
    transcript. A phrase keeps only words, and each word is escaped."""
    (tmp_path / "route_rules.json").write_text(
        json.dumps([{"phrase": r"(\w+\s?)+$ Price CHECK", "mode": "compare"}])
    )
    rules = selftune.load_rules(tmp_path)
    assert rules == (("w s price check", "compare"),)
    assert learned_mode("w s price check this", rules) == "compare"
    assert learned_mode("word " * 5000 + "!", rules) is None


def test_the_nightly_batch_runs_on_opus_and_stores_checked_proposals(deps, fake):
    tuned = on(deps, fake)
    batch_id = selftune.submit(tuned.conn, tuned.claude, tuned.tuning)
    assert fake.batches[batch_id].model == "claude-opus-5-6"
    fake.answers = [proposals(GOOD_TUNING, BAD_RULE)]
    assert selftune.collect(tuned.conn, tuned.claude) == 1
    statuses = sorted(r["status"] for r in selftune.listing(tuned.conn))
    assert statuses == ["invalid", "proposed"]


def test_the_evidence_counts_what_the_phone_really_logs(deps):
    def log(source, event, message="", ms=None):
        data = json.dumps({"ms": str(ms)} if ms is not None else {})
        deps.conn.execute(
            "INSERT INTO logs (received_at, ts, level, source, event, message, data_json)"
            " VALUES (?, ?, 'info', ?, ?, ?, ?)",
            (now_iso(), now_iso(), source, event, message, data),
        )

    log("talk", "fragment_ignored")
    log("talk", "fragment_ignored")
    log("listen", "fragment_ignored")
    log("timing", "release", "A", 900)
    log("timing", "upload", "A", 1300)
    log("timing", "release", "B", 2000)
    log("timing", "upload", "B", 2100)
    text = selftune.build_evidence(deps.conn, DEFAULTS)
    assert "(talk/fragment_ignored): 2" in text and "(listen/fragment_ignored): 1" in text
    # Release to send per command (400 and 100), not how long the button was held.
    assert "median 400 ms, slowest 400 ms, over 2 commands" in text
    assert text.startswith("<captured>") and text.rstrip().endswith("</captured>")


def test_nothing_changes_until_approved_and_undo_puts_it_back(deps, fake):
    tuned = on(deps, fake)
    ids = propose(tuned, fake, GOOD_TUNING, GOOD_RULE)
    data = tuned.settings.data_dir
    assert not (data / "tuning.json").exists() and not (data / "route_rules.json").exists()

    web = signed_in(tuned)
    page = web.get("/tuning").text
    assert "end_silence_s" in page and "cut off 9 times" in page and "Approve" in page

    approve = web.post(f"/tuning/{ids['tuning0']}/approve", follow_redirects=False)
    assert approve.status_code == 303
    assert json.loads((data / "tuning.json").read_text())["end_silence_s"] == 1.2
    assert tuned.tuning.end_silence_s == 1.2  # in use at once

    web.post(f"/tuning/{ids['route_rule1']}/approve")
    assert tuned.route_rules == (("how much is a", "compare"),)
    assert route("How much is a new kettle", tuned.claude, learned=tuned.route_rules) == "compare"
    # The phone gets it too, and so takes the photo compare needs.
    rules = web.get("/v1/router", headers={"Authorization": "Bearer test-token"}).json()
    assert rules["rules"][-1]["mode"] == "compare" and rules["rules"][-1]["photo"]
    assert needs_photo("how much is a new kettle", learned=tuned.route_rules)

    web.post(f"/tuning/{ids['tuning0']}/undo")
    assert "end_silence_s" not in json.loads((data / "tuning.json").read_text())
    assert tuned.tuning.end_silence_s == 1.0
    web.post(f"/tuning/{ids['route_rule1']}/undo")
    assert tuned.route_rules == ()
    assert web.post(f"/tuning/{ids['tuning0']}/undo").status_code == 409
    assert web.post("/tuning/999/approve").status_code == 404
    assert {r["status"] for r in selftune.listing(tuned.conn)} == {"undone"}


def test_a_later_approval_of_the_same_key_replaces_the_earlier_one(deps, fake):
    """The review's catch: undoing the older one used to drop the newer value."""
    tuned = on(deps, fake)
    later = Proposal(kind="tuning", key="end_silence_s", value="1.4", evidence="still cut off")
    ids = propose(tuned, fake, GOOD_TUNING, later)
    data = tuned.settings.data_dir
    selftune.decide(tuned.conn, data, ids["tuning0"], "approve")
    selftune.decide(tuned.conn, data, ids["tuning1"], "approve")
    with pytest.raises(Refused):
        selftune.decide(tuned.conn, data, ids["tuning0"], "undo")
    selftune.decide(tuned.conn, data, ids["tuning1"], "undo")
    assert json.loads((data / "tuning.json").read_text())["end_silence_s"] == 1.2


def test_undo_refuses_a_value_changed_by_hand_since(deps, fake):
    tuned = on(deps, fake)
    ids = propose(tuned, fake, GOOD_TUNING)
    data = tuned.settings.data_dir
    selftune.decide(tuned.conn, data, ids["tuning0"], "approve")
    (data / "tuning.json").write_text(json.dumps({"end_silence_s": 2.0}))
    with pytest.raises(Refused, match="changed since"):
        selftune.decide(tuned.conn, data, ids["tuning0"], "undo")


def test_a_broken_tuning_file_is_never_written_over(deps, fake):
    tuned = on(deps, fake)
    ids = propose(tuned, fake, GOOD_TUNING)
    data = tuned.settings.data_dir
    (data / "tuning.json").write_text('{"earcon_gain": 99}')
    with pytest.raises(Refused, match="fix it by hand"):
        selftune.decide(tuned.conn, data, ids["tuning0"], "approve")
    assert (data / "tuning.json").read_text() == '{"earcon_gain": 99}'


def test_the_same_phrase_cannot_be_approved_twice(deps, fake):
    tuned = on(deps, fake)
    ids = propose(tuned, fake, GOOD_RULE, GOOD_RULE)
    data = tuned.settings.data_dir
    selftune.decide(tuned.conn, data, ids["route_rule0"], "approve")
    with pytest.raises(Refused, match="already goes"):
        selftune.decide(tuned.conn, data, ids["route_rule1"], "approve")


def test_a_learned_rule_skips_the_routing_call_and_comes_after_the_built_in_ones(deps, fake):
    rules = (("how much is a", "compare"),)
    assert route("how much is a new kettle", deps.claude, learned=rules) == "compare"
    assert fake.calls == []
    assert photo_rules(learned=rules)["rules"][-1]["pattern"] == r"\bhow\s+much\s+is\s+a\b"
