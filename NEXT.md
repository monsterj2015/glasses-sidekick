# Next: where to pick up

Updated at every stop, so a new session or a compaction starts here. Read CLAUDE.md, then this, then PROGRESS.md.

**Where:** Round C (approved Dec 19; hard stop Dec 24, 6 PM Central: main green with a tested build to sideload before the glasses arrive Dec 25). On `work`: Part 0 (2c2b0b7), the Settings large-text fix from iOS run 50546549188 (52b639b; that run also had two stale deep-rule counts, fixed in 81ce94a), and Part 1A, the model policy (81ce94a). CI on 81ce94a: backend run 50551258007 green; iOS run 50551257979 red on one test only, `testTour7LargestTextAndBoldSettings`, the second run in a row (time box reached, options put to Collan): the audit flagged two unlabelled "Text clipped" items on the first Settings screen at the largest size, where nothing is cut in the screenshot; they sit where the list runs under the tab bar, so the audit likely counts text half-hidden at the screen edge (the first run's "Voice" was likely the same). Collan chose (Dec 19): the tour ignores clipped items at the screen edge or under the tab bar, and items with no element; pushed for a third run. Then `promote.py`, the Part 0 phone test, `tested.py`.

**Then, in order:** Part 1B, the nightly chief of staff; 1C, self-tuning; Playwright dashboard tests; Part 2.

**Plan of the rest:** Part 1B, the nightly chief of staff on the Batch API (Opus 5.5 and Fable 5.2 side by side for the first week; place names on reminders only, never live location); C, self-tuning proposals approved on the phone or dashboard, logged and undoable. Dashboard pages get Playwright tests in CI with screenshots. Part 2: the Visual Coach engine, then the Rubik's cube (kociemba), then bills, recipes and parking signs, then Sudoku if time allows. Real-model checks under 25 cents in all.

**Written up, not built this round (Collan, Dec 19):** chess (python-chess, Stockfish, Maia-2 for "your level"), Show me once (a talked-through job into a step guide with photos and torque values), and local readers on the RTX 4060. Each gets a short plan here when Part 2 ends.

**Don't:** push to main by hand (use `py -3.12 scripts/promote.py`); set GitHub secrets; chase XCTest's idle stall; read `.env` or copy PRIVATE.md; use the humanizer or marketing-skills plugins; sign in to or change an outside site without asking.
