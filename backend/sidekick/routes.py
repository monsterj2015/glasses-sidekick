"""Which step of the cost ladder answered a command (SPEC section 5).

The ladder, cheapest first: no model at all (a keyword rule, SQL or the phone itself), then
the fast model, then the smart model. This module does not decide anything. It reads the
usage rows a command left behind and says what was really used, so what the phone and the
dashboard show cannot drift from what was paid for.
"""

from __future__ import annotations

import sqlite3

from .config import Settings

FREE, FAST, SMART, PLAN, DEEP = "free", "fast", "smart", "plan", "deep"
ORDER = (FREE, FAST, SMART, PLAN, DEEP)


def model_label(model: str) -> str:
    """ "claude-haiku-5-5" -> "Haiku 5.5". Anything unexpected is shown as it is."""
    parts = model.split("-")
    if len(parts) >= 3 and parts[0] == "claude":
        return f"{parts[1].capitalize()} {'.'.join(parts[2:])}"
    return model


def step_for(model: str, settings: Settings) -> str:
    if model == settings.fast_model:
        return FAST
    if model == settings.deep_model or model.startswith("claude-fable"):
        return DEEP
    if model == settings.plan_model or model.startswith("claude-opus"):
        return PLAN
    # A fallback model (one the API re-ran a declined deep request on) counts as deep: it was
    # the deep step that was asked for and paid for at its own rate.
    return DEEP if model == settings.deep_model or model.startswith("claude-fable") else SMART


def describe(conn: sqlite3.Connection, settings: Settings, capture_id: str) -> dict:
    """The route one command took: its dearest step, the models called and how many calls."""
    rows = conn.execute(
        "SELECT model, purpose, COUNT(*) AS calls, SUM(cost_usd) AS cost,"
        " MAX(reason) AS reason FROM usage"
        " WHERE capture_id = ? GROUP BY model, purpose ORDER BY MIN(id)",
        (capture_id,),
    ).fetchall()
    if not rows:
        return {"step": FREE, "label": "No model (free)", "models": [], "calls": 0}
    models = list(dict.fromkeys(r["model"] for r in rows))
    step = max((step_for(m, settings) for m in models), key=ORDER.index)
    top = next(m for m in reversed(models) if step_for(m, settings) == step)
    # The reason the dearest call gives (the model policy), for the card and the log.
    reason = next((r["reason"] for r in reversed(rows) if r["model"] == top and r["reason"]), "")
    return {
        "step": step,
        "label": model_label(top),
        "reason": reason,
        "models": models,
        "calls": sum(r["calls"] for r in rows),
        # True when the fast model was asked first and passed the question up.
        "escalated": any(r["purpose"].endswith(":escalated") for r in rows),
    }


def month_by_step(conn: sqlite3.Connection, settings: Settings, since_iso: str) -> list[dict]:
    """Commands and cost per step since `since_iso`, for the dashboard."""
    out = {step: {"step": step, "commands": 0, "cost": 0.0} for step in ORDER}
    rows = conn.execute(
        "SELECT c.id, GROUP_CONCAT(DISTINCT u.model) AS models,"
        " COALESCE(SUM(u.cost_usd), 0) AS cost"
        " FROM captures c LEFT JOIN usage u ON u.capture_id = c.id"
        " WHERE c.created_at >= ? AND c.mode != 'memory' GROUP BY c.id",
        (since_iso,),
    ).fetchall()
    for r in rows:
        models = r["models"].split(",") if r["models"] else []
        step = max((step_for(m, settings) for m in models), key=ORDER.index, default=FREE)
        out[step]["commands"] += 1
        out[step]["cost"] += r["cost"]
    names = {
        FREE: "No model (rules, SQL)",
        FAST: model_label(settings.fast_model),
        SMART: model_label(settings.smart_model),
        PLAN: f"{model_label(settings.plan_model)} (plans, nightly)",
        DEEP: f"{model_label(settings.deep_model)} (think hard)",
    }
    # The deep row shows only once its switch is on or it has been used.
    # The plan row shows once it has been used by a command (nightly batches have none).
    shown = [
        s
        for s in ORDER
        if (s != DEEP or settings.deep or out[DEEP]["commands"])
        and (s != PLAN or out[PLAN]["commands"])
    ]
    return [{**out[step], "label": names[step]} for step in shown]
