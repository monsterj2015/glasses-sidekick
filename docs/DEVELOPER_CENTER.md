# Developer Center checklist (Collan)

Moved from PROGRESS.md in Round B.3, Part B.


Site: https://wearables.developer.meta.com

- [x] Sign in and verify the developer account with identity verification (Team > Verification). Required for Developer Mode since Dec 9, 2026. (Done by Collan, 2026-12-18: a version is active on Beta, which needs the verified organization.)
- [x] Designate a test account. Also required for Developer Mode. (Done by Collan, 2026-12-18: an active Beta tester; which account is in PRIVATE.md.)
- [ ] Meta AI app: update it to **V302 or newer** and the glasses firmware to **V130 or newer** (the minimums for DAT 1.2.0 on the Version Dependencies page). After a firmware update, restart the glasses: photo capture can fail until then (known issue).
- [ ] Meta AI app: Settings > App Info > tap the App version number five times > turn on Developer Mode.
- [x] Create a project for Sidekick. (Done by Collan, 2026-12-18.)
- [x] **Round A.2:** Configuration > iOS app details (done by Collan, 2026-12-18; the saved bundle ID and Team ID are in PRIVATE.md, never in this file). Enter:
  - the **bundle ID** and **Team ID** exactly as Status shows them on the signature card;
  - **Universal link**: `https://monsterj2015.github.io/glasses-sidekick/meta/` (needs GitHub Pages on).

  Without the Team ID the site refuses to create a version ("Add a Team ID before creating a new version"). It refuses a custom scheme like `sidekick://` in the universal link field. See DAT_NOTES section 16.
- [x] Product listing: the app name is **Sidekick** (done by Collan, 2026-12-17). It is the word matched for "Hey Meta, start Sidekick".
- [x] Configuration > Capabilities > **Show experimental capabilities**: Voice Invocation, Inputs and **Motion** are on (done by Collan, 2026-12-17). Leave Audio Streaming off.
- [ ] Speech and Camera Capture: only if those features are tried.
- [ ] Only if you try `Sidekick-entitled.ipa` with a paid team: turn on **Wi-Fi Aware** too (DAT 1.2.0, iOS 26.5 or later, development and beta only).
- [x] Distribute > Versions: create a **new version** after the iOS details are saved, and wait until its Build says **Ready** (10 to 30 minutes). A saved change does not update existing versions. (Done by Collan, 2026-12-18: version 1.0.0 is Ready.)
- [x] Distribute > Release channels > Beta: assign that version and invite your own Meta account as a tester. Needs the organization verified. (Done by Collan, 2026-12-18: 1.0.0 is active on Beta with an active tester.)
- [ ] Only if the release-channel variant is needed: store `META_APP_ID`, `CLIENT_TOKEN` and `APPLE_TEAM_ID` as Actions secrets (`docs/SIDELOAD.md` step 5).

The last five items are not needed until Phase 3/4. The exact labels come from Meta's docs and may differ slightly on the site.
