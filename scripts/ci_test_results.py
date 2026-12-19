"""One list of what a CI test run did: failures, hangs, and tests that only passed when run again.

    python scripts/ci_test_results.py group <name> <test.log> [<retry.log>] [--iterations N]
        One test group's rows, tab-separated, on stdout.
    python scripts/ci_test_results.py summary <folder> [--groups a,b,c]
        Every group's rows (the *.tsv files under the folder) as one Markdown list on stdout,
        then the memory measurements (MEMORY| lines in the *.memory files), if any.
    python scripts/ci_test_results.py memory <test.log>
        The MemoryProbeTests lines of one test log ("MEMORY|step|delta MB|total MB").

The logs are xcodebuild's own output, before xcbeautify.
"""

from __future__ import annotations

import re
import sys
from dataclasses import dataclass, field
from pathlib import Path

CASE = re.compile(r"Test Case '-\[(\w+)\.(\w+) (\w+)\]' (passed|failed) \(")
ERROR = re.compile(r"error: -\[(\w+)\.(\w+) (\w+)\] : (.*)")
NAMED = re.compile(r"-\[(\w+)\.(\w+) (\w+)\]")
HANG = "exceeded execution time allowance"


@dataclass
class Seen:
    passed: int = 0
    failed: int = 0
    error: str = ""


@dataclass
class Log:
    tests: dict[str, Seen] = field(default_factory=dict)
    hangs: list[str] = field(default_factory=list)


def read(path: Path) -> Log:
    log = Log()
    if not path.is_file():
        return log
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        if HANG in line:
            named = NAMED.search(line)
            log.hangs.append(
                "/".join(named.groups())
                if named
                else "(the log does not name the test)"
            )
            continue
        case = CASE.search(line)
        if case:
            seen = log.tests.setdefault("/".join(case.groups()[:3]), Seen())
            if case.group(4) == "passed":
                seen.passed += 1
            else:
                seen.failed += 1
            continue
        error = ERROR.search(line)
        if error:
            seen = log.tests.setdefault("/".join(error.groups()[:3]), Seen())
            if not seen.error:
                seen.error = error.group(4).replace("\t", " ").strip()[:300]
    return log


def group_rows(name: str, first: Log, retry: Log, iterations: int) -> list[list[str]]:
    """Rows of: group, result, test, runs, failed runs, what went wrong first."""
    rows = []
    for test in sorted(set(first.hangs)):
        rows.append([name, "hang", test, "", "", "ran past its time allowance"])
    for test, seen in sorted(first.tests.items()):
        runs = seen.passed + seen.failed
        # An error with no "failed" line: the test runner died in the middle of the test.
        broke = seen.failed > 0 or (seen.error and seen.passed == 0)
        if iterations > 1:
            if broke:
                result = "flaky" if seen.passed else "failed"
                rows.append(
                    [
                        name,
                        result,
                        test,
                        str(runs),
                        str(max(seen.failed, 1)),
                        seen.error,
                    ]
                )
            elif runs < iterations:
                rows.append(
                    [
                        name,
                        "short",
                        test,
                        str(runs),
                        "0",
                        f"ran {runs} times, not {iterations}",
                    ]
                )
            continue
        if not broke:
            continue
        again = retry.tests.get(test)
        if again and again.passed and not again.failed:
            rows.append([name, "passed on a second try", test, "2", "1", seen.error])
        else:
            rows.append(
                [
                    name,
                    "failed",
                    test,
                    str(runs + (again.passed + again.failed if again else 0)),
                    "",
                    seen.error,
                ]
            )
    tests = len(first.tests)
    runs = sum(s.passed + s.failed for s in first.tests.values())
    rows.append([name, "total", "", str(runs), str(tests), ""])
    return rows


def summary(folder: Path, groups: list[str]) -> str:
    rows = []
    for path in sorted(folder.rglob("*.tsv")):
        for line in path.read_text(encoding="utf-8").splitlines():
            parts = line.split("\t")
            if len(parts) == 6:
                rows.append(parts)
    # A group whose job died before its first test has a total of zero tests: no results either.
    reported = {row[0] for row in rows if not (row[1] == "total" and row[4] == "0")}
    missing = [g for g in groups if g not in reported]
    problems = [row for row in rows if row[1] != "total"]
    totals = [row for row in rows if row[1] == "total"]
    out = [
        "## Tests: every failure, and every test that only passed when run again",
        "",
    ]
    for group in missing:
        out.append(
            f"- **{group}: no results.** The job did not get as far as its tests."
        )
    for group, result, test, runs, failed, detail in problems:
        count = f" ({failed} of {runs} runs)" if result == "flaky" else ""
        out.append(f"- **{result}**{count}: `{test}` in {group}. {detail}".rstrip())
    if not problems and not missing:
        out.append("None. Every test passed on its first try.")
    out.append("")
    for group, _, _, runs, tests, _ in totals:
        out.append(f"{group}: {tests} tests, {runs} runs.")
    measured = memory_rows(folder)
    if measured:
        out += [
            "",
            "## Memory in the simulator (MemoryProbeTests)",
            "",
            "| Step | Change | Footprint |",
        ]
        out.append("|---|---|---|")
        out += [
            f"| {name} | {delta:+d} MB | {total} MB |"
            for name, delta, total in measured
        ]
    return "\n".join(out) + "\n"


MEMORY = re.compile(r"^MEMORY\|([a-z_]+)\|(-?\d+)\|(-?\d+)\s*$")


def memory_lines(text: str) -> list[str]:
    """The probe's lines, as printed, in order; the first of each step only (a retry prints again)."""
    seen: set[str] = set()
    out = []
    for line in text.splitlines():
        match = MEMORY.match(line.strip())
        if match and match.group(1) not in seen:
            seen.add(match.group(1))
            out.append(line.strip())
    return out


def memory_rows(folder: Path) -> list[tuple[str, int, int]]:
    rows = []
    for path in sorted(folder.rglob("*.memory")):
        for line in memory_lines(path.read_text(encoding="utf-8")):
            match = MEMORY.match(line)
            assert match
            rows.append((match.group(1), int(match.group(2)), int(match.group(3))))
    return rows


def emit(text: str) -> None:
    # Bytes, so a failure message with an unusual character prints whatever the console is.
    sys.stdout.buffer.write(text.encode("utf-8"))


def main(argv: list[str]) -> int:
    def option(name: str, default: str) -> str:
        return argv[argv.index(name) + 1] if name in argv else default

    plain = [
        a
        for i, a in enumerate(argv)
        if not a.startswith("--") and (i == 0 or not argv[i - 1].startswith("--"))
    ]
    if len(plain) >= 3 and plain[0] == "group":
        retry = read(Path(plain[3])) if len(plain) > 3 else Log()
        rows = group_rows(
            plain[1],
            read(Path(plain[2])),
            retry,
            int(option("--iterations", "1") or "1"),
        )
        emit("".join("\t".join(row) + "\n" for row in rows))
        return 0
    if len(plain) >= 2 and plain[0] == "memory":
        path = Path(plain[1])
        text = (
            path.read_text(encoding="utf-8", errors="replace") if path.is_file() else ""
        )
        emit("".join(line + "\n" for line in memory_lines(text)))
        return 0
    if len(plain) >= 2 and plain[0] == "summary":
        wanted = [g for g in option("--groups", "").split(",") if g]
        emit(summary(Path(plain[1]), wanted))
        return 0
    sys.stderr.write(__doc__ or "")
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
