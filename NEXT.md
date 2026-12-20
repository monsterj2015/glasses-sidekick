# Next: where to pick up

Updated at every stop, so a new session or a compaction starts here. Read CLAUDE.md, then this, then PROGRESS.md.

**Where:** Round C (approved Dec 19; hard stop Dec 24, 6 PM Central). Part 0 phone-tested (build 84, `tested-50555824803`). Pushed and in CI: e12cabc (phone-test outbox), ab03d38 (1B chief, 1C self-tuning), 1ac531e (Playwright job); backend run 50564405076 green (both jobs), iOS run 50564405091 was on its last shard. Committed, not yet pushed: f8a4268 (this file) and 807ec75 (Part 2, the Visual Coach: cube, bills, recipes, parking signs, Sudoku; one iOS line in `GlanceDeck`, a new contract fixture). Next: when 50564405091 is green, push, poll the new runs, `py -3.12 scripts/promote.py`, then hand Collan `PHONE_TEST.md` (Round C, Parts 1 and 2; 9 steps) with the build.

**Then:** Collan's choice on the cube solver (PROGRESS > Waiting on Collan: build tools, a pure-Python fallback, or later). A real-model check of the coach readers (`sidekick eval coach` on synthetic photos, a few cents) is not built; build it if time allows before Dec 24. The cost line and the three counts go into PROGRESS at the round's end (`sidekick report --cost --since 2026-12-19`, `scripts/ci_minutes.py --since 2026-12-19`). Approving self-tuning from the phone is not built (the dashboard does it).

**Plan of the rest:** Real-model checks under 25 cents in all for Round C (none spent on 1B/1C: both were built and tested with FakeClaude; the first real nights cost about 3¢ for the chief and under 1¢ for tuning once Collan turns them on).

**Written up, not built this round (Collan, Dec 19):** chess (python-chess, Stockfish, Maia-2 for "your level"), Show me once (a talked-through job into a step guide with photos and torque values), and local readers on the RTX 4060. Each gets a short plan here when Part 2 ends.

**Don't:** push to main by hand (use `py -3.12 scripts/promote.py`); set GitHub secrets; chase XCTest's idle stall; read `.env` or copy PRIVATE.md; use the humanizer or marketing-skills plugins; sign in to or change an outside site without asking.
