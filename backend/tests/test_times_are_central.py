"""Every time shown is US Central, 12-hour (Dec 19 phone test). The PC formats times for
people only in sidekick/clock.py, the phone only in Clock.swift. This guard fails when other
code formats a time of day itself, so a new view can't bring back UTC or the 24-hour clock."""

import re
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]

# A time-of-day format in Python: %H, %I or %p in a strftime pattern.
PY_TIME = re.compile(r"strftime\([^)]*%[HIp]")
# A time-of-day format in Swift: a time style, the system's time format, or an h/H pattern.
SWIFT_TIME = re.compile(
    r"style: \.time|timeStyle|time: \.(?:shortened|standard|complete)|"
    r"\.dateTime\.hour|dateFormat = \"[^\"]*[hH]"
)
# The exceptions, each for a reason:
PY_ALLOWED = {
    "clock.py": "the one formatter",
    "live.py": "the time in another place keeps that place's zone",
    "brain_job.py": "text for the model, never shown",
    "promises.py": "text for the model, never shown",
    "chief.py": "text for the model, never shown",
}
SWIFT_ALLOWED = {
    "Clock.swift": "the one formatter",
    "LiveAnswers.swift": "the time in another place keeps that place's zone",
    "GlanceView.swift": "NowClock draws the clock face in Clock.zone",
    "AppHealthReport.swift": "reads Apple's report times, shows none",
}


def offenders(root: Path, suffix: str, pattern: re.Pattern, allowed: dict) -> list[str]:
    found = []
    for path in sorted(root.rglob(f"*{suffix}")):
        if path.name in allowed:
            continue
        for n, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
            if pattern.search(line):
                found.append(f"{path.relative_to(REPO).as_posix()}:{n}: {line.strip()}")
    return found


def test_the_pc_formats_times_only_in_clock():
    bad = offenders(REPO / "backend" / "sidekick", ".py", PY_TIME, PY_ALLOWED)
    assert not bad, "format times with sidekick.clock (Central, 12-hour):\n" + "\n".join(bad)


def test_the_phone_formats_times_only_in_clock():
    bad = [
        line
        for folder in ("Sidekick", "Shared", "SidekickWidget")
        for line in offenders(REPO / "ios" / folder, ".swift", SWIFT_TIME, SWIFT_ALLOWED)
    ]
    assert not bad, "format times with Clock (Central, 12-hour):\n" + "\n".join(bad)


def test_the_guard_finds_what_it_looks_for():
    assert PY_TIME.search('x.strftime("%I:%M %p")') and not PY_TIME.search('strftime("%A")')
    assert SWIFT_TIME.search("Text(item.date, style: .time)")
    assert SWIFT_TIME.search('format.dateFormat = "h:mm a"')
    assert not SWIFT_TIME.search('parse.dateFormat = "yyyy-MM-dd"')
