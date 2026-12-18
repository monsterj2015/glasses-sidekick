"""spend: "ask your receipts". Questions about what was spent, answered from the receipts
table with plain SQL. No model is called, so it costs nothing and works with the budget used up.

It understands a small, fixed set of questions and says so when it gets another one:
  how much did I spend [today | this week | last month | in November | in the last 30 days]
  ... [at Walmart] [on groceries]
  what was my biggest purchase [period]
  how many receipts [period]
  when did I last shop at Costco
  what can I still return
"""

from __future__ import annotations

import calendar
import re
from datetime import date, timedelta

from pydantic import BaseModel

from .base import CommandContext, Mode, Reply
from .receipt import money
from .util import day_words, plural, today

HELP = (
    "I can answer: how much did I spend this week, at a store, or on a category; my biggest "
    "purchase this month; how many receipts; when did I last shop somewhere; and what can I "
    "still return."
)

MONTHS = {name.lower(): n for n, name in enumerate(calendar.month_name) if name}
MONTHS |= {name.lower(): n for n, name in enumerate(calendar.month_abbr) if name}
MONTH_WORDS = "|".join(sorted(MONTHS, key=len, reverse=True))

# The day a purchase was made: the date printed on the receipt, or the day it was logged.
DAY = "COALESCE(r.date, substr(c.created_at, 1, 10))"
FROM = "FROM receipts r JOIN captures c ON c.id = r.capture_id"


def period(text: str, now: date) -> tuple[date, date, str]:
    """The first day, the last day and the name of the period a question asks about.
    With none named, it is this month so far."""
    t = text.lower()
    if m := re.search(r"\b(?:last|past)\s+(\d{1,3})\s+days?\b", t):
        n = max(1, int(m.group(1)))
        return now - timedelta(days=n - 1), now, f"in the last {plural(n, 'day')}"
    if re.search(r"\byesterday\b", t):
        day = now - timedelta(days=1)
        return day, day, "yesterday"
    if re.search(r"\b(?:today|so far today)\b", t):
        return now, now, "today"
    monday = now - timedelta(days=now.weekday())
    if re.search(r"\blast week\b", t):
        return monday - timedelta(days=7), monday - timedelta(days=1), "last week"
    if re.search(r"\b(?:this|the) week\b", t):
        return monday, now, "this week"
    first = now.replace(day=1)
    if re.search(r"\blast month\b", t):
        end = first - timedelta(days=1)
        return end.replace(day=1), end, f"in {end.strftime('%B')}"
    if re.search(r"\blast year\b", t):
        return date(now.year - 1, 1, 1), date(now.year - 1, 12, 31), f"in {now.year - 1}"
    if re.search(r"\b(?:this|the) year\b", t):
        return date(now.year, 1, 1), now, "this year"
    if m := re.search(rf"\b(?:in|during|for)\s+({MONTH_WORDS})\b", t):
        month = MONTHS[m.group(1)]
        # The most recent such month that has started.
        year = now.year if month <= now.month else now.year - 1
        end = date(year, month, calendar.monthrange(year, month)[1])
        return date(year, month, 1), min(end, now), f"in {calendar.month_name[month]}"
    return first, now, "this month"


# Words that end a store or category name: the start of the period, or the end of the question.
STOP = (
    r"(?=\s+(?:today|yesterday|this|last|the last|the past|in the|in|during|for|so far|since)\b"
    r"|[?.!,]|\s*$)"
)


def named(text: str, word: str) -> str | None:
    """The name after "at" or "on", such as "walmart" in "spend at Walmart this month"."""
    m = re.search(rf"\b{word}\s+(?:the\s+)?([a-z0-9&'’\- ]{{2,40}}?){STOP}", text.lower())
    if not m:
        return None
    name = m.group(1).strip()
    return None if name in ("receipts", "average", "everything", "stuff", "things") else name


def like(name: str) -> str:
    """A LIKE pattern for a name, with SQL's wildcards in the name itself made literal."""
    safe = name.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_")
    return f"%{safe}%"


class Nothing(BaseModel):
    pass


class SpendMode(Mode):
    camera = "none"
    name = "spend"
    offline = "keep"
    examples = [
        "how much did I spend this week",
        "what did I spend at Walmart last month",
        "what was my biggest purchase this month",
        "what can I still return",
    ]
    keywords = [
        r"\bhow much (?:did|have) i (?:spend|spent)\b",
        r"\bwhat (?:did|have) i (?:spend|spent)\b",
        r"\b(?:my|total) spending\b",
        r"\b(?:biggest|largest) (?:purchase|receipt)\b",
        r"\bhow many receipts\b",
        r"\bwhen did i last (?:shop|go|buy|eat)\b",
        r"\bwhat can i (?:still )?return\b",
    ]
    system_prompt = ""
    output_schema = Nothing
    essential = True

    def free(self, transcript: str) -> bool:
        return True

    def handle(self, ctx: CommandContext) -> Reply:
        text = ctx.transcript
        low = text.lower()
        now = today()
        if re.search(r"\bwhat can i (?:still )?return\b", low):
            return self.returns(ctx, now)
        if re.search(r"\bwhen did i last\b", low):
            return self.last_visit(ctx, low)
        start, end, label = period(text, now)
        where = [f"{DAY} BETWEEN ? AND ?"]
        args: list = [start.isoformat(), end.isoformat()]
        scope = ""
        if store := named(text, "at") or named(text, "from"):
            where.append("r.merchant LIKE ? ESCAPE '\\'")
            args.append(like(store))
            scope = f" at {store.title()}"
        clause = " AND ".join(where)
        base = {"mode_query": True, "from": args[0], "to": args[1], "period": label}

        if re.search(r"\b(?:biggest|largest)\b", low):
            row = ctx.conn.execute(
                f"SELECT r.merchant, r.total_cents, {DAY} AS day {FROM} WHERE {clause}"
                " AND r.total_cents IS NOT NULL ORDER BY r.total_cents DESC LIMIT 1",
                args,
            ).fetchone()
            if row is None:
                return self.none(label, scope, base)
            shop = row["merchant"] or "an unnamed store"
            said = f"{money(row['total_cents'])} at {shop}, {day_words(row['day'], now)}."
            return Reply(said, f"Biggest purchase {label}{scope}: {said}", base)

        topic = None if scope else named(text, "on")
        if topic:
            return self.topic(ctx, topic, clause, args, label, base)

        row = ctx.conn.execute(
            f"SELECT COUNT(*) AS n, COALESCE(SUM(r.total_cents), 0) AS cents {FROM} WHERE {clause}",
            args,
        ).fetchone()
        if not row["n"]:
            return self.none(label, scope, base)
        count = plural(row["n"], "receipt")
        if re.search(r"\bhow many receipts\b", low):
            said = f"{count} {label}{scope}, {money(row['cents'])} in all."
            return Reply(said, said, {**base, "receipts": row["n"], "total_cents": row["cents"]})
        said = f"{money(row['cents'])} {label}{scope}, across {count}."
        lines = [f"Spent {label}{scope}: {money(row['cents'])} ({count})"]
        if not scope:
            shops = ctx.conn.execute(
                f"SELECT COALESCE(r.merchant, 'Unnamed store') AS shop, SUM(r.total_cents) AS cents"
                f" {FROM} WHERE {clause} GROUP BY shop ORDER BY cents DESC LIMIT 5",
                args,
            ).fetchall()
            lines += [f"  {s['shop']}: {money(s['cents'] or 0)}" for s in shops]
        return Reply(
            said, "\n".join(lines), {**base, "receipts": row["n"], "total_cents": row["cents"]}
        )

    def topic(self, ctx, topic: str, clause: str, args: list, label: str, base: dict) -> Reply:
        """ "on groceries" (a receipt's category) or "on coffee" (items by name)."""
        row = ctx.conn.execute(
            f"SELECT COUNT(*) AS n, COALESCE(SUM(r.total_cents), 0) AS cents {FROM} WHERE {clause}"
            " AND r.category LIKE ? ESCAPE '\\'",
            [*args, like(topic)],
        ).fetchone()
        if row["n"]:
            said = (
                f"{money(row['cents'])} on {topic} {label}, across {plural(row['n'], 'receipt')}."
            )
            return Reply(said, said, {**base, "receipts": row["n"], "total_cents": row["cents"]})
        row = ctx.conn.execute(
            "SELECT COUNT(*) AS n, COALESCE(SUM(i.price_cents), 0) AS cents"
            f" FROM receipt_items i JOIN receipts r ON r.id = i.receipt_id"
            f" JOIN captures c ON c.id = r.capture_id WHERE {clause}"
            " AND i.name LIKE ? ESCAPE '\\'",
            [*args, like(topic)],
        ).fetchone()
        if row["n"]:
            said = f"{money(row['cents'])} on {topic} {label}, from {plural(row['n'], 'item')}."
            return Reply(said, said, {**base, "items": row["n"], "total_cents": row["cents"]})
        said = f"I found no receipts or items for {topic} {label}."
        return Reply(said, said, {**base, "receipts": 0, "total_cents": 0})

    def none(self, label: str, scope: str, base: dict) -> Reply:
        said = f"No receipts logged {label}{scope}."
        return Reply(said, said, {**base, "receipts": 0, "total_cents": 0})

    def last_visit(self, ctx, low: str) -> Reply:
        store = named(low, "at") or named(low, "to") or named(low, "from")
        if not store:
            return Reply("Which store?", HELP, {"mode_query": True, "understood": False})
        row = ctx.conn.execute(
            f"SELECT r.merchant, r.total_cents, {DAY} AS day {FROM}"
            f" WHERE r.merchant LIKE ? ESCAPE '\\' ORDER BY day DESC LIMIT 1",
            (like(store),),
        ).fetchone()
        if row is None:
            said = f"I have no receipt from {store.title()}."
            return Reply(said, said, {"mode_query": True, "receipts": 0})
        total = f", {money(row['total_cents'])}" if row["total_cents"] is not None else ""
        said = f"{row['merchant']}: {day_words(row['day'], today())}{total}."
        return Reply(said, said, {"mode_query": True, "last": row["day"]})

    def returns(self, ctx, now: date) -> Reply:
        rows = ctx.conn.execute(
            f"SELECT r.merchant, r.total_cents, r.return_by {FROM}"
            " WHERE r.return_by >= ? ORDER BY r.return_by LIMIT 8",
            (now.isoformat(),),
        ).fetchall()
        if not rows:
            said = "No receipt I have shows a return date that is still open."
            return Reply(said, said, {"mode_query": True, "returns": 0})
        lines = [
            f"{r['merchant'] or 'Unnamed store'}"
            + (f" ({money(r['total_cents'])})" if r["total_cents"] is not None else "")
            + f": return by {day_words(r['return_by'], now)}"
            for r in rows
        ]
        first = lines[0]
        more = f" And {len(rows) - 1} more on the phone." if len(rows) > 1 else ""
        return Reply(
            f"{first}.{more}", "\n".join(lines), {"mode_query": True, "returns": len(rows)}
        )
