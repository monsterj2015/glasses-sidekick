"""Mark the build Collan phone-tested, and keep its .ipa as the fallback (Round B.3, Part B).

    python scripts/tested.py <ios run id>

Tags the run's commit `tested-<run id>` and pushes the tag (a tag starts no workflow), then
puts that run's unsigned .ipa in builds/known-good/ (gitignored), replacing the one before, so
the last tested build is always at hand, for Dec 25 above all.
"""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
KEEP = ROOT / "builds" / "known-good"
ARTIFACT = "Sidekick-unsigned-ipa"
GH = os.environ.get("GH", "gh")


def tag_name(run_id: str) -> str:
    if not run_id.isdigit():
        raise SystemExit(f"not a run id: {run_id}")
    return f"tested-{run_id}"


def _run(*args: str) -> str:
    return subprocess.run(
        args, cwd=ROOT, check=True, capture_output=True, text=True
    ).stdout


def main(argv: list[str]) -> int:
    if len(argv) != 1:
        print(__doc__)
        return 2
    run_id = argv[0]
    tag = tag_name(run_id)
    run = json.loads(
        _run(GH, "run", "view", run_id, "--json", "headSha,conclusion,workflowName")
    )
    if run["workflowName"] != "ios" or run["conclusion"] != "success":
        print(
            f"run {run_id} is {run['workflowName']}, {run['conclusion']}: only a green ios run is tagged"
        )
        return 1
    # The .ipa first: GitHub keeps it for three days, and without it there is nothing to keep.
    fresh = KEEP.with_name("known-good.new")
    shutil.rmtree(fresh, ignore_errors=True)
    try:
        _run(GH, "run", "download", run_id, "--name", ARTIFACT, "--dir", str(fresh))
    except subprocess.CalledProcessError as error:
        print(
            f"could not download run {run_id}'s .ipa (GitHub keeps it 3 days): {error.stderr}"
        )
        print(f"nothing changed; {KEEP} still holds the previous fallback")
        return 1
    note = f"ios run {run_id}, commit {run['headSha']}, tag {tag}\n"
    (fresh / "RUN.txt").write_text(note, encoding="utf-8")
    # Swap by renaming, so a failure (a file held open on Windows) leaves the old one whole.
    old = KEEP.with_name("known-good.old")
    shutil.rmtree(old, ignore_errors=True)
    if KEEP.exists():
        KEEP.rename(old)
    fresh.rename(KEEP)
    shutil.rmtree(old, ignore_errors=True)
    # The tag last, once the fallback is in place.
    _run("git", "tag", "-f", tag, run["headSha"])
    _run("git", "push", "-f", "origin", f"refs/tags/{tag}")
    print(f"tagged {tag} at {run['headSha'][:7]}; .ipa in {KEEP}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
