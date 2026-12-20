# Next: where to pick up

Updated at every stop, so a new session or a compaction starts here. Read CLAUDE.md, then this, then PROGRESS.md.

**Where:** Round C (approved Dec 19; hard stop Dec 24, 6 PM Central). Part 0 is phone-tested (build 84, all 7 pass, tagged `tested-50555824803`). Pushed on Dec 19 and in CI: e12cabc (phone-test answers sent at once and kept until the PC has them; step 5's wording), ab03d38 (Part 1B chief of staff and 1C self-tuning, both off), 1ac531e (Playwright dashboard tests, new `dashboard` job in backend.yml). Runs: backend 50564405076, iOS 50564405091. When both are green: `py -3.12 scripts/promote.py`, then a phone test of the outbox (only iOS changed for it) together with Part 2's first build.

**Then, in order:** Part 2, the Visual Coach engine (capture, reader, rules check, change tracking, exact solver, hint ladder, spoken answer and a Glance diagram), then the Rubik's cube (kociemba), then bills, recipes and parking signs, then Sudoku if time allows. Its diagrams get a dashboard page and a Playwright test. Approving self-tuning from the phone (Status page) is not built; the dashboard does it.

**Plan of the rest:** Real-model checks under 25 cents in all for Round C (none spent on 1B/1C: both were built and tested with FakeClaude; the first real nights cost about 3¢ for the chief and under 1¢ for tuning once Collan turns them on).

**Written up, not built this round (Collan, Dec 19):** chess (python-chess, Stockfish, Maia-2 for "your level"), Show me once (a talked-through job into a step guide with photos and torque values), and local readers on the RTX 4060. Each gets a short plan here when Part 2 ends.

**Don't:** push to main by hand (use `py -3.12 scripts/promote.py`); set GitHub secrets; chase XCTest's idle stall; read `.env` or copy PRIVATE.md; use the humanizer or marketing-skills plugins; sign in to or change an outside site without asking.
