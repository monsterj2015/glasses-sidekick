"""Runner minutes CI used, for a round's cost line (Round B.3, Part B).

    python scripts/ci_minutes.py --since 2026-12-19       # every run on work and main since then
    python scripts/ci_minutes.py 50473084734 50471169175  # these runs only

Runner minutes are the sum of each job's own time, which is what GitHub counts (the repo is
public, so they cost nothing, but they are the round's real wait).
"""

from __future__ import annotations

import json
import os
import subprocess
import sys
from datetime import datetime

GH = os.environ.get("GH", "gh")


def _time(text: str | None) -> datetime | None:
    if not text or text.startswith("0001"):
        return None
    return datetime.fromisoformat(text)


def job_minutes(jobs: list[dict]) -> float:
    total = 0.0
    for job in jobs:
        start, end = _time(job.get("startedAt")), _time(job.get("completedAt"))
        if start and end and end > start:
            total += (end - start).total_seconds() / 60
    return total


def _gh(*args: str) -> str:
    return subprocess.run(
        [GH, *args], check=True, capture_output=True, text=True
    ).stdout


def main(argv: list[str]) -> int:
    if argv[:1] == ["--since"] and len(argv) == 2:
        ids = []
        for branch in ("work", "main"):
            rows = json.loads(
                _gh(
                    "run",
                    "list",
                    "--branch",
                    branch,
                    "--created",
                    f">={argv[1]}",
                    "--limit",
                    "200",
                    "--json",
                    "databaseId",
                )
            )
            ids += [str(r["databaseId"]) for r in rows]
    elif argv and all(a.isdigit() for a in argv):
        ids = argv
    else:
        print(__doc__)
        return 2
    total = 0.0
    for run_id in ids:
        run = json.loads(
            _gh("run", "view", run_id, "--json", "workflowName,conclusion,jobs")
        )
        minutes = job_minutes(run["jobs"])
        total += minutes
        print(
            f"{run_id}  {run['workflowName']:<10} {run['conclusion'] or 'running':<10} {minutes:6.1f} min"
        )
    print(f"{len(ids)} runs, {total:.0f} runner minutes")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
