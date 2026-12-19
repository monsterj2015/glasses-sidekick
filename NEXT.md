# Next: where to pick up

Updated at every stop, so a new session or a compaction starts here. Read CLAUDE.md, then this, then PROGRESS.md.

**Where:** Round B.3 Part C (design polish), approved by Collan on Dec 19 with the classifier answer (b). Step 0 is in progress: the flaky mock-clip test is fixed (the writer waits for the encoder's ready signal) and the screenshot tour is written (`ScreenshotTour`, shard ui-1, its own backend on port 8788, artifact `screenshots`). Its first green run gives the "before" pictures.

**Then:** items 1-6 in one push, 7-12 in the next (each green, then `scripts/promote.py`), motion last (half a day at most). Then `PHONE_TEST.md` gets steps that walk each tab, and Collan runs the Round B.3 phone test.

**Don't:** push to main by hand (use `py -3.12 scripts/promote.py`); set GitHub secrets; chase XCTest's idle stall; read `.env` or copy PRIVATE.md.
