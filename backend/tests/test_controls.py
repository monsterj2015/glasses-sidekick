"""Silent controls mapping, and "save that", which keeps words and never audio."""

from __future__ import annotations

import json
from datetime import UTC, datetime, timedelta

import pytest
from fastapi.testclient import TestClient

from sidekick import controls
from sidekick.app import create_app
from sidekick.modes import MODES

AUTH = {"Authorization": "Bearer test-token"}
# Just enough bytes to be recognised as each container. Never played.
M4A = b"\x00\x00\x00\x1cftypM4A " + b"\x00" * 64
WAV = b"RIFF\x24\x00\x00\x00WAVEfmt " + b"\x00" * 32


@pytest.fixture
def api(deps) -> TestClient:
    return TestClient(create_app(deps))


# --- the mapping ---------------------------------------------------------------------------


def test_defaults_are_what_was_asked_for():
    b = controls.defaults()["bindings"]
    idle = {k: v["idle"]["action"] for k, v in b.items()}
    # The capture button, a double tap and the head: inputs the glasses are known to deliver.
    assert idle["capture_short"] == "mode:ask"
    assert idle["capture_double"] == "save_that"
    assert idle["capture_hold"] == "push_to_talk"
    assert idle["touch_double"] == "stop"
    assert idle["shake"] == "stop"
    assert idle["donned"] == "brief"
    # Swipes may never arrive, so they only carry extras.
    assert (idle["swipe_up"], idle["swipe_down"]) == ("volume_up", "volume_down")
    assert (idle["swipe_left"], idle["swipe_right"]) == ("privacy_pause", "repeat")
    # Hand signs are seen only during a photo, so by default they only do quick things.
    assert idle["open_palm"] == "stop"
    assert (idle["thumbs_up"], idle["thumbs_down"]) == ("volume_up", "volume_down")
    assert all(idle[s] == "none" for s in ("finger_1", "finger_2", "point", "frame"))
    answering = {k: v["answering"]["action"] for k, v in b.items()}
    assert (answering["nod"], answering["shake"]) == ("yes", "no")
    assert answering["touch_double"] == "stop"
    # A nod means nothing while idle, so nodding along in conversation does nothing.
    assert b["nod"]["idle"]["on"] is False
    # A fresh mapping has nothing to warn about. Swipes being untested is said on the swipes
    # themselves, not repeated as a warning (Round B.3 Part C).
    assert controls.conflicts(controls.defaults()) == []
    assert all(
        i["note"] == controls.SWIPE_NOTE for i in controls.INPUTS if i["id"].startswith("swipe_")
    )


def test_nothing_is_bound_to_what_the_glasses_keep_or_forbid():
    """No hand over the lens (it covers the capture LED), no single tap, no tap-and-hold, and
    no gesture window that switches the camera on just to look for a sign."""
    ids = {i["id"] for i in controls.INPUTS}
    assert not ids & {"lens_cover", "touch_tap", "touch_hold"}
    assert "gesture_window" not in {a["id"] for a in controls.actions()}
    assert "window_seconds" not in controls.defaults()
    assert {"swipe_up", "swipe_down", "swipe_left", "swipe_right"} <= ids
    assert all(i["via"] == "unverified" for i in controls.INPUTS if i["id"].startswith("swipe_"))


def test_a_mapping_saved_by_the_old_version_keeps_what_still_exists(deps):
    old = controls.defaults()
    old["window_seconds"] = 5.0
    old["hold_seconds"] = 0.9
    gone = {"on": True, "action": "gesture_window", "text": "", "photo": False}
    old["bindings"]["capture_short"]["idle"] = gone
    old["bindings"]["touch_tap"] = {"idle": gone, "answering": gone}
    old["bindings"]["lens_cover"] = {"idle": gone, "answering": gone}
    old["bindings"]["capture_double"]["idle"]["action"] = "repeat"
    deps.conn.execute(
        "INSERT INTO settings_kv (key, value_json, updated_at) VALUES ('controls', ?, 'x')",
        (json.dumps(old),),
    )
    doc = controls.load(deps.conn)
    assert doc["hold_seconds"] == 0.9, "the rest of the saved mapping survives"
    assert doc["bindings"]["capture_double"]["idle"]["action"] == "repeat"
    assert doc["bindings"]["capture_short"]["idle"] == controls._bind()
    assert "touch_tap" not in doc["bindings"] and "lens_cover" not in doc["bindings"]
    assert "window_seconds" not in doc


def test_every_mode_is_offered_as_an_action_without_being_listed_by_hand():
    ids = {a["id"] for a in controls.actions()}
    for name in MODES:
        if name not in controls.HIDDEN_MODES:
            assert f"mode:{name}" in ids
    for a in controls.actions():
        if a["id"].startswith("mode:"):
            assert a["say"], "a mode action carries the words the phone sends"


def test_every_default_action_exists():
    ids = {a["id"] for a in controls.actions()}
    for input_id, contexts in controls.defaults()["bindings"].items():
        for context in controls.CONTEXTS:
            assert contexts[context]["action"] in ids, (input_id, context)


def test_phone_reads_edits_and_resets_the_mapping(api):
    assert api.get("/v1/controls").status_code == 401
    got = api.get("/v1/controls", headers=AUTH).json()
    assert got["mapping"]["updated_at"] is None
    assert {i["id"] for i in got["inputs"]} == set(got["mapping"]["bindings"])

    doc = got["mapping"]
    doc["hold_seconds"] = 0.8
    doc["bindings"]["finger_3"]["idle"] = {
        "on": True,
        "action": "say",
        "text": "add milk to my shopping list",
        "photo": False,
    }
    doc["bindings"]["thumbs_up"]["idle"]["on"] = False
    saved = api.put("/v1/controls", headers=AUTH, json=doc).json()["mapping"]
    assert saved["updated_at"]
    assert saved["hold_seconds"] == 0.8
    assert saved["bindings"]["finger_3"]["idle"]["text"] == "add milk to my shopping list"
    assert saved["bindings"]["thumbs_up"]["idle"]["on"] is False
    # It is stored, not just echoed.
    assert api.get("/v1/controls", headers=AUTH).json()["mapping"] == saved

    back = api.post("/v1/controls/reset", headers=AUTH).json()["mapping"]
    assert back == controls.defaults()


def test_bad_mappings_are_refused_and_nothing_changes(api):
    doc = controls.defaults()
    doc["bindings"]["nod"]["idle"] = {"on": True, "action": "launch_rocket"}
    assert api.put("/v1/controls", headers=AUTH, json=doc).status_code == 422
    doc = controls.defaults()
    doc["hold_seconds"] = 99
    assert api.put("/v1/controls", headers=AUTH, json=doc).status_code == 422
    doc = controls.defaults()
    doc["bindings"]["nod"]["idle"] = {"on": True, "action": "say", "text": "  "}
    assert api.put("/v1/controls", headers=AUTH, json=doc).status_code == 422
    assert api.get("/v1/controls", headers=AUTH).json()["mapping"] == controls.defaults()


def test_an_older_app_cannot_wipe_inputs_it_does_not_know(deps):
    partial = {"bindings": {"nod": {"idle": {"on": True, "action": "yes"}}, "made_up": {}}}
    saved = controls.save(deps.conn, partial)
    assert saved["bindings"]["nod"]["idle"] == {
        "on": True, "action": "yes", "text": "", "photo": False,
    }  # fmt: skip
    assert saved["bindings"]["capture_double"] == controls.defaults()["bindings"]["capture_double"]
    assert "made_up" not in saved["bindings"]


def test_conflicts_are_explained():
    doc = controls.defaults()
    doc["bindings"]["finger_4"]["idle"] = {
        "on": True,
        "action": "mode:receipt",
        "text": "",
        "photo": 0,
    }
    doc["bindings"]["nod"]["idle"] = {"on": True, "action": "yes", "text": "", "photo": False}
    notes = " ".join(controls.conflicts(controls.clean(doc)))
    assert "“Four fingers” would start a new command" in notes
    assert "That works while “camera on” is running" in notes
    # Untested swipes are said on the swipes themselves, not here (Round B.3 Part C).
    assert "may never reach Sidekick" not in notes
    assert "Nodding in conversation" in notes
    quiet = controls.defaults()
    for swipe in ("swipe_up", "swipe_down", "swipe_left", "swipe_right"):
        for context in controls.CONTEXTS:
            quiet["bindings"][swipe][context] = controls._bind()
    assert controls.conflicts(quiet) == []


def test_false_trigger_rate_comes_from_the_phones_log(api, deps):
    assert controls.stats(deps.conn)["false_trigger_rate"] is None
    now = datetime.now(UTC)

    def entry(event, name, seconds):
        ts = (now + timedelta(seconds=seconds)).isoformat(timespec="seconds")
        return {"ts": ts, "source": "controls", "event": event, "message": name}

    entries = [entry("input", "finger_1", 0), entry("input", "finger_1", 60)]
    entries += [entry("undone", "finger_1", 62), entry("input", "nod", 90)]
    entries += [entry("input", "capture_double", 120)]
    assert api.post("/v1/logs", headers=AUTH, json={"entries": entries}).status_code == 200
    stats = controls.stats(deps.conn)
    assert (stats["fired"], stats["undone"], stats["false_trigger_rate"]) == (4, 1, 0.25)
    assert stats["inputs"]["finger_1"] == {"fired": 2, "undone": 1}


def test_dashboard_edits_the_same_mapping(deps):
    web = TestClient(create_app(deps))
    assert web.get("/controls", follow_redirects=False).status_code in (303, 401)
    web.post("/login", data={"token": "test-token"})
    page = web.get("/controls")
    assert page.status_code == 200
    assert "Two-hand frame" in page.text and "Answering a question" in page.text
    assert "http://" not in page.text and "https://" not in page.text

    form = {"hold_seconds": "1.0", "brief_hours": "4", "silent_mode": "on"}
    for input_id, contexts in controls.defaults()["bindings"].items():
        for context, b in contexts.items():
            form[f"action.{input_id}.{context}"] = b["action"]
            if b["on"]:
                form[f"on.{input_id}.{context}"] = "on"
    form["action.touch_double.idle"] = "mode:brain"
    assert web.post("/controls", data=form, follow_redirects=False).status_code == 303
    got = web.get("/v1/controls", headers=AUTH).json()["mapping"]
    assert got["hold_seconds"] == 1.0 and got["silent_mode"] is True
    assert got["bindings"]["touch_double"]["idle"]["action"] == "mode:brain"
    assert got["bindings"]["capture_double"]["idle"]["action"] == "save_that"

    form["hold_seconds"] = "50"
    bad = web.post("/controls", data=form)
    assert bad.status_code == 422 and "Not saved" in bad.text

    assert web.post("/controls", data={"reset": "1"}, follow_redirects=False).status_code == 303
    assert web.get("/v1/controls", headers=AUTH).json()["mapping"] == controls.defaults()


# --- "save that" keeps the words and never the audio --------------------------------------

HEARD = "[0:05] Speaker 1: the dentist moved to Thursday\n[0:09] (sound: door)"
M4A = b"\x00\x00\x00\x18ftypM4A \x00\x00\x00\x00" + b"\x01" * 64


def test_save_that_keeps_the_transcript_and_calls_no_model(api, deps, fake):
    reply = api.post(
        "/v1/command",
        headers=AUTH,
        data={"transcript": "save that", "buffer": HEARD, "id": "note-0001"},
    ).json()
    assert reply["speech"] == "Saved." and "dentist" in reply["display"]
    assert "audio" not in reply["data"]
    assert fake.calls == []


def test_an_audio_file_sent_with_save_that_is_not_kept_anywhere(api, deps):
    """An old build of the app, or anything else, may still attach a clip. It is ignored."""
    sent = api.post(
        "/v1/command",
        headers=AUTH,
        data={"transcript": "save that", "buffer": HEARD, "id": "note-0002"},
        files={"clip": ("clip.m4a", M4A, "audio/mp4")},
    )
    assert sent.status_code == 200 and sent.json()["speech"] == "Saved."
    kept = [f for f in deps.settings.data_dir.rglob("*") if f.is_file() and M4A in f.read_bytes()]
    assert kept == []
    assert not (deps.settings.data_dir / "audio").exists()
    columns = {r["name"] for r in deps.conn.execute("PRAGMA table_info(captures)")}
    assert "audio_path" not in columns


def test_a_clip_with_no_words_saves_nothing(api, deps):
    sent = api.post(
        "/v1/command",
        headers=AUTH,
        data={"transcript": "save that", "id": "note-0003"},
        files={"clip": ("clip.m4a", M4A, "audio/mp4")},
    ).json()
    assert sent["data"]["saved"] is False and sent["speech"] == "I didn't catch anything to save."


def test_there_is_no_way_to_fetch_audio(api, deps):
    web = api
    assert web.get("/v1/captures/note-0001/audio", headers=AUTH).status_code == 404
    assert web.get("/media/audio/note-0001", follow_redirects=False).status_code == 404


def test_a_database_from_the_clip_days_loses_its_clips_and_the_column(tmp_path):
    import sqlite3

    from sidekick import db

    path = tmp_path / "sidekick.db"
    db.connect(path).close()
    old = sqlite3.connect(path)
    old.execute("ALTER TABLE captures ADD COLUMN audio_path TEXT")
    old.execute(
        "INSERT INTO captures"
        " (id, created_at, mode, transcript, speech, display, data_json, audio_path)"
        " VALUES ('c1', '2026-12-15T10:00:00+00:00', 'note', 'save that', 'Saved.', 'x', '{}',"
        " 'audio/2026/12/c1.m4a')"
    )
    old.commit()
    old.close()
    clip = tmp_path / "audio" / "2026" / "12" / "c1.m4a"
    clip.parent.mkdir(parents=True)
    clip.write_bytes(M4A)
    stranger = tmp_path / "keep.txt"
    stranger.write_text("not a clip")

    conn = db.connect(path)
    assert "audio_path" not in {r["name"] for r in conn.execute("PRAGMA table_info(captures)")}
    assert conn.execute("SELECT id FROM captures").fetchone()["id"] == "c1"
    assert not clip.exists() and not (tmp_path / "audio").exists()
    assert stranger.exists()


# --- "camera on": a camera the wearer starts, so hand signs can be read -----------------------


def test_camera_on_is_an_action_any_input_can_be_given(api):
    assert "camera_toggle" in {a["id"] for a in controls.actions()}
    doc = controls.defaults()
    # It changes nothing until someone assigns it: a short press still asks "what is this".
    assert doc["bindings"]["capture_short"]["idle"]["action"] == "mode:ask"
    assert not [
        i for i, c in doc["bindings"].items() for b in c.values() if b["action"] == "camera_toggle"
    ]
    for input_id in ("capture_short", "action_button"):
        doc["bindings"][input_id]["idle"] = {"on": True, "action": "camera_toggle"}
    saved = api.put("/v1/controls", headers=AUTH, json=doc).json()["mapping"]
    assert saved["bindings"]["capture_short"]["idle"]["action"] == "camera_toggle"
    assert saved["bindings"]["action_button"]["idle"]["on"] is True


def test_camera_on_switches_itself_off_after_30_seconds_by_default(api):
    assert controls.defaults()["camera_seconds"] == 30
    doc = controls.defaults()
    doc["camera_seconds"] = 90
    assert api.put("/v1/controls", headers=AUTH, json=doc).json()["mapping"]["camera_seconds"] == 90
    for bad in (5, 121, "long"):
        doc["camera_seconds"] = bad
        assert api.put("/v1/controls", headers=AUTH, json=doc).status_code == 422
    assert api.get("/v1/controls", headers=AUTH).json()["mapping"]["camera_seconds"] == 90


def test_a_mapping_saved_before_camera_on_existed_gets_the_default(deps):
    old = controls.defaults()
    del old["camera_seconds"]
    old["updated_at"] = "2026-12-01T00:00:00+00:00"
    deps.conn.execute(
        "INSERT INTO settings_kv (key, value_json, updated_at) VALUES (?,?,?)",
        (controls.KEY, json.dumps(old), old["updated_at"]),
    )
    deps.conn.commit()
    assert controls.load(deps.conn)["camera_seconds"] == 30


def test_a_sign_that_starts_a_command_is_no_longer_called_useless():
    doc = controls.defaults()
    doc["bindings"]["finger_2"]["idle"] = {
        "on": True,
        "action": "mode:ask",
        "text": "",
        "photo": False,
    }
    notes = " ".join(controls.conflicts(controls.clean(doc)))
    assert "camera on" in notes
    assert "only looked for while the camera is already on for a photo" not in notes


def test_every_action_has_a_short_name_that_fits_a_picker():
    """Round B.3 Part C, item 7: the pickers' "Stop talking" and "Sidekick's voice louder"
    wrapped to two lines. Each action has a short name for the picker's label."""
    for action in controls.actions():
        assert action["short"] and len(action["short"]) <= 14, action
    shorts = {a["id"]: a["short"] for a in controls.actions()}
    assert (shorts["stop"], shorts["volume_up"], shorts["volume_down"], shorts["none"]) == (
        "Stop",
        "Louder",
        "Quieter",
        "Nothing",
    )
