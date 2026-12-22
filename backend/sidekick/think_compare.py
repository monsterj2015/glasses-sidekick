"""Think hard, side by side: six made-up questions of the kind Collan asks, answered by the plan
model and the deep model exactly as "think hard" would. The dashboard's /compare page shows each
pair unlabelled, in a shuffled order, and names the models once one is picked.

`sidekick eval compare` writes data/think_compare.json; it keeps what is answered already, so a
run that stopped at its limit goes on where it left off."""

from __future__ import annotations

import json
import random
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from dataclasses import replace
from pathlib import Path

from .claude_client import Backend
from .config import Settings

FILE = "think_compare.json"

QUESTIONS = (
    (
        "Loan math",
        "I owe 18,400 dollars on a car at 7.9 percent with 52 months left. A credit union offers"
        " 5.4 percent for 60 months with a 350 dollar fee added to the loan. Should I refinance,"
        " and what do I save or lose in total?",
    ),
    (
        "A contract page",
        "this lease page before I sign it: Rent is $1,450, due on the 1st, late after the 3rd, late"
        " fee $75 plus $10 a day. The lease renews for 12 months unless the tenant gives written"
        " notice 90 days before it ends. The tenant pays the first $300 of any repair. The landlord"
        " may enter at any time to inspect. The deposit is $2,900, returned within 60 days less"
        " cleaning at the landlord's choice. What should I push back on, most important first?",
    ),
    (
        "A decision",
        "whether to take a paid 20 hour a week internship during the semester. It pays 22 dollars"
        " an hour, I have 16 credits with two hard classes, a 3.6 GPA, and a 5,000 dollar"
        " scholarship that needs a 3.5. The company usually hires its interns. What would you do?",
    ),
    (
        "A finance problem",
        "this problem: a project costs 250,000 dollars today and returns 70,000 a year for five"
        " years, plus 20,000 of salvage in year five. The discount rate is 11 percent. What are"
        " the NPV and roughly the IRR, and should the firm accept?",
    ),
    (
        "A truck repair",
        "my 2012 pickup with a V8. It cranks fine but takes five seconds to start when it has sat"
        " overnight, starts at once when warm, and has no check engine light. If I turn the key on"
        " and off twice first, it starts right away. What is most likely wrong, and what is the"
        " cheapest test before I buy parts?",
    ),
    (
        "A study question",
        "why a bond's price falls when interest rates rise, and why a 20 year bond falls more than"
        " a 2 year bond. Explain it so I could answer it on an exam, with one number example.",
    ),
)


def load(data_dir: Path) -> list[dict]:
    path = data_dir / FILE
    return json.loads(path.read_text(encoding="utf-8")) if path.is_file() else []


def _save(data_dir: Path, rows: list[dict]) -> None:
    data_dir.mkdir(parents=True, exist_ok=True)
    (data_dir / FILE).write_text(json.dumps(rows, indent=1), encoding="utf-8")


def _answer(settings: Settings, backend: Backend, model: str, question: str) -> dict:
    from .pipeline import build_deps, handle_command

    titles: list[float] = []
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as folder:
        own = replace(settings, data_dir=Path(folder), deep=True, deep_model=model)
        deps = build_deps(own, backend)
        started = time.monotonic()
        reply = handle_command(
            deps,
            "think hard about " + question,
            on_speech=lambda _: None,
            on_title=lambda _: titles.append(time.monotonic() - started),
        )
        seconds = time.monotonic() - started
        deps.conn.close()
    return {
        "model": model,
        "speech": reply.speech,
        "full": reply.display,
        "ok": reply.data.get("mode") == "deep" and not reply.data.get("error"),
        "seconds": round(seconds, 1),
        "cost": reply.data.get("cost_usd") or 0.0,
        "titles": len(titles),
        "first_title": round(titles[0], 1) if titles else None,
    }


def run(settings: Settings, backend: Backend, limit: float) -> tuple[list[dict], float]:
    """Asks what isn't answered yet, one question at a time, and stops before `limit` dollars.
    Returns every row so far and what this run cost."""
    rows = load(settings.data_dir)
    have = {r["name"] for r in rows}
    spent = dearest = 0.0
    for name, question in QUESTIONS:
        if name in have:
            continue
        if spent + dearest > limit:
            break
        with ThreadPoolExecutor(max_workers=2) as pool:
            answers = list(
                pool.map(
                    lambda m, q=question: _answer(settings, backend, m, q),
                    (settings.plan_model, settings.deep_model),
                )
            )
        cost = sum(a["cost"] for a in answers)
        spent, dearest = spent + cost, max(dearest, cost)
        if not all(a["ok"] for a in answers):
            continue  # nothing to compare; the next run asks again
        random.shuffle(answers)
        rows.append({"name": name, "question": question, "answers": answers, "picked": None})
        _save(settings.data_dir, rows)
    return rows, spent


def pick(data_dir: Path, row: int, answer: int) -> bool:
    rows = load(data_dir)
    if not (0 <= row < len(rows) and 0 <= answer < len(rows[row]["answers"])):
        return False
    rows[row]["picked"] = answer
    _save(data_dir, rows)
    return True


def score(rows: list[dict]) -> dict[str, int]:
    """How often each model's answer was picked."""
    counts = {a["model"]: 0 for r in rows for a in r["answers"]}
    for r in rows:
        if r["picked"] is not None:
            counts[r["answers"][r["picked"]]["model"]] += 1
    return counts
