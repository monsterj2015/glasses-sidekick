"""Move main up to the work branch, only when CI is green for it (Round B.3, Part B).

    python scripts/promote.py            # checks, then fast-forwards main to work and pushes it
    python scripts/promote.py --check    # checks only

Every commit goes to `work`, where CI runs. Main only ever moves to a `work` commit that is
green, and only by a fast-forward, so main (and the build sideloaded from it) is always green
and never needs a second 30-minute run. Green means:
- backend.yml passed on the commit itself (it runs on every push), and
- ios.yml passed on that commit, or on an earlier `work` commit with no change since to a
  file that starts ios.yml (its `paths:` list), because a push that changes none of those
  does not start it.
"""

from __future__ import annotations

import json
import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BRANCH = "work"
GH = os.environ.get("GH", "gh")


def ios_paths(workflow: str) -> list[str]:
    """The push `paths:` list of ios.yml, read as plain lines."""
    lines = workflow.splitlines()
    out: list[str] = []
    inside = False
    for line in lines:
        stripped = line.strip()
        if stripped == "paths:":
            inside = True
            continue
        if inside:
            if stripped.startswith("#") or not stripped:
                continue
            match = re.match(r'^-\s*"?([^"]+)"?$', stripped)
            if not match:
                break
            out.append(match.group(1))
    return out


def starts_ios(path: str, patterns: list[str]) -> bool:
    for pattern in patterns:
        if pattern.endswith("/**"):
            if path.startswith(pattern[:-2]):
                return True
        elif path == pattern:
            return True
    return False


def decide(
    head: str,
    backend: list[dict],
    ios: list[dict],
    changed_since: callable,
    is_ancestor: callable,
    patterns: list[str],
) -> tuple[bool, str]:
    """Whether `head` may become main, and why. Runs are gh's JSON rows, newest first."""
    mine = [r for r in backend if r["headSha"] == head]
    if not mine:
        return False, "no backend run for this commit yet"
    if mine[0]["status"] != "completed":
        return False, "the backend run is still going"
    if mine[0]["conclusion"] != "success":
        return False, f"the backend run ended {mine[0]['conclusion']}"
    for run in ios:
        # A run started by hand can skip the tests (release_channel) or run only some of them
        # (iterations/only), and still end "success": only a push run counts.
        if run.get("event", "push") != "push":
            continue
        sha = run["headSha"]
        if sha != head and not is_ancestor(sha, head):
            continue
        touched = (
            [p for p in changed_since(sha) if starts_ios(p, patterns)]
            if sha != head
            else []
        )
        if touched:
            return (
                False,
                f"the newest iOS run ({run['databaseId']}) is older than a change to {touched[0]}",
            )
        if run["status"] != "completed":
            return False, f"iOS run {run['databaseId']} is still going"
        if run["conclusion"] != "success":
            return False, f"iOS run {run['databaseId']} ended {run['conclusion']}"
        return True, f"backend green; iOS run {run['databaseId']} green"
    return False, "no iOS run on this branch yet"


def _run(*args: str) -> str:
    return subprocess.run(
        args, cwd=ROOT, check=True, capture_output=True, text=True
    ).stdout


def _runs(workflow: str) -> list[dict]:
    fields = "databaseId,headSha,status,conclusion,event"
    out = _run(
        GH,
        "run",
        "list",
        "--branch",
        BRANCH,
        "--workflow",
        workflow,
        "--json",
        fields,
        "--limit",
        "40",
    )
    return json.loads(out)


def main(argv: list[str]) -> int:
    _run("git", "fetch", "-q", "origin")
    head = _run("git", "rev-parse", f"origin/{BRANCH}").strip()
    # The paths list as it is in the commit being promoted, not in this working tree.
    patterns = ios_paths(_run("git", "show", f"{head}:.github/workflows/ios.yml"))

    def changed_since(sha: str) -> list[str]:
        out = _run("git", "diff", "--name-only", "--no-renames", "-z", sha, head)
        return [p for p in out.split("\0") if p]

    def is_ancestor(sha: str, of: str) -> bool:
        return (
            subprocess.run(
                ["git", "merge-base", "--is-ancestor", sha, of], cwd=ROOT, check=False
            ).returncode
            == 0
        )

    ok, why = decide(
        head,
        _runs("backend.yml"),
        _runs("ios.yml"),
        changed_since,
        is_ancestor,
        patterns,
    )
    print(f"{BRANCH} {head[:7]}: {why}")
    if not ok:
        return 1
    if not is_ancestor("origin/main", head):
        print("main is not behind work: refusing anything but a fast-forward")
        return 1
    if "--check" in argv:
        return 0
    _run("git", "push", "origin", f"{head}:refs/heads/main")
    print(f"main is now {head[:7]}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
