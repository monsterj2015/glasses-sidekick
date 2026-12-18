"""Reply audio. FakeVoice stands in for Kokoro, so nothing is downloaded or synthesized."""

from __future__ import annotations

import base64
import io
import struct
import wave

import pytest
from fastapi.testclient import TestClient

from sidekick.app import create_app
from sidekick.fake_claude import FakeBackend, demo_responder
from sidekick.voice import FakeVoice, KokoroVoice, is_english, label, to_wav

AUTH = {"Authorization": "Bearer test-token"}


@pytest.fixture
def fake() -> FakeBackend:
    return FakeBackend(responder=demo_responder)


@pytest.fixture
def speaker() -> FakeVoice:
    return FakeVoice()


@pytest.fixture
def client(deps, speaker) -> TestClient:
    return TestClient(create_app(deps, speaker))


def wav_seconds(b64: str) -> float:
    with wave.open(io.BytesIO(base64.b64decode(b64))) as w:
        return w.getnframes() / w.getframerate()


def test_command_returns_audio_of_the_speech_when_asked(client, speaker):
    r = client.post(
        "/v1/command",
        headers=AUTH,
        data={"transcript": "what is this", "audio": "true", "voice": "bf_emma"},
    )
    assert r.status_code == 200
    body = r.json()
    assert body["audio"]["format"] == "wav"
    assert wav_seconds(body["audio"]["base64"]) > 0
    assert speaker.spoken == [(body["speech"], "bf_emma")]


def test_command_without_the_audio_flag_has_no_audio(client, speaker):
    r = client.post("/v1/command", headers=AUTH, data={"transcript": "what is this"})
    assert r.json()["audio"] is None
    assert speaker.spoken == []


def test_default_voice_comes_from_settings(client, speaker, deps):
    client.post(
        "/v1/command", headers=AUTH, data={"transcript": "hello there friend", "audio": "true"}
    )
    assert speaker.spoken[0][1] == deps.settings.voice


def test_no_speaker_means_text_only(deps):
    client = TestClient(create_app(deps))
    r = client.post(
        "/v1/command", headers=AUTH, data={"transcript": "hello there friend", "audio": "true"}
    )
    assert r.status_code == 200 and r.json()["audio"] is None
    assert client.get("/v1/voices", headers=AUTH).json() == {
        "available": False,
        "default": None,
        "voices": [],
    }
    assert client.post("/v1/speak", headers=AUTH, json={"text": "On it"}).status_code == 503


def test_a_speech_failure_does_not_fail_the_command(deps):
    class Broken(FakeVoice):
        def speak(self, text, voice=None):
            raise RuntimeError("model crashed")

    r = TestClient(create_app(deps, Broken())).post(
        "/v1/command", headers=AUTH, data={"transcript": "hello there friend", "audio": "true"}
    )
    assert r.status_code == 200
    assert r.json()["speech"] and r.json()["audio"] is None


def test_speak_and_voices(client):
    r = client.post("/v1/speak", headers=AUTH, json={"text": "On it", "voice": "am_michael"})
    assert r.status_code == 200 and r.json()["audio"]["format"] == "wav"
    voices = client.get("/v1/voices", headers=AUTH).json()
    assert voices["available"] and voices["default"] == "af_heart"
    assert {"id": "am_michael", "label": "Michael (US, male)"} in voices["voices"]


def test_speech_endpoints_need_the_token(client):
    assert client.get("/v1/voices").status_code == 401
    assert client.post("/v1/speak", json={"text": "hi"}).status_code == 401


def test_voice_names():
    assert label("af_heart") == "Heart (US, female)"
    assert label("bm_george") == "George (UK, male)"
    assert is_english("af_heart") and not is_english("jf_alpha") and not is_english("zz")


def test_to_wav_clips_and_keeps_length():
    wav = to_wav([0.0, 2.0, -2.0, 0.5], 24000)
    with wave.open(io.BytesIO(wav)) as w:
        assert (w.getnchannels(), w.getsampwidth(), w.getframerate(), w.getnframes()) == (
            1,
            2,
            24000,
            4,
        )
        assert w.readframes(4) == struct.pack("<4h", 0, 32767, -32767, 16383)


def test_kokoro_reports_missing_model_files(tmp_path):
    assert KokoroVoice(tmp_path).missing_files() == ["kokoro-v1.0.onnx", "voices-v1.0.bin"]
    assert not KokoroVoice(tmp_path).ready()
