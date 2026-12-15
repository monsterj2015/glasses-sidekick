"""Silent controls: which input does what (SPEC section 3).

The mapping lives here on the backend, so it can be edited from the phone or the dashboard and
changed without a new app build. The phone downloads it, and recognises the inputs itself.

Every input has two bindings: one for when Sidekick is idle and one for when it is waiting on an
answer. The list of actions is built from the mode registry, so a new mode shows up by itself.
"""

from __future__ import annotations

import json
import sqlite3
from typing import Any

from .db import now_iso
from .modes import MODES

KEY = "controls"
VERSION = 1
CONTEXTS = ("idle", "answering")

# What Meta's docs say each input is on Ray-Ban Meta Gen 2 (DAT 1.1, checked 2026-12-15).
#   exposed:      the docs describe it reaching an app
#   indirect:     the app never gets the input itself, only a side effect of it
#   phone:        made by the phone, not the glasses
EXPOSED, INDIRECT, PHONE = "exposed", "indirect", "phone"

INPUTS: list[dict[str, str]] = [
    # Hand signs, read by Apple Vision on the phone from the glasses' camera frames.
    {"id": "finger_1", "group": "Hand signs", "title": "One finger up", "via": PHONE},
    {"id": "finger_2", "group": "Hand signs", "title": "Two fingers", "via": PHONE},
    {"id": "finger_3", "group": "Hand signs", "title": "Three fingers", "via": PHONE},
    {"id": "finger_4", "group": "Hand signs", "title": "Four fingers", "via": PHONE},
    {"id": "open_palm", "group": "Hand signs", "title": "Open palm (five fingers)", "via": PHONE},
    {"id": "thumbs_up", "group": "Hand signs", "title": "Thumbs up", "via": PHONE},
    {"id": "thumbs_down", "group": "Hand signs", "title": "Thumbs down", "via": PHONE},
    {
        "id": "point",
        "group": "Hand signs",
        "title": "Pointing at something",
        "via": PHONE,
        "note": "Told apart from one finger up by direction: up is a count, sideways or away "
        "is pointing. Expect these two to be confused sometimes.",
    },
    {"id": "frame", "group": "Hand signs", "title": "Two-hand frame", "via": PHONE},
    {
        "id": "lens_cover",
        "group": "Hand signs",
        "title": "Hand over the lens",
        "via": PHONE,
        "note": "Seen as a dark frame, so it only works while the camera is running.",
    },
    # Capture button, through DAT Inputs (experimental).
    {"id": "capture_short", "group": "Capture button", "title": "Short press", "via": EXPOSED},
    {"id": "capture_double", "group": "Capture button", "title": "Double press", "via": EXPOSED},
    {
        "id": "capture_hold",
        "group": "Capture button",
        "title": "Press and hold",
        "via": EXPOSED,
        "note": "The glasses report a hold once, when the button is let go. Push-to-talk "
        "therefore starts listening on that report and stops when you stop speaking.",
    },
    # Touchpad.
    {
        "id": "touch_tap",
        "group": "Touchpad",
        "title": "Single tap",
        "via": INDIRECT,
        "note": "The glasses keep this for themselves: it pauses their session with Sidekick, "
        "and a second tap resumes it. Sidekick only sees the pause.",
    },
    {"id": "touch_double", "group": "Touchpad", "title": "Double tap", "via": EXPOSED},
    # Head, through DAT Motion (experimental).
    {"id": "nod", "group": "Head", "title": "Nod", "via": EXPOSED},
    {"id": "shake", "group": "Head", "title": "Head shake", "via": EXPOSED},
    # The glasses themselves.
    {"id": "donned", "group": "Glasses", "title": "Glasses put on", "via": EXPOSED},
    # The iPhone.
    {"id": "action_button", "group": "iPhone", "title": "Action Button", "via": PHONE},
]
INPUT_IDS = [i["id"] for i in INPUTS]

# Actions that are not a mode. `photo` says whether the phone takes a picture first.
BUILT_INS: list[dict[str, Any]] = [
    {"id": "none", "title": "Nothing"},
    {"id": "stop", "title": "Stop talking"},
    {"id": "repeat", "title": "Say the last reply again"},
    {"id": "pause_resume", "title": "Pause or resume listening"},
    {"id": "privacy_pause", "title": "Privacy pause (microphone and camera off)"},
    {"id": "save_that", "title": "Save that"},
    {"id": "volume_up", "title": "Sidekick's voice louder"},
    {"id": "volume_down", "title": "Sidekick's voice quieter"},
    {"id": "hq_photo", "title": "High-quality photo to memory"},
    {"id": "gesture_window", "title": "Open the gesture window"},
    {"id": "push_to_talk", "title": "Push to talk"},
    {"id": "point_ask", "title": "Ask about what I'm pointing at"},
    {"id": "brief", "title": "Spoken brief: what did I miss"},
    {"id": "yes", "title": "Yes"},
    {"id": "no", "title": "No / cancel"},
    *[{"id": f"option_{n}", "title": f"Pick option {n}"} for n in range(1, 6)],
    {"id": "say", "title": "Custom spoken command…"},
]

# What a gesture "says" for each mode, and whether a photo goes with it. A mode that is not
# listed here still appears, using its first example phrase.
MODE_COMMANDS: dict[str, tuple[str, bool]] = {
    "ask": ("What is this?", True),
    "receipt": ("log this receipt", True),
    "inventory": ("inventory this", True),
    "plant": ("check my plant", True),
    "pet": ("check on my pet", True),
    "compare": ("is this a good price?", True),
    "find": ("remember this is here", True),
    "brain": ("what did I miss?", False),
    "glance": ("show me my shopping list", False),
    "games": ("let's play trivia", False),
}
# Handled by a built-in above, or pointless as a gesture.
HIDDEN_MODES = {"note", "forget"}


def actions() -> list[dict[str, Any]]:
    """Every action a gesture can be given: the built-ins, then one per mode."""
    out = [dict(a) for a in BUILT_INS]
    for name, mode in MODES.items():
        if name in HIDDEN_MODES:
            continue
        text, photo = MODE_COMMANDS.get(name, (mode.examples[0], True))
        title = f"{name.capitalize()}: “{text}”"
        out.append({"id": f"mode:{name}", "title": title, "say": text, "photo": photo})
    return out


def _bind(action: str = "none", on: bool = True, text: str = "", photo: bool = False) -> dict:
    return {"on": on and action != "none", "action": action, "text": text, "photo": photo}


def defaults() -> dict[str, Any]:
    idle = {
        "finger_1": _bind("mode:ask"),
        "finger_2": _bind("save_that"),
        "finger_3": _bind("push_to_talk"),
        "finger_4": _bind("mode:receipt"),
        "open_palm": _bind("stop"),
        "thumbs_up": _bind("volume_up"),
        "thumbs_down": _bind("volume_down"),
        "point": _bind("point_ask"),
        "frame": _bind("hq_photo"),
        "lens_cover": _bind("privacy_pause"),
        "capture_short": _bind("gesture_window"),
        "capture_double": _bind("save_that"),
        "capture_hold": _bind("push_to_talk"),
        "touch_tap": _bind("stop"),
        "touch_double": _bind("repeat"),
        "shake": _bind("stop"),
        "donned": _bind("brief"),
        "action_button": _bind("push_to_talk"),
    }
    answering = {
        "finger_1": _bind("option_1"),
        "finger_2": _bind("option_2"),
        "finger_3": _bind("option_3"),
        "finger_4": _bind("option_4"),
        "open_palm": _bind("option_5"),
        "thumbs_up": _bind("yes"),
        "thumbs_down": _bind("no"),
        "nod": _bind("yes"),
        "shake": _bind("no"),
        "lens_cover": _bind("privacy_pause"),
        "capture_short": _bind("gesture_window"),
        "capture_double": _bind("save_that"),
        "capture_hold": _bind("push_to_talk"),
        "touch_tap": _bind("stop"),
        "touch_double": _bind("repeat"),
        "action_button": _bind("push_to_talk"),
    }
    return {
        "version": VERSION,
        "updated_at": None,
        # How long a hand sign must be held, and how long the gesture window stays open.
        "hold_seconds": 0.5,
        "window_seconds": 5.0,
        # The put-on brief is spoken at most once in this many hours.
        "brief_hours": 4.0,
        # Silent mode: replies are buzzed on the phone (1 = yes or done, 2 = no or error).
        "silent_mode": False,
        "bindings": {
            i: {"idle": idle.get(i, _bind()), "answering": answering.get(i, _bind())}
            for i in INPUT_IDS
        },
    }


class ControlsError(ValueError):
    pass


def _number(doc: dict, key: str, low: float, high: float, fallback: float) -> float:
    try:
        value = float(doc.get(key, fallback))
    except (TypeError, ValueError):
        raise ControlsError(f"{key} must be a number") from None
    if not low <= value <= high:
        raise ControlsError(f"{key} must be between {low:g} and {high:g}")
    return round(value, 2)


def clean(doc: Any) -> dict[str, Any]:
    """Check a mapping sent by the phone or the dashboard and return a tidy copy.

    Inputs that are missing keep their defaults, so an older app cannot wipe newer inputs.
    """
    if not isinstance(doc, dict):
        raise ControlsError("The mapping must be an object")
    base = defaults()
    known = {a["id"] for a in actions()}
    out = {
        "version": VERSION,
        "updated_at": None,
        "hold_seconds": _number(doc, "hold_seconds", 0.2, 3, base["hold_seconds"]),
        "window_seconds": _number(doc, "window_seconds", 2, 30, base["window_seconds"]),
        "brief_hours": _number(doc, "brief_hours", 0.25, 48, base["brief_hours"]),
        "silent_mode": bool(doc.get("silent_mode", False)),
        "bindings": base["bindings"],
    }
    sent = doc.get("bindings", {})
    if not isinstance(sent, dict):
        raise ControlsError("bindings must be an object")
    for input_id, contexts in sent.items():
        if input_id not in out["bindings"] or not isinstance(contexts, dict):
            continue  # an input this version does not know
        for context in CONTEXTS:
            binding = contexts.get(context)
            if not isinstance(binding, dict):
                continue
            action = str(binding.get("action", "none"))
            if action not in known:
                raise ControlsError(f"Unknown action {action!r} for {input_id}")
            text = str(binding.get("text") or "").strip()[:200]
            if action == "say" and not text and binding.get("on"):
                raise ControlsError(f"{input_id}: type the command for a custom spoken command")
            out["bindings"][input_id][context] = _bind(
                action, bool(binding.get("on", False)), text if action == "say" else "",
                bool(binding.get("photo", False)) if action == "say" else False,
            )  # fmt: skip
    return out


def conflicts(doc: dict[str, Any]) -> list[str]:
    """Plain-language warnings about bindings that get in each other's way."""
    titles = {i["id"]: i["title"] for i in INPUTS}
    notes: list[str] = []
    b = doc["bindings"]

    def on(input_id: str, context: str) -> bool:
        return bool(b[input_id][context]["on"])

    for context in CONTEXTS:
        label = "idle" if context == "idle" else "answering a question"
        hands = [i["id"] for i in INPUTS if i["group"] == "Hand signs" and on(i["id"], context)]
        opens_window = any(
            b[i][context]["on"] and b[i][context]["action"] == "gesture_window" for i in INPUT_IDS
        )
        if hands and not opens_window:
            notes.append(
                f"While {label}: hand signs are on, but nothing opens the gesture window, so "
                "they can never be seen."
            )
        if on("finger_1", context) and on("point", context):
            notes.append(
                f"While {label}: “{titles['finger_1']}” and “{titles['point']}” are both on. "
                "They look alike and will sometimes be mistaken for each other."
            )
        if on("touch_tap", context) and b["touch_tap"][context]["action"] != "stop":
            notes.append(
                f"While {label}: a single tap also pauses the glasses' session, whatever it is "
                "set to here. Anything other than “Stop talking” will be awkward."
            )
        if on("nod", context) and context == "idle":
            notes.append(
                "While idle: a nod is on. Nodding in conversation will set it off; it is safer "
                "left for answering a question."
            )
    if doc["hold_seconds"] >= doc["window_seconds"]:
        notes.append("The hold time is as long as the gesture window, so no sign can finish.")
    return notes


def load(conn: sqlite3.Connection) -> dict[str, Any]:
    row = conn.execute("SELECT value_json FROM settings_kv WHERE key = ?", (KEY,)).fetchone()
    if row is None:
        return defaults()
    try:
        # Stored mappings are re-checked, so one saved by an older version picks up new inputs.
        saved = json.loads(row["value_json"])
        doc = clean(saved)
        doc["updated_at"] = saved.get("updated_at")
        return doc
    except (ControlsError, json.JSONDecodeError):
        return defaults()


def save(conn: sqlite3.Connection, doc: Any) -> dict[str, Any]:
    tidy = clean(doc)
    tidy["updated_at"] = now_iso()
    conn.execute(
        "INSERT INTO settings_kv (key, value_json, updated_at) VALUES (?,?,?)"
        " ON CONFLICT(key) DO UPDATE SET value_json = excluded.value_json,"
        " updated_at = excluded.updated_at",
        (KEY, json.dumps(tidy), tidy["updated_at"]),
    )
    conn.commit()
    return tidy


def reset(conn: sqlite3.Connection) -> dict[str, Any]:
    conn.execute("DELETE FROM settings_kv WHERE key = ?", (KEY,))
    conn.commit()
    return defaults()


def bundle(conn: sqlite3.Connection) -> dict[str, Any]:
    """Everything an editor needs in one reply."""
    doc = load(conn)
    return {
        "inputs": INPUTS,
        "actions": actions(),
        "contexts": list(CONTEXTS),
        "mapping": doc,
        "defaults": defaults(),
        "conflicts": conflicts(doc),
    }


def stats(conn: sqlite3.Connection, days: int = 30) -> dict[str, Any]:
    """How often each input fired, and how often it was undone straight away.

    The phone logs every recognised input. An input is counted as a likely false trigger when
    the wearer stops or cancels within five seconds of it. This is only meaningful with real
    use; nothing here can be measured on a simulator.
    """
    from datetime import UTC, datetime, timedelta

    since = (datetime.now(UTC) - timedelta(days=days)).isoformat(timespec="seconds")
    rows = conn.execute(
        "SELECT ts, event, message, data_json FROM logs WHERE source = 'controls'"
        " AND event IN ('input', 'undone') AND ts >= ? ORDER BY ts",
        (since,),
    ).fetchall()
    fired: dict[str, int] = {}
    undone: dict[str, int] = {}
    for row in rows:
        name = row["message"]
        bucket = fired if row["event"] == "input" else undone
        bucket[name] = bucket.get(name, 0) + 1
    total, wrong = sum(fired.values()), sum(undone.values())
    return {
        "days": days,
        "inputs": {
            name: {"fired": n, "undone": undone.get(name, 0)} for name, n in sorted(fired.items())
        },
        "fired": total,
        "undone": wrong,
        "false_trigger_rate": round(wrong / total, 3) if total else None,
    }
