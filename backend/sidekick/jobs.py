"""Housekeeping that runs while the backend is up: the nightly review and photo retention."""

from __future__ import annotations

import logging
import threading

from . import brain_job, budget, forget, promises
from .claude_client import ClaudeError
from .pipeline import Deps, session

log = logging.getLogger("sidekick")
CHECK_EVERY_SECONDS = 600


def run_once(deps: Deps) -> dict:
    """One pass: delete expired photos, collect a finished review, queue tonight's if it is due."""
    done: dict = {}
    # On its own connection and with no lock held: collecting and queueing the review are
    # network calls, and nothing else should wait on them.
    with session(deps) as own:
        done["photos_deleted"] = forget.run_retention(own.conn, own.settings)
        if own.settings.promises and promises.weekly_due(own.conn):
            # Sunday evening: the week's kept and missed promises, from the database alone.
            done["promises_week"] = promises.weekly_review(own.conn) or "(none)"
        try:
            done["findings"] = brain_job.collect(own.conn, own.claude)
            over = budget.status(own.conn, own.settings).blocked
            has_data = own.conn.execute("SELECT 1 FROM captures LIMIT 1").fetchone() is not None
            # The review is not essential, so it stops when a budget limit is reached.
            if has_data and not over and brain_job.due_tonight(own.conn):
                done["queued"] = brain_job.submit(own.conn, own.claude)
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
