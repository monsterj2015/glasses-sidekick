"""Housekeeping that runs while the backend is up: the nightly review and photo retention."""

from __future__ import annotations

import logging
import sqlite3
import threading

from . import brain_job, budget, chief, forget, promises, selftune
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
        over = budget.status(own.conn, own.settings).blocked
        has_data = own.conn.execute("SELECT 1 FROM captures LIMIT 1").fetchone() is not None
        # Each nightly job on its own, so one refused or failing call (its model's daily cap,
        # say) doesn't stop the others. None is essential, so all stop at a budget limit.
        try:
            done["findings"] = brain_job.collect(own.conn, own.claude)
            if has_data and not over and brain_job.due_tonight(own.conn):
                done["queued"] = brain_job.submit(own.conn, own.claude)
        except (ClaudeError, sqlite3.Error, OSError) as e:
            done["error"] = str(e)
        if own.settings.chief:
            try:
                done["chief_stored"] = chief.collect(own.conn, own.claude)
                if has_data and not over and chief.due_tonight(own.conn, own.settings):
                    done["chief_queued"] = chief.submit(own.conn, own.claude)
            except (ClaudeError, sqlite3.Error, OSError) as e:
                done["chief_error"] = str(e)
        if own.settings.self_tuning:
            try:
                done["tuning_proposed"] = selftune.collect(own.conn, own.claude)
                done["heard_proposed"] = selftune.propose_heard_fixes(own.conn)
                if has_data and not over and selftune.due_tonight(own.conn):
                    done["tuning_queued"] = selftune.submit(own.conn, own.claude, own.tuning)
            except (ClaudeError, sqlite3.Error, OSError) as e:
                done["tuning_error"] = str(e)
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
