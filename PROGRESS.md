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

1. Collan: run the 5-step manual test (below) and report back, including the Sideloadly log.
2. Store the Apple Team ID as the `APPLE_TEAM_ID` Actions secret (docs/SIDELOAD.md step 4).
3. Start the Developer Center checklist (below); identity verification can take time, so begin it early.
4. On "next": Phase 1, backend core and receipt mode.

## Phase 0 manual test

1. Download the build: `gh run download --name CameraAccess-unsigned-ipa --dir builds` (docs/SIDELOAD.md step 1).
2. Sideload it with Sideloadly and a free Apple ID, bundle ID exactly `com.collan.sidekick`; save the log; trust the developer profile on the iPhone.
3. Launch "Camera Access": the home screen appears with no crash.
4. Tap the ladybug icon, **Enable MockDeviceKit**, **Pair Ray-Ban Meta**, switch on Power and Donned, choose the Back camera as the camera source, close the sheet, **Start session**, then **Preview**. The phone camera's picture should appear as if it came from the glasses.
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
- The DAT 1.1.x row of Meta's Version Dependencies page did not come back from doc search; read it on the site before Phase 3.
- `gh` and `tailscale` are installed but were not on PATH in the Phase 0 session. A new PowerShell window fixes this.
- The MockDevice MCP can't be used here: it needs a simulator on the same machine.
- PRIVATE.md still lacks the iPhone model, the PC's Tailscale name (needed for Phase 2) and auto-pause places (needed for Phase 3).

## Decisions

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
