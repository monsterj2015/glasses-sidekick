"""Housekeeping that runs while the backend is up: the nightly review and photo retention."""

from __future__ import annotations

import logging
import threading

from . import brain_job, budget, forget
from .claude_client import ClaudeError
from .pipeline import Deps

log = logging.getLogger("sidekick")
CHECK_EVERY_SECONDS = 600


def run_once(deps: Deps) -> dict:
    """One pass: delete expired photos, collect a finished review, queue tonight's if it is due."""
    done: dict = {}
    with deps.lock:
        done["photos_deleted"] = forget.run_retention(deps.conn, deps.settings)
        try:
            done["findings"] = brain_job.collect(deps.conn, deps.claude)
            over = budget.status(deps.conn, deps.settings.monthly_budget_usd).blocked
            has_data = deps.conn.execute("SELECT 1 FROM captures LIMIT 1").fetchone() is not None
            # The review is not essential, so it stops when the monthly budget is used up.
            if has_data and not over and brain_job.due_tonight(deps.conn):
                done["queued"] = brain_job.submit(deps.conn, deps.claude)
        except ClaudeError as e:
            done["error"] = str(e)
    return done


def start(deps: Deps) -> threading.Event:
    """Run `run_once` now and every ten minutes on a background thread. Set the event to stop."""
    stop = threading.Event()

    def loop() -> None:
        while not stop.is_set():
            try:
                done = run_once(deps)
                if any(done.values()):
                    log.info("housekeeping: %s", done)
            except Exception:
                log.exception("housekeeping failed")
            stop.wait(CHECK_EVERY_SECONDS)

    threading.Thread(target=loop, name="sidekick-jobs", daemon=True).start()
    return stop
