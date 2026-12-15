# Progress

## Current phase: 2 (iPhone app on MockDeviceKit) is built; waiting for the manual test and "next"

Phase 0 still has one open item: manual test step 5 with the real glasses.

## Done

### Phase 2

- `ios/`: the Sidekick app. `project.yml` (XcodeGen) is turned into an Xcode project in CI; there is no project file in the repo.
- `CaptureSource` with four sources: mock glasses (MockDeviceKit, through the real DAT session, stream and `capturePhoto` calls), phone camera, a bundled test image, and a real-glasses stub that says it arrives in Phase 3.
- A command end to end: "On it", photo, face blur (Apple Vision, on the phone), upload, spoken reply, full text and photo on screen with the cost.
- Push-to-talk with on-device speech recognition only, plus a typed-command field.
- Offline queue on disk; retried on a 30-second timer and when the app comes to the front. The backend never runs one command ID twice.
- Remote logs to `/v1/logs` (every command, DAT state change and error); `python -m sidekick logs --follow` shows them.
- Status screen: backend connection, spend, DAT registration/device/session/stream, last error, build number, days left on the signature.
- First-launch setup stores the backend address and token in the Keychain.
- Backend: command IDs for safe retries, and `serve --fake` (canned replies, no Claude) for CI.
- CI (`ios.yml`): unsigned `Sidekick-unsigned.ipa`; 12 unit tests and 4 UI tests on an iOS 26.4 simulator against `serve --fake`. The demo test logs a receipt end to end from a mocked glasses photo.
- `docs/PHONE_SETUP.md`: `tailscale serve` and first-launch steps.

### Phase 1

- `backend/sidekick/`: config, SQLite + FTS5 storage, image handling (EXIF stripped, downscaled), Claude wrapper, budget guard, router, mode registry, `receipt` and `ask` modes, FastAPI app, CLI.
- API: `POST /v1/command`, `POST /v1/logs`, `GET /v1/status`, all behind the bearer token.
- CLI: `python -m sidekick ingest | serve | logs | eval receipts`.
- 52 tests on a FakeClaude backend; no network, no cost. ruff clean.
- 10 synthetic receipts in `backend/tests/fixtures/receipts` (drawn by `make_receipts.py`; every merchant and number is made up). One has a stained total and one has no date; the right answer for those is null.
- Real-model check on 2026-12-14 (`eval receipts`, claude-sonnet-5-5): **10 of 10** right on total and date, $0.048 for the run. One receipt through `ingest` took 4.4 s and cost $0.0036 (target: 12 s).

### Phase 0

- Confirmed the mwdat-ios skills and `search_dat_docs` are available (docs v1.1).
- `docs/DAT_NOTES.md`: what DAT allows, with doc links, open questions and a table of SPEC claims verified or corrected.
- Scaffold, secret scan (pre-commit hook and CI), `backend.yml` (green), `ios.yml` (unsigned `.ipa` of Meta's CameraAccess sample under `com.collan.sidekick`), `docs/SIDELOAD.md`.
- Manual test steps 1 to 4 passed on 2026-12-14 (sideloaded with a free Apple ID, launched, mock camera feed shown).

## Next

1. Collan: the Phase 2 manual test below.
2. Collan: Phase 0 step 5 with the real glasses, the Sideloadly log, and the Developer Center checklist. Phase 3 needs all three.
3. On "next": Phase 3, real glasses.
4. Before Phase 4: settle the listening rule. PRIVATE.md asks for always-on listening and recording; SPEC section 6 allows acting only on speech after a trigger and forbids storing anything else.

## Phase 2 manual test

1. PC: start the backend and share it on the tailnet (docs/PHONE_SETUP.md): `.venv\Scripts\python -m sidekick serve`, then in a second window `tailscale serve --bg 8787` and `tailscale serve status`.
2. PC: `gh run download --name Sidekick-unsigned-ipa --dir builds`, then sideload `builds\Sidekick-unsigned.ipa` with Sideloadly (docs/SIDELOAD.md), bundle ID exactly `com.collan.sidekick`. It replaces the Camera Access sample.
3. iPhone: open Sidekick, enter the `https://...ts.net` address and the token from `.env`, tap **Save and test**: "Connected."
4. With **Photo from** set to **Mock glasses**, type `log this receipt` and tap **Send**. Allow the camera and local network prompts the first time. Expect "On it", then "$10.41 at Corner Brew Cafe, dining. Saved." spoken and shown with the photo and its cost (about half a cent; this one calls Claude).
5. Hold **Hold to talk**, say "log this receipt", let go: expect "Already logged". Then stop `serve` on the PC, send again (it says it can't reach the backend and shows "1 waiting to send"), restart `serve`, and within 30 seconds the queued command goes through. On the PC, `python -m sidekick logs --follow` shows all of it.

## Phase 1 manual test

Run from the repo root in PowerShell. Steps 1 to 4 call Claude and cost about 1.5 cents in total.

1. `.venv\Scripts\python -m pip install -e "backend[dev]"` then `.venv\Scripts\python -m pytest backend`: 52 passed.
2. `.venv\Scripts\python -m sidekick ingest backend\tests\fixtures\receipts\receipt_02.jpg "log this receipt"`: it says "$10.41 at Corner Brew Cafe, dining. Saved." (the merchant's capitalisation may differ) and prints the cost.
3. Run the same command again: "Already logged ... Not saved again."
4. `.venv\Scripts\python -m sidekick ingest backend\tests\fixtures\receipts\receipt_08.jpg "log this receipt"`: it asks for a retake because the total is under a stain.
5. Take a phone photo of a real receipt, copy it to the PC (outside the repo, or under `data/`, which is ignored) and ingest it. Check the total, date and merchant against the paper. This is the test the synthetic set can't do.

## Phase 0 manual test

1. Download the build: `gh run download --name CameraAccess-unsigned-ipa --dir builds` (docs/SIDELOAD.md step 1).
2. Sideload it with Sideloadly and a free Apple ID, bundle ID exactly `com.collan.sidekick`; save the log; trust the developer profile on the iPhone.
3. Launch "Camera Access": the home screen appears with no crash.
4. Mock glasses: tap the ladybug icon, **Enable MockDeviceKit**, **Pair Ray-Ban Meta**, tap the device's name to expand its card, switch on **Power** and **Donned**, set **Camera source** to **Back camera**, and swipe the sheet down. The screen says "Ready". Tap **Start session**; only then does the **Preview** pill (eye icon) appear above it. Tap **Preview**. The phone camera's picture should appear as if it came from the glasses.
5. Disable MockDeviceKit. With Developer Mode on in the Meta AI app, tap **Connect**, approve in Meta AI, then **Start Session** and **Preview** with the real glasses on. Report whether live video appears and whether iOS asked to join a Wi-Fi network.

Step 5 needs the verified developer account from the checklist below. Steps 1 to 4 do not.

## Developer Center checklist (Collan)

Site: https://wearables.developer.meta.com

- [ ] Sign in and verify the developer account with identity verification (Team > Verification). Required for Developer Mode since Dec 9, 2026.
- [ ] Designate a test account. Also required for Developer Mode.
- [ ] Meta AI app: update it and the glasses firmware to the versions listed for SDK 1.1 on the Version Dependencies page.
- [ ] Meta AI app: Settings > App Info > tap the App version number five times > turn on Developer Mode.
- [ ] Create a project for Sidekick.
- [ ] Configuration: add the iOS app with bundle ID `com.collan.sidekick` and the Apple Team ID.
- [ ] Product listing: set the app name to **Sidekick** (this is the word matched for "Hey Meta, start Sidekick").
- [ ] Configuration > Capabilities > **Show experimental capabilities**: turn on Voice Invocation, Speech, Inputs and Camera Capture. Leave Audio Streaming off.
- [ ] Distribute: create a **new version** after saving capabilities (a saved change does not update existing versions).
- [ ] Distribute > Release channels > Beta: assign that version and invite your own Meta account as a tester. Needs the organization verified.
- [ ] Later, only if a release-channel build is needed: store the project's `META_APP_ID` and `CLIENT_TOKEN` as Actions secrets.

The last five items are not needed until Phase 3/4. The exact labels come from Meta's docs and may differ slightly on the site.

## Known issues and risks

- **Free signing vs. Wi-Fi streaming (unresolved).** Meta's iOS guide says camera streaming runs over a Wi-Fi network hosted by the glasses and needs the Hotspot Configuration entitlement. A free Apple ID may not be able to sign that entitlement. I could not confirm Apple's rule either way from the web. Manual test step 5 and the Sideloadly log settle it. If streaming fails for this reason, the options are the paid Apple Developer Program ($99/yr) or a design built on standalone photos, and Phase 3 planning changes.
- **Experimental features may need more than Developer Mode.** Voice Invocations needs a project version on the Beta channel, which needs a verified organization. Whether Speech, Inputs and Camera Capture work in Developer Mode alone is not stated in the docs. A release-channel build also uses attestation (bundle ID + Team ID), untested with a free personal team.
- **Public artifacts.** CI artifacts in a public repo can be downloaded by any signed-in GitHub user. Once `META_APP_ID` and `CLIENT_TOKEN` are set as secrets they are written into the app's `Info.plist` inside that artifact. They are app identifiers that ship inside every DAT app, not server secrets, but treat this as a known exposure. Developer Mode builds leave them empty.
- **Sound comes from the phone speaker in Phase 2.** Routing speech to the glasses is Phase 3 audio work.
- **The phone camera source opens Apple's camera screen** and needs a tap on the shutter. A hands-free phone capture was not built, since glasses are the hands-free path.
- **The queue only retries while the app is open.** iOS does not let a sideloaded app upload freely in the background.
- **Battery and thermal warnings are not shown yet.** They come from real hardware (Phase 3); the status row says so.
- **Meta's own sample still has 3 failing simulator tests** (photo and video capture). Sidekick's mock photo capture passes in the same CI setup, so this no longer blocks anything and the sample job was removed.
- **Mock glasses on the iPhone use the phone's back camera as the video feed**, as Meta's sample does; the photo itself is the built-in sample receipt or one chosen in Settings.
- **Receipt accuracy is proven on drawn receipts only.** The 10 fixtures are clean renderings with mild tilt, blur, dimming and noise. Real thermal paper, creases and glasses photos are harder; Phase 1 manual test step 5 and Phase 3 are the real check.
- **Photos given to `ingest` are not face-blurred.** Blurring is the phone app's job (Apple Vision, Phase 2). Feed the CLI receipts, not photos of people.
- **Short system prompts are not cached.** Claude caches prefixes of 512 tokens or more; the router and ask prompts are shorter, so they are sent at full price (a fraction of a cent). The cache marker is in place for when prompts grow.
- **Failed commands keep their photo.** A retake or a Claude error leaves the stored image until the 30-day retention job (Phase 6) removes it.
- **The retention job and "forget" commands are Phase 6.** Until then nothing deletes images automatically.
- **The sample's simulator tests do not pass in CI yet.** This job is non-blocking and separate from the `.ipa` build. Two causes are fixed (wrong simulator runtime, parallel clones). In the third run every UI test that ran (16) failed because the app crashed at launch on the simulator; the suspected cause is that the test build had code signing turned off, and a fourth run with signing on is the check. This must be green before Phase 2 depends on MockDeviceKit UI tests.
- The DAT 1.1.x row of Meta's Version Dependencies page did not come back from doc search; read it on the site before Phase 3.
- `gh` and `tailscale` are installed but were not on PATH in the Phase 0 session. A new PowerShell window fixes this.
- The MockDevice MCP can't be used here: it needs a simulator on the same machine.
- PRIVATE.md still lacks the iPhone model, the PC's Tailscale name (needed for Phase 2) and auto-pause places (needed for Phase 3).

## Decisions

- 2026-12-14, scope change from Collan: two must-have modes added to SPEC section 4, **brain** (second brain) and **glance** (the phone screen as the display). The request was one line, so the details are my reading of it and are open to correction:
  The wording in SPEC modes 9 and 10 is Collan's own; both are built in Phase 5. Points to settle when Phase 5 is planned:
  - glance's Lock Screen Live Activity needs a widget extension, which is a second signed target and a second App ID under free signing (limit: 10 new App IDs per 7 days, 3 apps). Unverified whether Sideloadly signs it cleanly.
  - glance's lyrics card needs a licensed lyrics API, which is usually paid, and a way to know what's playing.
  - brain lists "board notes" and "cards" as capture types; no mode creates those yet.
  - brain's nightly job is a Claude call that must fit inside the $15 monthly budget guard.

- Phase 2, 2026-12-14:
  - XcodeGen generates the Xcode project in CI from `ios/project.yml`.
  - Swift language mode 5 (the compiler is still Swift 6.3) to keep concurrency checking from blocking a project that can't be compiled locally.
  - MockDeviceKit is linked into every build, since mock glasses are a real source in this app and it is only ever a debug build for one phone.
  - No entitlements file, so a free Apple ID has nothing it can't sign. The Hotspot entitlement question is Phase 3's.
  - Phone to PC over `tailscale serve` (HTTPS on the tailnet, backend on 127.0.0.1). Plain HTTP is allowed only for `localhost`, for the CI tests.
  - Push-to-talk uses Apple's speech recognition and refuses to run unless it can do so on-device.
  - If face detection fails, the photo is not sent at all. Each face box is grown by 25% and blurred; if the blur can't be drawn it is filled black.
  - Photos leave the phone as JPEG with a long edge of at most 2400 px.
  - One photo is taken with every command (a toggle turns it off); the backend decides what to do with it.
  - The glasses stream is stopped after each photo and the device session is kept.
  - Commands rejected by the backend (HTTP 4xx other than 401) are not retried; network errors, 401 and 5xx are queued.
  - UI tests get the backend address, token, source and command through launch environment variables, never the Keychain.
  - The mock video clip for CI is copied from Meta's repo at build time and not committed.
  - DAT telemetry is opted out in `Info.plist`.

- Phase 1, 2026-12-14:
  - Modes live in `backend/sidekick/modes/` (inside the Python package), not `backend/modes/` as SPEC section 3 words it.
  - A minimal `ask` mode ships now, because the router needs a default.
  - At 100% of the budget, `receipt` still works (it is marked essential and costs under a cent); `ask` and the router's model call are refused. Each mode sets this with one flag.
  - Amounts are stored as integer cents. Claude returns them as printed strings and the code converts; anything that is not a clean amount or a real YYYY-MM-DD date is stored as null.
  - Dates on receipts are read as US month/day/year.
  - Return-by is stored only when a date is printed; "returns within 30 days" gives null.
  - A receipt with an unreadable total is not saved at all; the reply asks for a retake.
  - The duplicate check needs merchant, date and total all present; the merchant is compared ignoring case and punctuation.
  - Receipts use effort `medium`, the router and ask use `low`.
  - Sonnet calls turn on Anthropic's server-side fallback (beta `server-side-fallback-2026-07-01`): a request a safety classifier declines is retried on the previous Sonnet. Haiku has no fallback; a decline becomes "I couldn't process that one."
  - Images sent to Claude: long edge 1568 px for receipts, 1024 px for quick looks. Stored copies are capped at 2400 px. All are re-encoded, which drops EXIF including GPS.
  - `/v1/command` is multipart form data: `transcript`, `time`, `place`, `lat`, `lon` and up to 4 `images`. Only the first image is stored for now.
  - `serve` binds 127.0.0.1:8787 by default; Phase 2 will bind the Tailscale address.
  - Added `GET /v1/status` (version and spend) for the app's status screen.
  - The fixtures are drawn with Pillow's built-in font so they can be regenerated on any machine.
  - Model prices are in `config.py`: Sonnet 5.5 $2 / $10 and Haiku 5.5 $0.10 / $0.50 per million tokens.

- CI checks out Meta's sample instead of copying it into this repo.
- The sample is pinned to the "Release 1.1.1" commit on Meta's `main` branch, because the version tags contain only the binary package.
- The sample is sideloaded under `com.collan.sidekick`, so it uses no extra App ID and Sidekick replaces it in place later.
- Debug configuration for the sample build, which keeps the MockDeviceKit menu.
- Xcode 26.4 (the SDK's stated minimum) on the `macos-26` runner.
- Commits go directly to `main`.
- Python 3.12 through a local `.venv` (`py -3.12`); the system default is 3.13.
- Secret scanning is a small shell script shared by the hook and CI, with no extra tool to install.
- DAT telemetry will be opted out in Sidekick's `Info.plist` (`MWDAT > Analytics > OptOut`).
- MockDevice MCP is not used; mock flows run as UI tests in CI.
