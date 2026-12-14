# Progress

## Current phase: 0 (prove the pipeline), waiting on the sideload test

## Done

- Confirmed the mwdat-ios skills and `search_dat_docs` are available (docs v1.1).
- `docs/DAT_NOTES.md`: what DAT allows, with doc links, open questions and a table of SPEC claims verified or corrected.
- Scaffold: `backend/` (Python 3.12 package, ruff, pytest), `ios/` placeholder, `docs/`, `CLAUDE.md`, this file.
- `scripts/secret-scan.sh` runs as a pre-commit hook and in CI. It blocks private paths, key-shaped strings and the literal values in the local `.env`.
- `.github/workflows/backend.yml`: secret scan, ruff, pytest. Green.
- `.github/workflows/ios.yml`: builds Meta's CameraAccess sample (DAT 1.1.1) on `macos-26` with Xcode 26.4 as an unsigned `.ipa` under bundle ID `com.collan.sidekick`; a second, non-blocking job runs the sample's unit and MockDeviceKit UI tests on a simulator.
- `docs/SIDELOAD.md`: PowerShell and Sideloadly steps.

## Next

1. Collan: manual test steps 1 to 4 passed on 2026-12-14 (sideloaded with a free Apple ID, launched, mock camera feed shown). Still to do: step 5 with the real glasses, and send the Sideloadly log.
2. Store the Apple Team ID as the `APPLE_TEAM_ID` Actions secret (docs/SIDELOAD.md step 4).
3. Start the Developer Center checklist (below); identity verification can take time, so begin it early.
4. On "next": Phase 1, backend core and receipt mode.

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
