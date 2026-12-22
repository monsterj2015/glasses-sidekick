"""Web dashboard: timeline, receipts, inventory, item locations, plant and pet logs, reminders,
usage and costs (SPEC section 3). FastAPI + Jinja + HTMX, with no JavaScript build step.

It is served by the same process as the phone API, so it is only reachable on this PC and over
Tailscale. Sign-in uses the same bearer token, kept in a cookie.
"""

from __future__ import annotations

import csv
import io
import json
import secrets
import time
from datetime import UTC, datetime, timedelta
from pathlib import Path
from urllib.parse import urlsplit

from fastapi import APIRouter, Depends, Form, HTTPException, Request
from fastapi.responses import FileResponse, HTMLResponse, RedirectResponse, Response
from fastapi.templating import Jinja2Templates

from . import brain_job, budget, chief, clock, controls, forget, routes, selftune, think_compare
from .coach import engine as coach_engine
from .db import now_iso
from .modes.inventory import shopping_list
from .modes.receipt import money
from .modes.util import today
from .pipeline import Deps
from .routes import model_label

COOKIE = "sidekick_session"
STATIC = Path(__file__).parent / "static"
templates = Jinja2Templates(directory=Path(__file__).parent / "templates")
templates.env.filters["money"] = lambda cents: "" if cents is None else money(cents)


def _when(iso: str | None) -> str:
    # A row with an unreadable time (stored before times were checked) must not break a page.
    try:
        return clock.dated(iso) if iso else ""
    except ValueError:
        return str(iso)


templates.env.filters["when"] = _when
templates.env.filters["usd"] = lambda x: f"${x:,.4f}" if x < 1 else f"${x:,.2f}"


SESSION_DAYS = 30
# Sign-in tries allowed in LOGIN_WINDOW seconds before the form answers "wait".
LOGIN_TRIES = 5
LOGIN_WINDOW = 300


def csv_text(value) -> str:
    """A text cell that a spreadsheet will show, not run. A cell starting with = + - or @ is
    a formula to Excel and Sheets, and merchant and item names come from photos of receipts."""
    text = "" if value is None else str(value)
    return "'" + text if text[:1] in ("=", "+", "-", "@", "\t", "\r") else text


def is_https(request: Request) -> bool:
    # `tailscale serve` terminates HTTPS and passes the request on as plain HTTP with this
    # header. Opened directly on this PC (http://127.0.0.1) there is no HTTPS.
    forwarded = request.headers.get("x-forwarded-proto", "").split(",")[0].strip().lower()
    return request.url.scheme == "https" or forwarded == "https"


def same_origin(request: Request) -> bool:
    """True unless a browser says the request was sent from another site's page.

    Browsers put the sending page's origin on every POST. Other clients (scripts, tests) send
    none, and they are not what this guards against: they do not carry the browser's cookie.
    """
    origin = request.headers.get("origin") or request.headers.get("referer")
    if not origin:
        return True
    try:
        sender = urlsplit(origin).netloc.lower()
    except ValueError:
        return False
    hosts = {request.headers.get("host", "").lower()}
    hosts.add(request.headers.get("x-forwarded-host", "").split(",")[0].strip().lower())
    return bool(sender) and sender in hosts


def speed_report(conn, limit: int = 40) -> dict:
    """Stage timings of recent commands: the backend's from each command, the phone's from its
    log (source "timing", one entry per stage, the command ID as the message)."""
    import json
    from statistics import median

    from .timing import PHONE_STAGES, STAGES

    rows = conn.execute(
        "SELECT id, created_at, mode, transcript, data_json FROM captures"
        " WHERE mode != 'memory' ORDER BY created_at DESC LIMIT ?",
        (limit,),
    ).fetchall()
    phone: dict[str, dict[str, int]] = {}
    for log_row in conn.execute(
        "SELECT event, message, data_json FROM logs WHERE source = 'timing' ORDER BY id DESC"
        " LIMIT 2000"
    ):
        try:
            ms = int(json.loads(log_row["data_json"]).get("ms"))
        except (TypeError, ValueError):
            continue
        phone.setdefault(log_row["message"], {}).setdefault(log_row["event"], ms)
    commands = []
    for row in rows:
        timings = json.loads(row["data_json"] or "{}").get("timings") or {}
        if not timings and row["id"] not in phone:
            continue
        commands.append(
            {
                "id": row["id"],
                "created_at": row["created_at"],
                "mode": row["mode"],
                "transcript": row["transcript"],
                "backend": timings,
                "phone": phone.get(row["id"], {}),
            }
        )

    def middle(side: str, stage: str):
        values = [c[side][stage] for c in commands if stage in c[side]]
        return round(median(values)) if values else None

    return {
        "commands": commands,
        "stages": STAGES[1:],
        "phone_stages": PHONE_STAGES[1:],
        "medians": {s: middle("backend", s) for s in STAGES[1:]},
        "phone_medians": {s: middle("phone", s) for s in PHONE_STAGES[1:]},
    }


def receipts_csv(conn) -> str:
    out = io.StringIO()
    writer = csv.writer(out)
    writer.writerow(
        ["date", "merchant", "category", "subtotal", "tax", "tip", "total", "payment_type",
         "card_last4", "return_by", "items", "logged_at", "capture_id"]
    )  # fmt: skip
    rows = conn.execute(
        "SELECT r.*, c.created_at FROM receipts r JOIN captures c ON c.id = r.capture_id"
        " ORDER BY COALESCE(r.date, c.created_at) DESC, r.id DESC"
    ).fetchall()

    def dollars(cents):
        return "" if cents is None else f"{cents / 100:.2f}"

    for r in rows:
        items = conn.execute(
            "SELECT name FROM receipt_items WHERE receipt_id = ? ORDER BY id", (r["id"],)
        ).fetchall()
        writer.writerow(
            [
                csv_text(r["date"]),
                csv_text(r["merchant"]),
                csv_text(r["category"]),
                dollars(r["subtotal_cents"]),
                dollars(r["tax_cents"]),
                dollars(r["tip_cents"]),
                dollars(r["total_cents"]),
                csv_text(r["payment_type"]),
                csv_text(r["card_last4"]),
                csv_text(r["return_by"]),
                csv_text("; ".join(i["name"] for i in items)),
                r["created_at"],
                r["capture_id"],
            ]
        )
    return out.getvalue()


def timeline_rows(conn, q: str = "", limit: int = 100) -> list[dict]:
    if q.strip():
        words = [w for w in "".join(c if c.isalnum() else " " for c in q).split() if w]
        match = " AND ".join(f'"{w}"*' for w in words) or '""'
        rows = conn.execute(
            "SELECT c.* FROM captures c WHERE c.id IN (SELECT capture_id FROM search"
            " WHERE text MATCH ?) ORDER BY c.created_at DESC LIMIT ?",
            (match, limit),
        ).fetchall()
    else:
        rows = conn.execute(
            "SELECT * FROM captures ORDER BY created_at DESC, rowid DESC LIMIT ?", (limit,)
        ).fetchall()
    out = []
    for r in rows:
        data = json.loads(r["data_json"])
        out.append(
            {
                **dict(r),
                "cost": data.get("cost_usd") or 0,
                "note": data.get("note"),
                "route": (data.get("route") or {}).get("label"),
            }
        )
    return out


def usage_summary(conn, settings) -> dict:
    month = budget.status(conn, settings)
    cap = settings.monthly_budget_usd
    since = (datetime.now(UTC) - timedelta(days=14)).isoformat(timespec="seconds")
    days = conn.execute(
        "SELECT substr(ts, 1, 10) AS day, COUNT(*) AS calls, SUM(cost_usd) AS cost,"
        " SUM(input_tokens) AS tokens_in, SUM(output_tokens) AS tokens_out"
        " FROM usage WHERE ts >= ? GROUP BY day ORDER BY day DESC",
        (since,),
    ).fetchall()
    start = datetime.now(UTC).replace(day=1, hour=0, minute=0, second=0, microsecond=0)
    purposes = conn.execute(
        "SELECT purpose, model, COUNT(*) AS calls, SUM(cost_usd) AS cost FROM usage"
        " WHERE ts >= ? GROUP BY purpose, model ORDER BY cost DESC",
        (start.isoformat(timespec="seconds"),),
    ).fetchall()
    return {
        "month": month,
        "percent": min(100, round(100 * month.spent_usd / cap)) if cap else 0,
        "today": month.today_usd,
        "daily_cap": month.daily_cap_usd,
        "days": days,
        "purposes": purposes,
        "steps": routes.month_by_step(conn, settings, start.isoformat(timespec="seconds")),
        "cost_routing": settings.cost_routing,
    }


def create_dashboard(deps: Deps) -> APIRouter:
    router = APIRouter(include_in_schema=False)
    conn = deps.conn

    # Signed-in browsers: a random ID each, kept here in memory, so restarting the server or
    # signing out ends them. The cookie holds only that ID, never the token.
    sessions: dict[str, float] = {}
    failures: list[float] = []

    def signed_in(request: Request) -> None:
        if request.method == "POST" and not same_origin(request):
            raise HTTPException(403, "This request came from another site's page.")
        expires = sessions.get(request.cookies.get(COOKIE, ""))
        if not deps.settings.bearer_token or expires is None or expires < time.time():
            # 303 so a rejected POST comes back as a GET of the sign-in page.
            raise HTTPException(303, headers={"Location": "/login"})

    auth = [Depends(signed_in)]

    def page(request: Request, name: str, **context) -> HTMLResponse:
        return templates.TemplateResponse(request, name, context)

    @router.get("/static/htmx.min.js")
    def htmx():
        # htmx 2.0.4 (0BSD licence), kept in the repo so no page loads code from another site.
        return FileResponse(STATIC / "htmx.min.js", media_type="text/javascript")

    @router.get("/login", response_class=HTMLResponse)
    def login_form(request: Request):
        return page(request, "login.html", error=None, bare=True)

    def refuse(request: Request, error: str, status: int) -> HTMLResponse:
        return templates.TemplateResponse(
            request, "login.html", {"error": error, "bare": True}, status_code=status
        )

    @router.post("/login")
    def login(request: Request, token: str = Form("")):
        if not same_origin(request):
            raise HTTPException(403, "This request came from another site's page.")
        now = time.time()
        failures[:] = [t for t in failures if now - t < LOGIN_WINDOW]
        if len(failures) >= LOGIN_TRIES:
            return refuse(request, "Too many tries. Wait five minutes and try again.", 429)
        expected = deps.settings.bearer_token
        if not expected or not secrets.compare_digest(token.strip().encode(), expected.encode()):
            failures.append(now)
            return refuse(request, "That token doesn't match.", 401)
        for old in [key for key, expires in sessions.items() if expires < now]:
            del sessions[old]
        session_id = secrets.token_urlsafe(32)
        sessions[session_id] = now + SESSION_DAYS * 86400
        response = RedirectResponse("/", status_code=303)
        response.set_cookie(
            COOKIE,
            session_id,
            httponly=True,
            samesite="strict",
            # Over HTTPS (through `tailscale serve`) the cookie is never sent in the clear.
            secure=is_https(request),
            max_age=SESSION_DAYS * 86400,
        )
        return response

    @router.post("/logout")
    def logout(request: Request):
        if not same_origin(request):
            raise HTTPException(403, "This request came from another site's page.")
        # Signing out ends the session on the server, not just in this browser.
        sessions.pop(request.cookies.get(COOKIE, ""), None)
        response = RedirectResponse("/login", status_code=303)
        response.delete_cookie(COOKIE)
        return response

    @router.get("/", response_class=HTMLResponse, dependencies=auth)
    def timeline(request: Request, q: str = ""):
        with deps.lock:
            rows = timeline_rows(conn, q)
        # HTMX asks for just the rows while the search box is typed in.
        name = "_rows.html" if request.headers.get("HX-Request") else "timeline.html"
        return page(request, name, rows=rows, q=q)

    @router.get("/media/{capture_id}", dependencies=auth)
    def media(capture_id: str):
        with deps.lock:
            path = forget.image_file(conn, deps.settings, capture_id)
        if path is None:
            raise HTTPException(404)
        return FileResponse(path, media_type="image/jpeg")

    @router.get("/controls", response_class=HTMLResponse, dependencies=auth)
    def controls_page(request: Request, saved: str = ""):
        with deps.lock:
            bundle = controls.bundle(conn)
            stats = controls.stats(conn)
        groups: dict[str, list] = {}
        for item in bundle["inputs"]:
            groups.setdefault(item["group"], []).append(item)
        return page(request, "controls.html", groups=groups, stats=stats, saved=saved, **bundle)

    @router.post("/controls", dependencies=auth)
    async def controls_save(request: Request):
        form = await request.form()
        if "reset" in form:
            with deps.lock:
                controls.reset(conn)
            return RedirectResponse("/controls?saved=reset", status_code=303)
        doc = {
            "hold_seconds": form.get("hold_seconds"),
            "brief_hours": form.get("brief_hours"),
            "camera_seconds": form.get("camera_seconds", 30),
            "silent_mode": "silent_mode" in form,
            "bindings": {
                input_id: {
                    context: {
                        "on": f"on.{input_id}.{context}" in form,
                        "action": form.get(f"action.{input_id}.{context}", "none"),
                        "text": form.get(f"text.{input_id}.{context}", ""),
                        "photo": f"photo.{input_id}.{context}" in form,
                    }
                    for context in controls.CONTEXTS
                }
                for input_id in controls.INPUT_IDS
            },
        }
        with deps.lock:
            try:
                controls.save(conn, doc)
            except controls.ControlsError as e:
                bundle = controls.bundle(conn)
                groups: dict[str, list] = {}
                for item in bundle["inputs"]:
                    groups.setdefault(item["group"], []).append(item)
                return templates.TemplateResponse(
                    request,
                    "controls.html",
                    {"groups": groups, "stats": controls.stats(conn), "saved": "", "error": str(e),
                     **bundle},
                    status_code=422,
                )  # fmt: skip
        return RedirectResponse("/controls?saved=yes", status_code=303)

    @router.post("/captures/{capture_id}/delete", dependencies=auth)
    def delete(capture_id: str):
        with deps.lock:
            forget.delete_capture(conn, deps.settings, capture_id)
        return Response("")  # HTMX swaps the row out for nothing

    @router.get("/receipts", response_class=HTMLResponse, dependencies=auth)
    def receipts(request: Request):
        with deps.lock:
            rows = conn.execute(
                "SELECT r.*, c.created_at FROM receipts r JOIN captures c ON c.id = r.capture_id"
                " ORDER BY COALESCE(r.date, c.created_at) DESC, r.id DESC"
            ).fetchall()
            by_category = conn.execute(
                "SELECT COALESCE(category, 'uncategorised') AS category, COUNT(*) AS n,"
                " SUM(total_cents) AS total FROM receipts WHERE substr(date, 1, 7) = ?"
                " GROUP BY 1 ORDER BY total DESC",
                (today().strftime("%Y-%m"),),
            ).fetchall()
        return page(request, "receipts.html", rows=rows, by_category=by_category)

    @router.get("/receipts.csv", dependencies=auth)
    def receipts_export():
        with deps.lock:
            body = receipts_csv(conn)
        return Response(
            body,
            media_type="text/csv",
            headers={"Content-Disposition": 'attachment; filename="sidekick-receipts.csv"'},
        )

    @router.get("/inventory", response_class=HTMLResponse, dependencies=auth)
    def inventory(request: Request):
        with deps.lock:
            latest = conn.execute(
                "SELECT s.* FROM inventory_snapshots s WHERE s.id = (SELECT MAX(id) FROM"
                " inventory_snapshots WHERE location_key = s.location_key) ORDER BY s.location"
            ).fetchall()
            places = [
                {
                    **dict(s),
                    "items": conn.execute(
                        "SELECT name, count FROM inventory_items"
                        " WHERE snapshot_id = ? ORDER BY name",
                        (s["id"],),
                    ).fetchall(),
                }
                for s in latest
            ]
            things = conn.execute(
                "SELECT i.* FROM items i WHERE i.id = (SELECT MAX(id) FROM items"
                " WHERE name_key = i.name_key) ORDER BY i.name"
            ).fetchall()
            watch = conn.execute("SELECT * FROM watchlist ORDER BY id DESC LIMIT 50").fetchall()
            shopping = shopping_list(conn)
        return page(
            request, "inventory.html", places=places, things=things, shopping=shopping, watch=watch
        )

    @router.get("/care", response_class=HTMLResponse, dependencies=auth)
    def care(request: Request):
        with deps.lock:
            plants = [
                {
                    **dict(p),
                    "logs": [
                        {**dict(log), "data": json.loads(log["data_json"])}
                        for log in conn.execute(
                            "SELECT * FROM plant_logs WHERE plant_id = ? ORDER BY id DESC LIMIT 10",
                            (p["id"],),
                        )
                    ],
                }
                for p in conn.execute("SELECT * FROM plants ORDER BY name")
            ]
            pets = [
                {
                    **dict(p),
                    "logs": [
                        {**dict(log), "data": json.loads(log["data_json"])}
                        for log in conn.execute(
                            "SELECT * FROM pet_logs WHERE pet_id = ? ORDER BY id DESC LIMIT 10",
                            (p["id"],),
                        )
                    ],
                }
                for p in conn.execute("SELECT * FROM pets ORDER BY name")
            ]
        return page(request, "care.html", plants=plants, pets=pets)

    @router.get("/reminders", response_class=HTMLResponse, dependencies=auth)
    def reminders(request: Request):
        with deps.lock:
            rows = brain_job.open_reminders(conn)
            runs = conn.execute("SELECT * FROM brain_runs ORDER BY id DESC LIMIT 10").fetchall()
        return page(request, "reminders.html", rows=rows, runs=runs)

    @router.post("/reminders/{reminder_id}/done", dependencies=auth)
    def reminder_done(reminder_id: int):
        with deps.lock:
            conn.execute("UPDATE reminders SET done_at = ? WHERE id = ?", (now_iso(), reminder_id))
            conn.commit()
        return Response("")

    @router.get("/chief", response_class=HTMLResponse, dependencies=auth)
    def chief_page(request: Request):
        with deps.lock:
            nights = chief.recent(conn)
            compared = chief.nights_compared(conn, deps.settings)
            best = chief.preferred(conn, deps.settings)
        return page(
            request,
            "chief.html",
            nights=nights,
            compared=compared,
            compare_nights=chief.COMPARE_NIGHTS,
            preferred=model_label(best),
            on=deps.settings.chief,
            label=model_label,
            plan_model=deps.settings.plan_model,
            deep_model=deps.settings.deep_model,
        )

    @router.post("/chief/{run_id}/pick", dependencies=auth)
    def chief_pick(run_id: int):
        with deps.lock:
            found = chief.pick(conn, run_id)
        if not found:
            raise HTTPException(404, "No such brief.")
        return RedirectResponse("/chief", status_code=303)

    @router.get("/compare", response_class=HTMLResponse, dependencies=auth)
    def compare_page(request: Request):
        rows = think_compare.load(deps.settings.data_dir)
        return page(
            request,
            "compare.html",
            rows=rows,
            picked=sum(r["picked"] is not None for r in rows),
            score=think_compare.score(rows),
            label=model_label,
            deep_model=deps.settings.deep_model,
        )

    @router.post("/compare/{row}/{answer}", dependencies=auth)
    def compare_pick(row: int, answer: int):
        with deps.lock:
            found = think_compare.pick(deps.settings.data_dir, row, answer)
        if not found:
            raise HTTPException(404, "No such answer.")
        return RedirectResponse("/compare", status_code=303)

    @router.get("/tuning", response_class=HTMLResponse, dependencies=auth)
    def tuning_page(request: Request):
        with deps.lock:
            rows = selftune.listing(conn)
        return page(
            request,
            "tuning.html",
            rows=rows,
            on=deps.settings.self_tuning,
            label=model_label,
            plan_model=deps.settings.plan_model,
            rules=deps.route_rules,
            fixes=deps.heard_fixes,
            tuning=deps.tuning.as_json(),
        )

    @router.post("/tuning/{proposal_id}/{action}", dependencies=auth)
    def tuning_decide(proposal_id: int, action: str):
        if action not in ("approve", "reject", "undo"):
            raise HTTPException(404, "No such action.")
        with deps.lock:
            try:
                applied = selftune.decide(conn, deps.settings.data_dir, proposal_id, action)
            except LookupError:
                raise HTTPException(404, "No such proposal.") from None
            except selftune.Refused as e:
                raise HTTPException(409, f"Not changed: {e}.") from None
            # In use on the PC at once: new commands and new sessions read these from deps.
            if applied.tuning is not None:
                deps.tuning = applied.tuning
            if applied.rules is not None:
                deps.route_rules = applied.rules
            if applied.fixes is not None:
                deps.heard_fixes = applied.fixes
        return RedirectResponse("/tuning", status_code=303)

    @router.get("/coach", response_class=HTMLResponse, dependencies=auth)
    def coach_page(request: Request):
        """The Visual Coach's latest diagrams, newest first, with what was said."""
        folder = deps.settings.data_dir / "diagrams"
        files = sorted(folder.glob("*.png"), key=lambda p: p.stat().st_mtime, reverse=True)
        shown = []
        with deps.lock:
            for path in files[:12]:
                row = conn.execute(
                    "SELECT transcript, created_at, speech FROM captures WHERE id = ?",
                    (path.stem,),
                ).fetchone()
                shown.append({"name": path.stem, "row": row})
            sessions = conn.execute(
                "SELECT kind, updated_at FROM coach_sessions ORDER BY updated_at DESC LIMIT 5"
            ).fetchall()
        return page(
            request,
            "coach.html",
            diagrams=shown,
            sessions=sessions,
            on=deps.settings.coach,
            label=model_label,
            smart_model=deps.settings.smart_model,
            plan_model=deps.settings.plan_model,
        )

    @router.get("/coach/diagram/{name}", dependencies=auth)
    def coach_diagram(name: str):
        path = coach_engine.diagram_path(deps.settings.data_dir, coach_engine.diagram_id(name))
        if path is None or not path.is_file():
            raise HTTPException(404, "No such diagram.")
        return FileResponse(path, media_type="image/png")

    @router.get("/speed", response_class=HTMLResponse, dependencies=auth)
    def speed(request: Request):
        with deps.lock:
            report = speed_report(conn)
        return page(request, "speed.html", **report)

    @router.get("/usage", response_class=HTMLResponse, dependencies=auth)
    def usage(request: Request):
        with deps.lock:
            summary = usage_summary(conn, deps.settings)
            recent = [r for r in timeline_rows(conn, limit=200) if r["cost"]][:30]
        return page(
            request,
            "usage.html",
            recent=recent,
            retention_days=deps.settings.image_retention_days,
            **summary,
        )

    return router
