"""Silent controls mapping, and the audio clip kept by "save that"."""

from __future__ import annotations

import json
from datetime import UTC, datetime, timedelta

import pytest
from fastapi.testclient import TestClient

from sidekick import controls, forget
from sidekick.app import create_app
from sidekick.modes import MODES
from sidekick.pipeline import handle_command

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
    # The only warning on a fresh mapping is the honest one about swipes.
    notes = controls.conflicts(controls.defaults())
    assert len(notes) == 1 and notes[0].startswith("Swipes are on.")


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
    assert "only looked for while the camera is already on" in notes
    assert "may never reach Sidekick" in notes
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


# --- "save that" keeps the clip ------------------------------------------------------------

HEARD = "[0:05] Speaker 1: the dentist moved to Thursday\n[0:09] (sound: door)"


def save_that(api, **files):
    return api.post(
        "/v1/command",
        headers=AUTH,
        data={"transcript": "save that", "buffer": HEARD, "id": "clip-0001"},
        files=files or None,
    )


def test_save_that_stores_the_clip_and_plays_it_back(api, deps, fake):
    reply = save_that(api, clip=("clip.m4a", M4A, "audio/mp4")).json()
    assert reply["speech"] == "Saved."
    assert reply["data"]["audio"] is True and reply["data"]["note"] == HEARD
    row = deps.conn.execute("SELECT audio_path FROM captures WHERE id = 'clip-0001'").fetchone()
    assert row["audio_path"].startswith("audio/") and row["audio_path"].endswith(".m4a")
    assert (deps.settings.data_dir / row["audio_path"]).read_bytes() == M4A
    # Nothing was sent to a model: not the audio, and not even the text.
    assert fake.calls == []

    got = api.get("/v1/captures/clip-0001/audio", headers=AUTH)
    assert got.status_code == 200 and got.content == M4A
    assert api.get("/v1/captures/clip-0001/audio").status_code == 401

    web = TestClient(create_app(deps))
    assert web.get("/media/audio/clip-0001", follow_redirects=False).status_code != 200
    web.post("/login", data={"token": "test-token"})
    assert web.get("/media/audio/clip-0001").content == M4A
    assert "/media/audio/clip-0001" in web.get("/").text


def test_a_clip_with_no_words_is_still_kept(api, deps):
    reply = api.post(
        "/v1/command",
        headers=AUTH,
        data={"transcript": "save that", "id": "clip-0002"},
        files={"clip": ("clip.wav", WAV, "audio/wav")},
    ).json()
    assert reply["data"] == {**reply["data"], "saved": True, "audio": True, "note": ""}
    assert forget.audio_file(deps.conn, deps.settings, "clip-0002").suffix == ".wav"


def test_audio_is_only_kept_for_save_that(api, deps):
    r = api.post(
        "/v1/command",
        headers=AUTH,
        data={"transcript": "add milk to my shopping list", "id": "clip-0003"},
        files={"clip": ("clip.m4a", M4A, "audio/mp4")},
    )
    assert r.status_code == 200
    assert forget.audio_file(deps.conn, deps.settings, "clip-0003") is None
    assert not deps.settings.audio_dir.exists()


def test_things_that_are_not_audio_are_refused(api, deps):
    r = api.post(
        "/v1/command",
        headers=AUTH,
        data={"transcript": "save that", "buffer": HEARD},
        files={"clip": ("clip.m4a", b"MZ this is a program", "audio/mp4")},
    )
    assert r.status_code == 415
    assert deps.conn.execute("SELECT COUNT(*) FROM captures").fetchone()[0] == 0


def test_forget_that_deletes_the_clip(api, deps):
    save_that(api, clip=("clip.m4a", M4A, "audio/mp4"))
    path = forget.audio_file(deps.conn, deps.settings, "clip-0001")
    assert path.is_file()
    handle_command(deps, "forget that")
    assert not path.exists()
    assert deps.conn.execute("SELECT 1 FROM captures WHERE id = 'clip-0001'").fetchone() is None


def test_forget_today_deletes_the_clip(api, deps):
    save_that(api, clip=("clip.m4a", M4A, "audio/mp4"))
    path = forget.audio_file(deps.conn, deps.settings, "clip-0001")
    handle_command(deps, "forget today")
    assert not path.exists()


def test_clips_expire_with_the_photos_but_the_words_stay(api, deps):
    save_that(api, clip=("clip.m4a", M4A, "audio/mp4"))
    path = forget.audio_file(deps.conn, deps.settings, "clip-0001")
    assert forget.run_retention(deps.conn, deps.settings) == 0
    old = (datetime.now(UTC) - timedelta(days=31)).isoformat(timespec="seconds")
    deps.conn.execute("UPDATE captures SET created_at = ? WHERE id = 'clip-0001'", (old,))
    assert forget.run_retention(deps.conn, deps.settings, dry_run=True) == 1
    assert path.is_file()
    assert forget.run_retention(deps.conn, deps.settings) == 1
    assert not path.exists()
    row = deps.conn.execute("SELECT audio_path, display FROM captures").fetchone()
    assert row["audio_path"] is None and "dentist" in row["display"]
