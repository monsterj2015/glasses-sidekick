"""Command line: python -m sidekick <ingest | say | serve | logs | eval | voice | brain |
retention | tuning | mcp>."""

from __future__ import annotations

import argparse
import json
import sys
import time
from dataclasses import replace
from pathlib import Path

from .config import Settings, load_settings
from .db import connect


def _real_deps(settings: Settings, check_models: bool = False):
    from .claude_client import AnthropicBackend, price_for
    from .pipeline import build_deps

    models = [settings.fast_model, settings.smart_model]
    if settings.deep:
        models.append(settings.deep_model)
    unpriced = [m for m in models if not price_for(m, settings.prices)]
    if unpriced:
        # Without a price the budget guard cannot count the spending, so nothing is called.
        sys.exit(f"No price is configured for: {', '.join(unpriced)}. Add it in config.py.")
    backend = AnthropicBackend()
    if check_models:
        missing = backend.check_models(models)
        if missing:
            sys.exit(f"Claude does not list these configured models: {', '.join(missing)}")
    return build_deps(settings, backend)


def cmd_ingest(args: argparse.Namespace) -> int:
    from .pipeline import handle_command

    photos = []
    if args.photo:
        photo = Path(args.photo)
        if not photo.is_file():
            print(f"No such file: {photo}", file=sys.stderr)
            return 2
        photos = [photo.read_bytes()]
    reply = handle_command(
        _real_deps(load_settings()),
        args.command,
        photos,
        buffer=getattr(args, "heard", None),
        barcode=getattr(args, "barcode", None),
    )
    if args.json:
        print(json.dumps(reply.to_dict(), indent=2))
    else:
        budget = reply.data["budget"]
        print(f"Speech:  {reply.speech}")
        print(f"Display:\n{reply.display}")
        print(
            f"Mode: {reply.data['mode']}   Route: {reply.data['route']['label']}   "
            f"Cost: ${reply.data['cost_usd']:.4f}   "
            f"Month: ${budget['spent_usd']:.2f} of ${budget['cap_usd']:.0f}"
        )
    return 0


def cmd_serve(args: argparse.Namespace) -> int:
    import uvicorn

    from .app import create_app

    settings = load_settings()
    if not settings.bearer_token:
        print("Set SIDEKICK_BEARER_TOKEN in .env before starting the server.", file=sys.stderr)
        return 2
    if args.fake:
        from .fake_claude import FakeBackend, demo_responder
        from .pipeline import build_deps

        print("FAKE MODE: replies are canned, Claude is never called. For tests only.")
        from .voice import FakeVoice

        # A "think hard" shows its title for a moment, so the screenshot tour can take it.
        fake = FakeBackend(
            responder=demo_responder,
            titles=("Comparing the monthly payments",),
            title_seconds=15.0,
        )
        deps = build_deps(settings, fake)
        speaker = FakeVoice()
    else:
        deps = _real_deps(settings, check_models=True)
        speaker = _load_voice(settings)
        # Photo retention and the nightly review run while the server is up.
        from . import jobs

        jobs.start(deps)
        if speaker is not None:
            # Load the speech model now, so the first reply does not wait for it.
            import threading

            threading.Thread(target=lambda: speaker.speak("On it"), daemon=True).start()
    print(f"Dashboard: http://{args.host}:{args.port}/  (sign in with the bearer token)")
    # A long keep-alive lets the phone reuse one connection instead of opening a new one for
    # each command (uvicorn's default closes it after 5 idle seconds).
    uvicorn.run(create_app(deps, speaker), host=args.host, port=args.port, timeout_keep_alive=120)
    return 0


def _load_voice(settings: Settings):
    """Kokoro if it is installed and its model files are there; otherwise None, with a hint."""
    from .voice import KokoroVoice

    voice = KokoroVoice(settings.voice_dir, settings.voice)
    if not voice.ready():
        print(
            "Reply audio is off, so the phone will use its built-in voice. "
            "To turn it on: python -m sidekick voice setup"
        )
        return None
    voice.voices()  # load the model now so the first reply isn't slow
    print(f"Reply audio: Kokoro, default voice {voice.pick(None)}")
    return voice


def cmd_brain(args: argparse.Namespace) -> int:
    from . import brain_job

    settings = load_settings()
    if args.action == "digest":
        # Exactly the text the review would send. Costs nothing.
        print(brain_job.build_digest(connect(settings.db_path)))
        return 0
    deps = _real_deps(settings)
    if args.action == "now":
        added = brain_job.review_now(deps.conn, deps.claude)
    elif args.action == "queue":
        print(f"Queued batch {brain_job.submit(deps.conn, deps.claude)}. Collect it later.")
        return 0
    else:
        added = brain_job.collect(deps.conn, deps.claude)
        if added is None:
            print("Nothing is ready yet.")
            return 0
    print(f"{added} new finding(s).")
    for row in brain_job.open_reminders(deps.conn):
        due = f" (due {row['due']})" if row["due"] else ""
        print(f"  [{row['source']}] {row['text']}{due}")
    return 0


def cmd_retention(args: argparse.Namespace) -> int:
    from . import forget

    settings = load_settings()
    n = forget.run_retention(connect(settings.db_path), settings, dry_run=args.dry_run)
    verb = "would be deleted" if args.dry_run else "deleted"
    print(f"{n} photo(s) older than {settings.image_retention_days} days {verb}.")
    return 0


def cmd_voice(args: argparse.Namespace) -> int:
    from .voice import KokoroVoice, download_models, label

    settings = load_settings()
    voice = KokoroVoice(settings.voice_dir, settings.voice)
    if args.action == "setup":
        if not voice.installed():
            print('First run: .venv\\Scripts\\python -m pip install -e "backend[voice]"')
            return 2
        download_models(settings.voice_dir)
        print(f"Ready. Default voice: {voice.pick(None)}. Restart `serve` to use it.")
        return 0
    if not voice.ready():
        print("Reply audio is not set up. Run: python -m sidekick voice setup", file=sys.stderr)
        return 2
    if args.action == "list":
        for name in voice.voices():
            print(f"{name:14} {label(name)}")
        return 0
    out = Path(args.out)
    out.write_bytes(voice.speak(args.text or "Hi, I'm Sidekick.", args.voice))
    print(f"Wrote {out}")
    return 0


def group_repeats(rows) -> list[tuple[object, int]]:
    """Consecutive log rows with the same source, event and message, as (first row, count).
    Only the printout is grouped; every row stays in the database."""
    groups: list[list] = []
    for r in rows:
        if groups and _log_key(groups[-1][0]) == _log_key(r):
            groups[-1][1] += 1
        else:
            groups.append([r, 1])
    return [(r, n) for r, n in groups]


def _log_key(r) -> tuple[str, str, str]:
    return (r["source"], r["event"], r["message"])


def log_line(r, count: int = 1) -> str:
    data = "" if r["data_json"] == "{}" else f"  {r['data_json']}"
    times = f"  \u00d7{count}" if count > 1 else ""
    return (
        f"{r['ts'] or r['received_at']}  {r['level'].upper():7} "
        f"{r['source']}/{r['event']}  {r['message']}{data}{times}"
    )


def cmd_report(args: argparse.Namespace) -> int:
    from . import report

    conn = connect(load_settings().db_path)
    since = report.parse_since(args.since)
    if args.cost:
        until = report.datetime.now(report.UTC)
        print("Served (usage table):")
        print("\n".join(report.cost(conn, since, until)))
        print("\nEvals (data/eval_spend.jsonl):")
        print("\n".join(report.eval_spend(load_settings().data_dir, since, until)))
        return 0
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    print(report.render(conn, since, test=args.test), end="")
    if args.mark:
        report.remember(conn, report.datetime.now(report.UTC))
    return 0


def cmd_logs(args: argparse.Namespace) -> int:
    conn = connect(load_settings().db_path)
    if args.check:
        from . import glasses_check

        print(glasses_check.render(glasses_check.latest_run(conn)))
        return 0
    last = 0
    previous = None
    if args.follow:
        # Start with the newest few lines, then keep printing as more arrive.
        row = conn.execute("SELECT COALESCE(MAX(id), 0) FROM logs").fetchone()
        last = max(0, row[0] - args.lines)
    try:
        while True:
            query = "SELECT * FROM logs WHERE id > ? ORDER BY id"
            rows = conn.execute(query, (last,)).fetchall()
            if not args.follow:
                rows = rows[-args.lines :]
            for r, count in group_repeats(rows):
                if previous is not None and _log_key(previous) == _log_key(r):
                    # The same line as the last one printed, still repeating (--follow).
                    print(f"{'':26}(same again)  \u00d7{count}", flush=True)
                else:
                    print(log_line(r, count), flush=True)
                previous = r
            if rows:
                last = rows[-1]["id"]
            if not args.follow:
                return 0
            time.sleep(1)
    except KeyboardInterrupt:
        return 0


def _eval_text(what: str, deps) -> int:
    from . import budget
    from .evals import (
        run_brain_eval,
        run_deep_eval,
        run_promise_eval,
        run_review_eval,
        run_router_eval,
    )

    before = budget.month_spend(deps.conn)
    if what == "promises":
        planted, decoys, found, cost = run_promise_eval(deps.claude)
        for text in found:
            print(f"  - {text}")
        for name, hit in planted.items():
            print(f"{'PASS' if hit else 'FAIL'}  caught the {name}")
        print(
            f"{'PASS' if not decoys else 'FAIL'}  left the decoys alone"
            + (f" (raised: {decoys})" if decoys else "")
        )
        passed, total = sum(planted.values()), len(planted)
        print(f"\n{passed}/{total}. Cost: ${cost:.4f}")
        return 0 if passed == total and not decoys else 1
    if what == "coach":
        from .coach.samples import run_coach_eval

        checked = run_coach_eval(deps.claude)
        for c in checked:
            print(f"{'PASS' if c.ok else 'FAIL'}  {c.name}: {c.detail}")
        passed = sum(c.ok for c in checked)
        print(f"\n{passed}/{len(checked)}. Cost: ${sum(c.cost for c in checked):.4f}")
        return 0 if passed == len(checked) else 1
    if what == "review":
        made, cost = run_review_eval(deps.claude)
        for question, answer, ok in made:
            print(f"{'PASS' if ok else 'FAIL'}  Q: {question}\n      A: {answer}")
        passed = sum(ok for _, _, ok in made)
        print(f"\n{passed}/{len(made)}. Cost: ${cost:.4f}")
        return 0 if passed == len(made) else 1
    if what == "deep":
        right, speech, heard, cost = run_deep_eval(deps.claude)
        opened = bool(heard) and heard[0].startswith("Thinking hard")
        print(f"{'PASS' if opened else 'FAIL'}  said it was thinking first: {heard[:1]}")
        print(f"{'PASS' if right else 'FAIL'}  the answer: {speech!r}")
        # The eval ran in its own scratch database, so its cost is printed from the reply.
        print(f"\n{int(opened) + int(right)}/2. Cost: ${cost:.4f}")
        return 0 if opened and right else 1
    if what == "router":
        results = run_router_eval(deps.claude)
        for r in results:
            want = " or ".join(r.want)
            print(
                f"{'PASS' if r.ok else 'FAIL'}  {r.phrase!r} -> {r.got}"
                + ("" if r.ok else f" (want {want})")
            )
        passed, total = sum(r.ok for r in results), len(results)
        ok = passed >= total - 1
    else:
        planted, decoys, found = run_brain_eval(deps.claude)
        for text in found:
            print(f"  - {text}")
        for name, hit in planted.items():
            print(f"{'PASS' if hit else 'FAIL'}  found the {name}")
        print(
            f"{'PASS' if not decoys else 'FAIL'}  left the decoys alone"
            + (f" (raised: {decoys})" if decoys else "")
        )
        passed, total = sum(planted.values()), len(planted)
        ok = passed == total
    print(f"\n{passed}/{total}. Cost: ${budget.month_spend(deps.conn) - before:.4f}")
    return 0 if ok else 1


def _eval_photos(args: argparse.Namespace) -> int:
    from .claude_client import AnthropicBackend
    from .evals import PHOTO_DIR_NAME, find_photos, run_photo_eval

    settings = load_settings()
    folder = Path(args.dir) if args.dir else settings.data_dir / PHOTO_DIR_NAME
    found, missing = find_photos(folder) if folder.is_dir() else ({}, [])
    if not found:
        print(f"No photos in {folder}. Put fridge, shelf, keys, plant and pet photos there.")
        return 2
    results, missing = run_photo_eval(settings, AnthropicBackend(), folder)
    for r in results:
        print(f"\n== {r.name}: {r.command!r} -> {r.mode} (${r.cost_usd:.4f})")
        print(f"   says: {r.speech}")
        for line in r.display.splitlines():
            print(f"   | {line}")
    if missing:
        print(f"\nNot checked, no photo found: {', '.join(missing)}")
    print(f"\nTotal cost: ${sum(r.cost_usd for r in results):.4f}. Nothing was saved.")
    return 0


def _eval_latency(args: argparse.Namespace) -> int:
    from statistics import median

    from .claude_client import AnthropicBackend
    from .evals import RECEIPT_FIXTURES, run_latency_eval

    settings = load_settings()
    speaker = _load_voice(settings)
    if speaker is None:
        return 2
    photo = Path(args.dir) if args.dir else RECEIPT_FIXTURES / "receipt_01.jpg"
    speaker.speak("On it")  # as the server does at start, so no run pays for loading the voice
    if args.question:
        # A spoken question with no visual word goes without a photo, as from the phone.
        print(f"Question: {args.question!r}, no photo")
        results = run_latency_eval(
            settings, AnthropicBackend(), speaker, None, args.runs, question=args.question
        )
    else:
        results = run_latency_eval(
            settings, AnthropicBackend(), speaker, photo.read_bytes(), args.runs
        )
    print(f"\n{'':8}{'routed':>9}{'1st text':>10}{'1st audio':>11}{'all done':>10}   (ms, median)")
    for name, runs in results.items():
        mid = [
            round(median(getattr(r, f) for r in runs))
            for f in ("route_ms", "first_text_ms", "first_audio_ms", "done_ms")
        ]
        print(f"{name:8}{mid[0]:>9}{mid[1]:>10}{mid[2]:>11}{mid[3]:>10}")
        print(f"{'':8}first audio, each run: {[r.first_audio_ms for r in runs]}")
    total = sum(r.cost_usd for runs in results.values() for r in runs)
    print(f"\n{args.runs} runs each. Cost: ${total:.4f}. Nothing was saved.")
    print("This is the PC's share only: the phone adds the photo, the upload and playback.")
    return 0


def _eval_models() -> int:
    from .claude_client import AnthropicBackend
    from .evals_models import run_models_eval, table

    reads = run_models_eval(load_settings(), AnthropicBackend())
    for r in reads:
        if not r.ok:
            print(f"MISS  {r.reader}, {r.sample}: {r.detail}")
    print(f"\n{table(reads)}\n\nCost: ${sum(r.cost for r in reads):.4f}. Nothing was saved.")
    return 0


def _eval_compare(limit: float) -> int:
    from . import think_compare
    from .claude_client import AnthropicBackend

    rows, spent = think_compare.run(load_settings(), AnthropicBackend(), limit)
    for r in rows:
        # No model names, times or costs here: they would give the page's answers away.
        shown = all(a["titles"] for a in r["answers"])
        print(f"{r['name']}: both answered{'' if shown else ', without titles'}")
    print(f"\n{len(rows)}/{len(think_compare.QUESTIONS)}. Cost: ${spent:.4f}. Pick on /compare.")
    return 0 if len(rows) == len(think_compare.QUESTIONS) else 1


def cmd_eval(args: argparse.Namespace) -> int:
    from . import claude_client, report

    settings = load_settings()
    before = claude_client.spent_in_process
    served_before = report.served_total(settings.db_path)
    try:
        return _run_eval(args)
    finally:
        # Evals that use the real database have their rows there already (report --cost counts
        # them as served); only the rest, from throwaway databases, goes to the ledger.
        spent = claude_client.spent_in_process - before
        elsewhere = spent - (report.served_total(settings.db_path) - served_before)
        if elsewhere > 1e-9:
            report.note_eval_spend(settings.data_dir, args.what, elsewhere)


def _run_eval(args: argparse.Namespace) -> int:
    from .evals import PASS_MARK, RECEIPT_FIXTURES, run_receipt_eval
    from .modes.receipt import money

    if args.what == "photos":
        return _eval_photos(args)
    if args.what == "compare":
        return _eval_compare(args.limit)
    if args.what == "models":
        return _eval_models()
    if args.what == "latency":
        return _eval_latency(args)
    settings = load_settings()
    if args.what == "deep":
        # The deep model is checked and priced whether or not SIDEKICK_DEEP is on in .env.
        settings = replace(settings, deep=True)
    deps = _real_deps(settings, check_models=True)
    if args.what in ("router", "brain", "deep", "promises", "review", "coach"):
        return _eval_text(args.what, deps)
    folder = Path(args.dir) if args.dir else RECEIPT_FIXTURES
    results = run_receipt_eval(deps.claude, folder)

    def show(cents: int | None) -> str:
        return "null" if cents is None else money(cents)

    for r in results:
        line = f"{'PASS' if r.ok else 'FAIL'}  {r.file}"
        if r.error:
            line += f"  error: {r.error}"
        elif not r.ok:
            line += (
                f"  total {show(r.got_total)} (want {show(r.expected_total)}), "
                f"date {r.got_date} (want {r.expected_date})"
            )
        print(line)
    passed = sum(r.ok for r in results)
    cost = sum(r.cost_usd for r in results)
    print(f"\n{passed} of {len(results)} right on total and date. Cost: ${cost:.4f}")
    return 0 if passed >= min(PASS_MARK, len(results)) else 1


def cmd_tuning(args: argparse.Namespace) -> int:
    from .tuning import load_tuning_with_source

    tuning, source = load_tuning_with_source(load_settings().data_dir)
    print(f"Source: {source}")
    for key, value in tuning.as_json().items():
        if key == "short_commands":
            print(f"{key} ({len(value)}):")
            for phrase in value:
                print(f"    {phrase}")
        else:
            print(f"{key}: {value}")
    return 0


def cmd_mcp(args: argparse.Namespace) -> int:
    from . import mcp_server

    return mcp_server.main()


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="python -m sidekick")
    sub = parser.add_subparsers(dest="cmd", required=True)

    p = sub.add_parser("ingest", help="run one command on a photo, as the phone would")
    p.add_argument("photo")
    p.add_argument("command", help='what you would say, for example "log this receipt"')
    p.add_argument("--json", action="store_true", help="print the raw reply")
    p.set_defaults(func=cmd_ingest)

    p = sub.add_parser("say", help="run one spoken command, with or without a photo")
    p.add_argument("command", help='for example "add eggs to my shopping list"')
    p.add_argument("--photo")
    p.add_argument("--heard", help='what the phone heard just before; "save that" keeps it')
    p.add_argument("--barcode", help="a barcode the phone read, for price checks")
    p.add_argument("--json", action="store_true", help="print the raw reply")
    p.set_defaults(func=cmd_ingest)

    p = sub.add_parser("serve", help="start the API for the phone")
    # Loopback by default. Phase 2 binds the PC's Tailscale address; never a public one.
    p.add_argument("--host", default="127.0.0.1")
    p.add_argument("--port", type=int, default=8787)
    p.add_argument("--fake", action="store_true", help="canned replies, no Claude (tests only)")
    p.set_defaults(func=cmd_serve)

    p = sub.add_parser("logs", help="show logs the app sent")
    p.add_argument("--follow", "-f", action="store_true")
    p.add_argument("--lines", "-n", type=int, default=50)
    p.add_argument(
        "--check", action="store_true", help="the latest glasses check from the phone, as a table"
    )
    p.set_defaults(func=cmd_logs)

    p = sub.add_parser("report", help="one readable digest of the phone's logs for a window")
    p.add_argument("--since", default="30m", help='"30m", "2h", "1d" or an ISO time (default 30m)')
    p.add_argument("--test", action="store_true", help="add the phone-test answers (PHONE_TEST.md)")
    p.add_argument("--cost", action="store_true", help="only the model spend for the window")
    p.add_argument(
        "--mark",
        action="store_true",
        help='remember this point: the next "New since the last report" starts here',
    )
    p.set_defaults(func=cmd_report)

    p = sub.add_parser("eval", help="accuracy check with the real model (costs a few cents)")
    p.add_argument(
        "what",
        choices=[
            "receipts",
            "router",
            "brain",
            "deep",
            "promises",
            "review",
            "photos",
            "latency",
            "coach",
            "models",
            "compare",
        ],
    )
    p.add_argument("--dir", help="folder with receipt images or photos; for latency, one photo")
    p.add_argument(
        "--limit", type=float, default=0.6, help="compare: stop before this many dollars"
    )
    p.add_argument("--runs", type=int, default=5, help="latency: how many times to ask")
    p.add_argument(
        "--question", help='latency: a question asked with no photo, e.g. "why is the sky blue"'
    )
    p.set_defaults(func=cmd_eval)

    p = sub.add_parser("brain", help="the nightly review (runs by itself while serve is up)")
    p.add_argument(
        "action",
        choices=["digest", "now", "queue", "collect"],
        help="digest: print what would be sent (free). now: run it at once (full price). "
        "queue/collect: use the half-price batch route",
    )
    p.set_defaults(func=cmd_brain)

    p = sub.add_parser("retention", help="delete photos past the retention period")
    p.add_argument("--dry-run", action="store_true", help="only count them")
    p.set_defaults(func=cmd_retention)

    p = sub.add_parser("voice", help="reply audio made on this PC with Kokoro")
    p.add_argument("action", choices=["setup", "list", "say"])
    p.add_argument("text", nargs="?", help="what to say (for `say`)")
    p.add_argument("--voice", help="voice ID from `voice list`")
    p.add_argument("--out", default="voice-sample.wav", help="where `say` writes the audio")
    p.set_defaults(func=cmd_voice)

    p = sub.add_parser("tuning", help="the tunable numbers in use and where they came from")
    p.set_defaults(func=cmd_tuning)

    p = sub.add_parser("mcp", help="the read-only Brain MCP server, on stdin and stdout only")
    p.set_defaults(func=cmd_mcp)

    args = parser.parse_args(argv)
    return args.func(args)


if __name__ == "__main__":
    sys.exit(main())
