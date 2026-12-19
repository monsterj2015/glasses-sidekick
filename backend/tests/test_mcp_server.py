"""The Brain MCP server (Brain 2.0, feature 9): read-only, stdio only, a switch and a token."""

from __future__ import annotations

import ast
import io
import json
import socket
import sqlite3
from dataclasses import replace
from datetime import datetime
from pathlib import Path

import pytest

from sidekick import mcp_server
from sidekick.__main__ import main as cli
from sidekick.claude_client import Claude
from sidekick.config import REPO_ROOT, Settings, load_settings
from sidekick.db import connect
from sidekick.mcp_server import Server, open_read_only, serve
from sidekick.pipeline import Deps, handle_command
from sidekick.promises import Promise, Promises

from .test_receipt import receipt

TOKEN = "test-token"  # the bearer token of the `settings` fixture


@pytest.fixture
def on(deps, fake) -> Deps:
    settings = replace(deps.settings, mcp=True, promises=True)
    return Deps(settings=settings, conn=deps.conn, claude=Claude(fake, settings, deps.conn))


def talk(deps, *messages, token: str | None = TOKEN):
    """Run the server over the given messages. Returns the exit code, the replies and what
    went to stdout and stderr."""
    lines = [m if isinstance(m, str) else json.dumps(m) for m in messages]
    stdin, stdout, stderr = io.StringIO("\n".join(lines) + "\n"), io.StringIO(), io.StringIO()
    code = serve(deps.settings, stdin, stdout, stderr, token=token)
    replies = [json.loads(line) for line in stdout.getvalue().splitlines()]
    return code, replies, stdout.getvalue(), stderr.getvalue()


def request(method: str, params: dict | None = None, ident: int = 1) -> dict:
    message = {"jsonrpc": "2.0", "id": ident, "method": method}
    return message if params is None else {**message, "params": params}


def call(deps, name: str, arguments: dict | None = None) -> tuple[bool, str]:
    """One tool call: whether it was an error, and its text."""
    params = {"name": name} if arguments is None else {"name": name, "arguments": arguments}
    code, replies, _, _ = talk(deps, request("tools/call", params))
    assert code == 0 and len(replies) == 1
    result = replies[0]["result"]
    assert [c["type"] for c in result["content"]] == ["text"]
    return result["isError"], result["content"][0]["text"]


def found(deps, name: str, arguments: dict | None = None) -> dict:
    is_error, text = call(deps, name, arguments)
    assert is_error is False, text
    return json.loads(text)


def seed(on, fake, photo):
    """A note with a promise in it, a fact, a reminder, a spot for the keys and two receipts."""
    priya = Promise(mine=True, who="Priya", what="Send the lab report", by=None, done=False)
    # The commitment catcher reads the note and the fact once each; the fact holds no promise.
    fake.answers = [Promises(items=[priya]), Promises(items=[])]
    told = "[12:03:41] Speaker 1: I told Priya I'd send her the lab report."
    handle_command(on, "save that", [], buffer=told)
    handle_command(on, "remember that the gym sign-up closes on the 20th", [])
    handle_command(on, "remind me about the dentist form", [])
    handle_command(on, "remember my keys are on the hall shelf", [])
    assert fake.answers == [] and len(fake.calls) == 2
    today = datetime.now().astimezone().date().isoformat()
    fake.answers = [
        receipt(merchant="Walmart", date=today, total="23.41", category="groceries"),
        receipt(merchant="Corner Brew", date=today, total="6.50", category="dining"),
    ]
    for _ in range(2):
        assert handle_command(on, "log this receipt", [photo]).data["saved"] is True
    fake.calls.clear()


# --- the switch and the token --------------------------------------------------------------------


def test_it_is_off_by_default_and_then_refuses_to_start(deps):
    assert Settings().mcp is False
    code, replies, out, err = talk(deps, request("ping"))
    assert code == 2 and replies == [] and out == ""
    assert "SIDEKICK_MCP=1" in err and err.count("\n") == 1


def test_the_switch_comes_from_the_environment(monkeypatch):
    monkeypatch.setenv("SIDEKICK_MCP", "1")
    assert load_settings().mcp is True
    monkeypatch.setenv("SIDEKICK_MCP", "0")
    assert load_settings().mcp is False


@pytest.mark.parametrize("token", [None, "", "wrong-token", "test-token ", "tést"])
def test_it_refuses_without_the_right_token_and_never_prints_one(on, token):
    code, replies, out, err = talk(on, request("ping"), token=token)
    assert code == 2 and replies == [] and out == ""
    assert "SIDEKICK_MCP_TOKEN" in err and err.count("\n") == 1
    assert TOKEN not in err
    if token and token.strip() != TOKEN:
        assert token not in err


def test_it_refuses_when_the_backend_has_no_token_at_all(on):
    # Two empty strings are equal: that must not count as a match.
    bare = replace(on, settings=replace(on.settings, bearer_token=""))
    assert talk(bare, request("ping"), token="")[0] == 2
    assert talk(bare, request("ping"), token="anything")[0] == 2


@pytest.fixture
def env_file(tmp_path, monkeypatch) -> Path:
    """A made-up .env with the switch on and a token, and a database for it to read. Nothing
    of it is in the environment, and pytest takes away whatever reading the file puts there."""
    names = ("SIDEKICK_MCP", "SIDEKICK_MCP_TOKEN", "SIDEKICK_BEARER_TOKEN", "SIDEKICK_DATA_DIR")
    for name in names:
        monkeypatch.setenv(name, "")
        monkeypatch.delenv(name)
    env = tmp_path / ".env"
    env.write_text(
        "SIDEKICK_MCP=1\nSIDEKICK_MCP_TOKEN=made-up\nSIDEKICK_BEARER_TOKEN=made-up\n"
        f"SIDEKICK_DATA_DIR={(tmp_path / 'env-data').as_posix()}\n"
    )
    connect(tmp_path / "env-data" / "sidekick.db").close()
    return env


def test_a_token_in_the_env_file_does_not_count(env_file, monkeypatch, capsys):
    """The token has to come from the program that starts the server. `python -m sidekick mcp`
    with the switch on and the token only in .env refuses."""
    monkeypatch.setattr("sys.stdin", io.StringIO(json.dumps(request("ping")) + "\n"))
    out = io.StringIO()
    monkeypatch.setattr("sys.stdout", out)
    assert mcp_server.main(env_file=env_file) == 2
    assert out.getvalue() == ""
    err = capsys.readouterr().err
    assert "SIDEKICK_MCP_TOKEN is not set" in err and "made-up" not in err
    # The same file with the token handed over by the caller starts and answers.
    monkeypatch.setattr("sys.stdin", io.StringIO(json.dumps(request("ping")) + "\n"))
    assert mcp_server.main(env_file=env_file, environ={"SIDEKICK_MCP_TOKEN": "made-up"}) == 0
    assert json.loads(out.getvalue())["result"] == {}


def test_a_byte_that_is_not_utf8_is_a_parse_error_not_a_crash(env_file, monkeypatch):
    sent = b"\xff\xfe{broken\n" + json.dumps(request("ping", ident=2)).encode() + b"\n"
    monkeypatch.setattr("sys.stdin", io.TextIOWrapper(io.BytesIO(sent), encoding="utf-8"))
    out = io.StringIO()
    monkeypatch.setattr("sys.stdout", out)
    assert mcp_server.main(env_file=env_file, environ={"SIDEKICK_MCP_TOKEN": "made-up"}) == 0
    first, second = (json.loads(line) for line in out.getvalue().splitlines())
    assert first["error"]["code"] == -32700 and second == {"jsonrpc": "2.0", "id": 2, "result": {}}


def test_it_refuses_with_no_database_and_makes_none(on, tmp_path):
    """Starting must not write: no folder and no file appear."""
    nowhere = replace(on, settings=replace(on.settings, data_dir=tmp_path / "not-there"))
    code, replies, out, err = talk(nowhere, request("ping"))
    assert code == 2 and replies == [] and out == ""
    assert "no Sidekick database" in err and err.count("\n") == 1
    assert not (tmp_path / "not-there").exists()


def test_a_file_that_is_not_a_database_is_refused(on, tmp_path):
    (tmp_path / "junk").mkdir()
    (tmp_path / "junk" / "sidekick.db").write_bytes(b"this is not a database, not at all" * 40)
    junk = replace(on, settings=replace(on.settings, data_dir=tmp_path / "junk"))
    code, replies, _, err = talk(junk, request("ping"))
    assert code == 2 and replies == [] and "could not be opened" in err


def test_an_older_database_is_read_as_it_is_never_brought_up_to_date(on, tmp_path):
    """No migration is run: a reminders table from before `who` stays as it was, and the tool
    that needs the column says it failed while the others carry on."""
    old = tmp_path / "old" / "sidekick.db"
    old.parent.mkdir()
    raw = sqlite3.connect(old)
    raw.executescript(
        "CREATE TABLE reminders (id INTEGER PRIMARY KEY, capture_id TEXT, source TEXT, kind TEXT,"
        " text TEXT, due TEXT, created_at TEXT, delivered_at TEXT, done_at TEXT);"
        "INSERT INTO reminders (source, kind, text, created_at)"
        " VALUES ('me', 'other', 'Dentist form', '2026-12-01T10:00:00+00:00');"
    )
    raw.commit()
    raw.close()
    before = old.read_bytes()
    there = replace(on, settings=replace(on.settings, data_dir=old.parent))
    is_error, text = call(there, "list_reminders")
    assert is_error is True and text == "list_reminders failed."
    assert old.read_bytes() == before
    raw = sqlite3.connect(old)
    assert "who" not in {row[1] for row in raw.execute("PRAGMA table_info(reminders)")}
    assert [row[0] for row in raw.execute("SELECT name FROM sqlite_master")] == ["reminders"]
    raw.close()


def test_the_command_line_has_it(monkeypatch):
    monkeypatch.setattr(mcp_server, "main", lambda: 7)
    assert cli(["mcp"]) == 7


# --- the protocol --------------------------------------------------------------------------------


def test_the_handshake(on):
    hello = {"protocolVersion": "2025-03-26", "capabilities": {}, "clientInfo": {"name": "t"}}
    code, replies, _, _ = talk(
        on,
        request("initialize", hello, ident=0),
        {"jsonrpc": "2.0", "method": "notifications/initialized"},
        request("ping", ident="p"),
    )
    assert code == 0
    first, pong = replies  # the notification got no reply
    assert first["jsonrpc"] == "2.0" and first["id"] == 0
    assert first["result"]["protocolVersion"] == "2025-03-26"
    assert first["result"]["capabilities"] == {"tools": {}}
    assert first["result"]["serverInfo"]["name"] == "sidekick-brain"
    assert pong == {"jsonrpc": "2.0", "id": "p", "result": {}}


def test_a_version_it_does_not_know_gets_its_newest(on):
    _, replies, _, _ = talk(on, request("initialize", {"protocolVersion": "1999-01-01"}))
    assert replies[0]["result"]["protocolVersion"] == mcp_server.PROTOCOL_VERSIONS[0]


def test_every_tool_is_listed_with_a_schema(on):
    _, replies, _, _ = talk(on, request("tools/list"))
    tools = {t["name"]: t for t in replies[0]["result"]["tools"]}
    assert set(tools) == {
        "search_notes",
        "list_reminders",
        "recent_captures",
        "spending_summary",
        "where_is",
    }
    for tool in tools.values():
        assert tool["description"]
        schema = tool["inputSchema"]
        assert schema["type"] == "object" and schema["additionalProperties"] is False
        assert set(schema["required"]) <= set(schema["properties"])
        assert all(p["type"] and p["description"] for p in schema["properties"].values())


def test_an_unknown_method_is_method_not_found(on):
    _, replies, _, _ = talk(on, request("resources/list", ident=9))
    assert replies == [
        {
            "jsonrpc": "2.0",
            "id": 9,
            "error": {"code": -32601, "message": "Method not found: resources/list"},
        }
    ]


def test_a_notification_gets_no_reply_even_for_an_unknown_method(on):
    code, replies, out, _ = talk(
        on,
        {"jsonrpc": "2.0", "method": "notifications/initialized"},
        {"jsonrpc": "2.0", "method": "notifications/made_up", "params": {}},
        {"jsonrpc": "2.0", "method": "tools/list"},
    )
    assert code == 0 and replies == [] and out == ""


def test_broken_json_is_a_parse_error_and_the_server_carries_on(on):
    _, replies, _, _ = talk(on, "{not json", "", request("ping", ident=2))
    assert replies[0] == {
        "jsonrpc": "2.0",
        "id": None,
        "error": {"code": -32700, "message": "Parse error"},
    }
    assert replies[1]["id"] == 2 and replies[1]["result"] == {}


@pytest.mark.parametrize(
    ("message", "code"),
    [
        ([{"jsonrpc": "2.0", "id": 1, "method": "ping"}], -32600),  # a batch
        ("5", -32600),
        ({"jsonrpc": "2.0", "id": 1, "method": 5}, -32600),
        ({"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": [1]}, -32602),
        ({"jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": {}}, -32602),
    ],
)
def test_malformed_requests_get_an_error_not_a_crash(on, message, code):
    exit_code, replies, _, _ = talk(on, message)
    assert exit_code == 0 and replies[0]["error"]["code"] == code


def test_brackets_nested_too_deep_are_a_parse_error(on):
    code, replies, _, _ = talk(on, "[" * 200_000, request("ping", ident=2))
    assert code == 0 and replies[0]["error"]["code"] == -32700 and replies[1]["result"] == {}


def test_a_byte_order_mark_before_the_first_message_is_skipped(on):
    code, replies, _, _ = talk(on, "\ufeff" + json.dumps(request("ping")), "\ufeff")
    assert code == 0 and replies == [{"jsonrpc": "2.0", "id": 1, "result": {}}]


def test_it_leaves_quietly_when_the_client_goes_away_or_ctrl_c(on):
    class Gone(io.StringIO):
        def write(self, text):
            raise BrokenPipeError

    class Interrupted:
        def __iter__(self):
            raise KeyboardInterrupt

    stdin, err = io.StringIO(json.dumps(request("ping")) + "\n"), io.StringIO()
    assert serve(on.settings, stdin, Gone(), err, token=TOKEN) == 0
    assert "Traceback" not in err.getvalue()
    assert serve(on.settings, Interrupted(), io.StringIO(), err, token=TOKEN) == 0


def test_a_reply_sent_to_the_server_is_ignored(on):
    _, replies, _, _ = talk(on, {"jsonrpc": "2.0", "id": 4, "result": {}})
    assert replies == []


def test_only_json_rpc_lines_ever_reach_stdout(on, fake, photo):
    seed(on, fake, photo)
    code, replies, out, err = talk(
        on,
        request("initialize", {"protocolVersion": "2025-06-18"}),
        "garbage",
        request("tools/list", ident=2),
        request("tools/call", {"name": "search_notes", "arguments": {"query": "Priya"}}, ident=3),
        request("tools/call", {"name": "nope"}, ident=4),
        request("nope", ident=5),
    )
    assert code == 0
    lines = out.splitlines()
    assert len(lines) == len(replies) == 6 and out.endswith("\n")
    for line in lines:
        message = json.loads(line)
        assert message["jsonrpc"] == "2.0" and ("result" in message) != ("error" in message)
        assert line.isascii()  # safe whatever the console's code page is
    # What it has to say for itself goes to stderr.
    assert "ready" in err and TOKEN not in err and TOKEN not in out


# --- read-only and local -------------------------------------------------------------------------


def test_the_servers_connection_cannot_write(on, fake, photo):
    seed(on, fake, photo)
    conn = open_read_only(on.settings)
    try:
        before = conn.execute("SELECT COUNT(*) FROM reminders").fetchone()[0]
        for statement in (
            "INSERT INTO reminders (source, kind, text, created_at) VALUES ('me', 'x', 'x', 'x')",
            "DELETE FROM captures",
            "UPDATE reminders SET done_at = 'x'",
            "DROP TABLE receipts",
        ):
            with pytest.raises(sqlite3.OperationalError, match="readonly"):
                conn.execute(statement)
        # Not only the switch: the file itself is open read-only.
        conn.execute("PRAGMA query_only = OFF")
        with pytest.raises(sqlite3.OperationalError, match="readonly"):
            conn.execute("DELETE FROM captures")
        assert conn.execute("SELECT COUNT(*) FROM reminders").fetchone()[0] == before == 2
        # And the tools still read through it.
        text = Server(conn, on.settings).call("where_is", {"item": "keys"})["content"][0]["text"]
        assert json.loads(text)["found"] is True
    finally:
        conn.close()


def test_a_session_leaves_the_database_as_it_was(on, fake, photo):
    seed(on, fake, photo)

    def everything():
        tables = [
            r["name"]
            for r in on.conn.execute(
                "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'search_%'"
            )
        ]
        return {t: [tuple(r) for r in on.conn.execute(f"SELECT * FROM {t}")] for t in tables}

    before = everything()
    for name, args in [
        ("search_notes", {"query": "report"}),
        ("list_reminders", {"include_done": True}),
        ("recent_captures", {}),
        ("spending_summary", {}),
        ("where_is", {"item": "keys"}),
    ]:
        found(on, name, args)
    assert everything() == before


def test_the_module_opens_no_network_listener():
    """Stdio only: the source imports nothing that could listen or connect."""
    tree = ast.parse(Path(mcp_server.__file__).read_text(encoding="utf-8"))
    imported: set[str] = set()
    for node in ast.walk(tree):
        if isinstance(node, ast.Import):
            imported |= {alias.name for alias in node.names}
        elif isinstance(node, ast.ImportFrom):
            imported.add(("." * node.level) + (node.module or ""))
    banned = {
        "socket",
        "socketserver",
        "http",
        "http.server",
        "http.client",
        "urllib.request",
        "asyncio",
        "ssl",
        "uvicorn",
        "fastapi",
        "starlette",
        "httpx",
        "requests",
        "anthropic",
        "subprocess",
        ".app",
        ".claude_client",
    }
    assert imported and not imported & banned
    assert not any(name.split(".")[0] in {"socket", "http", "uvicorn"} for name in imported)


def test_a_whole_session_touches_no_network(on, fake, photo, monkeypatch):
    """With every way to open a socket made to fail, the server still does all it does."""
    seed(on, fake, photo)

    def no_network(*args, **kwargs):
        raise AssertionError("the Brain MCP server tried to use the network")

    monkeypatch.setattr(socket, "socket", no_network)
    monkeypatch.setattr(socket, "create_connection", no_network)
    monkeypatch.setattr(socket, "create_server", no_network)
    calls = [
        ("search_notes", {"query": "report"}),
        ("list_reminders", {"include_done": True}),
        ("recent_captures", {}),
        ("spending_summary", {}),
        ("where_is", {"item": "keys"}),
    ]
    code, replies, _, _ = talk(
        replace(on, settings=replace(on.settings, stories=True)),
        request("initialize", {"protocolVersion": "2025-06-18"}, ident=0),
        {"jsonrpc": "2.0", "method": "notifications/initialized"},
        request("tools/list", ident=1),
        *[
            request("tools/call", {"name": name, "arguments": args}, ident=n)
            for n, (name, args) in enumerate(calls, start=2)
        ],
    )
    assert code == 0 and [r["id"] for r in replies] == list(range(7))
    assert {t["name"] for t in replies[1]["result"]["tools"]} == {name for name, _ in calls}
    assert all(r["result"]["isError"] is False for r in replies[2:])


# --- keeping the token out of the public repo ----------------------------------------------------


def test_the_project_scope_file_is_ignored_and_the_docs_warn_about_it():
    """`claude mcp add --scope project` writes the token to .mcp.json in the repo."""
    ignored = (REPO_ROOT / ".gitignore").read_text(encoding="utf-8").splitlines()
    assert ".mcp.json" in ignored
    doc = (REPO_ROOT / "docs" / "MCP.md").read_text(encoding="utf-8")
    assert "--scope project" in doc and ".mcp.json" in doc and "history" in doc


def test_the_switch_is_in_the_example_env_file_and_the_command_in_the_help():
    example = (REPO_ROOT / ".env.example").read_text(encoding="utf-8").splitlines()
    assert "# SIDEKICK_MCP=1" in example and "# SIDEKICK_TRIGGERS=1" in example
    assert not any(line.startswith("SIDEKICK_MCP_TOKEN") for line in example)
    import sidekick.__main__ as command_line

    assert "mcp" in command_line.__doc__
