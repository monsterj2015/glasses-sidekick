# Next: where to pick up

Updated at every stop, so a new session or a compaction starts here. Read CLAUDE.md, then this, then PROGRESS.md.

**Where:** Round B.3. Parts A and B are done and green (Part B: run 50501701600; main promoted by `scripts/promote.py`). Waiting for Collan: his OK on the Part C plan (design polish, Prompt 2b), and his answer on the image classifier (Vision cannot unload its model: our own Core ML model, or accept "under 60 MB when no such reminder has waited since launch").

**First in Part C:** fix the flaky `SidekickTests.testMockClipIsWrittenAsAPlayableVideo` ("The mock video writer stalled.", passed on a second try in run 50501701600).

**Don't:** push to main by hand (use `py -3.12 scripts/promote.py`); set GitHub secrets; chase XCTest's idle stall; read `.env` or copy PRIVATE.md.
