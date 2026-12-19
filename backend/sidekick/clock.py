"""Every time Sidekick shows or says is US Central, 12-hour: "3:13 PM" (Dec 19 phone test).

The one place times are formatted for people: the dashboard, `sidekick report`, the phone's
Brain and Glance views and spoken replies all call these. Times are stored in UTC; a time in
another place ("what time is it in Tokyo") is the one exception and keeps its own zone
(live.time_at). Text for a model, such as "Saved at 2026-12-19 15:13", is not shown to anyone
and keeps its own form.
"""

from __future__ import annotations

from datetime import UTC, datetime
from zoneinfo import ZoneInfo

ZONE = ZoneInfo("America/Chicago")


def at(when: datetime | str) -> datetime:
    """`when` in Central time. A stored ISO time, or a time with no zone, is taken as UTC."""
    moment = datetime.fromisoformat(when) if isinstance(when, str) else when
    if moment.tzinfo is None:
        moment = moment.replace(tzinfo=UTC)
    return moment.astimezone(ZONE)


def short(when: datetime | str) -> str:
    """ "3:13 PM"."""
    return f"{hours(when)} {ampm(when)}"


def hours(when: datetime | str) -> str:
    """ "3:13", for a clock face whose AM or PM is drawn apart."""
    return at(when).strftime("%I:%M").lstrip("0")


def ampm(when: datetime | str) -> str:
    return at(when).strftime("%p")


def dated(when: datetime | str) -> str:
    """ "Dec 19, 3:13 PM"."""
    moment = at(when)
    return f"{moment.strftime('%b')} {moment.day}, {short(moment)}"
