"""Live information: what kind of question it is, and the free sources for it.

The ladder, cheapest first (SPEC section 3, "Live answers"):

1. The clock: the time and date here. No network, no cost.
2. Open-Meteo: weather, forecasts and the time somewhere else. Free and needs no key.
   https://open-meteo.com/en/docs and https://open-meteo.com/en/docs/geocoding-api
3. Claude's web search tool, for everything else. That step is in modes/live.py.

Nothing here stores a location. Coordinates are rounded to a tenth of a degree, about the
size of a city, before they are used in a request.
"""

from __future__ import annotations

import http.client
import json
import re
import urllib.parse
import urllib.request
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta

from . import clock as central

TIME, WEATHER, WEB = "time", "weather", "web"

GEOCODE_URL = "https://geocoding-api.open-meteo.com/v1/search"
FORECAST_URL = "https://api.open-meteo.com/v1/forecast"
SOURCE = "Open-Meteo"
FETCH_TIMEOUT_SECONDS = 6

TIME_WORDS = (
    r"\bwhat time is it\b|\bwhat(?:'s| is) the (?:time|date)\b|\bwhat day is it\b|"
    r"\bwhat(?:'s| is) today'?s date\b|\btime (?:is it )?in [a-z]|\bcurrent time\b"
)
WEATHER_WORDS = (
    r"\bweather\b|\bforecast\b|\btemperature\b|\b(?:rain|snow)(?:ing|y)?\b|\bumbrella\b|"
    r"\bhow (?:hot|cold|warm|windy|humid)\b|\bhumidity\b|\bsunny\b|\bwind(?:y| speed)\b|"
    r"\bdegrees outside\b|\bneed a (?:coat|jacket)\b"
)
# Questions whose answer changes from day to day and is not weather or the clock.
WEB_WORDS = (
    r"\bnews\b|\bheadlines?\b|\bscores?\b|\bwho (?:won|is winning|'s winning)\b|"
    r"\b(?:opening|closing|business|store) hours\b|"
    r"\b(?:is|are) .{1,40}\bopen (?:now|today|right now)\b|"
    r"\bwhat time does .{1,40}\b(?:open|close)\b|\bnear (?:me|here)\b|\bnearby\b|\bnearest\b|"
    r"\b(?:stock|share) price\b|\bstock quote\b|\bmarket (?:quote|close|open)\b|"
    r"\b(?:trading at|exchange rate)\b|\bprice of\b|"
    r"\bhow (?:is|are) (?:the )?(?:markets?|nasdaq|dow|s&p|bitcoin|ethereum)\b|"
    r"\blatest (?:news|scores?|prices?|updates?|version|episode|results?|on)\b|"
    r"\b(?:happening|going on) (?:today|now|tonight|this week)\b|"
    r"\bwho is the current\b|\bwhen is the next\b|\blook (?:it )?up\b|"
    r"\bsearch (?:the web|online)\b"
)
# Questions where figures are given but no view on what to do with them.
MARKET_WORDS = (
    r"\bstocks?\b|\bshares?\b|\bmarkets?\b|\bnasdaq\b|\bdow\b|\bs&p\b|\bfutures\b|\bbitcoin\b|"
    r"\bcrypto\b|\bethereum\b|\bexchange rate\b|\bprice of\b|\btrading at\b|\bquote\b|\betf\b"
)
# The question is about where the wearer is, so it needs their location.
HERE_WORDS = r"\bnear (?:me|here)\b|\bnearby\b|\bnearest\b|\baround here\b|\bclose to me\b"

PLACE = re.compile(
    r"\b(?:in|for|at)\s+(?!the\s+(?:morning|afternoon|evening|next)\b)"
    r"(?P<place>[A-Za-z][A-Za-z .,'-]{1,60}?)"
    r"(?:\s+(?:today|tomorrow|tonight|right now|now|on \w+|like|"
    r"this (?:week|weekend|morning|afternoon|evening)))*\s*[?.!]*$",
    re.IGNORECASE,
)
NOT_PLACES = {"celsius", "fahrenheit", "degrees", "here", "my area", "my city", "town"}
# "the forecast for tomorrow", "will it rain in an hour", "a jacket for work": what follows
# "in", "for" or "at" is often a time or an everyday spot, not somewhere to look up.
LEADING_WORDS = {"the", "this", "a", "an", "next", "later", "my"}
NOT_PLACE_WORDS = {
    "today", "tomorrow", "tonight", "now", "later", "morning", "afternoon", "evening", "night",
    "weekend", "week", "month", "hour", "hours", "minute", "minutes", "day", "days", "bit",
    "while", "moment", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday",
    "sunday", "work", "home", "school", "lunch", "dinner", "breakfast", "few", "couple", "rest",
    "sure", "real", "me", "us",
}  # fmt: skip


def is_place(words: str) -> bool:
    """False for a time or an everyday spot standing where a place name could ("tomorrow",
    "an hour", "the weekend", "work"). The phone has the same rule."""
    rest = [w for w in re.findall(r"[a-z']+", words.lower())]
    while rest and rest[0] in LEADING_WORDS:
        rest.pop(0)
    return bool(rest) and rest[0] not in NOT_PLACE_WORDS


def kind(transcript: str) -> str | None:
    """Which live source a question needs, by keyword. None if no rule says it is live."""
    if re.search(WEATHER_WORDS, transcript, re.IGNORECASE):
        return WEATHER
    if re.search(TIME_WORDS, transcript, re.IGNORECASE):
        return TIME
    if re.search(WEB_WORDS, transcript, re.IGNORECASE):
        return WEB
    return None


def is_market(transcript: str) -> bool:
    return re.search(MARKET_WORDS, transcript, re.IGNORECASE) is not None


def place_in(transcript: str) -> str | None:
    """The place named at the end of a question: "weather in Austin tomorrow" -> "Austin"."""
    found = PLACE.search(transcript.strip())
    if not found:
        return None
    place = found.group("place").strip(" .,'-")
    return place if place and place.lower() not in NOT_PLACES and is_place(place) else None


def needs_location(transcript: str) -> bool:
    """True if the question can only be answered with where the wearer is. The phone uses the
    same rule to decide whether to send a location at all."""
    what = kind(transcript)
    if what == WEATHER:
        return place_in(transcript) is None
    return re.search(HERE_WORDS, transcript, re.IGNORECASE) is not None


def rounded(value: float | None) -> float | None:
    """A coordinate to a tenth of a degree: about 11 km, the size of a city."""
    return None if value is None else round(float(value), 1)


def fetch_json(url: str, params: dict) -> dict:
    """GET a JSON document. Tests replace this, so they never touch the network."""
    full = url + "?" + urllib.parse.urlencode(params)
    request = urllib.request.Request(full, headers={"User-Agent": "sidekick-backend"})
    with urllib.request.urlopen(request, timeout=FETCH_TIMEOUT_SECONDS) as response:  # noqa: S310
        data = json.loads(response.read().decode("utf-8"))
    if not isinstance(data, dict):
        raise ValueError("The service did not send a JSON object")
    return data


# What can go wrong fetching: no network, a cut-off reply, or a reply that is not what we asked for.
FETCH_ERRORS = (OSError, ValueError, http.client.HTTPException)


REAL_FETCH = fetch_json


class LiveError(Exception):
    """A free source could not answer. The message is safe to say out loud."""


@dataclass(frozen=True)
class Spot:
    name: str  # "Austin, Texas" or "where you are"
    lat: float
    lon: float


def find_place(name: str) -> Spot:
    try:
        data = fetch_json(
            GEOCODE_URL, {"name": name, "count": 1, "language": "en", "format": "json"}
        )
    except FETCH_ERRORS as e:
        raise LiveError("I couldn't reach the weather service.") from e
    results = data.get("results") or []
    if not results:
        raise LiveError(f"I couldn't find a place called {name}.")
    top = results[0]
    # The names come from a web service: letters, spaces and a few marks only, and not long.
    parts = [str(top.get("name") or name), str(top.get("admin1") or top.get("country") or "")]
    # "Tokyo, Tokyo" is said once.
    label = ", ".join(dict.fromkeys(clean(p) for p in parts if clean(p)))
    try:
        return Spot(label or name, float(top["latitude"]), float(top["longitude"]))
    except (KeyError, TypeError, ValueError) as e:
        raise LiveError(f"I couldn't find a place called {name}.") from e


def clean(text: str) -> str:
    return re.sub(r"[^\w .'-]", "", text)[:40].strip()


def spot_for(transcript: str, lat: float | None, lon: float | None) -> Spot:
    named = place_in(transcript)
    if named:
        return find_place(named)
    if lat is None or lon is None:
        raise LiveError("Tell me the place, or allow location for Sidekick on the phone.")
    return Spot("where you are", rounded(lat), rounded(lon))


# WMO weather codes, as Open-Meteo reports them.
SKY = {
    0: "clear", 1: "mostly clear", 2: "partly cloudy", 3: "overcast", 45: "foggy", 48: "foggy",
    51: "light drizzle", 53: "drizzle", 55: "heavy drizzle", 56: "freezing drizzle",
    57: "freezing drizzle", 61: "light rain", 63: "rain", 65: "heavy rain", 66: "freezing rain",
    67: "freezing rain", 71: "light snow", 73: "snow", 75: "heavy snow", 77: "snow grains",
    80: "light showers", 81: "showers", 82: "heavy showers", 85: "snow showers",
    86: "heavy snow showers", 95: "thunderstorms", 96: "thunderstorms with hail",
    99: "thunderstorms with hail",
}  # fmt: skip


def sky(code) -> str:
    try:
        return SKY.get(int(code), "mixed conditions")
    except (TypeError, ValueError):
        return "mixed conditions"


def forecast(spot: Spot, metric: bool = False) -> dict:
    params = {
        "latitude": spot.lat,
        "longitude": spot.lon,
        "current": "temperature_2m,apparent_temperature,weather_code,wind_speed_10m",
        "daily": "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max",
        "timezone": "auto",
        "forecast_days": 4,
    }
    if not metric:
        params |= {"temperature_unit": "fahrenheit", "wind_speed_unit": "mph"}
    try:
        return fetch_json(FORECAST_URL, params)
    except FETCH_ERRORS as e:
        raise LiveError("I couldn't reach the weather service.") from e


def _num(value) -> int | None:
    try:
        return round(float(value))
    except (TypeError, ValueError):
        return None


def day(daily: dict, index: int) -> dict | None:
    """One day of the forecast as numbers and a word for the sky, or None if it is missing."""
    try:
        high, low = (
            _num(daily["temperature_2m_max"][index]),
            _num(daily["temperature_2m_min"][index]),
        )
        words = sky(daily["weather_code"][index])
        rain = _num((daily.get("precipitation_probability_max") or [None] * 9)[index])
    except (KeyError, IndexError, TypeError):
        return None
    if high is None or low is None:
        return None
    return {"sky": words, "high": high, "low": low, "rain": rain}


def wet(words: str) -> str:
    return "snow" if "snow" in words else "rain"


def day_line(name: str, d: dict) -> str:
    line = f"{name}: {d['sky']}, high {d['high']}, low {d['low']}"
    return line + (f", {d['rain']}% chance of {wet(d['sky'])}" if d["rain"] is not None else "")


def weather_reply(transcript: str, spot: Spot, data: dict, metric: bool = False) -> tuple[str, str]:
    """(speech, display) from an Open-Meteo forecast. Only numbers and weather codes are read
    from the service; none of its text is repeated."""
    current, daily = data.get("current") or {}, data.get("daily") or {}
    unit = "Celsius" if metric else "Fahrenheit"
    wind_unit = "km/h" if metric else "mph"
    where = _where(spot.name)
    days = [(name, day(daily, i)) for i, name in enumerate(("Today", "Tomorrow", "The day after"))]
    days = [(name, d) for name, d in days if d]
    by_name = dict(days)
    temp = _num(current.get("temperature_2m"))
    if re.search(r"\btomorrow\b", transcript, re.IGNORECASE) and "Tomorrow" in by_name:
        d = by_name["Tomorrow"]
        speech = (
            f"According to {SOURCE}, tomorrow {where} will be {d['sky']}, "
            f"with a high of {d['high']} and a low of {d['low']}."
        )
        if d["rain"] is not None and d["rain"] >= 30:
            speech += f" There's a {d['rain']}% chance of {wet(d['sky'])}."
    elif temp is not None:
        now_sky = sky(current.get("weather_code"))
        speech = f"According to {SOURCE}, it's {temp} degrees and {now_sky} {where}."
        feels = _num(current.get("apparent_temperature"))
        if "Today" in by_name:
            d = by_name["Today"]
            speech += f" Today's high is {d['high']} and the low is {d['low']}."
        elif feels is not None:
            speech += f" It feels like {feels}."
    else:
        raise LiveError("The weather service gave me nothing I could use.")
    lines = [f"Weather {where} ({unit})", ""]
    if temp is not None:
        wind = _num(current.get("wind_speed_10m"))
        now = f"Now: {temp} degrees, {sky(current.get('weather_code'))}"
        lines.append(now + (f", wind {wind} {wind_unit}" if wind is not None else ""))
    lines += [day_line(name, d) for name, d in days]
    lines += ["", f"Source: {SOURCE}", "https://open-meteo.com/"]
    return speech, "\n".join(lines)


def _where(name: str) -> str:
    return name if name == "where you are" else f"in {name}"


def local_time(now: datetime | None = None) -> tuple[str, str]:
    """The time and date here: Central time, like every time shown."""
    now = central.at(now or datetime.now(UTC))
    said = f"It's {clock(now)} on {now.strftime('%A, %B')} {now.day}."
    return said, said


def clock(moment: datetime) -> str:
    """ "3:13 PM" in `moment`'s own zone: "what time is it in Tokyo" is Tokyo's time, the one
    exception to Central time everywhere (sidekick.clock)."""
    return moment.strftime("%I:%M %p").lstrip("0")


def time_at(spot: Spot, now: datetime | None = None) -> tuple[str, str]:
    """The time somewhere else, from the place's offset from UTC as Open-Meteo gives it. (This
    PC may have no time zone database of its own: Windows ships none for Python.)"""
    try:
        data = fetch_json(
            FORECAST_URL,
            {
                "latitude": spot.lat,
                "longitude": spot.lon,
                "current": "temperature_2m",
                "timezone": "auto",
            },
        )
        offset = int(data["utc_offset_seconds"])
    except (*FETCH_ERRORS, KeyError, TypeError) as e:
        raise LiveError("I couldn't look up the time there.") from e
    if abs(offset) > 16 * 3600:
        raise LiveError("I couldn't look up the time there.")
    there = (now or datetime.now(UTC)).astimezone(UTC) + timedelta(seconds=offset)
    said = f"It's {clock(there)} in {spot.name}, on {there.strftime('%A, %B')} {there.day}."
    return said, f"{said}\n\nTime zone from {SOURCE}."
