# Sidekick

[SPEC.md](SPEC.md) is the source of truth. [NEXT.md](NEXT.md) is where to pick up. [PROGRESS.md](PROGRESS.md) has the current state, Next, open issues and the newest phone test; older rounds are in [docs/history](docs/history) and decisions in [docs/DECISIONS.md](docs/DECISIONS.md). [docs/DAT_NOTES.md](docs/DAT_NOTES.md) has what Meta's glasses SDK allows.

## Commands (PowerShell, from the repo root)

```powershell
# First time
py -3.12 -m venv .venv
.venv\Scripts\python -m pip install -e "backend[dev]"
git config core.hooksPath .githooks

# Backend
.venv\Scripts\python -m ruff check backend scripts
.venv\Scripts\python -m pytest backend

# The dashboard in a real browser (Playwright, Chromium; screenshots in backend\e2e\screenshots, and CI's dashboard job keeps them)
.venv\Scripts\python -m pip install -e "backend[dev,e2e]"; .venv\Scripts\python -m playwright install chromium
$env:SIDEKICK_E2E = "1"; .venv\Scripts\python -m pytest backend\e2e

# Run one command as the phone would (calls Claude: about half a cent per receipt)
.venv\Scripts\python -m sidekick ingest <photo> "log this receipt"
.venv\Scripts\python -m sidekick say "where are my keys"   # a command with no photo; free if no model is needed
.venv\Scripts\python -m sidekick serve            # API and dashboard on 127.0.0.1:8787 (also runs retention and the nightly review)
.venv\Scripts\python -m sidekick logs --follow    # logs the app sent
.venv\Scripts\python -m sidekick report --since 30m   # the digest of a window: commands, warnings, memory, health, what's new
.venv\Scripts\python -m sidekick report --since 2h --test   # ...plus the phone-test answers (PHONE_TEST.md)
.venv\Scripts\python -m sidekick report --since 2026-12-19 --cost   # model spend, served and evals
.venv\Scripts\python -m sidekick eval receipts    # real-model accuracy check, about 5 cents; never in CI
.venv\Scripts\python -m sidekick eval router      # routing check, under a cent (eval brain, on the plan model, Opus 5.6: about two cents)
.venv\Scripts\python -m sidekick eval photos      # my own photos in data\eval_photos through the real model; a few cents
.venv\Scripts\python -m sidekick eval latency     # reply speed, old way against new, real model and voice; under a cent
.venv\Scripts\python -m sidekick eval promises    # the commitment catcher on three notes, real fast model; under a cent
.venv\Scripts\python -m sidekick eval review      # the quiz writer on three notes, real fast model; under a cent
.venv\Scripts\python -m sidekick eval coach       # the Visual Coach's readers on five synthetic photos, real smart model; about 3 cents
.venv\Scripts\python -m sidekick eval models      # ten made-up photos through every model that could read them: accuracy, seconds, cost; about 40 cents
.venv\Scripts\python -m sidekick eval compare     # six think-hard questions, plan model against deep model, picked unlabelled on /compare; about 50 cents
.venv\Scripts\python -m sidekick brain digest     # what the nightly review would send; free
.venv\Scripts\python -m sidekick retention --dry-run
.venv\Scripts\python -m sidekick voice setup      # one time: download the Kokoro speech model (340 MB)

# Secret scan over every tracked file (the pre-commit hook scans staged changes)
sh scripts/secret-scan.sh --all

# Branches: commit and push to work, where CI runs. Main moves only to a green work commit.
git push origin work
py -3.12 scripts/promote.py            # fast-forwards main to work once both workflows are green
py -3.12 scripts/tested.py <run id>    # Collan phone-tested it: tag tested-<run id>, .ipa to builds\known-good
py -3.12 scripts/ci_minutes.py --since 2026-12-19   # runner minutes, for the round's cost line

# iOS: builds only on GitHub Actions (there is no Mac). Poll; don't use `gh run watch`.
gh run view <run id> --json status,conclusion,jobs
gh run download <run id> --name Sidekick-unsigned-ipa --dir builds
```

If `gh` isn't found, open a new PowerShell window or use `& "$env:ProgramFiles\GitHub CLI\gh.exe"`.

## Working rules

- No Mac: never ask the user to open Xcode. iOS builds and tests run in CI.
- One phase at a time: plan, wait for OK, build, then tests pass, PROGRESS.md updated, commit, 5-step manual test, stop.
- One question at a time, only for real decisions. Otherwise pick a default and log it in docs/DECISIONS.md.
- Commit to `work` and push there; never push to `main` by hand. `scripts/promote.py` moves main to a `work` commit only when its CI is green, so main and the build sideloaded from it are always green. Tag every phone-tested build with `scripts/tested.py`, which keeps its .ipa in `builds/known-good/` as the fallback.
- Time box: if one failure survives two CI runs, stop and report what is known with 2-3 options and their cost, instead of a third attempt.
- Check numbers before using them: when a prompt quotes counts, run IDs or line numbers, verify them first and say if they have changed.
- Phone tests and reviews read `sidekick report`, not raw log rows. The round's phone-test steps go in `PHONE_TEST.md` (Status > Phone test shows them; `report --test` reads the answers).
- Notes stay small: PROGRESS.md keeps the current state, Next, open issues and the newest round's phone test; a finished round moves to `docs/history/<round>.md`. NEXT.md holds the exact resume point and is updated at every stop.
- Each round's PROGRESS entry ends with a cost line: real-model spend (`sidekick report --cost --since <round start>`) and CI runner minutes (`scripts/ci_minutes.py --since <round start>`).
- DAT calls come from the mwdat-ios skills and `search_dat_docs`, never from memory. Link the doc page in a comment for any non-obvious DAT call.
- Read PRIVATE.md, but never copy its contents into a tracked file.

## Keep it solid (every round)

- Every bug fix comes with a test that fails without the fix.
- A flaky test is a bug: find the cause; never rerun it or loosen it until it passes. CI's one rerun of a failed test is only a safety net: each "Passed on a second try" warning is a bug to fix in the next round.
- No new `Task.sleep` to wait for something; wait for the event, with a time limit that logs when it runs out. A round that changes code which already polls or guesses a time replaces that wait.
- Leave it better: a round that changes a feature inside `AppModel.swift` moves that feature into its own type. No new file over 600 lines.
- An ignored error (`try?`) either logs or has a one-line reason.
- A red CI run is fixed before any new feature work.
- When CI is red, read the failures from every job of the run before changing anything, fix them all in one push, and while a run is going, check the rest of the code for the same kind of bug. Every run ends with one list of all failures and all tests that only passed on retry (the run page's summary).
- A new or changed app-PC message gets a shared fixture in `fixtures/contract/`: the backend's tests write it and the iOS unit tests decode it.
- Each round ends by adding three counts to PROGRESS.md, so they can be seen going down: lines in `AppModel.swift`, `Task.sleep` in the app, `try?` in the app.

## Hard rules (SPEC section 6)

- Never identify people or run face recognition. Blur faces on-device before an image is stored or uploaded.
- Never interfere with the glasses' capture LED or other privacy indicators.
- Listening: mic on during a session, audio only in a rolling 2-minute RAM buffer on the phone. Audio is never written to disk, uploaded or stored. "Sidekick, save that" keeps the on-device transcript only.
- Audio never goes to Claude or to the backend, ever; only on-device transcripts do. Speaker labels are "Speaker 1", never a name. Act only on speech after the wake word or a trigger.
- "Pause" turns the mic off until "resume". No auto-pause places.
- Don't use in-stream Audio Streaming.
- Raw images auto-delete after 30 days (configurable). "Forget that" and "forget today" delete captures.
- The repo is PUBLIC: never commit secrets, tokens, `.env`, `PRIVATE.md`, `data/`, logs, photos or real receipts. Fixtures are synthetic or scrubbed.
- Tests use a FakeClaude client and cost nothing.
- Experimental DAT features sit behind feature flags. With all of them off, the app still works with push-to-talk and the phone camera.
- Small commits.
