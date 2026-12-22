"""HTTP API for the phone: /v1/command, /v1/controls, /v1/speak, /v1/voices, /v1/logs and more."""

from __future__ import annotations

import base64
import json
import logging
import queue
import secrets
import threading
from typing import Annotated, Any

from fastapi import Depends, FastAPI, File, Form, Header, HTTPException, UploadFile
from fastapi.responses import FileResponse, StreamingResponse
from pydantic import BaseModel, Field

from . import (
    __version__,
    autocorrect,
    budget,
    controls,
    forget,
    morning_brief,
    phone_copy,
    phone_test,
    phone_views,
    review,
    triggers,
)
from .coach import engine as coach_engine
from .db import now_iso, parse_time
from .heard import load_fixes
from .modes import active
from .modes import coach as coach_mode
from .pipeline import ID_PATTERN, Deps, handle_command, store_frame
from .router import photo_rules
from .speech_stream import leftover, split_sentences
from .timing import Spans
from .voice import Voice, label

log = logging.getLogger("sidekick")

MAX_IMAGE_BYTES = 15 * 1024 * 1024
MAX_IMAGES = 4


# While a reply stream waits on the model, a blank line goes out this often so the phone's idle
# timer (45 s between bytes) does not give up on a long think. The phone skips blank lines.
STREAM_KEEPALIVE_SECONDS = 15.0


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


class StickerFix(BaseModel):
    index: int  # 0-53: U R F D L B, nine each, row by row (kociemba's order)
    colour: str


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

    def read_uploads(transcript, images, buffer) -> list[bytes]:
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
        return blobs

    def foreign(reply) -> str | None:
        """The language a reply is to be spoken in, when that is not English."""
        lang = reply.data.get("speech_lang")
        return lang if isinstance(lang, str) and not lang.lower().startswith("en") else None

    def save_timings(reply, spans: Spans) -> None:
        """Adds the speech stages to the stored command, for the dashboard's Speed page."""
        # The PC's share split into route, model and voice, for the phone's Status page.
        reply.data["server_split"] = spans.split()
        capture_id = reply.data.get("capture_id")
        if not capture_id or reply.data.get("replayed"):
            return
        reply.data["timings"] = spans.as_dict()
        with deps.lock:
            deps.conn.execute(
                "UPDATE captures SET data_json = ? WHERE id = ?",
                (json.dumps(reply.data), capture_id),
            )
            deps.conn.commit()

    # Sync endpoints run in FastAPI's thread pool. A command works on its own database
    # connection and holds no lock during the model call (see pipeline.handle_command), so
    # logs, status and the dashboard answer while a command is still running.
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
        heard: Annotated[bool, Form()] = False,
        images: Annotated[list[UploadFile] | None, File()] = None,
    ) -> dict:
        spans = Spans()
        blobs = read_uploads(transcript, images, buffer)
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
                spans=spans,
                heard=heard,
            )
        except ValueError as e:
            raise HTTPException(422, str(e)) from e
        # Audio is made per request and never stored.
        made = audio_for(reply.speech, voice) if audio and not foreign(reply) else None
        spans.mark("tts_first")
        spans.mark("tts_done")
        save_timings(reply, spans)
        body = reply.to_dict()
        # Time on the PC, from the whole request having arrived to the reply being ready, so
        # the phone can split its upload time from the server's. Sent, not stored.
        body["data"] = {**body["data"], "server_ms": spans.elapsed()}
        body["audio"] = made
        return body

    @app.post("/v1/command/stream", dependencies=auth)
    def command_stream(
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
        heard: Annotated[bool, Form()] = False,
        images: Annotated[list[UploadFile] | None, File()] = None,
    ) -> StreamingResponse:
        """The same command, answered as lines of JSON as the reply takes shape.

        Each `sentence` line carries one sentence of the spoken reply with its audio, sent as
        soon as it exists, so the phone can start talking while the rest is being written.
        A `title` line says what a "think hard" is working on: shown until the next line,
        never spoken. The last line is `done` with the whole reply, or `error`.
        """
        spans = Spans()
        blobs = read_uploads(transcript, images, buffer)
        if id is not None and not ID_PATTERN.fullmatch(id):
            raise HTTPException(422, "command_id must be 8 to 64 letters, digits or dashes")
        try:
            # Checked here so a bad value is a plain 422, not an error line in the stream.
            parse_time(time)
        except ValueError as e:
            raise HTTPException(422, str(e)) from e
        events: queue.Queue = queue.Queue()

        def work() -> None:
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
                    on_speech=lambda sentence: events.put(("sentence", sentence)),
                    on_title=lambda title: events.put(("title", title)),
                    spans=spans,
                    heard=heard,
                )
                events.put(("done", reply))
            except Exception as e:  # the phone must always get a last line
                log.exception("Streamed command failed")
                events.put(("error", str(e)))

        # The command runs to the end even if the phone hangs up, so a retry with the same ID
        # gets the stored reply instead of running it twice.
        threading.Thread(target=work, daemon=True).start()

        def lines():
            spoken: list[str] = []

            def sentence_line(text: str, lang: str | None = None) -> str:
                # The backend's voice is an English one. A sentence in another language goes
                # out as text with its language, and the phone says it with a voice for that.
                made = audio_for(text, voice) if audio and not lang else None
                spans.mark("tts_first")
                spoken.append(text)
                line = {
                    "event": "sentence",
                    "index": len(spoken) - 1,
                    "text": text,
                    "audio": made,
                    # Milliseconds since the request arrived, as this line goes out.
                    "server_ms": spans.elapsed(),
                    # The same time split into route, model and voice, so far.
                    "server_split": spans.split(),
                }
                if lang:
                    line["lang"] = lang
                return json.dumps(line) + "\n"

            while True:
                try:
                    kind, value = events.get(timeout=STREAM_KEEPALIVE_SECONDS)
                except queue.Empty:
                    yield "\n"
                    continue
                if kind == "sentence":
                    yield sentence_line(value)
                elif kind == "title":
                    yield json.dumps({"event": "title", "text": value}) + "\n"
                elif kind == "done":
                    # Whatever was not spoken yet: the whole reply for most modes, or an
                    # addition such as a budget warning.
                    lang = foreign(value)
                    for sentence in split_sentences(leftover(value.speech, spoken)):
                        yield sentence_line(sentence, lang)
                    spans.mark("tts_first")
                    spans.mark("tts_done")
                    save_timings(value, spans)
                    done = {
                        "event": "done",
                        "reply": value.to_dict(),
                        "server_ms": spans.elapsed(),
                        "server_split": spans.split(),
                    }
                    yield json.dumps(done) + "\n"
                    return
                else:
                    yield json.dumps({"event": "error", "detail": value}) + "\n"
                    return

        return StreamingResponse(lines(), media_type="application/x-ndjson")

    @app.get("/v1/router", dependencies=auth)
    def router_rules() -> dict:
        """Rules the phone applies itself to decide whether a command needs a photo."""
        return photo_rules(active(deps.settings), deps.route_rules)

    @app.get("/v1/vocabulary", dependencies=auth)
    def vocabulary() -> dict:
        """The words the phone's recogniser is told to expect: Sidekick's command phrases,
        puzzle words, the names and places in the Brain and the approved mishearing fixes."""
        with deps.lock:
            return autocorrect.vocabulary(
                deps.conn,
                active(deps.settings),
                load_fixes(deps.settings.data_dir),
                deps.tuning.short_commands,
            )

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
        """The stored photo for a capture, for the phone to show. A Visual Coach diagram
        ("diagram-<command id>") comes the same way, so Glance's photo card shows it."""
        drawn = coach_engine.diagram_path(deps.settings.data_dir, capture_id)
        if drawn is not None:
            if not drawn.is_file():
                raise HTTPException(404, "That diagram is gone")
            return FileResponse(drawn, media_type="image/png")
        with deps.lock:
            path = forget.image_file(deps.conn, deps.settings, capture_id)
        if path is None:
            raise HTTPException(404, "No photo is stored for that capture")
        return FileResponse(path, media_type="image/jpeg")

    @app.delete("/v1/captures/{capture_id}", dependencies=auth)
    def forget_capture(capture_id: str) -> dict:
        """ "Forget this" on one row of the Brain tab: the photo, everything read from it,
        its search entry and the app's log lines about it."""
        with deps.lock:
            try:
                found = forget.delete_capture(deps.conn, deps.settings, capture_id)
            except OSError as e:
                # Windows will not delete a photo that is open, for instance while it is
                # being sent to the phone. Nothing has been removed yet, so it can be retried.
                raise HTTPException(503, "The photo is in use. Try again in a moment.") from e
            if not found:
                raise HTTPException(404, "No such capture")
            forget.tidy(deps.conn)
        return {"forgotten": capture_id}

    # Silent controls: the mapping lives here so the phone and the dashboard edit the same one.
    @app.get("/v1/controls", dependencies=auth)
    def get_controls() -> dict:
        with deps.lock:
            doc = controls.bundle(deps.conn)
        # Tunable numbers (silence timing, fragment rule, retries...), from data/tuning.json.
        doc["tuning"] = deps.tuning.as_json()
        # The recogniser's word list changes with the Brain; the phone fetches it again when
        # this differs from the one it has (autocorrect).
        doc["vocabulary_version"] = vocabulary()["version"]
        return doc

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
            # A phone-test answer the PC already has (same tap time and data: a send that
            # timed out on the phone after arriving here) isn't stored twice.
            entries = []
            for e in batch.entries:
                twin = any(e.ts == o.ts and e.data == o.data for o in entries)
                if not twin and not phone_test.already_have(deps.conn, e.source, e.ts, e.data):
                    entries.append(e)
            deps.conn.executemany(
                "INSERT INTO logs (received_at, ts, level, source, event, message, data_json)"
                " VALUES (?,?,?,?,?,?,?)",
                [
                    (received, e.ts, e.level, e.source, e.event, e.message, json.dumps(e.data))
                    for e in entries
                ],
            )
            deps.conn.commit()
        return {"stored": len(batch.entries)}

    @app.get("/v1/status", dependencies=auth)
    def status() -> dict:
        with deps.lock:
            month = budget.status(deps.conn, deps.settings)
            live_today = budget.purpose_today(deps.conn, "live")
            deep_today = budget.purpose_today(deps.conn, "deep")
        return {
            "version": __version__,
            "spend_today_usd": round(month.today_usd, 4),
            "spend_month_usd": round(month.spent_usd, 4),
            "budget_usd": month.cap_usd,
            "daily_budget_usd": month.daily_cap_usd,
            # Web searches for live answers have a daily limit of their own.
            "live_today_usd": round(live_today, 4),
            "live_cap_usd": deps.settings.live_daily_cap_usd,
            # "Think hard" has a daily limit of its own too.
            "deep_today_usd": round(deep_today, 4),
            "deep_cap_usd": deps.settings.deep_daily_cap_usd,
            # Which optional backend features are switched on, so the app can say so.
            "features": {
                "cost_routing": deps.settings.cost_routing,
                "translator": deps.settings.translator,
                "morning_brief": deps.settings.morning_brief,
                "deep": deps.settings.deep,
                "promises": deps.settings.promises,
                "stories": deps.settings.stories,
                "triggers": deps.settings.triggers,
                "mcp": deps.settings.mcp,
                "review": deps.settings.review,
            },
        }

    # The phone's Brain and Glance tabs. All of these read saved data and call no model.
    @app.get("/v1/brain/timeline", dependencies=auth)
    def brain_timeline(days: int = 14, q: str = "", all: bool = False) -> dict:  # noqa: A002
        with deps.lock:
            return phone_views.timeline(deps.conn, days, q.strip()[:80] or None, everything=all)

    @app.get("/v1/brain/reminders", dependencies=auth)
    def brain_reminders() -> dict:
        with deps.lock:
            return phone_views.reminders(deps.conn, stories=deps.settings.stories)

    @app.post("/v1/brain/reminders/{reminder_id}", dependencies=auth)
    def brain_reminder_done(reminder_id: int, done: Annotated[bool, Form()] = True) -> dict:
        with deps.lock:
            if not phone_views.set_done(deps.conn, reminder_id, done):
                raise HTTPException(404, "No such reminder")
            return phone_views.reminders(deps.conn, stories=deps.settings.stories)

    @app.post("/v1/coach/sticker", dependencies=auth)
    def coach_sticker(fix: StickerFix) -> dict:
        """Glance's "Fix colours": one tapped square of the cube being scanned. Returns the
        speech to show and the new cards."""
        if not deps.settings.coach:
            raise HTTPException(404, "The Visual Coach is off (SIDEKICK_COACH)")
        with deps.lock:
            try:
                return coach_mode.fix_sticker(
                    deps.conn, deps.settings.data_dir, deps.tuning.coach_idle_minutes,
                    fix.index, fix.colour,
                )  # fmt: skip
            except coach_mode.FixRefused as e:
                raise HTTPException(409, str(e)) from e

    @app.get("/v1/stats/days", dependencies=auth)
    def stats_days(days: int = 14) -> dict:
        with deps.lock:
            return {"days": phone_views.days(deps.conn, days)}

    @app.get("/v1/glance/now", dependencies=auth)
    def glance_now() -> dict:
        with deps.lock:
            return phone_views.now_card(deps.conn, deps.settings)

    @app.get("/v1/brief/morning", dependencies=auth)
    def brief_morning() -> dict:
        """Brain 2.0: the morning brief, from saved data. 404 while its switch is off, so a
        phone with the feature on says nothing instead of an error."""
        if not deps.settings.morning_brief:
            raise HTTPException(404, "The morning brief is off (SIDEKICK_MORNING_BRIEF)")
        with deps.lock:
            return morning_brief.brief(deps.conn, deps.settings)

    @app.get("/v1/triggers", dependencies=auth)
    def triggers_list() -> dict:
        """Brain 2.0: the "next time" triggers the phone watches for (places and things), each
        with the words to say. 404 while the switch is off."""
        if not deps.settings.triggers:
            raise HTTPException(404, "Triggers are off (SIDEKICK_TRIGGERS)")
        with deps.lock:
            return triggers.for_phone(deps.conn, deps.settings.stories)

    @app.post("/v1/triggers/{reminder_id}/fired", dependencies=auth)
    def trigger_fired(reminder_id: int) -> dict:
        """The phone saw trigger N. That is all it says: no place, no photo, no labels."""
        if not deps.settings.triggers:
            raise HTTPException(404, "Triggers are off (SIDEKICK_TRIGGERS)")
        with deps.lock:
            if not triggers.fire(deps.conn, reminder_id, triggers.WATCHED):
                raise HTTPException(404, "No such trigger")
        return {"ok": True}

    @app.get("/v1/review/due", dependencies=auth)
    def review_due() -> dict:
        """Brain 2.0, spaced review: the next quiz for the phone to say, if one is due and
        today's few have not been used up. 404 while the switch is off."""
        if not deps.settings.review:
            raise HTTPException(404, "Spaced review is off (SIDEKICK_REVIEW)")
        with deps.lock:
            return review.due(deps.conn, deps.settings)

    @app.post("/v1/review/{review_id}/asked", dependencies=auth)
    def review_asked(review_id: int) -> dict:
        """The phone said quiz N aloud: it comes back after its next, longer interval."""
        if not deps.settings.review:
            raise HTTPException(404, "Spaced review is off (SIDEKICK_REVIEW)")
        with deps.lock:
            when = review.asked(deps.conn, review_id)
        if when is None:
            raise HTTPException(404, "No such quiz")
        return {"ok": True, "next": when}

    @app.get("/v1/phone-copy", dependencies=auth)
    def phone_copy_snapshot() -> dict:
        """Spots, open reminders and the shopping list, for the phone to keep (encrypted)
        and answer from when this PC is unreachable."""
        with deps.lock:
            return phone_copy.snapshot(deps.conn)

    @app.get("/v1/phone-test", dependencies=auth)
    def phone_test_steps() -> dict:
        """The current round's phone-test steps (PHONE_TEST.md), for Status > Phone test."""
        return phone_test.load()

    from .dashboard import create_dashboard

    app.include_router(create_dashboard(deps))
    return app
