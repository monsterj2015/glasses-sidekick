# Next: where to pick up

Updated at every stop, so a new session or a compaction starts here. Read CLAUDE.md, then this, then PROGRESS.md.

**Where:** Round B.3 Part C (design polish) is built and green: iOS run 50529001449, every test on its first try, main promoted to 444dfeb. Before pictures: run 50515196568's `screenshots`; after: run 50529001449's. Waiting on Collan's Round B.3 phone test (`PHONE_TEST.md`, 14 steps; 8-14 walk each tab and the lens), sideloading run 50529001449's `Sidekick-unsigned-ipa`.

**Then:** read the answers with `sidekick report --since <test start> --test`, fix what fails (each fix with a test), `py -3.12 scripts/tested.py 50529001449` once it passes, move Round B.3 to `docs/history/`, then Round C (by Dec 24 night). The leftovers of Part C are listed in PROGRESS.md (the large-text audit's placeholders, Ready's breathing cost at Full, the speaking ring's fixed curve).

**Don't:** push to main by hand (use `py -3.12 scripts/promote.py`); set GitHub secrets; chase XCTest's idle stall; read `.env` or copy PRIVATE.md.
