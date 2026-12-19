# Next: where to pick up

Updated at every stop, so a new session or a compaction starts here. Read CLAUDE.md, then this, then PROGRESS.md.

**Where:** Round B.3 Part C (design polish), approved by Collan on Dec 19 with the classifier answer (b). Step 0 (commit 0c98ba0, iOS run 50515196568) gives the "before" pictures (artifact `screenshots`). Items 1-12 are built, reviewed and pushed as one commit (they were written together; one CI cycle instead of two); its run gives the "after" pictures and the large-text tour's AUDIT lines (in the ui-1 log).

**Then:** fix what that run finds, promote (`py -3.12 scripts/promote.py`), compare before and after, motion last (half a day at most, anything left logged in PROGRESS.md). `PHONE_TEST.md` steps 8-13 walk each tab; Collan runs the Round B.3 phone test, then `scripts/tested.py`, the cost line and the final report.

**Don't:** push to main by hand (use `py -3.12 scripts/promote.py`); set GitHub secrets; chase XCTest's idle stall; read `.env` or copy PRIVATE.md.
