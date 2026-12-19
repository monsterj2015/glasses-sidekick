"""The Brain MCP server's five tools: what each returns, and what each refuses."""

from __future__ import annotations

import sqlite3
from dataclasses import replace
from pathlib import Path

import pytest

from sidekick.claude_client import Claude
from sidekick.db import now_iso
from sidekick.mcp_server import TOOLS
from sidekick.pipeline import Deps

from .test_mcp_server import TOKEN, call, found, request, seed, talk


@pytest.fixture
def on(deps, fake) -> Deps:
    settings = replace(deps.settings, mcp=True, promises=True)
    return Deps(settings=settings, conn=deps.conn, claude=Claude(fake, settings, deps.conn))


# --- the tools -----------------------------------------------------------------------------------


def test_search_notes_finds_the_saved_note(on, fake, photo):
    seed(on, fake, photo)
    got = found(on, "search_notes", {"query": "lab report"})
    assert len(got["results"]) == 1
    note = got["results"][0]
    assert note["mode"] == "note" and "I told Priya I'd send her the lab report" in note["text"]
    assert note["has_photo"] is False
    assert found(on, "search_notes", {"query": "gym"})["results"][0]["text"].startswith("The gym")
    assert found(on, "search_notes", {"query": "zeppelin"})["results"] == []
    # Search syntax in the query is only words.
    assert found(on, "search_notes", {"query": 'lab" OR text:* NOT ('})["results"] == []


def test_list_reminders_has_the_reminder_and_the_promise(on, fake, photo):
    seed(on, fake, photo)
    rows = found(on, "list_reminders")["reminders"]
    by_source = {r["source"]: r for r in rows}
    assert set(by_source) == {"me", "promise"}
    assert "dentist form" in by_source["me"]["text"].lower()
    assert by_source["promise"]["who"] == "Priya"
    assert "lab report" in by_source["promise"]["text"].lower()
    assert all(r["done"] is False and "story" not in r for r in rows)

    on.conn.execute("UPDATE reminders SET done_at = created_at WHERE source = 'me'")
    on.conn.commit()
    assert [r["source"] for r in found(on, "list_reminders")["reminders"]] == ["promise"]
    everything = found(on, "list_reminders", {"include_done": True})["reminders"]
    assert [(r["source"], r["done"]) for r in everything] == [("promise", False), ("me", True)]


def test_list_reminders_tells_the_story_when_stories_are_on(on, fake, photo):
    seed(on, fake, photo)
    told = replace(on, settings=replace(on.settings, stories=True))
    rows = found(told, "list_reminders")["reminders"]
    promise = next(r for r in rows if r["source"] == "promise")
    assert promise["story"].startswith("You said that") and "to Priya" in promise["story"]


def test_recent_captures_lists_what_was_saved_newest_first(on, fake, photo):
    seed(on, fake, photo)
    got = found(on, "recent_captures")
    modes = [c["mode"] for c in got["captures"]]
    assert got["days"] == 7 and len(modes) == 6
    assert modes[:2] == ["receipt", "receipt"] and modes[-1] == "note"
    assert len(found(on, "recent_captures", {"limit": 2})["captures"]) == 2
    # An old capture is outside the window.
    on.conn.execute("UPDATE captures SET created_at = '2020-01-01T00:00:00+00:00'")
    on.conn.commit()
    assert found(on, "recent_captures", {"days": 90})["captures"] == []


def test_spending_summary_adds_up_the_receipts(on, fake, photo):
    seed(on, fake, photo)
    got = found(on, "spending_summary", {"days": 7})
    assert got["receipts"] == 2 and got["total_cents"] == 2991 and got["total"] == "$29.91"
    assert got["by_category"] == [
        {"name": "groceries", "receipts": 1, "total": "$23.41"},
        {"name": "dining", "receipts": 1, "total": "$6.50"},
    ]
    assert [m["name"] for m in got["by_merchant"]] == ["Walmart", "Corner Brew"]
    # A receipt dated before the window is left out.
    on.conn.execute("UPDATE receipts SET date = '2020-01-01' WHERE merchant = 'Walmart'")
    on.conn.commit()
    assert found(on, "spending_summary", {"days": 7})["total_cents"] == 650


def test_where_is_gives_the_saved_spot(on, fake, photo):
    seed(on, fake, photo)
    got = found(on, "where_is", {"item": "my keys"})
    assert got["found"] is True and got["item"] == "keys" and got["place"] == "on the hall shelf"
    assert found(on, "where_is", {"item": "passport"}) == {"found": False, "item": "passport"}


def test_no_tool_calls_a_model(on, fake, photo):
    seed(on, fake, photo)
    for name, args in [
        ("search_notes", {"query": "report"}),
        ("list_reminders", {}),
        ("recent_captures", {}),
        ("spending_summary", {}),
        ("where_is", {"item": "keys"}),
    ]:
        found(on, name, args)
    assert fake.calls == []


def test_photos_never_leave(on, fake, photo):
    """No image bytes and no image path in anything a tool returns, only that there is one."""
    seed(on, fake, photo)
    paths = [
        r["image_path"]
        for r in on.conn.execute("SELECT image_path FROM captures WHERE image_path IS NOT NULL")
    ]
    assert paths, "the receipts were saved with their photos"
    texts = [
        call(on, "search_notes", {"query": "receipt"})[1],
        call(on, "recent_captures", {"days": 90, "limit": 100})[1],
        call(on, "list_reminders", {"include_done": True})[1],
        call(on, "spending_summary")[1],
        call(on, "where_is", {"item": "keys"})[1],
    ]
    assert '"has_photo":true' in texts[1]
    for text in texts:
        assert "image_path" not in text and ".jpg" not in text and TOKEN not in text
        assert not any(path in text or Path(path).name in text for path in paths)


def test_a_whole_number_written_as_a_float_is_an_integer(on, fake, photo):
    seed(on, fake, photo)
    assert len(found(on, "recent_captures", {"limit": 3.0, "days": 7.0})["captures"]) == 3


def test_a_very_long_query_is_cut_before_it_is_used_or_echoed(on, fake, photo):
    seed(on, fake, photo)
    got = found(on, "search_notes", {"query": "x" * 5000})
    assert got["query"] == "x" * 200 and got["results"] == []
    # Words past the cut are not searched for.
    assert found(on, "search_notes", {"query": "y" * 200 + " report"})["results"] == []


def test_a_command_with_no_reply_yet_is_not_listed(on, fake, photo):
    """A capture row with no speech and no display is a command still being answered, or one
    that failed."""
    seed(on, fake, photo)
    on.conn.execute(
        "INSERT INTO captures (id, created_at, mode, transcript, speech, display, data_json)"
        " VALUES ('half', ?, 'ask', 'what about the zeppelin', '', '', '{}')",
        (now_iso(),),
    )
    on.conn.execute("INSERT INTO search (capture_id, text) VALUES ('half', 'zeppelin')")
    on.conn.commit()
    assert found(on, "search_notes", {"query": "zeppelin"})["results"] == []
    assert "half" not in [c["id"] for c in found(on, "recent_captures")["captures"]]


def test_where_is_does_not_offer_what_the_camera_saw_in_passing(on, fake, photo):
    seed(on, fake, photo)
    on.conn.execute(
        "INSERT INTO captures (id, created_at, mode, transcript, image_path, place, speech,"
        " display, data_json) VALUES ('frame', ?, 'memory', '', 'images/frame.jpg', 'Home', '',"
        " '', '{\"labels\": [\"passport\"]}')",
        (now_iso(),),
    )
    on.conn.execute("INSERT INTO search (capture_id, text) VALUES ('frame', 'passport')")
    on.conn.commit()
    assert found(on, "where_is", {"item": "passport"}) == {"found": False, "item": "passport"}
    assert set(found(on, "where_is", {"item": "keys"})) == {"found", "item", "place", "saved"}


def test_a_bad_row_fails_one_call_not_the_server(on, fake, photo):
    """A stored time that is not a time: the call says it failed, the next one is answered,
    and nothing of the row is quoted."""
    seed(on, fake, photo)
    on.conn.execute("UPDATE captures SET created_at = 'secret-not-a-time'")
    on.conn.commit()
    code, replies, out, err = talk(
        on,
        request("tools/call", {"name": "recent_captures", "arguments": {"days": 90}}),
        request("tools/call", {"name": "search_notes", "arguments": {"query": "report"}}, 2),
        request("ping", ident=3),
    )
    assert code == 0 and [r["id"] for r in replies] == [1, 2, 3]
    assert replies[1]["result"] == {
        "content": [{"type": "text", "text": "search_notes failed."}],
        "isError": True,
    }
    assert replies[2]["result"] == {}
    assert "ValueError" in err and "secret" not in err and "secret" not in out


def test_limits_are_clamped_not_trusted(on, fake, photo):
    seed(on, fake, photo)
    assert len(found(on, "recent_captures", {"days": 10**9, "limit": 10**9})["captures"]) == 6
    assert found(on, "recent_captures", {"days": -5, "limit": -5})["days"] == 1
    assert len(found(on, "search_notes", {"query": "receipt", "limit": 0})["results"]) == 1
    assert found(on, "spending_summary", {"days": 10**9})["receipts"] == 2


# --- errors --------------------------------------------------------------------------------------


def test_an_unknown_tool_is_an_error_result(on):
    is_error, text = call(on, "drop_everything", {})
    assert is_error is True and text == "Unknown tool: drop_everything"


@pytest.mark.parametrize(
    ("name", "arguments", "says"),
    [
        ("search_notes", {}, "missing argument: query"),
        ("search_notes", None, "missing argument: query"),
        ("search_notes", {"query": 5}, "query must be a string"),
        ("search_notes", {"query": "   "}, "query must not be empty"),
        ("search_notes", {"query": "?!"}, "no words"),
        ("search_notes", {"query": "a", "limit": "ten"}, "limit must be an integer"),
        ("search_notes", {"query": "a", "limit": True}, "limit must be an integer"),
        ("search_notes", {"query": "a", "limit": 2.5}, "limit must be an integer"),
        ("search_notes", {"query": "a", "sql": "x"}, "unknown argument: sql"),
        ("search_notes", ["a"], "arguments must be an object"),
        ("list_reminders", {"include_done": "yes"}, "include_done must be a boolean"),
        ("recent_captures", {"days": None}, "days must be an integer"),
        ("where_is", {}, "missing argument: item"),
        ("where_is", {"item": "the"}, "item is empty"),
    ],
)
def test_bad_arguments_are_an_error_result(on, name, arguments, says):
    is_error, text = call(on, name, arguments)
    assert is_error is True and says in text


def test_a_database_error_is_an_error_result_that_quotes_nothing(on, monkeypatch):
    def broken(conn, settings, args):
        raise sqlite3.OperationalError("near 'secret words from a note'")

    monkeypatch.setitem(TOOLS, "where_is", replace(TOOLS["where_is"], run=broken))
    code, replies, _, err = talk(
        on, request("tools/call", {"name": "where_is", "arguments": {"item": "keys"}})
    )
    result = replies[0]["result"]
    assert code == 0 and result["isError"] is True
    assert "secret" not in result["content"][0]["text"] and "secret" not in err
    assert "OperationalError" in err
