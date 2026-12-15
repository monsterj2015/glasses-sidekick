"""HTTP API for the phone: /v1/command, /v1/controls, /v1/speak, /v1/voices, /v1/logs and more."""

from __future__ import annotations

import base64
import json
import logging
import secrets
from typing import Annotated, Any

from fastapi import Depends, FastAPI, File, Form, Header, HTTPException, UploadFile
from fastapi.responses import FileResponse
from pydantic import BaseModel, Field

from . import __version__, budget, controls, forget
from .db import now_iso
from .pipeline import Deps, handle_command, store_frame
from .voice import Voice, label

log = logging.getLogger("sidekick")

MAX_IMAGE_BYTES = 15 * 1024 * 1024
MAX_IMAGES = 4


class LogEntry(BaseModel):
    ts: str | None = None  # time on the phone
    level: str = "info"
    source: str = "app"  # for example "dat", "audio", "upload"
    event: str
    message: str = ""
    data: dict[str, Any] = Field(default_factory=dict)


class SpeakRequest(BaseModel):
    text: str = Field(min_length=1, max_length=600)
    voice: str | None = None


class LogBatch(BaseModel):
    entries: list[LogEntry] = Field(max_length=500)


def create_app(deps: Deps, speaker: Voice | None = None) -> FastAPI:
    """`speaker` makes reply audio. Without it replies carry text only and the phone speaks them."""
    app = FastAPI(title="Sidekick", version=__version__, docs_url=None, redoc_url=None)

    def require_token(authorization: Annotated[str | None, Header()] = None) -> None:
        expected = deps.settings.bearer_token
        if not expected:
            raise HTTPException(503, "SIDEKICK_BEARER_TOKEN is not set on the backend")
        scheme, _, token = (authorization or "").partition(" ")
        if scheme.lower() != "bearer" or not secrets.compare_digest(
            token.strip().encode(), expected.encode()
        ):
            raise HTTPException(401, "Bad or missing bearer token")

    auth = [Depends(require_token)]

    def audio_for(text: str, name: str | None) -> dict | None:
        """Reply audio as base64 WAV, or None. A speech failure never fails the command."""
        if speaker is None or not text.strip():
            return None
        try:
            wav = speaker.speak(text, name or deps.settings.voice)
        except Exception:
            log.exception("Could not make reply audio")
            return None
        return {"format": "wav", "base64": base64.b64encode(wav).decode("ascii")}

    # Sync endpoints: FastAPI runs them in a thread pool, so a slow Claude call
    # does not block log uploads.
    @app.post("/v1/command", dependencies=auth)
    def command(
        transcript: Annotated[str, Form()] = "",
        id: Annotated[str | None, Form()] = None,
        time: Annotated[str | None, Form()] = None,
        place: Annotated[str | None, Form()] = None,
        lat: Annotated[float | None, Form()] = None,
        lon: Annotated[float | None, Form()] = None,
        voice: Annotated[str | None, Form()] = None,
        audio: Annotated[bool, Form()] = False,
        barcode: Annotated[str | None, Form()] = None,
        buffer: Annotated[str | None, Form(max_length=20000)] = None,
        images: Annotated[list[UploadFile] | None, File()] = None,
        clip: Annotated[UploadFile | None, File()] = None,
    ) -> dict:
        # `clip` is the audio behind "save that". It is stored for that command only, and is
        # never sent on to Claude. (`audio` above is a different thing: "send reply audio back".)
        sound = None
        if clip is not None:
            sound = clip.file.read(forget.MAX_CLIP_BYTES + 1)
            if len(sound) > forget.MAX_CLIP_BYTES:
                raise HTTPException(413, "Audio clip is larger than 8 MB")
            if forget.audio_kind(sound) is None:
                raise HTTPException(415, "The audio clip must be an m4a, wav or caf file")
        uploads = images or []
        if len(uploads) > MAX_IMAGES:
            raise HTTPException(413, f"At most {MAX_IMAGES} images per command")
        blobs = []
        for upload in uploads:
            blob = upload.file.read(MAX_IMAGE_BYTES + 1)
            if len(blob) > MAX_IMAGE_BYTES:
                raise HTTPException(413, "Image is larger than 15 MB")
            blobs.append(blob)
        if not transcript.strip() and not blobs:
            raise HTTPException(422, "Send a transcript, an image or both")
        if len(buffer or "") > 20000:
            raise HTTPException(413, "The transcript of the buffer is too long")
        try:
            reply = handle_command(
                deps,
                transcript,
                blobs,
                when=time,
                place=place,
                lat=lat,
                lon=lon,
                command_id=id,
                barcode=barcode,
                buffer=buffer,
                clip=sound,
            )
        except ValueError as e:
            raise HTTPException(422, str(e)) from e
        body = reply.to_dict()
        # Audio is made per request and never stored.
        body["audio"] = audio_for(reply.speech, voice) if audio else None
        return body

    @app.post("/v1/speak", dependencies=auth)
    def speak(req: SpeakRequest) -> dict:
        """Audio for a fixed phrase such as "On it", which the phone keeps."""
        made = audio_for(req.text, req.voice)
        if made is None:
            raise HTTPException(503, "Reply audio is not set up on the backend")
        return {"audio": made}

    @app.get("/v1/voices", dependencies=auth)
    def voices() -> dict:
        if speaker is None:
            return {"available": False, "default": None, "voices": []}
        names = speaker.voices()
        default = deps.settings.voice if deps.settings.voice in names else names[0]
        return {
            "available": True,
            "default": default,
            "voices": [{"id": n, "label": label(n)} for n in names],
        }

    @app.post("/v1/frames", dependencies=auth)
    def frame(
        image: Annotated[UploadFile, File()],
        labels: Annotated[str, Form()] = "",
        time: Annotated[str | None, Form()] = None,
        place: Annotated[str | None, Form()] = None,
    ) -> dict:
        """A memory-mode frame with the labels the phone gave it. No model is involved."""
        blob = image.file.read(MAX_IMAGE_BYTES + 1)
        if len(blob) > MAX_IMAGE_BYTES:
            raise HTTPException(413, "Image is larger than 15 MB")
        try:
            return store_frame(deps, blob, labels.split(","), time, place)
        except ValueError as e:
            raise HTTPException(422, str(e)) from e

    @app.get("/v1/captures/{capture_id}/image", dependencies=auth)
    def capture_image(capture_id: str) -> FileResponse:
        """The stored photo for a capture, for the phone to show."""
        with deps.lock:
            path = forget.image_file(deps.conn, deps.settings, capture_id)
        if path is None:
            raise HTTPException(404, "No photo is stored for that capture")
        return FileResponse(path, media_type="image/jpeg")

    @app.get("/v1/captures/{capture_id}/audio", dependencies=auth)
    def capture_audio(capture_id: str) -> FileResponse:
        """The clip kept by "save that", for the phone to play back."""
        with deps.lock:
            path = forget.audio_file(deps.conn, deps.settings, capture_id)
        if path is None:
            raise HTTPException(404, "No audio is stored for that capture")
        return FileResponse(path, media_type=forget.AUDIO_TYPES[path.suffix.lstrip(".")])

    # Silent controls: the mapping lives here so the phone and the dashboard edit the same one.
    @app.get("/v1/controls", dependencies=auth)
    def get_controls() -> dict:
        with deps.lock:
            return controls.bundle(deps.conn)

    @app.put("/v1/controls", dependencies=auth)
    def put_controls(mapping: dict[str, Any]) -> dict:
        with deps.lock:
            try:
                controls.save(deps.conn, mapping)
            except controls.ControlsError as e:
                raise HTTPException(422, str(e)) from e
            return controls.bundle(deps.conn)

    @app.post("/v1/controls/reset", dependencies=auth)
    def reset_controls() -> dict:
        with deps.lock:
            controls.reset(deps.conn)
            return controls.bundle(deps.conn)

    @app.post("/v1/logs", dependencies=auth)
    def logs(batch: LogBatch) -> dict:
        received = now_iso()
        with deps.lock:
            deps.conn.executemany(
                "INSERT INTO logs (received_at, ts, level, source, event, message, data_json)"
                " VALUES (?,?,?,?,?,?,?)",
                [
                    (received, e.ts, e.level, e.source, e.event, e.message, json.dumps(e.data))
                    for e in batch.entries
                ],
            )
            deps.conn.commit()
        return {"stored": len(batch.entries)}

    @app.get("/v1/status", dependencies=auth)
    def status() -> dict:
        with deps.lock:
            month = budget.status(deps.conn, deps.settings.monthly_budget_usd)
            today = budget.today_spend(deps.conn)
        return {
            "version": __version__,
            "spend_today_usd": round(today, 4),
            "spend_month_usd": round(month.spent_usd, 4),
            "budget_usd": month.cap_usd,
        }

    from .dashboard import create_dashboard

    app.include_router(create_dashboard(deps))
    return app
