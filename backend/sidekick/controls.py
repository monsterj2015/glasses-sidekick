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
VERSION = 2
CONTEXTS = ("idle", "answering")

# What Meta's docs say each input is on Ray-Ban Meta Gen 2 (DAT 1.1, checked 2026-12-15).
#   exposed:      the docs describe it reaching an app
#   unverified:   the docs list it, but the glasses also use it themselves, so it may not arrive
#   phone:        made by the phone, not the glasses
#
# Deliberately not here (docs/DAT_NOTES.md section 9):
#   - a hand over the lens: that also covers the capture LED, which Meta's rules forbid;
#   - a single tap and a tap-and-hold on the touchpad: the glasses keep both for themselves
#     (pause and stop the session) and never send them to an app.
EXPOSED, UNVERIFIED, PHONE = "exposed", "unverified", "phone"

SWIPE_NOTE = (
    "Meta's docs list swipes, but on Ray-Ban Meta a swipe also changes the glasses' own volume "
    "and may never reach Sidekick. Untested until tried on real glasses."
)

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
    # Touchpad, through DAT Inputs. A single tap and a tap-and-hold belong to the glasses.
    {"id": "touch_double", "group": "Touchpad", "title": "Double tap", "via": EXPOSED},
    *[
        {
            "id": f"swipe_{way}",
            "group": "Touchpad",
            "title": f"Swipe {way}",
            "via": UNVERIFIED,
            "note": SWIPE_NOTE,
        }
        for way in ("up", "down", "left", "right")
    ],
    # Head, through DAT Motion (experimental).
    {"id": "nod", "group": "Head", "title": "Nod", "via": EXPOSED},
    {"id": "shake", "group": "Head", "title": "Head shake", "via": EXPOSED},
    # The glasses themselves.
    {"id": "donned", "group": "Glasses", "title": "Glasses put on", "via": EXPOSED},
    # The iPhone.
    {"id": "action_button", "group": "iPhone", "title": "Action Button", "via": PHONE},
]
INPUT_IDS = [i["id"] for i in INPUTS]

# Actions that are not a mode. `photo` says whether the phone takes a picture first. `short`
# is what a picker shows once chosen, so it fits on one line beside another (Round B.3 Part C);
# the menu lists the full title.
BUILT_INS: list[dict[str, Any]] = [
    {"id": "none", "title": "Nothing", "short": "Nothing"},
    {"id": "stop", "title": "Stop talking", "short": "Stop"},
    {"id": "repeat", "title": "Say the last reply again", "short": "Repeat"},
    {"id": "pause_resume", "title": "Pause or resume listening", "short": "Pause/resume"},
    {
        "id": "privacy_pause",
        "title": "Privacy pause (microphone and camera off)",
        "short": "Privacy pause",
    },
    {"id": "save_that", "title": "Save that", "short": "Save that"},
    {"id": "volume_up", "title": "Sidekick's voice louder", "short": "Louder"},
    {"id": "volume_down", "title": "Sidekick's voice quieter", "short": "Quieter"},
    {"id": "hq_photo", "title": "High-quality photo to memory", "short": "Keep a photo"},
    {"id": "push_to_talk", "title": "Push to talk", "short": "Push to talk"},
    # Starts or ends "camera on": the camera runs so hand signs can be read. The wearer
    # starts it; Sidekick never does. Off unless the app's "Camera on" switch is on.
    {"id": "camera_toggle", "title": "Camera on or off (for hand signs)", "short": "Camera on/off"},
    {"id": "point_ask", "title": "Ask about what I'm pointing at", "short": "Ask about it"},
    {"id": "brief", "title": "Spoken brief: what did I miss", "short": "Brief"},
    {"id": "yes", "title": "Yes", "short": "Yes"},
    {"id": "no", "title": "No / cancel", "short": "No"},
    *[
        {"id": f"option_{n}", "title": f"Pick option {n}", "short": f"Option {n}"}
        for n in range(1, 6)
    ],
    {"id": "say", "title": "Custom spoken command…", "short": "Custom"},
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
HIDDEN_MODES = {
    "note",
    "forget",
    "rules",
    "spend",
    "translate",
    "deep",
    "promise",
    "trigger",
    "review",
}
# Actions that no longer exist. A saved mapping that still uses one keeps everything else.
REMOVED_ACTIONS = {"gesture_window"}


def actions() -> list[dict[str, Any]]:
    """Every action a gesture can be given: the built-ins, then one per mode."""
    out = [dict(a) for a in BUILT_INS]
    for name, mode in MODES.items():
        if name in HIDDEN_MODES:
            continue
        text, photo = MODE_COMMANDS.get(name, (mode.examples[0], True))
        title = f"{name.capitalize()}: “{text}”"
        short = name.capitalize()
        out.append(
            {"id": f"mode:{name}", "title": title, "short": short, "say": text, "photo": photo}
        )
    return out


def _bind(action: str = "none", on: bool = True, text: str = "", photo: bool = False) -> dict:
    return {"on": on and action != "none", "action": action, "text": text, "photo": photo}


def defaults() -> dict[str, Any]:
    # The actions that matter most sit on inputs the glasses are known to deliver: the capture
    # button, a double tap, a nod and a shake. Swipes get the extras, in case they never arrive.
    # Hand signs are seen while the camera is on: during a photo, or for as long as the
    # wearer keeps "camera on" running. The defaults stay modest; any action can be assigned.
    shared = {
        "open_palm": _bind("stop"),
        "thumbs_up": _bind("volume_up"),
        "thumbs_down": _bind("volume_down"),
        "capture_double": _bind("save_that"),
        "capture_hold": _bind("push_to_talk"),
        "touch_double": _bind("stop"),
        "swipe_up": _bind("volume_up"),
        "swipe_down": _bind("volume_down"),
        "swipe_left": _bind("privacy_pause"),
        "swipe_right": _bind("repeat"),
        "action_button": _bind("push_to_talk"),
    }
    idle = {
        **shared,
        "capture_short": _bind("mode:ask"),
        "shake": _bind("stop"),
        "donned": _bind("brief"),
    }
    answering = {**shared, "nod": _bind("yes"), "shake": _bind("no")}
    return {
        "version": VERSION,
        "updated_at": None,
        # How long a hand sign must be held before it counts.
        "hold_seconds": 0.5,
        # The put-on brief is spoken at most once in this many hours.
        "brief_hours": 4.0,
        # "Camera on" switches itself off after this long with no sign recognised.
        "camera_seconds": 30.0,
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
        "brief_hours": _number(doc, "brief_hours", 0.25, 48, base["brief_hours"]),
        "camera_seconds": _number(doc, "camera_seconds", 10, 120, base["camera_seconds"]),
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
            if action in REMOVED_ACTIONS:
                action = "none"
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
        starts = [titles[i] for i in hands if b[i][context]["action"] not in QUICK_ACTIONS]
        if starts:
            notes.append(
                f"While {label}: {_listed(starts)} would start a new command. That works "
                "while “camera on” is running. During an ordinary photo a command is already "
                "running, so a sign that starts another one is ignored then."
            )
        if on("finger_1", context) and on("point", context):
            notes.append(
                f"While {label}: “{titles['finger_1']}” and “{titles['point']}” are both on. "
                "They look alike and will sometimes be mistaken for each other."
            )
        if on("nod", context) and context == "idle":
            notes.append(
                "While idle: a nod is on. Nodding in conversation will set it off; it is safer "
                "left for answering a question."
            )
    # Swipes being untested is said once, on the inputs themselves (their note, and the app's
    # "Untested" chip), not again here (Round B.3 Part C).
    return notes


# Actions that finish at once and so make sense for a hand sign seen during a photo.
QUICK_ACTIONS = {"none", "stop", "repeat", "pause_resume", "privacy_pause", "volume_up",
                 "volume_down"}  # fmt: skip


def _listed(names: list[str]) -> str:
    quoted = [f"“{n}”" for n in names]
    return quoted[0] if len(quoted) == 1 else ", ".join(quoted[:-1]) + " and " + quoted[-1]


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
