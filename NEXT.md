# Next: where to pick up

Updated at every stop, so a new session or a compaction starts here. Read CLAUDE.md, then this, then PROGRESS.md.

**Where:** Round C (approved Dec 19; hard stop Dec 24, 6 PM Central: main green with a tested build to sideload before the glasses arrive Dec 25). Part 0 (the Round B.3 phone-test fixes) is built on `work`, CI pending. Then Collan's Part 0 phone test (`PHONE_TEST.md`, 7 steps); `py -3.12 scripts/tested.py <run id>` once it passes.

**Then, in order:** Part 1: A, the model policy (job kind and context to model and reason; escalate one step only on a failed check; per-model daily caps inside the $15 guard; Opus 5.5 priced in `config.py` after checking the docs); B, the nightly chief of staff on the Batch API (Opus 5.5 and Fable 5.2 side by side for the first week; place names on reminders only, never live location); C, self-tuning proposals approved on the phone or dashboard, logged and undoable. Dashboard pages get Playwright tests in CI with screenshots. Part 2: the Visual Coach engine, then the Rubik's cube (kociemba), then bills, recipes and parking signs, then Sudoku if time allows. Real-model checks under 25 cents in all.

**Written up, not built this round (Collan, Dec 19):** chess (python-chess, Stockfish, Maia-2 for "your level"), Show me once (a talked-through job into a step guide with photos and torque values), and local readers on the RTX 4060. Each gets a short plan here when Part 2 ends.

**Don't:** push to main by hand (use `py -3.12 scripts/promote.py`); set GitHub secrets; chase XCTest's idle stall; read `.env` or copy PRIVATE.md; use the humanizer or marketing-skills plugins; sign in to or change an outside site without asking.
