"""The Brain MCP server (Brain 2.0, feature 9): what Sidekick has saved, for Claude Code and the
Claude desktop app on this PC.

It speaks the Model Context Protocol over stdin and stdout only: one JSON-RPC 2.0 message per
line, as the stdio transport specifies
(https://modelcontextprotocol.io/specification/2025-06-18/basic/transports#stdio). It opens no
network listener of any kind, so nothing outside this PC can reach it; the program that wants
it has to start it as its own child process. Logs go to stderr, never to stdout.

Off unless SIDEKICK_MCP is on, and it refuses to start unless the program that started it put
the backend's own bearer token in SIDEKICK_MCP_TOKEN. The token is never printed or logged.

Every tool only reads, and so does starting: the database file is opened read-only as it is
(no folder or file is made, and no migration is run; with no database yet, the server refuses to
start) and the connection is then switched to query-only as well. No tool, and no bug in one,
can change or delete anything. Photos never leave: no image bytes and no image paths, only
whether a capture has one.
"""

from __future__ import annotations

import hmac
import json
import os
import re
import sqlite3
import sys
from collections.abc import Callable, Mapping
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any, TextIO

from . import story
from .config import Settings, load_settings
from .db import BUSY_TIMEOUT_MS
from .modes import find, spend
from .modes.receipt import money
from .modes.util import key, local, tidy, today

SERVER_NAME = "sidekick-brain"
SERVER_VERSION = "1.0.0"
# Newest first. A client asking for one of these gets it back; any other gets the newest.
PROTOCOL_VERSIONS = ("2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05")

TOKEN_ENV = "SIDEKICK_MCP_TOKEN"
SWITCH_ENV = "SIDEKICK_MCP"

PARSE_ERROR = -32700
INVALID_REQUEST = -32600
METHOD_NOT_FOUND = -32601
INVALID_PARAMS = -32602

MAX_TEXT = 600  # characters of one capture's words in a result
MAX_QUERY_WORDS = 8
MAX_QUERY_CHARS = 200


class BadArguments(ValueError):
    """What a tool was called with does not fit its schema. The message is shown to the model."""


# --- starting ------------------------------------------------------------------------------------


def refusal(settings: Settings, token: str | None) -> str | None:
    """Why the server will not start, or None if it may. `token` is what the program that
    started it put in SIDEKICK_MCP_TOKEN."""
    if not settings.mcp:
        return f"The Brain MCP server is off. Set {SWITCH_ENV}=1 to turn it on."
    if not settings.bearer_token:
        return "SIDEKICK_BEARER_TOKEN is not set, so there is no token to check against."
    if not token:
        return f"{TOKEN_ENV} is not set. Put the backend's bearer token in it."
    if not hmac.compare_digest(token.encode(), settings.bearer_token.encode()):
        return f"{TOKEN_ENV} does not match the backend's bearer token."
    return None


def open_read_only(settings: Settings) -> sqlite3.Connection:
    """The database file as it is, opened so that nothing can be written: not by a tool and
    not by opening it. The backend (`serve`, `say`) sets the file up and brings it up to date;
    this never does. Raises sqlite3.OperationalError when there is no database yet."""
    # mode=ro: SQLite opens the file read-only and never creates it.
    uri = settings.db_path.resolve().as_uri() + "?mode=ro"
    conn = sqlite3.connect(uri, uri=True, isolation_level=None)
    try:
        # Rows by column name, as the repo's own connect gives them: the find and story helpers
        # read them that way.
        conn.row_factory = sqlite3.Row
        conn.execute(f"PRAGMA busy_timeout = {BUSY_TIMEOUT_MS}")
        # Belt and braces: SQLite also refuses every statement that would change the file.
        conn.execute("PRAGMA query_only = ON")
        conn.execute("SELECT 1 FROM sqlite_master LIMIT 1")  # fails here if it is not a database
    except BaseException:
        conn.close()
        raise
    return conn


# --- the tools -----------------------------------------------------------------------------------


def _short(text: str | None, limit: int = MAX_TEXT) -> str:
    text = (text or "").strip()
    return text if len(text) <= limit else text[: limit - 1].rstrip() + "…"


def _clamp(value: int, low: int, high: int) -> int:
    return max(low, min(value, high))


def _note(row: sqlite3.Row) -> str | None:
    try:
        data = json.loads(row["data_json"])
    except (ValueError, TypeError):
        return None
    note = data.get("note") if isinstance(data, dict) else None
    return str(note) if note else None


def _capture(row: sqlite3.Row) -> dict:
    """One capture as words. Whether it has a photo is told; the photo and its path are not."""
    note = _note(row)
    return {
        "id": row["id"],
        "time": local(row["created_at"]).isoformat(timespec="minutes"),
        "mode": row["mode"],
        "said": _short(row["transcript"], 200),
        "text": _short(note or row["display"] or row["speech"]),
        "has_photo": row["image_path"] is not None,
    }


# Not the "forget" commands, and not the passive memory frames (one every few seconds): only a
# photo kept on purpose with a gesture. Not a command with no reply either: it is still being
# answered, or it failed.
_KEPT = (
    "c.mode != 'forget' AND (c.mode != 'memory' OR c.data_json LIKE '%\"gesture\"%')"
    " AND (c.speech != '' OR c.display != '')"
)


def search_notes(conn: sqlite3.Connection, settings: Settings, args: dict) -> Any:
    words = re.findall(r"[\w']+", args["query"][:MAX_QUERY_CHARS])[:MAX_QUERY_WORDS]
    if not words:
        raise BadArguments("query has no words to search for")
    # Each word is quoted, so nothing in the query can be read as search syntax.
    match = " ".join('"{}"*'.format(w.replace('"', "")) for w in words)
    limit = _clamp(args.get("limit", 10), 1, 50)
    rows = conn.execute(
        "SELECT c.* FROM captures c WHERE c.id IN"
        f" (SELECT capture_id FROM search WHERE search MATCH ?) AND {_KEPT}"
        " ORDER BY c.created_at DESC, c.rowid DESC LIMIT ?",
        (match, limit),
    ).fetchall()
    return {"query": " ".join(words), "results": [_capture(r) for r in rows]}


def recent_captures(conn: sqlite3.Connection, settings: Settings, args: dict) -> Any:
    days = _clamp(args.get("days", 7), 1, 90)
    limit = _clamp(args.get("limit", 20), 1, 100)
    since = (datetime.now(UTC) - timedelta(days=days)).isoformat(timespec="seconds")
    rows = conn.execute(
        f"SELECT c.* FROM captures c WHERE c.created_at >= ? AND {_KEPT}"
        " ORDER BY c.created_at DESC, c.rowid DESC LIMIT ?",
        (since, limit),
    ).fetchall()
    return {"days": days, "captures": [_capture(r) for r in rows]}


def list_reminders(conn: sqlite3.Connection, settings: Settings, args: dict) -> Any:
    limit = _clamp(args.get("limit", 50), 1, 200)
    sql = "SELECT * FROM reminders"
    if not args.get("include_done", False):
        sql += " WHERE done_at IS NULL"
    rows = conn.execute(
        sql + " ORDER BY done_at IS NOT NULL, due IS NULL, due, created_at, id LIMIT ?", (limit,)
    ).fetchall()
    out = []
    for row in rows:
        item = {
            "id": row["id"],
            "text": row["text"],
            "due": row["due"],
            "kind": row["kind"],
            # 'me': asked for. 'brain': found by the nightly review. 'promise': caught in a note.
            "source": row["source"],
            "who": row["who"],
            "created": local(row["created_at"]).date().isoformat(),
            "done": row["done_at"] is not None,
        }
        if settings.stories:
            item["story"] = story.story(conn, row)
        out.append(item)
    return {"reminders": out}


def spending_summary(conn: sqlite3.Connection, settings: Settings, args: dict) -> Any:
    days = _clamp(args.get("days", 30), 1, 366)
    end = today()
    start = end - timedelta(days=days - 1)
    where = f"{spend.FROM} WHERE {spend.DAY} BETWEEN ? AND ?"
    span = (start.isoformat(), end.isoformat())
    total = conn.execute(
        f"SELECT COUNT(*) AS n, COALESCE(SUM(r.total_cents), 0) AS cents {where}", span
    ).fetchone()

    def grouped(column: str, missing: str, top: int) -> list[dict]:
        rows = conn.execute(
            f"SELECT COALESCE({column}, ?) AS name, COUNT(*) AS n,"
            f" COALESCE(SUM(r.total_cents), 0) AS cents {where}"
            " GROUP BY name ORDER BY cents DESC, name LIMIT ?",
            (missing, *span, top),
        ).fetchall()
        return [{"name": r["name"], "receipts": r["n"], "total": money(r["cents"])} for r in rows]

    return {
        "from": span[0],
        "to": span[1],
        "receipts": total["n"],
        "total": money(total["cents"]),
        "total_cents": total["cents"],
        "by_category": grouped("r.category", "uncategorized", 20),
        "by_merchant": grouped("r.merchant", "Unnamed store", 10),
    }


def where_is(conn: sqlite3.Connection, settings: Settings, args: dict) -> Any:
    item = tidy(args["item"])
    if not key(item):
        raise BadArguments("item is empty")
    # Only what the wearer saved on purpose ("remember my keys are here"). What the camera
    # happened to see in passing is not offered.
    row = find.lookup(conn, item)
    if row is not None:
        return {
            "found": True,
            "item": row["name"],
            "place": row["place"],
            "saved": local(row["created_at"]).isoformat(timespec="minutes"),
        }
    return {"found": False, "item": item}


@dataclass(frozen=True)
class Tool:
    name: str
    description: str
    properties: dict
    required: tuple[str, ...]
    run: Callable[[sqlite3.Connection, Settings, dict], Any]

    @property
    def schema(self) -> dict:
        return {
            "type": "object",
            "properties": self.properties,
            "required": list(self.required),
            "additionalProperties": False,
        }

    def listing(self) -> dict:
        return {"name": self.name, "description": self.description, "inputSchema": self.schema}


def _int(description: str, default: int, low: int, high: int) -> dict:
    return {
        "type": "integer",
        "description": f"{description} Default {default}; kept between {low} and {high}.",
        "default": default,
        "minimum": low,
        "maximum": high,
    }


TOOLS: dict[str, Tool] = {
    t.name: t
    for t in (
        Tool(
            "search_notes",
            "Full-text search over everything Sidekick has saved: notes, facts, receipts,"
            " where things are, and the commands that made them. Newest first. Words only,"
            " never photos.",
            {
                "query": {"type": "string", "description": "Words to look for."},
                "limit": _int("How many results.", 10, 1, 50),
            },
            ("query",),
            search_notes,
        ),
        Tool(
            "list_reminders",
            "Open reminders, soonest due first: ones asked for, ones the nightly review found,"
            " and promises caught in saved notes (with who they are to).",
            {
                "include_done": {
                    "type": "boolean",
                    "description": "Also list reminders already done. Default false.",
                    "default": False,
                },
                "limit": _int("How many reminders.", 50, 1, 200),
            },
            (),
            list_reminders,
        ),
        Tool(
            "recent_captures",
            "What was saved or asked lately, newest first: the time, the mode, what was said"
            " and the reply in words. Never photos.",
            {
                "days": _int("How many days back.", 7, 1, 90),
                "limit": _int("How many captures.", 20, 1, 100),
            },
            (),
            recent_captures,
        ),
        Tool(
            "spending_summary",
            "Logged receipts over the last days: the total, and totals by category and by"
            " merchant.",
            {"days": _int("How many days back, counting today.", 30, 1, 366)},
            (),
            spending_summary,
        ),
        Tool(
            "where_is",
            "The last known place of a thing the wearer told Sidekick to remember, such as keys.",
            {"item": {"type": "string", "description": 'The thing, such as "keys".'}},
            ("item",),
            where_is,
        ),
    )
}

_TYPES = {"string": str, "integer": int, "boolean": bool}


def check_arguments(tool: Tool, args: Any) -> dict:
    """The arguments, if they fit the tool's schema. Numbers out of range are not refused:
    each tool brings them into range."""
    if args is None:
        args = {}
    if not isinstance(args, dict):
        raise BadArguments("arguments must be an object")
    unknown = sorted(set(args) - set(tool.properties))
    if unknown:
        raise BadArguments(f"unknown argument: {', '.join(unknown)}")
    for name in tool.required:
        if name not in args:
            raise BadArguments(f"missing argument: {name}")
    args = dict(args)
    for name, value in args.items():
        kind = tool.properties[name]["type"]
        if kind == "integer" and isinstance(value, float) and value.is_integer():
            # JSON has one kind of number, and some clients write 3 as 3.0.
            args[name] = value = int(value)
        # In Python True is an int; in JSON it is not a number.
        if not isinstance(value, _TYPES[kind]) or (kind == "integer" and isinstance(value, bool)):
            raise BadArguments(f"{name} must be {'an' if kind == 'integer' else 'a'} {kind}")
        if kind == "string" and not value.strip():
            raise BadArguments(f"{name} must not be empty")
    return args


# --- the protocol --------------------------------------------------------------------------------


def _result(text: str, is_error: bool = False) -> dict:
    return {"content": [{"type": "text", "text": text}], "isError": is_error}


class Server:
    """Answers one JSON-RPC message at a time. It holds no state between messages beyond the
    read-only connection."""

    def __init__(self, conn: sqlite3.Connection, settings: Settings, log: TextIO | None = None):
        self.conn = conn
        self.settings = settings
        self.log = log

    def note(self, message: str) -> None:
        if self.log is not None:
            print(f"sidekick mcp: {message}", file=self.log, flush=True)

    def handle_line(self, line: str) -> str | None:
        """The reply to one line of input, as one line of JSON, or None when none is due."""
        try:
            # A byte-order mark at the start of the input is not part of the message.
            message = json.loads(line.lstrip("\ufeff"))
        except (ValueError, RecursionError):
            # RecursionError: brackets nested thousands deep.
            return json.dumps(_error(None, PARSE_ERROR, "Parse error"))
        reply = self.handle(message)
        return None if reply is None else json.dumps(reply)

    def handle(self, message: Any) -> dict | None:
        if not isinstance(message, dict):
            # Batches were dropped from MCP in 2025-06-18, and this server never offered them.
            return _error(None, INVALID_REQUEST, "Invalid Request")
        method = message.get("method")
        if "id" not in message:
            # A notification (such as notifications/initialized): never answered.
            return None
        ident = message["id"]
        if method is None and ("result" in message or "error" in message):
            return None  # a reply to something; this server asks the client nothing
        if not isinstance(method, str):
            return _error(ident, INVALID_REQUEST, "Invalid Request")
        params = message.get("params")
        if params is not None and not isinstance(params, dict):
            return _error(ident, INVALID_PARAMS, "params must be an object")
        params = params or {}
        if method == "initialize":
            asked = params.get("protocolVersion")
            return _ok(
                ident,
                {
                    "protocolVersion": asked
                    if asked in PROTOCOL_VERSIONS
                    else PROTOCOL_VERSIONS[0],
                    "capabilities": {"tools": {}},
                    "serverInfo": {"name": SERVER_NAME, "version": SERVER_VERSION},
                    "instructions": "Read-only access to what Sidekick (the smart-glasses"
                    " assistant on this PC) has saved: notes, reminders, receipts and where"
                    " things are.",
                },
            )
        if method == "ping":
            return _ok(ident, {})
        if method == "tools/list":
            return _ok(ident, {"tools": [t.listing() for t in TOOLS.values()]})
        if method == "tools/call":
            name = params.get("name")
            if not isinstance(name, str):
                return _error(ident, INVALID_PARAMS, "tools/call needs the tool's name")
            return _ok(ident, self.call(name, params.get("arguments")))
        return _error(ident, METHOD_NOT_FOUND, f"Method not found: {method}")

    def call(self, name: str, arguments: Any) -> dict:
        tool = TOOLS.get(name)
        if tool is None:
            return _result(f"Unknown tool: {name}", is_error=True)
        try:
            args = check_arguments(tool, arguments)
            found = tool.run(self.conn, self.settings, args)
        except BadArguments as e:
            return _result(f"Bad arguments for {name}: {e}", is_error=True)
        except sqlite3.Error as e:
            # The kind of error only: its text can quote what is in the database.
            self.note(f"{name} failed: {type(e).__name__}")
            return _result(f"{name} could not read the database.", is_error=True)
        except Exception as e:
            # Anything else (a stored time that is not a time, say) ends this call, not the
            # server. Again the kind of error only.
            self.note(f"{name} failed: {type(e).__name__}")
            return _result(f"{name} failed.", is_error=True)
        return _result(json.dumps(found, separators=(",", ":")))


def _ok(ident: Any, result: dict) -> dict:
    return {"jsonrpc": "2.0", "id": ident, "result": result}


def _error(ident: Any, code: int, message: str) -> dict:
    return {"jsonrpc": "2.0", "id": ident, "error": {"code": code, "message": message}}


def serve(
    settings: Settings,
    stdin: TextIO,
    stdout: TextIO,
    stderr: TextIO | None = None,
    token: str | None = None,
) -> int:
    """Answer messages from `stdin` on `stdout` until `stdin` ends. Returns the exit code: 2,
    with one line on `stderr`, when the switch is off, the token is missing or wrong, or there
    is no database to read."""
    stderr = stderr if stderr is not None else sys.stderr
    reason = refusal(settings, token)
    if reason is None and not settings.db_path.is_file():
        reason = "There is no Sidekick database yet. Run the backend once (sidekick serve) first."
    if reason is not None:
        print(reason, file=stderr, flush=True)
        return 2
    try:
        conn = open_read_only(settings)
    except sqlite3.Error as e:
        print(f"The Sidekick database could not be opened ({type(e).__name__}).", file=stderr)
        return 2
    try:
        server = Server(conn, settings, log=stderr)
        server.note("ready (stdio only, read-only)")
        for line in stdin:
            if not line.strip("\ufeff \t\r\n"):
                continue
            reply = server.handle_line(line)
            if reply is not None:
                # json.dumps escapes everything outside ASCII and every newline, so a reply
                # is always exactly one line whatever the console's encoding is.
                stdout.write(reply + "\n")
                stdout.flush()
    except (BrokenPipeError, KeyboardInterrupt):
        # The client went away, or Ctrl+C: nothing is left to answer, so leave quietly.
        return 0
    finally:
        conn.close()
    return 0


def main(env_file: Path | None = None, environ: Mapping[str, str] | None = None) -> int:
    """`python -m sidekick mcp`."""
    # Read before .env is loaded: the token has to come from the program that started this
    # process, so a copy of it in .env does not count.
    token = (environ if environ is not None else os.environ).get(TOKEN_ENV)
    settings = load_settings(env_file)
    # The protocol is UTF-8 with bare newlines; Windows would otherwise use the console's code
    # page and write CRLF. A byte that is not UTF-8 becomes U+FFFD, so its line is answered
    # with a parse error instead of ending the server.
    if hasattr(sys.stdin, "reconfigure"):
        sys.stdin.reconfigure(encoding="utf-8", errors="replace", newline="\n")
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", newline="\n")
    return serve(settings, sys.stdin, sys.stdout, sys.stderr, token=token)
