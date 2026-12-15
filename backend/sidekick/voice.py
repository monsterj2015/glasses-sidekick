"""Reply audio, made on this PC with Kokoro (local and free). Nothing is sent anywhere.

Kokoro is optional: without the package or its model files the backend still works and the
phone falls back to its own built-in voice.

Package and model files: https://github.com/thewh1teagle/kokoro-onnx
Voice list: https://huggingface.co/hexgrad/Kokoro-82M/blob/main/VOICES.md
"""

from __future__ import annotations

import io
import sys
import threading
import urllib.request
import wave
from array import array
from pathlib import Path
from typing import Protocol

MODEL_FILES = {
    "kokoro-v1.0.onnx": "https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.1/kokoro-v1.0.onnx",
    "voices-v1.0.bin": "https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.1/voices-v1.0.bin",
}
DEFAULT_VOICE = "af_heart"
# Replies are short. This cap keeps a runaway reply from tying up the PC.
MAX_CHARS = 600

# Voice IDs start with an accent letter and a gender letter, for example "af_heart".
_ACCENTS = {"a": ("US", "en-us"), "b": ("UK", "en-gb")}
_GENDERS = {"f": "female", "m": "male"}


def is_english(voice: str) -> bool:
    return len(voice) > 3 and voice[0] in _ACCENTS and voice[1] in _GENDERS and voice[2] == "_"


def label(voice: str) -> str:
    """ "af_heart" -> "Heart (US, female)"."""
    if not is_english(voice):
        return voice
    return f"{voice[3:].replace('_', ' ').title()} ({_ACCENTS[voice[0]][0]}, {_GENDERS[voice[1]]})"


def to_wav(samples, sample_rate: int) -> bytes:
    """Mono float samples in -1..1 -> 16-bit WAV bytes."""
    if hasattr(samples, "dtype"):
        # Kokoro hands back a numpy array. numpy comes with the optional "voice" extra, so it
        # is only imported when there is an array to convert.
        import numpy as np

        frames = (np.clip(samples, -1.0, 1.0) * 32767).astype("<i2").tobytes()
    else:
        pcm = array("h", (int(max(-1.0, min(1.0, x)) * 32767) for x in samples))
        if sys.byteorder == "big":
            pcm.byteswap()
        frames = pcm.tobytes()
    buf = io.BytesIO()
    with wave.open(buf, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(sample_rate)
        w.writeframes(frames)
    return buf.getvalue()


class Voice(Protocol):
    def voices(self) -> list[str]: ...

    def speak(self, text: str, voice: str | None = None) -> bytes:
        """WAV bytes for `text`."""
        ...


class KokoroVoice:
    def __init__(self, folder: Path, default: str = DEFAULT_VOICE):
        self.folder = folder
        self.default = default
        self._kokoro = None
        self._lock = threading.Lock()

    @staticmethod
    def installed() -> bool:
        try:
            import kokoro_onnx  # noqa: F401
        except ImportError:
            return False
        return True

    def missing_files(self) -> list[str]:
        return [name for name in MODEL_FILES if not (self.folder / name).is_file()]

    def ready(self) -> bool:
        return self.installed() and not self.missing_files()

    def _load(self):
        if self._kokoro is None:
            from kokoro_onnx import Kokoro

            self._kokoro = Kokoro(
                str(self.folder / "kokoro-v1.0.onnx"), str(self.folder / "voices-v1.0.bin")
            )
        return self._kokoro

    def voices(self) -> list[str]:
        with self._lock:
            return sorted(v for v in self._load().get_voices() if is_english(v))

    def pick(self, voice: str | None) -> str:
        """The asked-for voice if it exists, else the default."""
        known = self.voices()
        for choice in (voice, self.default, DEFAULT_VOICE):
            if choice in known:
                return choice
        return known[0]

    def speak(self, text: str, voice: str | None = None) -> bytes:
        name = self.pick(voice)
        # One at a time: the model is not built for parallel calls, and replies are short.
        with self._lock:
            samples, rate = self._load().create(
                text[:MAX_CHARS], voice=name, speed=1.0, lang=_ACCENTS[name[0]][1]
            )
        return to_wav(samples, rate)


class FakeVoice:
    """A tenth of a second of silence. For tests and `serve --fake`."""

    def __init__(self) -> None:
        self.spoken: list[tuple[str, str | None]] = []

    def voices(self) -> list[str]:
        return ["af_heart", "am_michael", "bf_emma"]

    def speak(self, text: str, voice: str | None = None) -> bytes:
        self.spoken.append((text, voice))
        buf = io.BytesIO()
        with wave.open(buf, "wb") as w:
            w.setnchannels(1)
            w.setsampwidth(2)
            w.setframerate(24000)
            w.writeframes(b"\x00\x00" * 2400)
        return buf.getvalue()


def download_models(folder: Path, report=print) -> None:
    """Fetch Kokoro's model files (about 340 MB) into `folder`. Skips files already there."""
    folder.mkdir(parents=True, exist_ok=True)
    for name, url in MODEL_FILES.items():
        target = folder / name
        if target.is_file():
            report(f"{name}: already there")
            continue
        report(f"{name}: downloading...")
        part = target.with_suffix(target.suffix + ".part")
        urllib.request.urlretrieve(url, part)  # noqa: S310 - fixed https URL above
        part.replace(target)
        report(f"{name}: {target.stat().st_size / 1e6:.0f} MB")
