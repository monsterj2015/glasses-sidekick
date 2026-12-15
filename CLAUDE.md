# Sidekick

[SPEC.md](SPEC.md) is the source of truth. [PROGRESS.md](PROGRESS.md) has status and decisions. [docs/DAT_NOTES.md](docs/DAT_NOTES.md) has what Meta's glasses SDK allows.

## Commands (PowerShell, from the repo root)

```powershell
# First time
py -3.12 -m venv .venv
.venv\Scripts\python -m pip install -e "backend[dev]"
git config core.hooksPath .githooks

# Backend
.venv\Scripts\python -m ruff check backend
.venv\Scripts\python -m pytest backend

# Run one command as the phone would (calls Claude: about half a cent per receipt)
.venv\Scripts\python -m sidekick ingest <photo> "log this receipt"
.venv\Scripts\python -m sidekick say "where are my keys"   # a command with no photo; free if no model is needed
.venv\Scripts\python -m sidekick serve            # API and dashboard on 127.0.0.1:8787 (also runs retention and the nightly review)
.venv\Scripts\python -m sidekick logs --follow    # logs the app sent
.venv\Scripts\python -m sidekick eval receipts    # real-model accuracy check, about 5 cents; never in CI
.venv\Scripts\python -m sidekick eval router      # routing check, under a cent (eval brain: about a cent)
.venv\Scripts\python -m sidekick eval photos      # my own photos in data\eval_photos through the real model; a few cents
.venv\Scripts\python -m sidekick eval latency     # reply speed, old way against new, real model and voice; under a cent
.venv\Scripts\python -m sidekick brain digest     # what the nightly review would send; free
.venv\Scripts\python -m sidekick retention --dry-run
.venv\Scripts\python -m sidekick voice setup      # one time: download the Kokoro speech model (340 MB)

# Secret scan over every tracked file (the pre-commit hook scans staged changes)
sh scripts/secret-scan.sh --all

# iOS: builds only on GitHub Actions (there is no Mac)
gh workflow run ios.yml
gh run watch
gh run download --name Sidekick-unsigned-ipa --dir builds
```

If `gh` isn't found, open a new PowerShell window or use `& "$env:ProgramFiles\GitHub CLI\gh.exe"`.

## Working rules

- No Mac: never ask the user to open Xcode. iOS builds and tests run in CI.
- One phase at a time: plan, wait for OK, build, then tests pass, PROGRESS.md updated, commit, 5-step manual test, stop.
- One question at a time, only for real decisions. Otherwise pick a default and log it under Decisions in PROGRESS.md.
- DAT calls come from the mwdat-ios skills and `search_dat_docs`, never from memory. Link the doc page in a comment for any non-obvious DAT call.
- Read PRIVATE.md, but never copy its contents into a tracked file.

## Hard rules (SPEC section 6)

- Never identify people or run face recognition. Blur faces on-device before an image is stored or uploaded.
- Never interfere with the glasses' capture LED or other privacy indicators.
- Listening: mic on during a session, audio only in a rolling 2-minute RAM buffer on the phone. Kept only on "Sidekick, save that" (clip saved under `data/audio/`, plus an on-device transcript) or a command. Never written to disk or uploaded otherwise.
- Audio never goes to Claude, ever; only on-device transcripts do. The backend stores a clip only for "save that". Speaker labels are "Speaker 1", never a name. Act only on speech after the wake word or a trigger.
- "Pause" turns the mic off until "resume". No auto-pause places.
- Don't use in-stream Audio Streaming.
- Raw images and saved clips auto-delete after 30 days (configurable). "Forget that" and "forget today" delete captures, clips included.
- The repo is PUBLIC: never commit secrets, tokens, `.env`, `PRIVATE.md`, `data/`, logs, photos or real receipts. Fixtures are synthetic or scrubbed.
- Tests use a FakeClaude client and cost nothing.
- Experimental DAT features sit behind feature flags. With all of them off, the app still works with push-to-talk and the phone camera.
- Small commits.
