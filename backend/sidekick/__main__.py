"""Command line: python -m sidekick <ingest | serve | logs | eval | voice>."""

from __future__ import annotations

import argparse
import json
import sys
import time
from pathlib import Path

from .config import Settings, load_settings
from .db import connect


def _real_deps(settings: Settings, check_models: bool = False):
    from .claude_client import AnthropicBackend
    from .pipeline import build_deps

    backend = AnthropicBackend()
    if check_models:
        missing = backend.check_models([settings.fast_model, settings.smart_model])
        if missing:
            sys.exit(f"Claude does not list these configured models: {', '.join(missing)}")
    return build_deps(settings, backend)


def cmd_ingest(args: argparse.Namespace) -> int:
    from .pipeline import handle_command

    photo = Path(args.photo)
    if not photo.is_file():
        print(f"No such file: {photo}", file=sys.stderr)
        return 2
    reply = handle_command(_real_deps(load_settings()), args.command, [photo.read_bytes()])
    if args.json:
        print(json.dumps(reply.to_dict(), indent=2))
    else:
        budget = reply.data["budget"]
        print(f"Speech:  {reply.speech}")
        print(f"Display:\n{reply.display}")
        print(
            f"Mode: {reply.data['mode']}   Cost: ${reply.data['cost_usd']:.4f}   "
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

        deps = build_deps(settings, FakeBackend(responder=demo_responder))
        speaker = FakeVoice()
    else:
        deps = _real_deps(settings, check_models=True)
        speaker = _load_voice(settings)
    uvicorn.run(create_app(deps, speaker), host=args.host, port=args.port)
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


def cmd_logs(args: argparse.Namespace) -> int:
    conn = connect(load_settings().db_path)
    last = 0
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
            for r in rows:
                data = "" if r["data_json"] == "{}" else f"  {r['data_json']}"
                print(
                    f"{r['ts'] or r['received_at']}  {r['level'].upper():7} "
                    f"{r['source']}/{r['event']}  {r['message']}{data}",
                    flush=True,
                )
                last = r["id"]
            if not args.follow:
                return 0
            time.sleep(1)
    except KeyboardInterrupt:
        return 0


def cmd_eval(args: argparse.Namespace) -> int:
    from .evals import PASS_MARK, RECEIPT_FIXTURES, run_receipt_eval
    from .modes.receipt import money

    folder = Path(args.dir) if args.dir else RECEIPT_FIXTURES
    deps = _real_deps(load_settings(), check_models=True)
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


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="python -m sidekick")
    sub = parser.add_subparsers(dest="cmd", required=True)

    p = sub.add_parser("ingest", help="run one command on a photo, as the phone would")
    p.add_argument("photo")
    p.add_argument("command", help='what you would say, for example "log this receipt"')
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
    p.set_defaults(func=cmd_logs)

    p = sub.add_parser("eval", help="accuracy check with the real model (costs a few cents)")
    p.add_argument("what", choices=["receipts"])
    p.add_argument("--dir", help="folder with receipt images and expected.json")
    p.set_defaults(func=cmd_eval)

    p = sub.add_parser("voice", help="reply audio made on this PC with Kokoro")
    p.add_argument("action", choices=["setup", "list", "say"])
    p.add_argument("text", nargs="?", help="what to say (for `say`)")
    p.add_argument("--voice", help="voice ID from `voice list`")
    p.add_argument("--out", default="voice-sample.wav", help="where `say` writes the audio")
    p.set_defaults(func=cmd_voice)

    args = parser.parse_args(argv)
    return args.func(args)


if __name__ == "__main__":
    sys.exit(main())
