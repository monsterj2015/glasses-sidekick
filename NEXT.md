# Next: where to pick up

Updated at every stop, so a new session or a compaction starts here. Read CLAUDE.md, then this, then PROGRESS.md.

**Where:** Round B.3, Part B (workflow round), on the `work` branch. Approved by Collan on Dec 19 with one change: the image classifier stays on the phone, loaded only while a "next time I see …" reminder waits (`ThingSpotter`).

**Done in Part B (on `work`, first push pending):** `ThingSpotter`; CI on `work`; `scripts/promote.py`, `scripts/tested.py`, `scripts/ci_minutes.py` with tests; `sidekick report` (`--test`, `--cost`, `--mark`); the phone test (`PHONE_TEST.md`, `GET /v1/phone-test`, Status > Phone test, fixtures `phone_test.json` and `phone_test_result.json`); PROGRESS.md cut down; CLAUDE.md and SPEC rules; the reviewer's findings fixed.

**Still to do in Part B:** push to `work`, poll the run to green (time box: two runs), then `py -3.12 scripts/promote.py` (the one real push of Done); record the run and the CI minutes in PROGRESS; report to Collan with the classifier question (Vision cannot unload its model: own Core ML model, or accept "since launch").

**Then:** show Collan the Part C plan (design polish, Prompt 2b) and wait for OK.

**Don't:** push to main by hand; set GitHub secrets; chase XCTest's idle stall; read `.env` or copy PRIVATE.md.
