"""What the spaced-review tests share: a fixed clock, and saving and keeping a fact."""

from __future__ import annotations

from datetime import UTC, datetime, timedelta

from sidekick import review
from sidekick.pipeline import handle_command
from sidekick.review import Quiz

AUTH = {"Authorization": "Bearer test-token"}
LONG_AGO = "2000-01-01T00:00:00+00:00"
WIFI = Quiz(question="What's the wifi password at the cabin?", answer="trout42")
GATE = Quiz(question="What's the gate code?", answer="4412")
BINS = Quiz(question="Which day do the bins go out?", answer="Tuesday")


def morning(days: int = 0) -> datetime:
    """Nine in the morning, `days` days after a fixed Friday, in whatever zone the PC is in."""
    return (datetime(2026, 12, 18, 9, 0) + timedelta(days=days)).astimezone()


def local_noon(year: int, month: int, day: int) -> str:
    """Noon on that day where the PC is, as the database stores a time: the same day of the
    week in every time zone."""
    return (
        datetime(year, month, day, 12, 0).astimezone().astimezone(UTC).isoformat(timespec="seconds")
    )


def ago(**how_long) -> str:
    """A stored time that long before now."""
    return (datetime.now(UTC) - timedelta(**how_long)).isoformat(timespec="seconds")


def say(deps, words, **kw):
    return handle_command(deps, words, [], **kw)


def keep(on, fake, fact: str, quiz: Quiz, now: datetime | None = None):
    """Save a fact ("remember that ...") and mark it, as "keep this" would at `now`."""
    saved = say(on, f"remember that {fact}")
    fake.answers = [quiz]
    marked = review.mark(on.conn, on.claude, saved.data["capture_id"], fact, now=now)
    assert marked.status == "kept"
    return marked.row


def rows(deps):
    return deps.conn.execute("SELECT * FROM reviews ORDER BY id").fetchall()


def make_due(deps, review_id: int | None = None, since: str = LONG_AGO) -> None:
    where, args = (" WHERE id = ?", (since, review_id)) if review_id else ("", (since,))
    deps.conn.execute(f"UPDATE reviews SET due_at = ?{where}", args)
    deps.conn.commit()


def everything_stored(deps) -> str:
    """Every stored reply and search entry as one text, to look for words that should be gone."""
    parts = []
    for row in deps.conn.execute("SELECT transcript, speech, display, data_json FROM captures"):
        parts.extend(str(v) for v in tuple(row))
    parts.extend(r["text"] for r in deps.conn.execute("SELECT text FROM search"))
    parts.extend(
        f"{r['question']} {r['answer']}" for r in deps.conn.execute("SELECT * FROM reviews")
    )
    return "\n".join(parts)
