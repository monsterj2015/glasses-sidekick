# Progress

## Current state (2026-12-19)

- **Round B.3 is under way** (approved by Collan on Dec 19): Part A (fixes from the Round B part 2 phone test), then Part B (the workflow round) and Part C (design polish), each with its own plan and green CI run; the phone test comes after Part C. Round C (model policy, Visual Coach) must be done by Dec 24 night; real glasses arrive Dec 25.
- **Round B part 2 phone test, build 72, Dec 19:** story reminders, the commitment catcher, the deep tier (with and without a photo) and the offline lines in the PC's voice passed. Four findings, now Round B.3 Part A: a promise listed twice after a second "save that"; the offline brain answered "what's the capital of Australia" once and put it off the next time; a held note's photo with `photos_dropped 1` in the background log; 132-139 MB in the background against 36 MB after Round B part 1.
- Round B, part 1 (the fixes from the Round A.3 phone test) is built: see "Round B, part 1" at the top of Done and "Round B, part 1: phone test" under Next. Build: CI run 50383390261, green (292 unit tests and 18 simulator UI tests; GitHub cancelled its build-for-testing job once for lack of a runner, and the failed jobs were run again). Its one list: one UI test passed on a second try (the chip test; the XCTest idle stall, see Known issues). The first run of part 1, 50377651711, found a hang in a new unit test (fixed in 2d265ef, see "Flaky tests" under Round B). Part 2 (Brain 2.0) is being built in the order Collan gave: offline brain (built, see "Round B, part 2" at the top of Done and its phone test under Next), then the morning brief, the deep tier and the commitment catcher.
- **Round B part 1 phone test, build 50383390261, 2026-12-18: steps 1 to 4 passed** (the calm PC-off card; Skip cut the spoken question in 3.3 s; warnings, not errors; the background footprint 78 MB before the trim, 36 MB after). Step 5: the first hold after the app comes to the foreground still heard "What's 2" (8 characters, released at 1,812 ms) at 21:25:19 UTC, as at 19:04; the next hold was whole. Collan's four follow-ups, each with a test, in one push after the offline brain: (1) the first hold after the foreground (the recogniser's cold start: warm it when the app comes forward, or a longer catch-up for the first hold); (2) the check's microphone and speaker steps passed on AirPods ("over hands-free"): pass only when the route is the Ray-Ban Meta, otherwise say which device was found; (3) the motion step failing on mock glasses is an error: a warning on mock, like the microphone and speaker steps; (4) `listen/start_failed` "Session activation failed" is still an error at launch (21:15 and 21:16 UTC), and once the microphone took 182 s and 4 tries to come back: find why activation fails at launch, and retry at once when the app comes to the foreground. Built the same day: see "Round B, part 1 follow-ups" under Done.
- **Round A.3 phone test, build 50339336003, 2026-12-18: all 5 steps passed** (talking and the offline queue with Send, pocket mode locked, camera on, the glasses check, App health). Found on the way, fixed in Round B part 1: the PC-off screen was red and said the same thing three times; a Skip during the spoken question only counted when the sentence ended; App health counted expected events as errors; the first "what's two plus two" was heard as "What's 2".
- **MetricKit reports do arrive on a sideloaded build.** The first one (report a9875ab9bb6d4ed0, the day to Dec 17, build 65, iOS 26.7.3) reached the PC log as `health/exits`: 2 normal exits and 2 background exits for memory pressure. Pocket mode had logged a 475-second suspension at 05:25 UTC on Dec 18. Round A.3's open question ("whether a sideloaded build receives these reports at all") is answered.
- Round A.3 (keep it solid: stale queued commands, App health, the contract check, the flaky tests and the new working rules) is built: see "Round A.3" at the top of Done and "Round A.3: phone test" under Next. Backend: 484 tests. Build: CI run 50339336003, green (276 unit tests and 18 simulator UI tests in the two UI groups plus the pause and background tests; the run's Summary lists no failure and no test that needed a second try). The fourth 5x run, 50326203249, was green in every group: 20, 70 and 1,370 of 1,370 test runs, no retry. The first build of the round, 50290646002, was green the same way in 19 minutes. GitHub Pages is on.
- Round A.2 (faster builds, numbers tuned from the PC, the Meta Developer Center setup, the Hey Meta step, mock buttons on the check's cards, and the head-gestures switch) is built: see "Round A.2" at the top of Done and "Round A.2: phone test" under Next. Backend: 466 tests. Build: CI run 50255120732, green (213 unit tests and 25 simulator UI tests; no test needed a second try, and one group was run again after GitHub cancelled it before it started); the times are under "Faster builds".
- Round A.1 (fixes from the phone test of build 50197085784) is built: see "Round A.1" at the top of Done and "Round A.1: phone test" under Next. Build: CI run 50212623605, green (192 unit tests, 25 simulator UI tests). Real-model spend: about 0.3 cents (`eval router` 22 of 22, `eval latency` twice). Backend: 445 tests.
- Round A (getting ready for the glasses on Dec 25) is built: DAT 1.2.0, glasses warnings, always-on listening with "save that", the keys photo and barcode, the hand skeleton, the glasses check, the signing countdown and the phone's latency split. See "Round A" at the top of Done; its phone test is "Round A: phone test" under Next. Build: CI run 50197085784, green (170 unit tests, 24 simulator UI tests, all three .ipa files); it is the build to sideload. Real-model spend this round: $0.0004 (`eval router`, 16 of 17; the miss, an Apple stock question routed to ask instead of live, is not from this round). Backend: 383 tests.
- Phases 0 to 2 are built. The two Phase 2 bugs are fixed and reply audio is in; the build to sideload is CI run 49484653038.
- Every part of Phases 4 to 6 that runs on the PC is built and tested: nine new modes, the nightly review, the dashboard, CSV export, retention and the forget commands.
- Silent controls are built behind feature flags (all off by default) and were reworked after the outside review: no hand-over-the-lens sign, nothing on a single tap or tap-and-hold, swipes added as "may not arrive", and no gesture window. See "Review fixes" under Done.
- "Save that" keeps text only (your decision of 2026-12-15). The backend's clip storage, the dashboard player and the clip endpoints are removed; an old database has its clips deleted and the column dropped the next time the backend starts.
- Phase 3 (real glasses) has not started. Its plan was shown on 2026-12-14 and is not approved yet.
- The latency pass is built on both sides. On the PC, the first audio of a quick answer is ready 1.5 s after the command arrives; the old way took 7.3 s. The phone's share (photo, upload, playback) is built but not measured, because that needs the phone. See "Latency pass" under Done.
- Before Round A, the newest green iOS build was CI run 49831579231 (140 unit tests, 16 simulator UI tests). It is run 49749778339 (stage 3, which Collan checked on the phone and said looks good) plus the fixes from the code review of 2026-12-16, and it is the build to sideload. Backend: 369 tests. `Sidekick-unsigned.ipa` declares Bluetooth Classic; `Sidekick-entitled.ipa` is the Wi-Fi variant for a paid team.
- Camera on and pocket mode (both 2026-12-15, night) are built behind their own switches. Neither has run on an iPhone or with real glasses. The pocket test for Dec 25 is under "Waiting on Collan".
- Phone test of 2026-12-16 (run 49717590521, phone camera, no glasses): every step of the combined test passed: receipt with the new voice, speed, chips, interrupt, timer, call confirm, QR, hand signs (8 of 8), offline queue, and pocket mode with the phone locked for a minute (wake word answered in 1.6 s). One bug, the missing camera-off sound, is fixed in code and waits for a phone check.
- The redesign was approved on 2026-12-16. Stage 1 (theme, lens, Home, Status, Settings, first-run screen, haptics), the polish from the build 34 screenshots and stage 2 (Brain and Glance tabs) are built; see Done. The Brain and Glance polish, "Forget this", the budget ring and stage 3 (gesture editor, launch animation, app icon) are built too; see "Brain and Glance polish, and stage 3" at the top of Done. The redesign's three stages are all in.
- Live answers are built on both sides: weather and the time anywhere for free, web search for the rest, with a 25-cent daily cap. See "Live answers" under Done. Real-model spend on its check: 2.2 cents (limit 5).
- An outside review of the repo was worked through on 2026-12-15: see "Review fixes" under Done for what was fixed, what I disagreed with and what is still open.
- Real-model spend on checks: about 8 cents before the review work, plus 1.5 cents during it (limit for the review work: 25 cents).
- The features borrowed from VisionClaude and RayBanClaude are built, each behind its own switch and off by default. See "New features" under Done. Real-model spend for that work: $0.00001 (limit 25 cents).

## Decisions for you

**0. New features borrowed from VisionClaude and RayBanClaude: approved by you on 2026-12-15 (evening) and built.** See "New features" under Done. Nothing here needs a decision; it stays for the record of why the subscription route was dropped.

- **The subscription route is not being built.** You said to stop if it was not clearly allowed, and it is not. Claude Code channels are a research preview, and a self-written channel loads only with `--dangerously-load-development-channels` in a window left open on the PC. Anthropic's Consumer Terms forbid access "through automated or non-human means, whether through a bot, script, or otherwise" unless an API key is used or Anthropic explicitly permits it. The Claude Code legal page allows signing in to "the unmodified Claude Code binary" with your own subscription, which covers typing into it, not a phone relay driving it. Both projects also need the Read tool for photos, against your "no file tools" rule. Pages read on 2026-12-15: https://code.claude.com/docs/en/channels, https://code.claude.com/docs/en/legal-and-compliance, https://www.anthropic.com/legal/consumer-terms. To revisit it, ask Anthropic for a ruling.
- Built, each behind its own switch and off by default: cost-ordered routing, QR and barcode reading, quick-mode chips, phone actions, interrupt, translator, the encrypted phone copy and direct mode; plus the audio notes in `docs/DAT_NOTES.md`.
- Ideas only were reused, not code; the README credits both projects.

**1. Signing: free signing cannot carry the entitlement Meta's guide requires for camera streaming.**

**Updated 2026-12-15 (night): Bluetooth Classic is now the default camera link, so the free Apple ID should be enough.** Still option A (free Apple ID), but for a better reason than "try it and see".

- What changed: Meta's replies in the SDK's GitHub issues 276 and 376 say that an app which declares Bluetooth Classic (the `external-accessory` background mode and the `com.meta.ar.wearable` accessory protocol) streams the camera over Classic, and that "that path doesn't need any paid capabilities". Both are plain Info.plist keys, not entitlements. One developer confirmed streaming over Classic on SDK 1.0.1.
- What I did: the ordinary build (`Sidekick-unsigned.ipa`) now declares Classic. `Sidekick-entitled.ipa` is built without those keys and asks for the Hotspot entitlement: it is the Wi-Fi build, only useful with a paid team.
- What is not proven: nobody in those threads ran Classic on SDK 1.1.1 or under free signing, and the 1.1 docs do not mention it. The cost is a lower frame rate and resolution than Wi-Fi. The Dec 25 photo test decides it.
- If the photo test fails on Classic: then the $99 Apple Developer Program and the Wi-Fi build are the remaining route (option B below). The Sideloadly log test for the entitled build is no longer needed first; skip it unless we get there.
- Free signing and the new keys: background modes and the accessory protocol are Info.plist keys, which a free Apple ID signs like any other. I could not re-read the cells of Apple's capability table this session (the page loads without them), so treat "free signing allows these" as my understanding plus Meta's statement, to be confirmed by the sideload itself: if Sideloadly installs the build and the app launches, it was allowed.

| Option | Cost | What you get |
|---|---|---|
| A. Free Apple ID, Bluetooth Classic (current) | $0 | Camera over Classic at a lower quality, a 7-day signature, 3 apps. |
| B. Apple Developer Program | $99 a year | Wi-Fi streaming at full quality, apps that last a year, and the Hotspot capability. |

**3. Hand signs: decided 2026-12-15 (night), a deliberate "camera on" that you start.** Built behind its own switch (Settings > Controls > "Camera on (for hand signs)"). See "Camera on" under Done.

## Waiting on Collan

Round A.3 (2026-12-18):

- **The Round A.3 phone test** (under Next).
- **GitHub Pages is on.** I read the "Yes" at the end of your go-ahead as the answer to last round's Pages question and turned it on: it serves the repo's `docs/` folder from `main`, and the link page answers at `https://monsterj2015.github.io/glasses-sidekick/meta/`. To turn it off: the repo on GitHub > Settings > Pages > Unpublish site.

Round A.2 (2026-12-17):

- **GitHub Pages:** it has to be on for the universal link `https://monsterj2015.github.io/glasses-sidekick/meta/` to exist. It serves the repo's `docs/` folder from `main`.
- **Developer Center, Round A.2** (below): bundle ID, Team ID and universal link, then a new version on Beta.
- **Secrets, only if the release-channel variant is needed:** `docs/SIDELOAD.md` step 5. You run the three `gh secret set` lines yourself.
- **Dec 25:** "Hey Meta, start Sidekick" through the glasses check, in Developer Mode first (see "Dec 25 with the glasses").

Needs real hardware:

- Phase 0 manual test step 5 (real glasses stream under free signing), the Sideloadly log with the Team ID, and the Developer Center checklist below. Phase 3 needs all three.
- Approval of the Phase 3 plan.
- Always-on listening on the phone: the glasses microphone over HFP, battery drain, whether iOS keeps the microphone running in the background, the SpeechAnalyzer model download, Silero VAD and the wake word. None of this can be tried on a simulator in a useful way. The backend side ("save that" takes the text the phone heard) is done.
- Memory-mode frames from the glasses. The backend endpoint (`POST /v1/frames`) is done and drops near-duplicates; nothing sends to it yet.
- Voice Invocations, Inputs and Speech from DAT (Phase 4), each behind a feature flag.
- Speech through the glasses speakers instead of the phone.
- The combined manual test below, and the offline-queue step from the Phase 2 test, which is still to do.

The entitlement trial (five minutes, no glasses needed):

1. `gh run download --name Sidekick-unsigned-ipa --dir builds` (the newest green iOS run).
2. In Sideloadly, pick `builds\Sidekick-entitled.ipa`, keep the bundle ID `com.collan.sidekick`, and sign in with your Apple ID as usual. This build has no Lock Screen widget, to keep the trial about one thing.
3. Before pressing Start, open Sideloadly's log (the "Advanced options" arrow, then the log box at the bottom).
4. Press Start. Copy the whole log and send it to me, whether it works or not. I am looking for any line with "entitlement", "HotspotConfiguration", "capability" or "provisioning profile", and for the final line (installed, or an error code).
5. Whatever happens, put the ordinary `Sidekick-unsigned.ipa` back on the phone afterwards. It is the one to use.

**Dec 25, first test: the pocket test.** Everything else about real glasses depends on this, so it comes first. Use the ordinary `Sidekick-unsigned.ipa`.

Set up, once:

1. PC: `.venv\Scripts\python -m sidekick serve` in one window, `.venv\Scripts\python -m sidekick logs --follow` in a second.
2. Phone, Sidekick > Settings > Controls: turn on **Capture button and touchpad** and **Pocket mode (phone locked)**. Allow the microphone, speech recognition and notifications when asked. Photo from: **Glasses**.
3. Status tab, "Pocket mode": State should say **Listening**, and Microphone should name the glasses with "(glasses, hands-free)". If it says "not the glasses", note it and carry on: the phone's own microphone is being used.
4. Phone unplugged, glasses on. Lock the phone and put it in your pocket. Note the time and the phone's battery level.

Then, without unlocking, at **1 minute**, **10 minutes** and **30 minutes** after locking, do all three and note what happens each time:

- **Voice:** say "Sidekick, what time is it". Expect a short tone after "Sidekick" and a spoken answer.
- **Button:** short-press the capture button. Expect "What is this?" to be answered about what you are looking at.
- **Photo:** say "Sidekick, log this receipt" while looking at a receipt. Expect "saved" with the shop and total.

Afterwards:

5. Look at the Lock Screen before unlocking: is there a "Sidekick: Listening" card or notification?
6. Turn the glasses off for ten seconds and on again (still locked). Within about half a minute you should hear "Sidekick is back".
7. Unlock. Status tab: write down "Finished while locked", "Came back after a drop" and "Phone battery use". Send me those, the battery level now, and the log window's contents.

What the log tells me: `pocket started`, `wake_command`, `command reply`, any `was_suspended` (iOS stopped the app, and for how long), `listen_failed` or `microphone_lost` (and why), `back`, and `pocket battery` every ten minutes with the percent per hour.

Also to try that day, each a real-glasses check I cannot make from here:

- "Hey Meta, start Sidekick" with the phone locked (Voice Invocation is on in the Developer Center; it may also need a version on the Beta channel). Does Sidekick's tone play, and does the next thing you say get answered?
- Action Button: iPhone Settings > Action Button > Shortcut > "Start Sidekick listening" (iOS 18 or later). Press it with the phone locked.
- Swipe Sidekick away in the app switcher, lock the phone, and try the capture button, then the Action Button shortcut. This shows whether anything can bring it back after it is killed.
- Camera on with hand signs while locked, and a head nod or shake after a question.
- Whether the first camera stream works at all over Bluetooth Classic under free signing, and what the photo looks like.

Silent controls, to test on real glasses and with real hands (each has its own switch in Settings > Controls):

- Developer Center: **Inputs** and **Motion** are on (done 2026-12-17); a new version on the Beta channel may still be needed. Without it the status line says "error: permissionDenied".
- Capture button: does a short press still take the glasses' own photo, and does a hold still start their own video, while Sidekick is listening? A short press now asks "what is this?", so it may take two photos.
- Touchpad: a single tap pauses the glasses' session. Check that Sidekick says so, does **not** resume it by itself (wait a minute), and that a second tap, or Resume on the Status tab, brings it back. Check that a double tap stops Sidekick talking. Try all four swipes and watch the log for `swipe_seen`: it shows whether swipes reach the app at all.
- Nod and shake: use "Learn from my nod" and "Learn from my head shake" first (Meta's known issue turns the axes by 90 degrees). Then say whether a normal nod is caught and whether walking sets it off.
- Hand signs: go through "Try it" for each sign with the phone camera and note which are recognised, and which are confused (one finger up against pointing is the likely one). Then try them through the glasses: the low-resolution stream may be too coarse.
- Camera on with real glasses: that a capture-button short press starts and stops it, that signs are read through the glasses' camera at the low resolution (and from how far), how warm the glasses get, and the real battery cost. For the last one: note the glasses' battery in the Meta AI app, run camera on ten times for 30 seconds each, and note it again; I replace the guess in Settings with that number. Also whether the glasses report their own low battery or heat to the app (today only the phone's are checked, plus the stream ending).
- Put-on brief: take the glasses off and on, and check one brief is spoken and a second one within 4 hours is not.
- Action Button: iPhone Settings > Action Button > Shortcut > "Trigger Sidekick". Needs an iPhone that has the button, and it is unknown whether a Sideloadly-signed app's shortcut shows up there.
- Battery: silent controls keep a glasses session open the whole time. How fast does that drain the glasses?
- False triggers: after a day of use, open the dashboard's Controls page and send me the rate.

Decided on 2026-12-15 (these were the open questions):

- **Lyrics: skipped for now.** "Show me the lyrics" keeps replying that it isn't set up.
- **Lock Screen Live Activity: built, needs your sideload to prove it.** The app now contains a widget extension (`com.collan.sidekick.widget`), which is a second App ID under free signing. I can't test signing from here. Sideload `builds\Sidekick-unsigned.ipa` as usual. If Sideloadly reports an error about the extension or an App ID, sideload `builds\Sidekick-unsigned-nowidget.ipa` instead (the same app without the widget) and send me Sideloadly's message; I then log it as not possible and leave it. If it installs: Settings > turn on **Show glances on the Lock Screen**, send `show me my shopping list`, lock the phone, and tell me whether the card is there.
- **"Save that" keeps the audio too.** Done on the backend; see Done.
- **Real-photo check: yes.** The command is ready. Take these five photos with your phone, with no people in them (the PC does not blur faces; the phone app does), and put them in `data\eval_photos\` with these names:
  1. `fridge.jpg`: your open fridge, straight on, shelves visible.
  2. `shelf.jpg`: one pantry shelf or cupboard with 5 to 15 things on it.
  3. `keys.jpg`: your keys lying somewhere ordinary, with enough of the surroundings to tell where.
  4. `plant.jpg`: one houseplant, whole plant in frame.
  5. `pet.jpg`: your pet, if you have one. Leave it out otherwise.

  Then run `.venv\Scripts\python -m sidekick eval photos`. It costs a few cents, prints what Sidekick said for each, and saves nothing. Send me the output with what was right and wrong.
- **Price checks at 1 to 3 cents: fine.**

## Done

### Round B.3, Part A: fixes from the Round B part 2 phone test (2026-12-19)

1. **A promise listed twice.** "Save that" a minute after a save sent the whole two minutes again, and the PC's check for a promise already listed compared exact wording, so "Send the lab report by Thursday (Priya)" got past "Send the lab report (Priya)". The phone now sends only what was heard since the last save the PC answered (`SaveThat`, its own type, and `Heard.savedUpTo`), and says "Nothing new since you last saved." when that is nothing, without asking the PC. A save the PC did not get marks nothing, so "say save that again once your PC is back" still has the words (the reviewer's catch: the first version marked at send time). The PC skips a promise that is open, or was kept in the last 24 hours, for the same person with the same content words or one wording's words inside the other's, the person's name left out of the count so a bare "Email (Priya)" does not swallow "Email the invoice (Priya)" (`promises.known`, `same_promise`). Tests: `test_promises.py` (four), `RoundATests` (two).
2. **The offline brain answered, then put off, the same question.** Apple's model sampled at random. It now uses greedy sampling, which Apple documents as "always produces the same output for a given input" for a given model version. Questions only the PC can answer (the wearer's own things such as "where are my keys" or "what did I say", news, prices, today's weather, what is in view) are put off by rule before the model is asked (`OfflineBrain.needsPC`), so the same question is put off every time; the reviewer tried 36 questions on the first version and "how do I unclog my drain", "what note is middle C" and "who sang Yesterday" were caught by it, so the rule names the wearer's things rather than any "my", and those are now tests. A plain question the model puts off gets one firmer second try. Each deferral logs a reason code (`needs_pc_rule`, or `model_twice` with the wording's code for each try), never words. "Try the offline questions" (was "Try ten questions") asks twelve, the two Dec 19 wordings added, each twice, and names any that came out differently. Tests in `BrainTests.swift`.
3. **A held note's photo.** Read in the code, not guessed: a held command's photo is written to the queue on disk (`hold`) before its card is marked queued, and until then the card is in flight; the trim never drops the photo of a card in flight, queued or not sent, only of older answered or failed ones. So the Dec 19 `photos_dropped 1` was an older answered card. To make that visible rather than inferred, the background log now has `photos_kept_queued` (photos kept because their command is not finished) next to `photos_dropped`. Test: `RoundBTests.testAPhotoThePCHasNotGotIsNeverDropped`.
4. **Background memory.** Measured first: the background log now says what each trim step gave back (`freed`: recent photos, thumbnails, recognisers) and what Recent holds (`recent_cards`, `recent_photos`, `recent_photo_kb`), and a new test in the app's own process (`MemoryProbeTests`) loads each part added in Round B part 2 (Vision's classifier, MapKit, CoreLocation's monitor, the speech voices and recogniser, Apple's model) and prints the footprint change; the CI summary lists them under "Memory in the simulator". First numbers (run 50471169175, simulator test host, baseline 60 MB): Vision's image classifier +47 MB on its first use and kept after (a second use +1); MapKit, CoreLocation's monitor, the speech voices and recogniser and Apple's model 0 to 3 MB each; twenty photo cards +6 MB, all given back by the trim. So the one big holder is the classifier, which runs only while a "when I see …" reminder waits (as on Dec 19). It now runs inside an autorelease pool so Vision's objects go as soon as it ends, and the background log says `image_classifier: loaded` once it has run. It did not: run 50473084734 measured the same +47 MB, kept. Vision holds its model for the life of the app and has no call to let it go, so the fix is a decision for Collan (Part B plan, Dec 19).
6. **CI:** run 50471169175 had one failure, a test of mine expecting a save mark it never set (the code was right; fixed). Run 50473084734 is green: 382 unit and 20 UI tests, every test passed on its first try.
5. **What passed stays covered:** story reminders (`test_story.py`), the commitment catcher (`test_promises.py`), the deep tier with and without a photo (`test_deep.py`), the offline lines in the PC's voice (`ExtrasTests`): all have tests already.

### Round B, part 2: Brain 2.0 (2026-12-18 and 19; all ten parts built, phone tested Dec 19)

Built in the order Collan gave. Each feature sits behind its own switch, off by default, in its own type; the phone's switches are under Settings > Brain 2.0 (`BrainFlags`, `SIDEKICK_BRAIN` at launch for UI tests), the PC's are `SIDEKICK_*` flags.

Builds: the offline brain is green in run 50392114263 (7726cfe; 318 tests, every one passed on its first try). The part 1 follow-ups, the morning brief and the deep tier are green in run 50418912034 (0d0456c and 8537d5f; 315 unit tests and 20 simulator tests, every one passed on its first try; the backend run on Linux rewrote the deep stream's example, fixed in 17ce209 before the next push). The commitment catcher is green in run 50422154886 (563b260; one test passed only on its second try: the glasses check's UI test waited 60 s for the motion step's result while the row still said "Running", though the step itself takes about 9 s on mock glasses (8.8 s on the retry), which is the XCTest idle stall under Known issues, not the app, per the Dec 18 decision; not chased). Story reminders and the part 2 follow-ups are green in run 50426340466 (6d4fa79, 23f31ca, 64c64fe; every test passed on its first try). Run 50426011549 before it was red on one compile error, a `Self` in a default argument, fixed in 64c64fe.

1. **Offline brain** (`Brain/OfflineBrain.swift`, `BrainTests.swift`). When the PC can't be reached and the switch is on, Apple's on-device model (the Foundation Models framework, iOS 26, an Apple Intelligence phone) answers plain questions on the phone: text only, a new session for every question so it has no memory, nothing leaves the phone and nothing is saved. It runs after the live answers and the phone's encrypted copy, and before direct mode, and takes a question only (no keyword rule, or the `ask` rule) with no photo: receipts and reminders still wait for the PC, and a question about what is in view goes on to direct mode or the queue, because the model can't see. The model's words are made fit for speech (markdown and list marks dropped, cut at a sentence end past 60 words) and the card says "On this phone, Apple's model". A question the model's own rules decline (Apple's guardrails decline benign questions at times), a model that is missing or not ready, a failure or an empty answer all hand the question on to direct mode or the queue, with a log line (`brain/offline_declined`, `brain/offline_unavailable`, `brain/offline_failed`); nothing is dropped. Settings > Brain 2.0 shows the model's state ("Ready", "Turn on Apple Intelligence in the phone's Settings", "Not on this phone", "Still downloading", "Needs iOS 26"). The model is behind a protocol (`OnDeviceModel`) with a fake in the tests, so the unit tests need no Apple Intelligence and the app compiles on iOS 17.2 (the Apple type is behind `canImport` and `@available(iOS 26)`). No UI test: the simulator on CI has no Apple Intelligence, so it could only show the question going on to the queue, which the unit tests cover; the phone test is the real check.

2. **Morning brief** (`backend/sidekick/morning_brief.py`, `GET /v1/brief/morning`, `Brain/MorningBrief.swift`). The first time the glasses go on between 5 AM and noon (`MorningBriefRule`, once a day, the day marked only when the brief came back), the phone asks the PC and says what comes back: "Good morning. It's Friday, December 18. Today: water the fern. Next up: renew the passport on Monday. 1 thing on the shopping list. You saved 2 things yesterday. Sidekick has cost $3 this month." Built from saved data, no model, under 70 words (three due reminders named, the rest counted; overdue ones count as today's). Two switches: `SIDEKICK_MORNING_BRIEF=1` on the PC (shown in `/v1/status` features and on the Settings > Brain 2.0 row "On the PC"; with it off the PC answers 404 and the phone says nothing, logged once per launch) and "Morning brief" on the phone. Delivered from the glasses' don event (`onDonned`), independent of the Controls "brief" binding and its hours. Shown and said as a local reply ("Morning brief" in Recent, the PC's voice when it is quick). Contract fixture `brief_morning.json` (the PC's clock fixed in the test). Simulator test `testTheMorningBriefIsSaidWhenTheGlassesGoOn` (mock glasses doffed and donned; the CI backend runs with the switch on and an empty database, so the brief says "Nothing is due"); UI tests take the brief at any hour.

3. **Deep tier** (`backend/sidekick/modes/deep.py`, `test_deep.py`). "Sidekick, think hard about ..." is a mode of its own, reached by that phrase only (its keyword rule comes before the spend rule's; the router model is never offered it, `Mode.routable = False`). It says "Thinking hard, this takes a bit" the moment the command arrives, before the model is asked, then the answer sentence by sentence on Claude Fable 5.2 (`deep_model`, $8/$40 per million, effort high, up to 8,000 tokens, one try of up to 120 s and no retry), and the card shows the cost like every reply, with the route "Thought hard, Fable 5.2". Its own daily cap, `SIDEKICK_DEEP_DAILY_CAP_USD` (75 cents), is counted by purpose like the live lookups' and sits inside the monthly guard; past it the phrase says so and the other tiers carry on. The PC's switch is `SIDEKICK_DEEP=1`: off, "think hard about X" is an ordinary question. With it on, the nightly review runs on the deep model through the Batch API (half price, so about the smart model's full price). The deep step is a fourth rung of the cost ladder (`routes.DEEP`, shown on the dashboard's route table once on or used), `/v1/status` carries `deep_today_usd`, `deep_cap_usd` and the `deep` feature, and the phone shows "Thinking hard today" on Status and the switch's state under Settings > Brain 2.0. Two changes for everyone: the reply stream sends a blank line every 15 s while it waits on the model (the phone gives up after 45 s without a byte; it skips blank lines), and `leftover` skips an opening that was said before the answer. Fable is in the server-side fallback list. Real-model check: `sidekick eval deep`, one loan question with a known answer, run once on 2026-12-18: 2/2 (the opening first, then "Below, about 365 dollars"), $0.044; Fable accepted the fallback beta. Contract fixture `command_stream_deep.ndjson`; simulator test `testThinkHardSaysItIsThinkingFirst` (the CI backend runs with `SIDEKICK_DEEP=1` and a canned deep answer).

4. **Commitment catcher** (`backend/sidekick/promises.py`, `modes/promise.py`, `test_promises.py`). With `SIDEKICK_PROMISES=1`, a saved note ("save that", and a fact kept with "remember that ...", not a spot or a rule) is read once by the fast model with a schema (`Promises`: mine, who, what, by, done; at most five a note) and each promise becomes a reminder with `source = 'promise'`, the name in a new `who` column, the due date when one was said, and the note's capture as its origin, so it rides on everything reminders already have: the Brain tab's list (marked "Promise to Priya", `brain_reminders.json` is a new contract fixture), the tick, "mark ... done", the nightly review's "already on the list", the phone's offline copy, and "forget" (the note's promise goes with the note). The note's reply says what was caught ("Saved. 1 promise noted: Send the lab report (Priya)."); a promise already open is not added twice (matched on `key`), and a model failure leaves the note saved and nothing else. A new mode `promise`, reached by its phrases only (never the router) and placed after every saving mode: "I sent Priya the lab report", "I've paid Sam back" and the like close the open promise of my own with the most shared words (two, with the past tense brought to the instruction's verb so "returned" finds "Return", or the name as a whole word and one), "what did I promise" lists them with when each was said, and a statement that matches nothing says so, all free. The closing rule takes only a whole command of one clause with none of the other modes' words in it, so "I paid 40 dollars at Target, log this receipt" is still a receipt (the reviewer's catch: the first draft swallowed it). What someone promised me is closed by the tick or "mark ... done", never by what I did. A note that itself says it was done ("sent Priya the report", `done: true`) closes the promise too. The weekly review needs no model and no batch: Sunday from 6 PM (a PC that was off then catches up until Tuesday 6 PM), housekeeping writes one line ("This week you kept 1 promise and missed 1: Bring the charger to the game (Jake). Still owed to you: Sam promised: pay back the forty dollars.") as a review finding, so it is the next heads-up, said once, and sits on the Brain tab under "You might have missed"; kept and missed count my own promises, what others owe me is its own clause, and a week with nothing to say is recorded as done so it is not tried again. A failure inside the catch (anything but the model saying no) is logged and the note stays "Saved.". Leave it better: the reminder row moved out of `BrainView.swift` (606 lines) into `ReminderRow.swift`. `/v1/status` carries the `promises` feature and Settings > Brain 2.0 shows "Promises, on the PC". Real-model check: `sidekick eval promises`, three notes with three promises among four decoys, run once on 2026-12-18: 3/3 caught with the right owner and dates, decoys left alone, $0.0004. No simulator test: the only new UI is a label on a reminder row, which the unit tests cover; the phone test is the check.

5. **Story reminders** (`backend/sidekick/story.py`, `test_story.py`). With `SIDEKICK_STORIES=1`, every reminder in `GET /v1/brain/reminders` carries a `story`: "You said that today at 12:03 PM, to Priya: “I told Priya I'd send her the lab report”." for a promise, "You asked on Thursday: “remind me about the dentist form”." for one I asked for, built from the reminder's capture (its time, the note's words without time stamps and speaker labels, cut at 90 characters) with no model; a reminder with no capture uses its own time, a finding of the nightly review quotes the first thing it was raised from ("From what you saved yesterday at 6:10 PM: “…”."), one a mode set by itself (plant mode's watering day) says "Set today at …", and a finding with nothing saved behind it (the weekly promises line) has none. The phone shows it under the row (`ReminderRow`, id `reminder_story`); the heads-up says it with its first finding. The reviewer's catch: the first draft gave no finding a story, so the heads-up half was dead code with a test that asserted nothing changed; findings do keep their first source capture, so they tell it now. "Where" is not known: the phone never sends a location with a note (SPEC section 3, never written down), so the story quotes the conversation instead; a place name could join it once the "next time" triggers give a note a place the wearer named. `/v1/status` carries the `stories` feature and Settings > Brain 2.0 shows "Story reminders, on the PC". The contract fixture `brain_reminders.json` carries both stories. No model, so no real-model check; no simulator test (a footnote on a row), the phone test is the check.
6. **"Next time" triggers** (`backend/sidekick/triggers.py`, `modes/trigger.py`, `test_triggers.py`; phone: `Brain/TriggerWatcher.swift`, `Brain/TriggerPlaces.swift`, `TriggerTests.swift`). With `SIDEKICK_TRIGGERS=1`, a new mode `trigger` (before `brain`, which owns "remind me") reads "next time I'm at Costco, remind me to buy batteries" by rules into a kind (place, object, person), what it waits for and the thing to do, and stores them on the reminder (three new columns). "I'm with Jake" fires Jake's person triggers and also names an open promise to him. The phone gets places and things from `GET /v1/triggers` (new fixture `triggers.json`), each with the words to say, so one that fires with the PC off is still said; it reports a firing with `POST /v1/triggers/N/fired`, which has no body, and a firing the PC could not be told is kept and told at the next refresh. `TriggerWatcher` (its own type, the map and the circles behind two protocols so every rule is unit tested without a location): one circle of 150 m per found place, every trigger's nearest place before any second, never more than 20 with the "moved away" circle of 8 km that makes it search again around the new spot (the old circles go only once the phone knows where it is; with no fix they stay and the search is retried at the next refresh); a name Apple Maps does not know is asked once per area, not at every 30-second refresh; a circle set while standing in it waits for the next visit (two minutes' grace, kept across a relaunch); a trigger fires once; refreshes run one at a time, and an answer still on its way when the switch goes off sets nothing. The kept list (reminder words and place names) is in the keychain, this device only. Things: `PhotoLabels` (Apple's on-device classifier, on the face-blurred copy) runs only when a thing trigger is waiting, never holds up the command, and what it saw is held until the command's answer has been said (the speaker now lets more than one caller wait for the end of speech; it kept one, so this would have replaced the reply's timing mark). The mode's keyword rules take only a whole command that opens with the condition or with "remind me"; a place no map knows ("home", "work") or a sentence the rules cannot read becomes an ordinary reminder instead of being lost. The reviewer's catches, each with a test: the search repeated every 30 seconds for a place with no circle; "next time I" anywhere in a command took receipts, notes and questions; an area exit soon after a search was dropped; the circles were removed before a fix was known; the first pocket firing would have had no notification (permission is now asked when the switch goes on); "I'm with Mom" did not meet "next time I see my mom". The phone's switch asks for Always location when first turned on; since iOS 18 Always only counts while the app holds a `CLServiceSession` started in the foreground, which `GeofenceWatch` holds. The reminder row shows "Next time at Costco" (`reminder_trigger`). No simulator test: it would need the location prompt and a map; the unit tests cover the rules and the phone test is the check. Not verified against Apple's reference (its `CLMonitor` pages would not load from here): the calls follow the two WWDC sessions linked in the code, so the first CI build is the check.
7. **Brain MCP server** (`backend/sidekick/mcp_server.py`, `test_mcp_server.py`, `docs/MCP.md`). `python -m sidekick mcp`: five read-only tools (search notes, list reminders, recent captures, spending summary, where is) over stdio with hand-written JSON-RPC, no new dependency and no port. Off unless `SIDEKICK_MCP=1`; refuses to start unless `SIDEKICK_MCP_TOKEN` in its own environment (a copy in `.env` does not count) equals the bearer token. Words only: no photo bytes or paths, no coordinates, nothing a "forget" removed, nothing the phone's own lists hide.
8. **Quiet-moment delivery** (phone: `Brain/QuietMoment.swift`, `QuietReviewTests.swift`). A nudge nobody asked for (the morning brief, a review quiz) goes through `AppModel.nudge`: said at once when it is urgent, when the switch is off, or when the moment is quiet; otherwise held. Quiet is 20 seconds without heard words (`Listener.lastHeard`, the time only: no audio and no words are kept for it) with Sidekick neither speaking, hearing a command nor working on one. The microphone off means nothing is known, so nothing is held. One nudge per quiet moment, in the order they came; 20 minutes is the longest hold, logged as `brain/nudge_time_limit`, and even then never over Sidekick's own voice; the switch going off says what was waiting. No clock of its own and no new `Task.sleep`: the two-second listening upkeep that already runs calls `tick`. Motion is a seam (`QuietMoment.Motion`, always `unknown` until DAT Motion works on the glasses). A "next time" trigger does not go through it: it is urgent. The reviewer's catches, fixed with tests where a test can reach: a nudge could be said into a talk-button command (the button's own recogniser was not counted as busy); two nudges arriving together cut each other off (five seconds now pass after one is handed over, and the switch going off says only the first); a held brief was already marked as said, so closing the app lost it (the day is now marked when it is spoken); a brief held past two hours is dropped and fetched again, not said in the afternoon.
9. **Spaced review** (PC: `backend/sidekick/review.py`, `modes/review.py`, `test_review.py`, `test_review_rules.py`; phone: `Brain/SpacedReview.swift`; fixtures `review_due.json`, `review_asked.json`). With `SIDEKICK_REVIEW=1`, "keep this" marks the newest saved note, fact or spot; one fast-model call writes a question and an answer (`sidekick eval review` checks it on the real model; not run yet). A `reviews` table holds the step and the due day: 1, 3, 7, 16, 35, 90 days. `GET /v1/review/due` hands the phone the most overdue quiz, at most three a day; `POST /v1/review/N/asked` (no body) moves it on, and only a due quiz moves, so a repeated call changes nothing. Voice: missed, got it, stop quizzing, the list, "review me". Forgetting the saved thing deletes its quiz and the replies that quoted it. On the phone, `SpacedReview` asks at most every ten minutes (on the refresh that already runs, after the queue has drained), holds one quiz at a time, and says it as a nudge: "Quick review." and the question, six seconds of silence, "The answer: ...", then tells the PC. The pause is a clip of silence in the speaker's queue (`SilentClip`), not a timer; both lines are fetched in the PC's voice at the same time before the first is played. Not in silent mode, and a quiz that could not be said is let go and stays due.
10. **"What left my phone" card** (phone: `Brain/Outbound.swift`, `Views/WhatLeftCard.swift`, `OutboundTests.swift`). A ledger of counts and sizes fed where the app sends anything: the PC client's command request (words, photo, location), frames, lines to speak, log lines and fired triggers; direct mode; the weather lookup; the Apple Maps search. Seven days kept in the app's settings store (counts only, so nothing to protect), nothing counted while the switch is off, cleared when it goes off. The card has a row for every kind even at zero, and a test that fails if a kind is added without a row. The reviewer's catches: the first version counted tries, so one command queued while the PC was off showed as several photos sent (a thing is now counted when the other side has answered); the Brain tab's search words and the position behind "where am I" (to Apple) were not counted.
11. **Leave it better.** The order of what answers with the PC off (live question, phone copy, offline brain, direct mode) moved out of `AppModel.swift` into `Brain/OfflineAnswers.swift`, its parts handed in, with `OfflineAnswersTests.swift` (eight tests) for the order, which had none.

### Round B, part 2 follow-ups: from the phone test of build 50418912034 (2026-12-18 evening)

Collan's four follow-ups (the part 1 follow-ups passed; the offline brain, the morning brief and the deep tier work), each with a test that fails without it:

1. **The offline brain answers general knowledge itself** (`OfflineBrain.swift`, `OfflineBrainCheck.swift`, `BrainTests.swift`). "What's the capital of Australia" with the PC off got "that will have to wait until the computer is back", logged as 39 answered characters: Apple's model did not refuse (a refusal is a thrown `guardrailViolation`, logged `offline_declined`); it followed the old instructions, which said it "cannot ... search or look anything up" and left a fact looking like a lookup. The instructions now make general knowledge (facts, places, history, words, science, arithmetic, conversions, how-to) its own job and name what waits for the PC (the wearer's saved data, the camera, the internet, news, prices, weather). A reply that still puts the question off (`OfflineBrain.isDeferral`, the model speaking of itself: "I can't answer", "wait until the computer") is logged `brain/offline_deferred` and handed on like a decline, so direct mode or the queue has it, instead of being spoken as the answer. Settings > Brain 2.0 > "Try ten questions" (`OfflineBrainCheck`, an `ObservableObject` the view owns) runs ten plain questions through the model and shows "N of 10 answered", naming any put off or failed; the PC's log gets `brain/offline_check` with the counts and the questions, never the answers. The unit test scripts a model that puts off two and fails one: "7 of 10 answered. Put off: ...". Whether Apple's model now answers all ten is the phone test's to say; the instructions can be tuned from its result.
2. **"Think hard" near-misses** (`modes/deep.py`, `test_deep.py`). "Thank hard about whether..." went to the fast model. The trigger takes "think hard", "think harder", "think really hard", "thinking hard" anywhere in a command, and the recogniser's versions ("thank hard", "thing hard", "things hard", "thinks hard") only at the start of one, so "I find these things hard to read" stays an ordinary sentence. The phrase is stripped the same way for the question.
3. **A photo only when the question is about what is in view** (`modes/deep.py`, `test_deep.py`, `SidekickTests.swift`). The deep request took a 56 KB photo it never used. The mode's `no_photo` rule skips the photo unless the question has a word about what is in view (`IN_VIEW`: this, these, here, look, see, read, sign, label, photo, holding, wearing and the like; the everyday "it", "that", "there" and "says" of the general list are left out, so "think hard about whether to buy it" takes none, the reviewer's point) or the phrase stands alone ("think hard" is about the photo). The phone applies the rule itself from `GET /v1/router`; the shared fixture `router_rules.json` now carries the deep rules and the phone's contract test runs its own regex engine over those exact strings, lookahead included. `VISUAL` moved to `modes/base.py`.
4. **The phone's fixed lines in the PC's voice** (`Services/StockPhrases.swift`, `Voice.swift`, `ExtrasTests.swift`). Offline replies came in the iPhone's voice. Every fixed line the phone says by itself (`StockPhrases.lines`: "Saved. I'll send it when the PC is back.", "I can't reach your PC.", "Paused.", "Listening again.", "Sidekick is back", the battery, photo and "still working" lines, the live-lookup line) and the pieces of the time (`timePieces`: "It's three", "oh five", "PM.", "On Wednesday,", "December", "the sixteenth.", 123 clips in all, about 4 MB) are fetched from `POST /v1/speak` and kept per voice, lines first, stopping at the first failure and carrying on at the next refresh; the refresh runs when the voices load, when the voice changes and on every status check the PC answers, so a PC that was off fills the gaps when it is back, and a voice that is complete costs nothing to check. `Speaker.sayKept(pieces)` plays the clips in a row; a local reply carries its `pieces`, and the time is said that way when the PC does not answer in time or is known to be off. A fixed line shown as a local reply with the PC off (the live-lookup line) is found by its words and played from its clip too (the reviewer's catch: it was fetched but never played). The offline brain's answers and anything else not fixed fall back to the phone voice picked in Settings, as asked. Each refresh asks the disk which clips are there (they sit in Caches, which iOS may empty), without reading them. `fetchPhrases` left `AppModel` for `StockPhrases.refresh`.

### Round B, part 1 follow-ups: from the phone test of build 50383390261 (2026-12-18)

Collan's four follow-ups, each with a unit test that fails without it (`RoundBFollowUpTests.swift`):

1. **The first hold after the app comes to the front.** The listener stops when the app leaves the screen (without pocket mode) and starts again when it comes back, and the talk button's own recogniser is let go of in the background (part 1's memory trim) and made again on the next hold: so the first hold runs on a recogniser that started moments ago, whose first results lag by over a second, and the catch-up rule, which ends once the words stand still, ended at 0.4 s with "What's 2". Now a recogniser under 10 s old is cold (`HoldCatchUp.cold`): the words must stand still 1.2 s instead of 0.3, the wait runs from 0.8 s to at most 2.5 s, and with SpeechAnalyzer the final words the hold asks for with `finalize(through:)` end the wait at once (a final that arrived after the release for audio up to a second before it, `HoldCatchUp.finalCovers`); the talk button's recogniser gets 2 s instead of 0.7 s for its final words. Warm holds are unchanged (the reviewer's point: a final for an earlier part of the speech must not end a warm hold early). The log says which path a cold hold took (`talk/cold_hold`) and whether the final words (`talk/hold_final`) or the cap (`talk/catch_up_max`) ended it, so the next phone test shows the lag; a hold let go a beat after the last word gets no covering final and ends on stillness at about 1.2 s. Warming the recogniser on coming to the front was the other option; a wait that ends on the recogniser's own word was chosen because the lag is the model's first inference, which making the object earlier does not pay for.
2. **The check's microphone and speaker steps name the device.** Both passed on AirPods ("<the pods> over hands-free"). `RouteCheck` (pure) passes only a route whose port name is Meta's ("Ray-Ban", "Meta", "Oakley"), and otherwise says what the phone is using: "The glasses' microphone is not offered (no hands-free connection); the phone is using collans pods (hands-free)." A capture press no longer passes the speaker step on its own: "Sound goes to collans pods, not the glasses, though the capture button was pressed."
3. **The motion step on mock glasses is a warning.** `CheckSummary.level(of:mock:)`: a failed motion step is a warning when the run is on mock glasses (the mock moves only while the Nod button is tapped in time), an error on real glasses; the summary line follows. The check logs `mock` on its start line.
4. **The microphone at launch.** The launch failures ("Session activation failed" at 21:15 and 21:16 UTC) fit an app that asked for the microphone before it had been on screen: with pocket mode on, the old rule wanted the microphone whatever the app's state, and iOS refuses a recording session to an app it launched in the background (a finished pocket upload, an App Intent) until it comes to the front. `MicWant` (pure): pocket mode asks only once the app has been on screen since launch. The 182 s outage was the app suspended between retries, not the schedule: the microphone came back at the first upkeep after coming to the front. Even so, `cameToFront` now resets the retry schedule so the try is immediate. A start that fails off screen is a warning, on screen an error; the line carries the app's state and the audio route, so if a launch failure remains the next log says which it was (the other candidate: a hands-free device switching over at that moment).

### Round B, part 1: fixes from the Round A.3 phone test (2026-12-18)

Each fix has a unit test that fails without it (`RoundBTests.swift`).

1. **PC off is a calm state, not an error.** The lens goes amber and says "PC offline" (its own colour and symbol, apart from Paused). One card (`OfflineCard`) says what waits: "N notes wait here until the PC is back", "N questions are being tried for a minute", "N questions weren't sent. Tap Send on each once the PC is back", or, before anything is held, the rules. The red "Something went wrong" is gone for an unreachable PC: `hold` sets the error only when the PC itself answered with an error (`HoldOutcome`). The Recent row no longer repeats the card ("Sent by itself when the PC is back." / "Tried for a minute, then it waits for a tap on Send."), and the "(502)" is gone from the text. The UI test waits for the card's sentence and the lens word.
2. **Skip or Turn on takes effect at once.** `GlassesCheck.askOffer` stops the speaker on a tap, which ends `checkSay`, so the step moves on; before, the check awaited the end of the sentence after the tap.
3. **App health counts the app's own errors.** New log level `warning` (`Log.warn`, amber in the app's log screen): an unreachable PC queueing a command, the check's microphone-route and speaker steps (which mock glasses can never pass) and the summary when only those failed (`CheckSummary.level`), and `pocket/was_suspended` (iOS's doing). App health counts `error` lines only. The contract fixture `logs_upload.json` carries a warning line.
4. **Memory in the background.** What the app held: the photo bytes of every Recent reply for ever (a glasses photo is about a megabyte each, and the newest card decoded the whole picture on every redraw), the saved-photo thumbnails (up to 120), the phone camera's last frame after the camera stopped, a second speech recogniser and audio engine for the talk button, and the listener's older recogniser while SpeechAnalyzer listened. Now `MemoryTrim` drops the photo bytes of every reply but the newest and the ones still on their way, the thumbnails and the frame, and the spare recognisers, when the app leaves the screen and when iOS warns about memory (`app/memory_warning`, a warning line). Recent's photo is decoded small (`PhotoPreview`). The app's footprint (what iOS holds against its limit) is logged in MB on `app/background` (with the footprint before the trim and the photos dropped), `app/foreground`, the 30-second `app/background_alive` line and the ten-minute `pocket/battery` line, and MetricKit's daily memory numbers reach the PC as `health/memory` (peak, average while suspended). Not proven until the next MetricKit report: whether the background exits stop.
5. **The hold's catch-up wait cut the end of speech.** Confirmed from the log: the first hold of the phone test let go at 2,156 ms had heard 8 characters ("What's 2"). The old rule returned at once when the words had stood still for 0.3 s before the release, and the recogniser's lagging "plus two" came after. `HoldCatchUp` (pure, unit tested) waits from the release: at least `hold_min_s` (0.4 s), until the words stand still for `hold_quiet_s` (0.3 s), at most `hold_max_s` (1.2 s), all tuned from the PC; SpeechAnalyzer is asked to finalize up to the release (`finalize(through:)`); and the wait ends on each change of the words (a `Pending`), not by looking every 50 ms. If the phone test still shows a short first result, raise `hold_min_s` from the PC. The talk button's own recogniser waits for its final words the same way instead of polling.
- **Leave it better.** Out of `AppModel.swift`: the hold's rules (`Outbox.held`, `Outbox.outcome`), the card's words (`OfflineWords`), the memory work (`MemoryTrim`, `MemoryUse`, `AppModel+Memory.swift`), the battery drain reading (`PocketDrainMeter`), the mock glasses' test server (`UITestMode.startMockGlasses`) and the identity line (`SigningInfo.logIdentity`). The background's wait for the command in hand, which looked every half second, now waits for the event.

#### Flaky tests and failures, Round B part 1

- **The catch-up rule's unit test hung** (run 50377651711, unit+ui-2: `testTheCatchUpWaitsForTheRecogniserAfterTheRelease` ran past its 7-minute allowance; CI rightly ran nothing again). My own bug, in pure code: after a word at 0.35 s the rule's clock stood at 0.6499999999999999, the words had stood "still" for a hair under 0.3 s, and the 5e-17-second wait it asked for could not be added to the clock, so the loop never moved. A wait under a millisecond now counts as done (2d265ef), with a test for the two inputs that hung, a grid showing every wait is at least a millisecond, and sixty timelines that all end. On a phone the same spot would have spun for a few turns of the run loop, not hung: real time moves between turns.
- **The chip test passed on a second try** (run 50383390261, ui-3, `testAQuickModeChipSendsItsCommand`: "No saved-receipt reply", and the failure's own screen dump shows the saved-receipt reply on screen). The app's log has the reply 2 s after the chip was tapped. So the reply was there and XCTest's look at the screen did not come back in time: the XCTest idle stall of Known issues, another instance, not chased by Collan's decision.

#### The three counts

| Round | Lines in `AppModel.swift` | `Task.sleep` in the app | `try?` in the app |
|---|---|---|---|
| A.3 | 2,238 | 33 | 107 |
| B, part 1 | 2,231 | 30 | 104 |
| B, part 1 follow-ups | 2,263 | 30 | 104 |
| B, part 2 (brief and deep tier) | 2,272 | 30 | 104 |
| B, part 2 (commitment catcher) | 2,272 | 30 | 104 |
| B, part 2 (story reminders) | 2,272 | 30 | 104 |
| B, part 2 follow-ups | 2,274 | 30 | 104 |
| B, part 2 (triggers, MCP server) | 2,283 | 30 | 105 |
| B, part 2 (quiet moments, spaced review, what left my phone) | 2,278 | 30 | 108 |
| B.3, Part A | 2,281 | 30 | 108 |

`Task.sleep` is down by three: the hold's 50-ms poll, the talk button's 50-ms poll and the background's half-second poll now wait for the event. `try?` is down by three with them. Counted with `grep -c` over `ios/Sidekick`.

### Round A.3: keep it solid (2026-12-18)

No new features. What changed:

- **Commands the PC didn't get (item 4).**
  - The PC's routing rules now say, per mode, what a command is worth once the PC can't be reached (`offline` in `GET /v1/router`).
    - **Kept** (they save something): notes, receipts, where-is, brain, spending, inventory, pet, plant, rules and forget. The phone says "Saved. I'll send it when the PC is back." and sends it when it can.
    - **Kept too: any command with a photo**, whatever it says (Collan, 2026-12-18): the photo can't be taken again later.
    - **Live** (ask, games, live, compare, glance, translate, and anything else no rule matches, when there is no photo): the phone says "I can't reach your PC." and keeps trying for 60 seconds. After that it is never sent by itself. It stays in Recent as "Not sent" with a **Send** button, and is dropped, photo included, after 24 hours.
  - Recent shows queued and not-sent commands again after the app restarts.
  - A 502, 503 or 504, like a refused connection, now reads "PC not reachable" on the phone and in the log, and the phone's own offline answers (time, weather) apply to it.
  - What you would have seen before: on Dec 17 two trivia commands given while the PC was off were both answered four minutes later, out of nowhere, when the PC came back.
- **App health (item 2).**
  - The phone collects iOS's own crash, hang and slow-launch reports (MetricKit) and sends each to the PC log at the next upload: `sidekick logs` shows `health/crash`, `health/hang`, `health/launch`, and once a day `health/exits` and `health/launch_times`.
  - A report holds the signal, the iOS version, the device model, the build, and where in the app it happened as binary + offset. It holds no text of yours, no paths, no device name, no region and no location; a unit test plants those in sample reports and checks none get through.
  - A report stays on the phone until the PC has taken it, so one made while the PC is off is not lost.
  - Status > "App health": crashes, hangs and errors in the last 24 hours.
  - CI keeps each build's symbol files for 30 days (artifact `Sidekick-symbols`), so an offset can be turned into a function name later.
  - Not verified until the phone has a real crash: whether a sideloaded build receives these reports at all. Apple's docs don't say. The simulator never does.
- **Contract check (item 3).** `fixtures/contract/` holds one example of each message between phone and PC: eight command replies, three reply streams, the controls, the routing rules and a log upload. The backend's tests write them from the real code and fail if one changes; the iOS unit tests decode the same files with the app's own types and fail on a field the app doesn't know or no longer gets.
- **The background test and the other tests that needed a second try (item 1).** See "Flaky tests: causes" below.
- **CI.**
  - Every run ends with a Summary job: one list of every failure, every hang, and every test that only passed when run again. It is on the run's page.
  - `gh workflow run ios.yml -f iterations=5` runs every test five times and runs nothing again. `-f only="SidekickUITests/SidekickUITests/testX"` repeats only some tests; `-f effects=still` sets the app's effects level for the UI tests.
  - The 120-second camera-on time is no longer set for all tests; the one test that needs it sets it and puts it back.
- **Working rules (item 5)** are in CLAUDE.md under "Keep it solid".
- **Leave it better.** Out of `AppModel.swift` and into their own types: the offline queue's rules (`Outbox`), the Recent row (`HistoryItem`), the launch options, and the no-PC weather answer (`PhoneWeather`). Three waits in the glasses check that looked every 0.2 seconds now wait for the event (`Pending`), with a time limit that is logged.

#### Flaky tests: causes

- **A command finished while the app is in the background** (failed in runs 49696726403, 49737300543 and 49826401261).
  - Run 49826401261: a real pocket-mode bug, already fixed on Dec 16 (05df61d). The queue sent a command a second time while its first send was still waiting for the reply. You would have heard the same answer twice, and a receipt could have been asked for twice. The test saw "Finished while locked: 2" for one press. The rule now lives in `Outbox.begin`, with a unit test.
  - Runs 49696726403 and 49737300543: the press never reached the command code; the app's log has no line for it. **The cause is not proven.** The code of that time dropped a press without a word when the controls had not been downloaded yet (fixed in 9ec5b4e); that fits, but the logs of those runs can't confirm it. What you would have seen, if that was it: the first button press right after opening the app does nothing. Now a press that arrives too early is held and handled once the controls are in, and the app logs each press as it arrives (`controls/press`), so a lost one shows where it was lost.
  - The test itself waited a fixed 25 seconds with the app in the background. It now asks the PC whether the command was answered, for up to two minutes, and says what it last saw when that fails.
- **Camera on starts, stays on through a photo and stops** (second try in run 50248447495). Face blurring ran on the main thread for the whole photo, so the screen did not respond for up to 30 seconds on a slow runner. On a phone: a short freeze after each glasses photo. Fixed in 128eead (blur and code reading run off the main thread). New this round: in UI tests the app stops at once if face blur is ever called on the main thread again.
- **The glasses check runs against mock glasses** (second try in run 50248447495). After the test tapped Skip, XCTest waited 20 seconds for the app to "go idle" while the app's own log shows it doing nothing. The next question timed out in that time. **The cause of that wait is not found yet.** The app now records, in UI tests only, every stretch of 3 seconds or more in which its main run loop does not go idle (`idle_probe/not_idle`), so the 5x run names it. Until then the UI tests keep the 120-second question time from Round A.2.
- **A failed high-quality photo falls back to the stream** (second try in run 50248447495). The first mock stream after the simulator starts took 5 seconds to begin, which is DAT's own limit, so DAT reported a timeout. It also happened, without failing a test, in run 50255120732. **The cause is not found yet**; the 5x run is to show how often it happens and in which test.

- **The glasses check turns on the switches it needs** (found by the first 5x run, 50293808411: failed 5 of 5; then twice in the normal run 50295078133). The test's own doing: it brought a step's mock button on screen with whole-screen swipes. When the button sat just below the tab bar, a swipe up put it under the header, a swipe down scrolled it off the list, and the step's 15 seconds ran out. Where the button lands depends on how many rows Status has above the check, which is why the first green run of the round was lucky. Fixed in f6e570e: short 250-pt drags. Green in 50302559450.

- **A command finished while the app is in the background, again** (second 5x run, 50302559171: passed once, then failed 4 of 4). The test's new wait counted the PC's timeline rows, and the timeline folds repeats of the same thing on one day into one row. From the second run on, the count stood still while the app's log shows every command answered within 4 seconds. The test now adds up each row's `repeats`. Not a bug in the app.
- **The glasses check turns on the switches it needs, again** (50302559171, with the drags: failed, then ran past its 7-minute allowance). The tap after a drag landed while the list was still settling and missed the button, and the loop that looks for a button that is gone took 7 s a turn for 20 turns. Now the tap waits until two looks a half second apart find the button in the same place, the loop stops when the step has any result, and it is capped at a minute. The app also logs a mock tap (`glasses_check/mock_input`) and a double tap (`controls/touch`), so the next log shows whether a tap arrived.
- **The idle stall, found in the Brain test** (third 5x run, 50312494114: 31.6 s after a tap, once in five). XCTest waits for the app's animations to end before every tap, for up to 30 s. The item sheet shows a spinner until its photo arrives, and on the cold PC the first photo took about 30 s, so the spinner ran and XCTest waited the full 30 s. The same mechanism explains the 20-s wait in the glasses check (run 50248447495) if anything on screen was animating; the lens, redrawn 60 times a second while a command runs, is the one candidate the probe saw. In the UI tests every spinner is a still mark (`Spinner`), UIKit's view animations are off (`UIView.setAnimationsEnabled(false)`, which may not reach a spinner's own layer animation, hence the still mark) and the lens is pinned "still" for the test process; the phone is not affected, and the phone test watches the lens move. The idle probe stays on to show whether any stall is left.
- **The idle stall, still there once with everything still** (50339336003, the Brain test: 60 s after the tap on Send, the whole of XCTest's limit, "App event loop idle notification not received"). The idle probe showed the main run loop asleep in that minute apart from two stretches of 3 s, every spinner was a still mark and the lens was pinned still, so it is not the app's run loop, not a spinner and not the lens. The command itself took 15 s (12.8 s to the PC's first byte, cold). The other 17 UI tests of the run, and the fourth 5x run's 20 glasses-check runs, had no wait over 8 s; the fourth 5x run, at full lens speed, had two of 18 s in the Status timing test. What is left is XCTest's own idle notification from the app's accessibility runtime, which it did not get for a minute while the app was idle. Not chased further this round, by Collan's decision: see Known issues.
- **The idle stall, first comparison.** With the lens drawn at 4 frames a second (`effects=still`) the 5x run had no XCTest wait of 10 s or more after a tap; with the lens at full speed the earlier 5x run had two (13 s and 31 s). Two runs with different groups cancelled is thin evidence; another pair is needed before changing the app.

- **The glasses check turns on the switches it needs, third time** (50312494129: passed on a second try). The tap reached the app 14.1 s into a 15-s step on the retry, and not in time on the first try: XCTest on that runner took a second or two for each look at the screen and 5 s for the drag. For a wearer 15 s is plenty; the UI tests now get 45 s for a step's press or tap (`GlassesCheck.inputWait`, like `offerWait`), and the test taps a button that was still from the first look at once.

#### The three counts

| Round | Lines in `AppModel.swift` | `Task.sleep` in the app | `try?` in the app |
|---|---|---|---|
| Before A.3 | 2,313 | 38 | 108 |
| A.3 | 2,238 | 33 | 107 |

`try?` is down by one: App health reads four pieces of JSON that may be malformed, and five older ones were removed or now log. `Task.sleep` is down by five: the glasses check's offer, sentence, controls and input waits, and the camera-on and pocket waits that polled, now wait for the event (`Pending`). Counted with `grep -c` over `ios/Sidekick`.

### Round A.2: faster builds, the Meta setup and the Hey Meta step (2026-12-17)

- **Faster builds.** The iOS workflow now has four jobs:
  - The .ipa job caches Swift packages and the precompiled SDK modules. As soon as it uploads, the run page shows the download command; it doesn't wait for the tests.
  - A second job builds the app and both test bundles once, for the simulator.
  - The tests run from that build on three runners at the same time, in three groups balanced by their past times. The unit tests run first in the second group, to settle the simulator before that group's first mock stream; that helped in some runs only.
  - A pushed change only to the backend no longer starts the iOS workflow, unless it touches a file the app or the UI tests talk to (the list is in `ios.yml`).
  - Before: the .ipa was ready about 2 min 46 s after the start, and the whole run took 29 min 10 s (run 50212623605).
  - After: the .ipa was ready 1 min 49 s to 2 min 45 s after the start, across seven runs (2 min 22 s in run 50255120732). The test groups took 12 to 18 minutes each in run 50255120732, so with GitHub's macOS runners free a whole run takes about 20 minutes: about 2 minutes to build for the tests, then the longest group. Run 50248447495 took 24 min 20 s, with one test run again in each group. In run 50255120732, GitHub had no macOS runner free for 10 to 15 minutes at a time and cancelled one group before it started. I ran that group again by hand, so the run took 52 minutes in all.
- **Tuning from the PC.** These numbers now come from the PC: the end-of-speech silence, the talk-button release waits, the wake-word-alone wait, the fragment rule (minimum words and the short-command list), the wait for the PC's voice, the microphone retry times, the earcon level and the quick-question word limit.
  - Put overrides in `data\tuning.json` and restart `sidekick serve`. `sidekick tuning` prints the values in use and where they came from.
  - The phone reads them with the controls, every 30 seconds. It keeps the last values it got and uses them when the PC can't be reached. It falls back to its built-in values (the same numbers) only if it never got any.
  - Status shows where the numbers came from.
- **The real bundle ID and Team ID.** Status's signature card shows:
  - the bundle ID the phone really runs (Sideloadly may change it);
  - the Team ID from the signing profile;
  - the variant (Developer Mode or Release channel);
  - where the tuning came from.

  The app logs them at launch (`app identity`). The countdown already used the profile's real expiry date.
- **Universal link page.** `docs/meta/index.html` forwards `https://monsterj2015.github.io/glasses-sidekick/meta/<path>?<query>` to `sidekick://meta/<path>?<query>`, with an "Open Sidekick" button. `docs/404.html` does the same for longer paths. The page has no scripts from elsewhere and no tracking.
- **Release-channel variant.** `gh workflow run ios.yml -f release_channel=true` builds `Sidekick-release.ipa`, kept for one day. It carries the Meta App ID, the client token and the Team ID from Actions secrets, and the Pages address as Meta AI's way back.
  - The ordinary build is unchanged: it is the Developer Mode build, and the secrets never reach it.
  - The app rebuilds the HTTPS callback before giving it to DAT.
  - How to switch and switch back: `docs/SIDELOAD.md` step 5. The client token is the kind meant to ship inside apps: DAT_NOTES section 16.
- **Hey Meta step.** The glasses check's tenth and last step asks you to say "Hey Meta, start Sidekick". It passes when a LaunchApp arrives within 30 seconds and Sidekick's sendSuccess answer is delivered.
- **Mock buttons on the step's card.** With mock glasses, the step that is waiting shows its own buttons:
  - Press capture
  - Double tap and Swipe
  - Nod
  - Hey Meta

  Both runs on Dec 17 failed with "No capture press in 15 s" because the presses were on another screen. Real glasses still need real presses.
- **Head gestures stayed on (run bef70ab3).** At the end of the check, the two switches were turned off one after the other, and each change sent a `controls flags` line. The log's new repeat grouping keyed lines without their data. It took the second line (both off) for a repeat of the first (head still on) and held it back, so the log showed head gestures on.

  Fixed both ways:
  - Lines with different data are no longer grouped.
  - The check now restores both switches in one change.

  The UI test turns both switches on during a check and checks that both toggles are off afterwards.
- Tests: backend 466 (21 new, for tuning). iOS: new unit tests for:
  - the switch restore
  - log grouping with data
  - the Team ID from a profile
  - the HTTPS callback
  - the mock buttons
  - reading, keeping and using the tuning

  UI tests: the check now includes the Hey Meta step, and the Turn on test covers both switches, the card's mock buttons and the switches being off afterwards.

### Round A.1: phone test fixes (2026-12-17)

Evidence: the app's logs of the Dec 18 01:38 to 01:49 UTC test.

- **Microphone recovery.** When iOS refuses the microphone (the phone locked, a call), Sidekick tries again after 1, 5, 15 and then every 30 seconds, and at once when iOS says the interruption ended or the audio route changed. One error per outage is logged with the retry time, and "microphone_back" with the number of tries and how long it was gone. In pocket mode a failed try asks iOS for background time, so the app is not suspended straight away.
- **Steady listener.** The cause of the 13 restarts and 10 "nothing heard": the upkeep stopped the listener whenever the talk button was held, so the hold heard nothing. Now a hold goes through the running listener and never stops it; replies only mute its input. A wake-word command ends after one second of silence (was 1.2 s), and a hold ends as soon as the words stand still for 0.3 s (at most 1 s, was up to 1.5 s). The words show on the lens as they are said.
- **Fragments.** Heard text under three words is dropped silently unless it is a short command (stop, pause, resume, yes, no, next, cancel, skip, repeat, save that, forget that, camera on/off and a few more) or Sidekick is waiting for an answer. The PC applies the same rule, so a typed or queued fragment is not run either.
- **Games.** Mid-game, input goes to the game only if it could be a turn (five words or fewer, a game word like "skip" or "hint", "is it…", "I think…", or a yes/no question in 20 questions or I spy). Anything else ends the game, is handled normally and starts with "Game ended." A game is dropped after 3 idle minutes (was 15).
- **Find.** "I left my keys on the desk", "I put my wallet in the car", "my keys are on the counter", "I dropped my glasses case by the door" and "I parked on level 3" save where it is, free and without a photo. Questions ("are my keys on the counter?") don't.
- **Voice.** Answers the phone makes itself (the time, offline replies) are spoken in the PC's voice when the PC answers within 0.8 s, otherwise in the chosen iPhone voice. Settings > Phone voice lists the installed English voices with their quality and a preview; Automatic picks the best Premium or Enhanced one. A tip shows how to download one when none is installed.
- **Sounds.** New earcons made on the phone: 120 to 180 ms, soft attack and fade, 523 to 1,175 Hz, about 12 dB under speech. Listening rises, done settles, error falls. Settings > Sounds has Soft (default), Wood, Glass and Haptic only, with a preview. A failed command now plays the error sound.
- **Speed.** Short plain questions ("why is the sky blue") skip the routing call, and a short first sentence is spoken on its own. On the PC, first audio for a simple ask went from 1.8 s to 1.4 s (median of 3). Status shows each command's PC split (picking the mode, the model's first sentence, the voice) and, for the wake word, the wait for the end of speech.
- **Reply card.** The written reply shows only what the headline doesn't already say.
- **Logs.** A line repeated within a minute is sent once, then once more with its count. A photo you cancel is logged as info. `sidekick logs` prints repeats once with "×N".
- **Glasses check.** A step that needs glasses buttons or head gestures asks "Turn on … for this test?" with Turn on and Skip (said too; skipped after 20 seconds). A switch turned on for the check goes back off at the end, and one you skip isn't asked again in that run.
- Tests: backend 445. iOS: new unit tests for fragments, the retry schedule, log grouping, the reply card, the speed line and the sounds; UI tests for the check's Turn on and Skip.

### Round A: ready for the glasses (2026-12-17)

- **DAT 1.2.0.** The package is pinned to 1.2.0 and the CameraAccess sample in CI moved with it. New errors get plain words: "Put your glasses on" (deviceNotWorn) and "Allow Local Network in Settings" (localNetworkPermissionDenied), and every other session and stream error has its own sentence. A stream that stops with videoStreamingError or audioStreamingError (1.2.0 stops instead of pausing) is restarted once, then Sidekick says why. The ordinary build keeps the Bluetooth Classic keys. Camera.photo (the high-quality photo) is behind the "High-quality photos" switch and falls back to the stream photo after a failure or 10 seconds; Status shows which path the last photo took. Wi-Fi Aware pairing (a code to confirm) is only in `Sidekick-entitled.ipa`, behind its own switch. Inputs are added again after the glasses come off and go back on (1.2 known issue). Mock tests cover a lossy link (`setFrameDropProbability`, `setFrameJitter`). docs/DAT_NOTES.md is updated for 1.2.0.
- **Glasses warnings.** Battery low (15% and 5%), too hot, and the camera stopping for heat, battery or peak power are said and shown on Home, each at most once every ten minutes and never while charging. Settings > Developer > Mock glasses has Low battery and Too hot buttons to try them.
- **Listening.** A new listener (`Listening.swift`) replaces the pocket listener: Apple's SpeechAnalyzer on iOS 26 when its English model is installed (downloaded in the background on first use), otherwise the older on-device recogniser. It uses the glasses' microphone over hands-free when they are connected, else the phone's. Audio goes only to the recogniser; the words of the last two minutes are kept in memory as text. "Sidekick, save that" sends those two minutes as timestamped lines; the note keeps them whole. "Sidekick, pause" turns the microphone off until you resume. Listening is on while Sidekick is open and, with pocket mode, while the phone is locked. The talk button goes through the listener when it is running, so there is one microphone user. Status shows the state, the route, how much text is held, the recogniser and the wake-word answer time (last and typical, target 1.6 s).
- **Backend features the app now uses.** The photo of where your keys were shows on the reply and on Glance; any reply with cards has "Show on Glance"; Glance can show the last deck again; a barcode is always sent with a price check.
- **Hand skeleton.** Try it draws Vision's 21 hand joints and their bones over the camera preview.
- **Glasses check.** One button on Status runs nine steps in order and says each: registration, camera permission, a photo, a 10-second stream (frames and fps), the capture button, the touchpad, a nod (learns the nod axis), the hands-free microphone and the glasses speaker. Each step is logged to the PC; `sidekick logs --check` prints the last run with the facts: glasses model, compatibility, battery, temperature, DAT 1.2.0, and the minimum Meta AI app (V302) and glasses firmware (V130). DAT does not give the installed firmware or Meta AI app version numbers; it does say when the glasses need an update, and the check records that.
- **Signing countdown.** Status shows the days left; from two days left it lists the re-sideload steps, and a notification at 9 AM the day before gives them too.
- **Phone latency.** Each command records photo, upload, PC and first-sound times (the PC sends its own time with the first sentence, `server_ms`), and Status shows the last ten.
- Tests: backend 383 (glasses check report, a two-minute buffer, `server_ms`). iOS: new unit tests for listening, latency, the reminder, the skeleton, the check and warnings; new UI tests for the glasses check on mock glasses, "save that", the timings table, a lossy link, the photo paths and the warnings.

### Code review fixes (2026-12-16)

Collan asked for a pass over the code for bugs and improvements. Two read-only reviews (backend, app) of the last three rounds of work; every finding was checked against the code before it was fixed.

**Privacy and safety**
- A location could be stored. The phone attached one to any command with a weather or "near me" word in it ("remind me to bring an umbrella"), and the PC only dropped it for live questions. Now the phone attaches one only to a real live question, and the PC stores none for any command that could have carried one.
- With the PC switched on but answering with an error, the phone used to go to the weather service itself. It does that only when the PC cannot be reached at all; otherwise it says what the PC's error was.
- A web page could talk the model into writing a link into the detail of a web answer. Links are now stripped from the detail; the only ones shown are the pages the search itself returned.
- "Forget this" on the Brain tab now also removes the phone's own copy (the reply on Home with its photo, the queue, the log lines), as the spoken forget commands already did.

**Wrong results**
- "Forecast for tomorrow", "will it rain in an hour", "a jacket for work" were read as places called tomorrow, an hour and work. A time or an everyday spot is no longer a place, on the PC and on the phone.
- A due date from the nightly review that is not a date ("Friday") broke the Reminders list and the Now card, and could not be ticked off. Due dates are checked when stored and read safely.
- Every photo kept with a gesture on one day was folded into one row, so "Forget this" deleted them all. A saved thing with its own photo is never folded.
- The 300-row limit counted questions, so a busy day could push saved things out of the timeline and the week strip to zero. The limit now counts rows shown.
- "Remember that ..." facts and rules replied "saved" but were listed as activity. They are saved things now.
- A command sent while the phone was locked could be sent a second time by the queue while its reply was still on the way (found by a CI test on a slow runner). One send at a time per command.
- Offline, a reminder with a weather word in it got a forecast and was lost. It waits in the queue like any other.

**Rough edges**
- A thumbnail that failed once (network blip, a row scrolled away) stayed an icon until relaunch. Only a real "no photo" from the PC is remembered.
- Forgetting a folded row that failed half-way could not be retried. Already-gone copies count as done, and the list is read again either way.
- The Glance "now" card reloads after a deck is closed and when the app comes back to the front; a photo card loads its own photo when a new deck arrives; no buzz on closing a deck.
- The "Done: ... Undo" row appeared even when the tick failed, and never went away. It shows on success, for six seconds, and a failed tick says so.
- Typing in the Brain search no longer flashes "Offline"; adding a reminder while a command is running no longer loses the words.
- The first weather question no longer loses its location to the permission prompt's own waiting time.
- "Try it": a result showing when Stop is tapped can no longer re-arm the camera test.
- Odd replies from the weather service, a repeated input id from the backend, and a photo that Windows will not delete while it is being read no longer crash anything.

Tests: 18 more backend tests (369), 3 more unit tests on the phone, and the Brain UI test now checks that forgetting one receipt removes that row and no other.

Checked and found fine: search input, stored-row detection, forget leaves no orphan rows, the live caps, coordinates never reaching logs or the dashboard, response decoding, the launch animation, the ring and the chart.

Left as it is, on purpose: the Now card's reminders and "due today" wording use the PC's clock and zone, which is the phone's as long as both are in the same place.

### Brain and Glance polish, and stage 3 (2026-12-16)

From the phone screenshots of build 49740406362, which Collan said looks good.

**Brain**
1. The timeline lists only what was really saved. A command counts as saved when something was stored from it (a receipt, a spot, a note, a pantry count, a reminder you asked for, a price check, a plant or pet entry, a photo kept with a gesture). "That doesn't look like a receipt", "Already logged" and "I don't have a spot saved" are under a new "All activity" filter, greyed, and are not counted in the week strip, the day headers or the Status chart.
2. A row's title is the thing ("Corner Brew Cafe, $10.41", "Passport: top drawer"); under it the kind, what you said and the time. The same thing saved several times in a day is one row with "x3".
3. Rows with a photo show it as a thumbnail. Photos are fetched from the PC with the token, shrunk, and kept in memory only (nothing is written to the phone). Tap for the detail sheet.
4. Week strip: an empty day is a faint dot. Today keeps its outline.
5. "You might have missed" is always at the top of the timeline: the review's findings when there are any, otherwise one line saying there is nothing new and when the review last ran.
6. **Forget this** on the detail sheet, after a confirmation. It deletes that capture on the PC (photo, everything read from it, search entry) through a new `DELETE /v1/captures/{id}`. On a folded row it deletes every copy.

**Glance**
7. The Now card's time comes from the phone's clock and moves with it. Its day bar has "12 AM", "Noon", "12 AM" under it, and the current hour is a taller white bar with a glow and a marker above it.
8. The card lists the next three open reminders and spreads its parts over the whole square.
9. The "Try" chips start at the first chip and fade only at the far edge.
10. The page uses the app's background; the card stays true black.

**Both**
11. Timeline / Reminders is a themed control (aqua pill for the chosen one). The tab bar's chosen item is aqua, all five icons are outlines, and Glance's icon is now a plain outlined pair of squares.

**Status**
12. The month's spending is a ring: aqua, amber from 80%, red at 100%, a tick at 80%, the percent in the middle. It sweeps to its value (not with Reduce Motion).

**Stage 3**
13. Gesture editor (Settings > Silent controls): pills to show one group or all; each input is a tile with its symbol, its name and one switch, with "Idle" and "Answering a question" side by side as menus. Picking "Nothing" turns that context off and remembers what it was; the switch turns the whole input off and back on with its actions.
14. Try it: one card at the top of Hand signs. "Start the camera test" shows the phone camera, the sign Sidekick sees, how sure it is, a ring that fills while you hold the sign and turns green with a tick (and a haptic) when it is recognised, and "Right now this would ...". It stops after 30 seconds or when you leave. Nothing is stored.
15. Launch: on a cold start the lens assembles (ticks fly in, the ring draws, the dot pops, the name resolves) in about 2 seconds; a tap skips it; with Reduce Motion the finished mark just fades. Not shown in UI tests.
16. App icon: the lens mark, drawn by `scripts/make_icon.py` in CI. No image is committed.

Tests: 6 more backend tests (351 in all), 9 more unit tests on the phone, and the Brain UI test now also forgets the receipt it logged.

Not built, and why:
- The hand skeleton drawn over the camera in Try it, and the small looping skeletons per sign. Lining the joints up with the preview needs a phone to check, and a skeleton that is off by a few centimetres is worse than none.
- The live gyro trace for nods and shakes in the editor (needs real glasses to mean anything).
- The launch lens gliding into the Home lens; it fades instead.
- The icon's separate drawings for small sizes: one 1024-point image is used and iOS scales it.
- The design's sounds for moments (launch, sent, saved): not asked for here; the existing earcons are unchanged.

### Redesign, stage 2: Brain and Glance tabs (2026-12-16)

The app now has five tabs: Sidekick, Brain, Glance, Status, Settings.

- **Brain**: a search field ("Search what you saved"), then Timeline or Reminders.
  - Timeline: a "You might have missed" card with up to three things the nightly review found (tick them off there), a strip of the last seven days with how much was saved on each, then the saved things by day ("Today", "Yesterday", "Mon, Dec 14"). Only things saved on purpose are listed: receipts, spots, notes, pantry, plants, pets, price checks. Questions and live lookups are not. Tap a row for the full text and its photo.
  - Reminders: grouped as Due soon (within a week), Later, No date; Done is folded away. Tick to finish, "Undo" to put it back. "Remind me about..." adds one by sending the ordinary command.
  - Search uses the same full-text index as "ask your receipts"; what is typed is quoted, so it cannot be read as search syntax.
  - When the PC cannot be reached, the last loaded copy stays with an "Offline" line, and ticking is disabled.
- **Glance**: a "show me ..." reply now opens here by itself as full cards (text, list, timer with a live countdown ring, saved photo, map with an "Open in Maps" link that opens only on a tap), with "Say it again" and "Done". "Done" returns to the tab you were on. With nothing asked for, the tab shows a "now" card (time, the day as 24 segments, next open reminder, today's spend) and three examples to tap.
- **Status**: the spend card has a line of the last 14 days' spending. Straight segments between real values, nothing smoothed.
- **Backend**: five endpoints for these tabs, all read from the database with no model call: `GET /v1/brain/timeline` (optionally `?q=`), `GET /v1/brain/reminders`, `POST /v1/brain/reminders/{id}` (done or not), `GET /v1/stats/days`, `GET /v1/glance/now`. All need the bearer token.
- Tests: 6 backend tests, 5 unit tests on the phone, 1 simulator UI test (log a receipt, find it on Brain, open a deck on Glance, close it).

Not built, on purpose: "Forget this" on a Brain row (the backend's forget commands work on the newest capture or a whole day, not on one chosen item; the sheet says how to delete instead), the lyrics card's own layout (it shows as a text card), and the budget ring from the design's second round.

### Live answers (2026-12-16)

A question that needs current information goes to a new mode, `live`, which uses the cheapest source that can answer.

- **Finding them**: keyword rules first (weather and forecasts, "what time is it in ...", news, scores, opening hours, "near me", prices, market quotes, "latest"). Anything the rules miss goes through the fast model's routing as before, which now knows the live mode from its examples. The rules are kept narrow on purpose: "what's in the pantry right now" is still a pantry question.
- **Sources**: the clock for time and date (free); Open-Meteo for weather, forecasts and the time in another place (free, no key); Claude's web search tool for everything else (about 2 cents a question on the fast model).
- **Replies**: one or two spoken sentences naming the source, with the detail and up to four links on the phone. Links are only pages the search returned, https only; they open on a tap, never by themselves. Market and price answers give the figure, its time and its source, and end with "Information only, not trade advice."
- **Location**: the phone asks iOS for a city-sized fix only when the question needs one, rounds it to a tenth of a degree, and sends it with that one command. It is never stored: not in the database (place, lat and lon are saved empty for live questions), not in the offline queue, not in a log. The first such question shows the iOS location prompt; if you say no, weather asks you to name a place.
- **Safety and cost**: the search prompt tells the model that pages are untrusted text. Two searches at most per question (`SIDEKICK_LIVE_SEARCHES`). The reply shows the route ("Web search, Haiku 5.5") and the cost. Web searches for live answers stop at 25 cents a day (`SIDEKICK_LIVE_DAILY_CAP_USD`), counted in the ordinary budget too. Status > Details shows "Live lookups today".
- **PC off**: the phone answers the time and date itself and asks Open-Meteo directly for weather. Other live questions say that they need the PC and are not queued, because an old answer to "what's the news" is worth nothing.
- Checks: 22 backend tests with a fake search client. Real services: weather in Chicago tomorrow and the time in Tokyo came from Open-Meteo at $0; "what's in the news today" cost $0.0219 and named its sources with three links.

### Design polish from the build 34 screenshots (2026-12-16)

1. Home: one chip above the lens for the source and "Photo on" (tap for a sheet with both). The quick chips sit just above the command bar and fade at the edges. No grey slab behind the command bar: page background with a soft fade. The newest reply scrolls into view above the bar.
2. Lens: Ready has a faint aqua breathing glow and brighter ticks; the state word is in the ordinary text colour.
3. Status: title at the same height as the other tabs. Plain words ("Glasses: Ready / Not connected / Mock glasses"). The PC shows by its short name, taken from the address at run time; tap for the full address. Waiting to send, Session, Stream, Device and Last error are in a folded "Details" section.
4. Settings: one title. A "standard" offline voice gets a line on how to download a Premium one.
5. Silent controls: themed, grouped as Glasses, Hands, Phone, one helper line per switch, and a Diagnostics section at the bottom.
6. Every tab: a bottom inset and a fade, so nothing shows through the floating tab bar.

Found by CI on the way: a button press that arrived before the controls mapping had been downloaded (just after launch) was dropped. The app now fetches the mapping and acts on that press once.

### Redesign, stage 1 (2026-12-16)

The design itself is in `data/review/design/` (not in the repo). What stage 1 builds:

- **Theme** (`Views/Theme.swift`): the colours, spacing, radii, motion and type as named tokens. Dark only, system fonts, no image assets. Cards are layered glass.
- **One app state**: `model.state` is one of idle, listening, thinking, speaking, paused, error, offline. When several are true the order is that one. Each state has its own colour, symbol, ring shape and word, so colour is never the only sign.
- **The lens** (`Views/StateOrb.swift`): a round dial with 72 tick marks that shows the state. States blend into each other instead of switching. While listening, the ticks are a live meter of the microphone's loudness. The loudness is one number computed in the audio tap; no audio is kept (the audio rules are unchanged).
- **Home**: title with pause button and queue count, source and photo chips, the lens (tap it to stop speech or to resume), the state word with one line under it, the newest reply as a full card with mode, cost and seconds, earlier replies as compact cards, and the command bar pinned to the bottom with a 64 pt "Hold to talk" button. Offline and error banners say what to do.
- **Status**: month's spend with a budget bar (amber mark at 80%), today's spend to four places, four tiles (Backend, Glasses, Battery, Heat; the last two say "No data yet" until real glasses), the signature's days as a 7-segment bar, then the details and the pocket mode card.
- **Settings**: grouped as Backend, Voice, Listening and controls, Developer. The backend form, mock glasses and the log moved to their own pushed screens.
- **First run**: one screen, "Connect Sidekick to your PC", with address, token (show/hide) and "Save and test".
- **Haptics** on state changes: medium tap when listening starts, light when you let go, success when the reply arrives, warning when a command is queued, error on failure, heavy for pause and resume.
- **Effects levels** (full, calm, lean, still): the app steps down by itself in Low Power Mode, when the phone is warm, under 15% battery, and with Reduce Motion (always still). Settings > Developer > Visual effects can pin a level to compare them, but Reduce Motion always wins.
- Tests: 9 new unit tests (state order, words and symbols, effects levels, lens blending and meter, loudness, budget and signing figures, haptics). Every identifier and string the UI tests look for was kept, so no UI test changed.

Not in stage 1, on purpose: the Brain and Glance tabs (stage 2), the gesture editor's new look, launch animation and app icon (stage 3), the moving background and the floating tab bar from the design's second round, the "budget at 80%" haptic, and a real level for the speaking ring (it moves on a fixed curve until the reply audio has a level).

### New features (2026-12-15, evening)

Ideas from VisionClaude and RayBanClaude, no code copied; both are credited in the README. Everything is off until switched on. On the phone the switches are under Settings > New features; the two backend ones are lines in the PC's `.env`.

| Feature | Switch | What it does | Tested by |
|---|---|---|---|
| Saved audio removed | none | "Save that" keeps the transcript only. Clip storage, the dashboard player and the clip endpoints are gone; old clips are deleted when the backend starts | backend tests |
| Cost-ordered routing | `SIDEKICK_COST_ROUTING=1` in `.env` | Every reply says what answered it (no model, Haiku or Sonnet) beside its cost, in the app, the CLI and the dashboard's Usage page, which also totals the month by route. With the switch on, an open question tries Haiku first and is passed up to Sonnet only if Haiku says it needs it | backend tests |
| QR codes and barcodes | Read QR codes and barcodes | "Scan this code" reads the code on the phone, no model. A link is named by its site and shown, never opened; odd addresses are called out; a Wi-Fi password is shown, not spoken. A shop barcode in a "price check" photo is sent with it | unit tests, including a QR code made in the test and read back |
| Quick-mode chips | Quick-mode chips | Five one-tap commands on the main screen, editable | unit tests and two simulator UI tests |
| Phone actions | Phone actions | Timer, alarm, timed reminder, calendar event, directions, "where am I", with no model. Calls and messages wait for a tap | unit tests of the keyword rules. The iOS side (notifications, Reminders, Calendar, Contacts, Maps, location) cannot run in CI |
| Interrupt | Interrupt | While Sidekick talks: the Stop and listen button, a capture press or a touchpad double tap stops it and listens | compiles in CI; needs the phone |
| Translator | `SIDEKICK_TRANSLATOR=1` in `.env` | "Translate this" for signs and menus; "how do you say X in French"; "translate what I say to Spanish" one sentence at a time until "stop translating" | backend tests |
| Offline copy | Offline copy on this phone | Encrypted copy of spots, open reminders and the shopping list; answers "where are my keys" and the lists when the PC is unreachable, and says how old the copy is | backend and unit tests (encryption round trip, answers) |
| Direct mode | Direct mode | With the PC unreachable, the phone asks Claude itself with its own key. Questions only, nothing saved, own daily limit (10 cents to start). The app explains the trade-off before it turns on | unit tests of the request, the reply and the limit. No real call has been made |

The trade-off of direct mode, as the app shows it before the switch turns on: an API key sits on the phone, so anyone who can unlock the phone can spend on it (use a separate key with a low limit set in the Anthropic Console, never the PC's key); the phone talks to Anthropic over the internet instead of to your PC over Tailscale; and those answers are outside the PC's budget, dashboard, memory and "forget that". Faces are still blurred first and audio is never sent.

**Camera-off sound fix (2026-12-16).** Your phone test: hand signs recognised eight times out of eight on the phone camera, but no falling two-note sound when an open palm turned the camera off.

- Two faults in the code, both fixed. First, there was one sound player and a new sound replaced the one playing: an open palm made its own sound and "camera off" in the same instant, so one was always lost. Second, the camera was stopped before the off sound was started, in the same moment.
- Now sounds are played one after another to their end, and the camera is stopped only after "camera off" has finished (about half a second later; no frames are read in that time, and the red row goes at once). Privacy pause, low battery and heat still stop the camera immediately, without waiting for a sound.
- The same path is used when it turns off by the chip, the button, "camera off" and the 30-second timeout, so all four get the fix.
- The log now has `earcon played camera_off` (or `not_played`) each time, so the log shows whether the phone was asked to play it.
- Not proven from here: which of the two faults you were hearing. I cannot listen to the phone. Tests cover the order of the sounds and that the camera waits for them.

**Pocket mode (2026-12-15, night).** Behind the switch "Pocket mode (phone locked)" in Settings > Controls, off by default. Built blind: none of it has run on an iPhone.

- Info.plist: `external-accessory` added to the background modes (audio, bluetooth-central and bluetooth-peripheral were already there), and `UISupportedExternalAccessoryProtocols` with `com.meta.ar.wearable`. These apply to the build whether the switch is on or not; the switch controls everything below.
- Listening: one audio session kept open, routed to the glasses' hands-free microphone when connected. Apple's on-device recogniser hears it; only words after "Sidekick" become a command. No audio is kept. Muted while Sidekick speaks.
- Push-to-talk from the glasses' button uses the same microphone in pocket mode, so it works locked.
- Each command holds a background task. A photo sent while the app is off the screen goes through a background upload, after being saved in the offline queue.
- Upkeep every 5 seconds: microphone restarted after an interruption or route change; buttons, touchpad and head movement attached again after a drop; a suspension is noticed and logged; "Sidekick is back" is said once on recovery.
- Lock Screen: a Live Activity "Sidekick: Listening / Paused", or a notification when Live Activities are unavailable.
- Ways back in: "Hey Meta, start Sidekick" (Voice Invocations stream, answered once, then listens for one command) and a "Start Sidekick listening" intent for the Action Button (iOS 18+).
- Battery: percent per hour logged every ten minutes and shown on the Status tab; under 20% only the wake word is kept.
- Status tab has a "Pocket mode" section: state, microphone route, Lock Screen method, Hey Meta, battery use, commands finished while locked, times it came back.
- Tested: unit tests for the wake-word rule, battery rules, suspension rule and the Info.plist keys; one simulator test that sends the app to the background, presses the mock glasses' capture button and checks the command was finished there.
- Not built, and why: **state restoration of the Bluetooth session**. The SDK owns the Bluetooth connection and neither its docs nor its issues offer restoration, so after iOS ends the app nothing in Sidekick is woken by the glasses. The ways back in are the two above, or opening the app.

**Camera on (2026-12-15, night).** Your decision on hand signs, built behind the switch "Camera on (for hand signs)" in Settings > Controls, off by default.

- Start it with the camera chip on the main screen, the words "camera on" (typed or spoken), or any input you give the new action "Camera on or off (for hand signs)" in the Controls editor. The first time you turn the switch on, a short press of the capture button is given that action (if it still had its factory setting); assign the Action Button the same way in the editor.
- Stop it with the same input, "camera off", the button on the main screen, or an open palm while Sidekick is idle. While Sidekick is answering, an open palm keeps what the mapping gives it (stop talking by default).
- While on: a red "Camera on for hand signs" row with the seconds left, an earcon for on and another for off, and the glasses' capture light as for any capture. Signs count again and again, with a 1.5 second rest after each, and each one restarts the countdown. A photo taken meanwhile leaves it running.
- It ends by itself after 30 seconds with no sign (10 to 120, set in Controls or on the dashboard), and at once if the phone's battery is under 15%, the phone is in Low Power Mode or reports heat, the glasses stop the stream, or you use privacy pause.
- Frames are read on the phone and dropped. With the phone as the camera, a sign that asks for a photo uses the frame it was seen in; that photo is face-blurred and sent like any other.
- The stream was already at the lowest resolution the glasses offer; that is unchanged.
- The warning that limited hand signs to "stop" and volume is gone from the app, the dashboard and SPEC.
- Battery cost in Settings: shown as a guess with its assumption spelled out (streaming empties the glasses in about an hour, so 30 seconds is about 0.8%). Meta publishes no figure. It needs measuring on real glasses.
- Tested: backend tests for the action and the timing; unit tests for the spoken command, the limits, the low-battery and heat rules; one simulator UI test on mock glasses (start, receipt photo while on, stop) and one that it is absent when off. Not tested: a real hand in front of any camera in CI.

Not verified, and said plainly:

- None of the phone features has run on a real iPhone. The simulator covers the chips end to end and the pure logic of the rest.
- Phone actions: whether iOS shows each permission prompt as expected under free signing is unproven. None of them needs a paid capability according to Apple's table, but only the phone can confirm.
- Direct mode's request shape was checked once against the real API from the PC (a one-sentence question to Haiku, $0.00001, answered). The phone itself has never sent one.
- Translations spoken in another language use whatever voice the iPhone has for it. If none is installed, the English voice reads it badly; voices are a free download in the iPhone's Settings.
- Timers and alarms are notifications. They do not ring through Silent mode or a Focus, and the app says so in the reply.

### Review fixes (2026-12-15)

An outside review of the repo (at commit 9130640, kept out of the repo) was checked against the current code finding by finding, then worked through in the order you gave. 271 backend tests pass; each bug below has a test.

Fixed:

1. **Forget.** "Forget that" now deletes the last thing you did on purpose, not a background memory frame. "Forget everything" deletes everything, after asking "say yes to confirm" (any other command cancels it). Every forget also removes the log lines, search index entries, audio clip, reminders built from the capture, and the copy in the phone's history, queue and log. Deleted rows are overwritten in the database file. Logs are pruned after 7 days anyway, and the phone's log no longer contains your words at all, only their length.
2. **Bad time values.** `/v1/frames` and both command endpoints reject a time that is not a time (422) and store all times in one format, so one bad value can no longer break the timeline.
3. **Budget guard.** A model with no price is never called (it used to count as free). Every web-search continuation is counted. There is a daily cap ($1.50, `SIDEKICK_DAILY_BUDGET_USD`) beside the monthly one, and at 120% of either everything that costs money stops, receipts included. The month and day roll over at local midnight, not UTC.
4. **Backend lock.** A command now works on its own database connection and holds no lock during the model call, so logs, status, the dashboard and other commands answer while one is thinking. The database is in WAL mode with a busy timeout, so `sidekick say` works while `serve` is running. A retry of a command that is still running waits for it instead of running it twice. The SDK gives up before the phone does: two tries of 20 s (40 s, one try, for a web search) inside the phone's 45 s. The wrong comment in app.py is corrected. Latency re-measured after: first audio ready at 1444 ms (was 1472), so nothing was lost.
5. **Security.** Every prompt ends with one rule: text in a photo, a search result or a saved note is material to read, never an instruction. The nightly digest and the price report are wrapped as captured data. A price link is kept only if it is https and on a site the search really returned (checked against one real search). CSV cells that a spreadsheet would run are neutralised. The dashboard cookie is a random server-side session, Secure over HTTPS, ended by sign-out or a restart; POSTs from another site's page are refused; sign-in is throttled after five wrong tokens.
6. **`tailscale serve`, as it is on this PC.** It forwards HTTPS for the whole backend (API and dashboard) to port 8787, to your tailnet only. Funnel is off, so nothing is public. The tailnet has one user and two devices (this PC and the iPhone), and nothing is shared in from elsewhere. So the people who can reach the dashboard's sign-in page are: you, on those two devices. The dashboard is reachable from the phone as well as the API; that is by design, and it is behind its own sign-in.
7. **Face blur.** Three passes now: the whole photo, four overlapping quarters (small and distant faces are 1.7 times larger to the detector there), and people whose face was not found (profile, turned away) get the head area blurred. What it still cannot catch is written at the top of `FaceBlur.swift` and under Known issues.
8. **A pause you make on the glasses is kept.** A tap on the touchpad pauses the session; the app used to switch it back on within 30 seconds, or at the next photo. It no longer does. Only another tap, or the Resume button on the Status tab, resumes it. A tap while the camera is on pauses the camera stream; that is kept paused too, and Resume ends the paused stream.
9. **Backgrounding.** The app logs when it leaves the screen and comes back, logs a line every 30 seconds while it is alive in the background, and uses iOS's extra half minute to finish a command and send the log. It does not stop the glasses session, because locked-in-a-pocket is the normal way to use Sidekick.
10. **Entitlements.** `ios/Sidekick.entitlements` asks for Hotspot Configuration, and CI builds a third file, `Sidekick-entitled.ipa`, that carries the request so Sideloadly's log can show what free signing does with it. See "Decisions for you".
11. **Silent controls, per Meta's docs.** The hand-over-the-lens sign is gone (it covers the capture LED). Nothing is bound to a single tap or a tap-and-hold; "stop" moved to a double tap, which the glasses do deliver. Swipes are new inputs, marked "may not reach Sidekick". The 5-second gesture window is gone: hand signs are read only from a stream that is already running for a photo. Sidekick asks the glasses only for the surfaces with something assigned. The editor (app and dashboard), SPEC and DAT_NOTES are updated; a mapping saved by the old version keeps everything that still exists.
12. **Two new modes that never call a model.** `spend` ("how much did I spend this week", "at Walmart last month", "on groceries", "my biggest purchase", "when did I last shop at Costco", "what can I still return") and `rules` ("my rule for today is …", "my result today: …", "what are my rules"). The nightly review sets a result beside its plan using only your own words; it is told to bring in no market data and give no advice.
14. **Secret scan.** The pre-commit hook now also blocks this PC's real Tailscale network name, which it asks Tailscale for and never prints. (The review noted that nothing caught a pasted `ts.net` name.)
13. **Found on the way.** The real routing check showed "what do other shops charge for this" going to ask instead of a price check, caused by the quick-question shortcut from the latency pass. Fixed; the check is 14 of 14.

Where I disagreed with the review:

- **"Streamed replies are impossible until the lock is fixed."** Overstated. Streaming was already built and measured before the lock fix, because only the command itself held the lock. The lock did block logs, status and the dashboard during a call, so it was worth fixing, and it is fixed.
- **"Forget that" should skip every free lookup.** I skip only background memory frames and forget commands. A lookup's words ("where are my keys") are still something you said and may want gone, and skipping more makes "that" harder to predict. The reply says what was deleted ("the receipt from 2:14 PM and its photo") without repeating its content.
- **"A photo goes with every command."** Already fixed by the latency pass: the phone decides from the words whether a photo is needed.
- **SPEC and code disagree about hand signs and audio.** They had been brought in line before the review was read; both are updated again now.
- **The dashboard should not be reachable from the phone.** I left it reachable. Your tailnet is you and your two devices, the page has its own sign-in, and looking at the dashboard on the phone is useful. If you would rather have it on the PC only, say so and I will serve only `/v1` through Tailscale.

Still open from the review (not fixed, with why):

- **Upload size limits** on photos: 15 MB a photo and 4 photos a command are enforced; nothing stricter was added. The only client is your own phone, behind the token.
- **The app accepts a plain `http://` backend address for any host**, not only for this PC. Tailscale encrypts the traffic anyway, but the app should insist on https or a Tailscale address. Not done.
- **The Kokoro voice model is downloaded without a checksum.**
- **The offline queue** sends one command at a time and only while the app is open.
- **Plant and pet profile rows** stay after "forget that" removes the capture that made them (their log entries go). "Forget everything" removes them.
- **`serve --fake` writes to the real data folder** unless `SIDEKICK_DATA_DIR` is set.
- **Only the first photo of a command is used.**
- **Batch requests are not prompt-cached**, and the iOS workflow also runs on backend-only pushes.
- **Face blur on the PC**: photos given to `sidekick ingest` are still not blurred.

Not verified, and it matters:

- The new Swift (face blur passes, pause handling, backgrounding, controls rework) compiles and passes the simulator tests in CI run 49677609075. None of it has run on a real iPhone.
- Whether the mock glasses pause a session on a tap the way real ones do is exactly what the new UI test checks; real glasses may differ.
- Swipes may never arrive. Hand-sign reading during a one-second photo stream may be too short to catch a sign held for half a second.

### Latency pass (2026-12-15)

Measured on the PC with the real model and the real voice (`python -m sidekick eval latency`, 5 runs each, "what is this?" with a photo, milliseconds from the command arriving at the PC, medians):

| | mode known | first sentence known | first audio ready | all audio ready |
|---|---|---|---|---|
| Before | 864 | 2737 | 7316 | 7316 |
| After | 3 | 973 | 1472 | 1597 |

"After" ranged from 1109 to 1560 ms over the five runs. This is the PC's share only. The three measuring runs cost 0.8 cents together.

Where the time went, and what changed:
- The routing call cost about 0.8 s. A plain question about what is in view now goes straight to ask mode. Other commands with no keyword still use the routing call.
- The app waited for the whole answer (2.7 s). The answer is now streamed and the first sentence is known after about 1 s.
- Kokoro was the biggest part: it needs about a third of the audio's length to make it, and it made the whole reply (4.5 s for a typical two-sentence answer) before anything played. Now it makes one sentence at a time, the model is asked to open with a sentence of five words or fewer, and a long opening sentence is cut at a comma. The first piece takes about 0.5 s.
- Quick-look photos are read at 768 px instead of 1024 px.
- Kokoro is loaded when the server starts, and the server keeps the phone's connection open for 120 s instead of 5 s.

Built on the backend: `POST /v1/command/stream` (one line of JSON per sentence with its audio, then the whole reply), `GET /v1/router` (the photo rules for the phone), stage timings on every command, the dashboard's **Speed** page, and `eval latency`.

Built in the app (compiled and unit-tested in CI, never run on a phone):
- The reply plays a sentence at a time as it arrives, and its text fills in on screen.
- Pressing the talk button plays a tick, opens the connection and starts the mock glasses' camera. Letting go plays a second tick. The spoken "On it" is gone.
- The phone applies the backend's rules itself: no photo for commands that need none, a 1024 px photo for quick-look modes, 1600 px when the backend still has to choose the mode, full size for receipts and labels.
- Push-to-talk used to wait a fixed 0.7 s after the button was let go. It now stops as soon as the recognizer has its final words.
- The phone logs press, release, photo, upload, first reply line, first audio and end of playback for every command. They show on the Speed page next to the backend's stages.

Not done, and why:
- No measurement from button press to first sound. It needs the phone; step 6 of the manual test below reads it off the Speed page. The 1.5 s goal is met for the PC's share only, and the phone adds the photo, the upload and the trip back.
- The camera warm-up only exists for mock glasses. Real glasses get it with Phase 3. The phone camera screen needs a tap on its shutter, so there is nothing to warm up.
- Kokoro runs on the CPU. This PC has an NVIDIA GPU that could make audio several times faster, but that means swapping a dependency (`onnxruntime-gpu`), so I left it until the phone numbers show whether it is needed.
- Tailscale: `tailscale ping` to the phone reported a direct path, not a relay (DERP). The one ping took 106 ms, which is slow for a direct path; the phone may have been asleep or on mobile data. Worth repeating on home Wi-Fi.

### Silent controls and "save that" audio (2026-12-15)

What the glasses really expose, checked in Meta's docs first (DAT_NOTES section 9 has the table):

- Exposed to apps: capture button short press, double press and hold; touchpad double tap; nod and head shake through the gyroscope; glasses put on or taken off.
- Not exposed: touchpad single tap (the glasses use it to pause their own session; Sidekick reacts to the pause), tap-and-hold, volume, and there is no action button. Swipes: unknown, logged if they arrive.
- A hold is reported once, when the button is let go. So "hold = push-to-talk" means: let go, then speak; listening stops when you stop.

Built:

- Backend: the mapping lives in the database with `GET` and `PUT /v1/controls` and a Controls page on the dashboard. Every input has an idle action and an answering action. The action list is built from the mode registry (a new mode appears by itself) plus stop, repeat, pause/resume, privacy pause, save that, volume, photo to memory, push-to-talk, yes/no, options 1 to 5 and a custom spoken command. Bad mappings are refused; conflicts are explained in plain words.
- App: Settings > Controls edits the same mapping (switch and action per input and context, hold time, window length, silent mode, reset). It syncs on the 30-second refresh, so a dashboard edit reaches the phone in half a minute, with no new build.
- Hand signs: ten of them through Apple Vision, read during a gesture window, with a hold time, an earcon per sign, a crop for pointing and a dark-frame check for a covered lens. "Try it" shows live what is recognised and how confident Vision is, using the phone camera.
- Capture button with the double-press workaround, touchpad, nod/shake with learnable axes, the put-on brief (once per 4 hours), an App Intent for the Action Button, haptic replies in silent mode, and Sidekick's own speech volume.
- False triggers: the phone logs every input and every one stopped within 5 seconds; the dashboard shows the rate.
- "Save that": kept the audio clip for a few hours on 2026-12-15; removed the same day. It stores the phone's transcript only.
- `eval photos`: the real-photo check described above.

Tested: 163 backend tests; on the simulator, unit tests for every piece of gesture logic and UI tests where mock glasses double-press ("save that" is sent) and short-press.

**Measured false-trigger rate: none yet.** Nothing can be measured without real use: zero inputs have been logged. The simulator has no hands or head. The dashboard's Controls page will show it once the features are used.

### Phases 4 to 6, PC side (2026-12-15)

- Router: keyword rules for all eleven modes, then Haiku for anything else. Real-model check on 14 phrases with no keyword rule: 14 of 14 (`eval router`, $0.0003).
- **find**: "remember my keys are here" stores the item, the place (read from the photo, or from your words) and the photo. "Where are my keys?" answers from the newest spot, then falls back to objects seen in memory-mode frames. "Remember that ..." stores a fact. Lookups never call a model.
- **inventory**: "inventory the fridge" lists what is in the photo and compares with the last check of the same place ("Out of eggs since Tuesday"). Shopping list: add, remove, read, clear.
- **compare**: identifies the product from the photo (and a barcode, if the phone sends one), runs up to 3 web searches, and reports the best price with links. Says "I couldn't find prices for that" when it can't. Saves to a price watchlist.
- **plant**: species, visible problems, care steps, a profile per plant, and a watering reminder. "I watered the fern" logs it.
- **pet**: logs what the photo shows. If something looks worrying the reply ends with "Worth a vet visit." It never names a condition.
- **games**: trivia, I spy, 20 questions and quiz-me. While a game is on, a plain answer goes to the game; other commands still work. Score on request; a game ends after 15 idle minutes.
- **brain**: "remind me ...", "what did I miss?", "mark ... done". The nightly review reads a text digest of the last 14 days and adds what it finds as reminders; the next command starts with "Heads up ...", once. Real-model check on a made-up fortnight with three planted follow-ups: 3 of 3 found, none of the decoys raised (`eval brain`, $0.009).
- **glance**: every "show me" reply carries cards (text, list, image, map, timer). Lists, receipts, saved spots, reminders and timers are built from saved data with no model call.
- **note**: "Sidekick, save that" keeps the text the phone heard in the last two minutes. **forget**: "forget that" and "forget today" delete the capture, its photo and everything read from it.
- Retention: photos older than 30 days are deleted; what was read from them stays. Runs while `serve` is up, or by hand with `retention`.
- Dashboard at the backend's address in a browser: timeline with search, receipts with CSV export, inventory, where things are, price watchlist, plants and pets, reminders, usage and budget. Every capture has a Forget button.
- CLI: `say`, `brain`, `retention`, `eval router`, `eval brain`.
- 146 backend tests, all on FakeClaude.

### Phase 2 fixes and voice (2026-12-15)

- **Mock glasses sent the desk, not the receipt.** Cause: with the phone camera as the mock video feed, MockDeviceKit returns a live camera frame for a photo. The app now builds a short video clip from the sample receipt and uses that as the feed. A switch in Settings brings the phone camera back.
- **Hold-to-talk saved an empty transcript.** Likely cause (read from the logs, not reproduced): the button was released before the microphone had finished starting, so the words were dropped, and Send then went out with an empty box. The app now waits for the microphone before stopping, says "I didn't catch that" if nothing was heard, and Send is off while the box is empty.
- **Voice.** The backend makes reply audio with Kokoro on the PC (free, about 1 second per reply) and returns it with the reply; the app plays it. Offline, the app uses the best Premium or Enhanced en-US voice installed on the iPhone. Settings has a voice picker with 28 voices and a sample button.
- CI: 22 tests pass (16 unit, 6 UI), including a receipt logged through mock glasses that the app sets up itself.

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

0. Me: Round B.3 (Part A, then B and C). The part 2 phone test below was run on Dec 19 (build 72): see Current state. Was: the part 2 phone test below (steps 4 to 11 are new), on build 50452809789. Part 2 is built: all ten Brain 2.0 parts, each behind its own switch, off by default. Backend: 702 tests. Not run yet: `sidekick eval review` (under a cent). The part 1 follow-ups are built (see Done); their check is in "Round B, part 2: phone test".
1. Collan: the combined manual test below.
2. Collan: the "Waiting on Collan" list above.
3. Collan: the latency check on the phone (in "Latency manual test" below), so the phone's share is measured.
4. Collan: the Lock Screen Live Activity sideload trial (under "Waiting on Collan").
5. App work that needs no glasses and is not built yet: the hand skeleton in Try it, the photo next to "where are my keys?", sending a barcode with a price check, and the listening pipeline. I held these back because none can be tried without the phone, and the listening design should be checked on the device first.
6. On approval: Phase 3, real glasses.

## Round B, part 2: phone test (no glasses needed; grows with each feature)

Build: the offline brain is in run 50392114263; the follow-ups, the morning brief and the deep tier in run 50418912034 (`gh run download 50418912034 --name Sidekick-unsigned-ipa --dir builds`); the commitment catcher in run 50422154886; story reminders and the follow-ups in run 50426340466 (`gh run download 50426340466 --name Sidekick-unsigned-ipa --dir builds`); the "next time" triggers and the Brain MCP server in run 50449376300 (green on every job, 344 unit and 20 UI tests, every one passed on its first try; `gh run download 50449376300 --name Sidekick-unsigned-ipa --dir builds`); quiet moments, spaced review and the "What left my phone" card in run 50452809789, which holds all ten parts: **this is the build to sideload** (green on every job, 374 unit and 20 UI tests, every one passed on its first try; `gh run download 50452809789 --name Sidekick-unsigned-ipa --dir builds`).

0. **Part 1 follow-ups.** (a) Open the app from the background and hold the talk button within two seconds: "what's two plus two" is heard whole; `sidekick logs` shows `talk/cold_hold` for it and, with SpeechAnalyzer, `talk/hold_final`. (b) With AirPods connected and the glasses not, run the glasses check: the microphone step fails and names the pods; the speaker step fails and names them too. (c) On mock glasses, let the motion step run out: its line and the summary are `WARNING`. (d) Launch the app twice a minute apart with pocket mode on: no `listen/start_failed` error; if one still comes, its `active` and `route` fields say why.

1. **Offline brain.** On the phone: Settings > Apple Intelligence & Siri, make sure Apple Intelligence is on (the iPhone 16 has it; the model downloads once). In Sidekick: Settings > Brain 2.0, the "Apple's model" row says "Ready" (if it says "Still downloading", wait and open the screen again); turn on **Offline brain**. Stop `sidekick serve` on the PC. Hold the talk button and ask "what's the capital of Australia": within a few seconds the phone answers in one or two sentences, the card says "On this phone, Apple's model", and the lens stays amber "PC offline" with no held question on the card. Ask "remind me to water the plants": that one is held for the PC as before ("1 note waits here"). Ask "what is this" with the camera at something: it is tried for a minute and then waits for Send, as before (the model can't see). Start `sidekick serve`: the note goes by itself. On the PC, `sidekick logs` shows `brain/offline_answered` with the character count and no transcript text beyond that.

2. **Morning brief.** On the PC: add `SIDEKICK_MORNING_BRIEF=1` to `.env`, restart `sidekick serve`; `curl` is not needed, Settings > Brain 2.0 on the phone shows "On the PC: on" after a refresh. Turn on **Morning brief** there. Between 5 AM and noon, with the glasses connected (mock glasses do: Controls > Mock > "donned", or Status > the check's Nod row; real glasses: take them off and put them on): within a few seconds Sidekick says the brief and Recent shows it with "Morning brief". Take them off and on again: nothing (once a day). Outside the window: nothing; `sidekick logs` shows no `brain/morning_brief` line. With the PC's switch off: nothing, and one `brain/morning_brief_off` line.

3. **Deep tier.** On the PC: add `SIDEKICK_DEEP=1` to `.env`, restart `sidekick serve` (it checks that Claude lists `claude-fable-5-2`). Settings > Brain 2.0 shows "Think hard, on the PC: on". Say "Sidekick, think hard about whether a 12,000 dollar loan at 6 percent over 3 years costs more than 370 a month": within a second or two it says "Thinking hard, this takes a bit", then the answer ("below", about $365) a while later; Recent shows the route "Thought hard, Fable 5.2" and a cost of a few cents; Status > Details shows "Thinking hard today: $0.0x of $0.75". Say "what's two plus two": the fast model answers as before, no opening. On the PC, the dashboard's Usage page has a "Fable 5.2 (think hard)" row. Optional, about 5 cents: `python -m sidekick eval deep` prints PASS twice.

4. **Commitment catcher.** On the PC: add `SIDEKICK_PROMISES=1` to `.env`, restart `sidekick serve`; Settings > Brain 2.0 shows "Promises, on the PC: on". With the listener on, say "I'll send Priya the lab report by Thursday", then "Sidekick, save that": the reply is "Saved. 1 promise noted: Send the lab report (Priya)." and Brain > Reminders has the row with "Promise to Priya" and "Due on Thursday" under it (about a tenth of a cent). Say "what did I promise": it lists it. Say "I sent Priya the lab report": "Kept: Send the lab report (Priya)." and the row moves to Done. Say "save that" after a sentence with no promise in it ("the dentist moved to Thursday"): "Saved." and no new row. Say "I paid the electricity bill": "I don't have a promise about that." The weekly line needs a Sunday: the first command after Sunday 6 PM starts with "Heads up: This week you kept ..." when a promise was kept or missed that week (with `sidekick serve` running by Tuesday 6 PM at the latest).

5. **Story reminders.** On the PC: add `SIDEKICK_STORIES=1` to `.env`, restart `sidekick serve`; Settings > Brain 2.0 shows "Story reminders, on the PC: on". Brain > Reminders: under the lab-report promise from step 4 a line reads "You said that today at <time>, to Priya: “I'll send Priya the lab report by Thursday”." and under a reminder you asked for ("remind me about the dentist form") "You asked today at <time>: “remind me about the dentist form”."; the weekly promises line under "You might have missed" has no such line. Turn the switch off and restart: the lines are gone.

6. **Part 2 follow-ups.** (a) Settings > Brain 2.0 > "Try ten questions" with the PC on or off: within a minute the line under it says "10 of 10 answered." (fewer: it names the ones put off; tell me which). Then with the PC off, "what's the capital of Australia" is answered ("Canberra"); `sidekick logs` later shows `brain/offline_answered`, and `brain/offline_deferred` for any it put off. (b) Say "thank hard about whether to refinance" (or let the recogniser mangle "think hard"): "Thinking hard, this takes a bit", route "Thought hard, Fable 5.2". (c) Say "think hard about whether to refinance": Recent shows no photo on the card and `sidekick logs` shows the command without an image size; "think hard about this contract" with the camera at a page: a photo. (d) With the PC on, open Settings once (the clips are fetched in the background, under a minute; `sidekick logs` shows `voice/phrases_kept`), then stop `sidekick serve`: "what time is it" is said in the PC's voice in pieces ("It's three, oh five, PM. On Thursday, December, the eighteenth."), and a held note's "Saved. I'll send it when the PC is back." is in the PC's voice too; "what's the capital of Australia" is in the phone voice (not fixed).

7. **"Next time" triggers.** On the PC: add `SIDEKICK_TRIGGERS=1` to `.env`, restart `sidekick serve`. On the phone: Settings > Brain 2.0 > turn on "Next time, at a place or a thing"; iOS asks for location: choose "Allow While Using App", allow notifications when asked, and when it later asks to change to "Always Allow", accept (or set it in iOS Settings > Sidekick > Location > Always); the row "Location" then reads Always. (a) Say "next time I'm at <a shop you will pass today>, remind me to buy batteries": "OK. Next time at <shop>: Buy batteries.", Brain > Reminders shows the row with "Next time at <shop>" under it, and Settings > Brain 2.0 shows "Waiting: 1"; `sidekick logs` shows `brain/triggers_watching` with "1 circles" or more (0 means Apple Maps found no such place within 30 km: tell me the name you used). Go there with the phone in your pocket and the app in the background: within a minute or two of arriving a notification reads "You're at <shop>: Buy batteries." (and it is spoken if a listening session is on). It does not repeat on the next visit; the reminder is still on the list until ticked. (b) Say "next time I see a bicycle, remind me to pump the tires", then later take any photo command ("what is this") pointed at a bicycle: once the answer has been said, "There's a bicycle: Pump the tires." (c) Say "next time I'm with Jake, remind me to ask about the trip", then "I'm with Jake": "With Jake: Ask about the trip."; say it again: "Nothing saved for Jake." (d) `sidekick logs` never shows a place name or coordinates for any of this.
8. **Brain MCP server.** Follow docs/MCP.md (two environment variables and one `claude mcp add` command). In Claude Code ask "use sidekick-brain to list my reminders": the open reminders come back. Without `SIDEKICK_MCP=1`, or with a wrong token, the server does not start.
9. **Quiet moments.** Settings > Brain 2.0 > turn on "Wait for a quiet moment" and, for the test, "Review quizzes" (step 10) or the morning brief. With listening on, keep talking (or play a podcast near the phone) when a quiz or the brief is due: nothing is said while there is speech; about 20 seconds after it stops, it is said. `sidekick logs` shows `brain/nudge_waiting` and then `brain/nudge_said` with the seconds it was held, and no words. With listening off it is said at once. A "next time" reminder (step 7c: "I'm with Jake") is said at once even mid-conversation.
10. **Spaced review.** On the PC: add `SIDEKICK_REVIEW=1` to `.env`, restart `sidekick serve`; Settings > Brain 2.0 shows "Review quizzes, On the PC: on"; turn the phone's "Review quizzes" on. Say "remember that the cabin wifi password is trout42", then "keep this": "Kept. I'll quiz you tomorrow: ..." with the question. Say "review me": "Nothing to review right now." (it is due tomorrow). Say "what am I reviewing": the list with one item. Tomorrow, with the app open and the PC on: within ten minutes the phone says "Quick review." and the question, waits six seconds, then says the answer; the card on the main screen shows both. Say "I missed that one": "OK, I'll ask again tomorrow."
11. **"What left my phone".** Settings > Brain 2.0 > turn on "What left my phone". Say two commands, one with a photo. Status tab: the card shows "Commands, as words: 2 (... bytes)", "Photos, faces blurred first: 1 (... KB)", log lines above zero, and 0 for Anthropic, the weather service and Apple Maps (unless triggers searched). Turn the switch off and on: all rows read 0.

## Round B, part 1: phone test (no glasses needed, about 10 minutes)

Build: CI run 50383390261 (`gh run download 50383390261 --name Sidekick-unsigned-ipa --dir builds`). Restart `sidekick serve` on the PC first.

1. **PC off.** Stop `sidekick serve`. Say "remember the spare key is in the blue bowl": the phone says "Saved. I'll send it when the PC is back.", the lens goes amber with "PC offline" (not red), and there is one card under the lens: "1 note waits here until the PC is back." No "Something went wrong", no "(502)" anywhere. Ask "what's two plus two": the card adds "1 question is being tried for a minute", and after a minute "1 question wasn't sent. Tap Send on it once the PC is back." Start `sidekick serve`: the note goes by itself, the card disappears, the lens is calm again.
2. **Skip at once.** Status > Run the glasses check. At "Turn on glasses buttons?" tap **Skip** while the question is still being spoken: the sentence stops mid-word and the next step starts at once.
3. **App health.** At the bottom of Status: "App health: 0 crashes, 0 hangs, 0 errors in the last 24 hours" after steps 1 and 2 (the queued note, the microphone and speaker steps and the check summary are warnings now). On the PC, `sidekick logs` shows them with `WARNING`.
4. **Memory.** Lock the phone for a minute, unlock it. On the PC, `sidekick logs` shows `app/background` with `footprint_mb`, `before_mb` and `photos_dropped`, and `app/foreground` with the footprint after. Note both footprints here for the next MetricKit report.
5. **Talking.** Hold the talk button and say "what's two plus two" at an ordinary pace, letting go right after the last word. The transcript on the card reads the whole question and the answer is four. Try it three times. If one still comes short, say so: `hold_min_s` can be raised from the PC.

## Round A.3: phone test (no glasses needed, about 10 minutes)

Build: CI run 50339336003 (`gh run download 50339336003 --name Sidekick-unsigned-ipa --dir builds`). Restart `sidekick serve` on the PC first (the backend changed).

1. **Talking.** Hold the talk button and say "what's two plus two". You hear the answer. Then stop `sidekick serve` and ask it again: the phone says "I can't reach your PC." About a minute later the card in Recent reads "Not sent" and has a **Send** button. Now say "remember the spare key is in the blue bowl": the phone says "Saved. I'll send it when the PC is back." Start `sidekick serve` again: the note is sent by itself within half a minute and the question is not. Tap **Send** on the question: it is answered. (A question asked with a photo, from the camera chip or the glasses, is kept and sent by itself instead: a photo can't be taken again.)
2. **Pocket mode with the phone locked.** Photo from = Mock glasses, Settings > Controls: "Capture button and touchpad" and "Pocket mode" on. Lock the phone, and on the PC watch `sidekick logs --follow`. (With no real glasses there is no button to press while locked; this step only checks that locking does not end the session: the log keeps showing lines and no `session_state stopped`.) Unlock: Status shows the pocket card with its times.
3. **Camera on.** Settings > Controls > "Camera on (for hand signs)" on. On Home tap the camera chip: the screen says the camera is on. Tap Send to take a photo meanwhile: the screen stays responsive while it is sent, and the camera stays on. Tap Off.
4. **The glasses check.** Status > Run the glasses check. At "Turn on glasses buttons?" tap **Skip** while the question is still being spoken: the tap counts at once. Let the next question run out by itself (20 seconds): the check goes on. Tap **Hey Meta** when its card shows.
5. **App health.** At the bottom of Status: "App health: 0 crashes, 0 hangs, N errors in the last 24 hours". On the PC, `sidekick logs` has a `health/watching` line from this launch. (A real crash report can only be seen once the app has really crashed; if it ever does, the row counts it after the next launch and `sidekick logs` shows `health/crash`.)

## Round A.2: phone test (no glasses needed, about 10 minutes)

Build: CI run 50255120732 (`gh run download 50255120732 --name Sidekick-unsigned-ipa --dir builds`). Restart `sidekick serve` on the PC first (the backend changed).

1. **IDs.** Sideload the build. On Status, the signature card shows Bundle ID, Team ID, "Variant: Developer Mode" and "Tuning: From the PC (…)". Note the bundle ID and Team ID: the Developer Center steps need them. On the PC, `sidekick logs` shows an `app identity` line with the same two.
2. **Glasses check on mock glasses.** Photo from = Mock glasses, then Status > Run the glasses check.
   - At "Turn on glasses buttons?" tap **Turn on**. On the capture step tap the card's **Press capture**, and on the touchpad step **Double tap**.
   - At "Turn on head gestures?" tap **Turn on**, then **Nod** (it may need two taps).
   - Then tap **Hey Meta**.

   Capture button, touchpad and Hey Meta should pass. Afterwards, Settings > Controls: both "Capture button and touchpad" and "Nod and head shake" are off.
3. **Tuning.** On the PC, create `data\tuning.json` containing `{"end_silence_s": 1.5}`. Restart `sidekick serve` and run `.venv\Scripts\python -m sidekick tuning`: it names the file. Within half a minute, `sidekick logs` shows `tuning adopted` with `end_silence_s` 1.5, and Status's Tuning line has a new time. A wake-word command now waits 1.5 s of silence.
4. **Offline tuning.** Stop the PC, close Sidekick from the app switcher and open it again: Status still says "From the PC (…)", not "Built in". Delete `data\tuning.json` and start the PC again.
5. **The link page** (once Pages is on). On the phone, open `https://monsterj2015.github.io/glasses-sidekick/meta/?test=1` in Safari. Safari asks to open Sidekick; tap Open, and Sidekick opens. Nothing else should happen (it isn't a Meta callback).

## Round A.1: phone test (no glasses needed, about 10 minutes)

Build: CI run 50212623605 (`gh run download 50212623605 --name Sidekick-unsigned-ipa --dir builds`). Keep the PC running `sidekick serve`.

1. **Mic recovery and pocket mode.** Turn on pocket mode, lock the phone for a minute, then say "Sidekick, what time is it". It should answer in the PC's voice. On the PC, `sidekick logs` should show at most one `start_failed` per outage and a `microphone_back` line, not a run of errors.
2. **Hold and the lens.** Hold the talk button and say a slow sentence with a pause in the middle. Your words show on the lens as you speak and the whole sentence is sent. Then say "Sidekick" followed by a sentence with a one-second pause: it waits for you. Status > Speed shows the end-of-speech wait and the PC split.
3. **Fragments and games.** Hold and say just "game": "too short to send", nothing starts. Say "Sidekick, let's play trivia", answer one question, then say "I left my keys on the desk": you hear "Game ended", then the keys are saved. Ask "where are my keys": "on the desk".
4. **Speed.** Say "Sidekick, why is the sky blue". On Status > Speed the total should be under 1.5 s plus the one-second end-of-speech wait, with "pick 0.0 s".
5. **Sounds and voice.** Settings > Sounds: try each set with Play, pick one, then try Haptic only. Settings > Phone voice: preview two voices, pick one, stop the PC, ask "what time is it": your picked voice answers. Start the PC again.
6. **Reply card and glasses check.** A reply card shows its headline once. On Status, run the glasses check with mock glasses: at the capture button step it asks to turn on glasses buttons; tap Turn on, then within 15 seconds go to Settings > Controls and tap the capture button's short press in the mock glasses list (the touchpad step after it can fail; that's fine). Back on Status, tap Skip at the nod step. Afterwards glasses buttons are off again.

## Round A: phone test (no glasses needed, about 15 minutes)

Download and sideload the build in PowerShell, from the repo folder:

```powershell
gh run download 50197085784 --name Sidekick-unsigned-ipa --dir builds
```

Then sign `builds\Sidekick-unsigned.ipa` with Sideloadly as before (bundle ID `com.collan.sidekick`). Start the PC backend (`.venv\Scripts\python -m sidekick serve`).

1. **Listening.** Open Sidekick and allow the microphone and speech recognition. Status > Listening should say "Listening". Talk for half a minute, then say "Sidekick, save that". You should hear "Saved."; the Brain tab shows a note with your words and their times. Status > Listening shows the words held and, after a wake-word command, the wake word answer time (target 1.6 s). Say "Sidekick, pause": the lens shows Paused and Status says "Paused until you resume"; tap the lens to resume.
2. **Pocket mode.** Turn on pocket mode, lock the phone, wait a minute, say "Sidekick, what time is it". Then unlock and check Status > Listening > Wake word answer.
3. **Speed and keys photo.** Ask "where are my keys" after an earlier "I left my keys on the desk" with a photo: the reply shows the photo and a "Show on Glance" button. Close the deck on Glance and use "Show ... again". Status > Speed lists your last commands with Photo, Upload, PC and Sound times.
4. **Warnings and hand skeleton.** Settings > Developer > Mock glasses: tap Low battery, then Too hot: each is said once and shows on Home. Settings > Controls > Try it: start the camera test and hold up a hand: dots and lines follow your fingers.
5. **Glasses check on mock glasses.** With Photo from = Mock glasses, Status > Run the glasses check. Steps 1 to 4 should pass and the rest say Skipped (their switches are off) or Failed for the microphone and speaker (no glasses). Then on the PC: `.venv\Scripts\python -m sidekick logs --check` prints the same table. Status also shows the days left on the signature.

Tell me what failed, if anything.

## Dec 25 with the glasses

- Update the Meta AI app (V302 or newer) and the glasses firmware (V130 or newer), then **restart the glasses**: photos can fail until then.
- Developer Center: the Round A.2 steps in the checklist below (Voice Invocation, Inputs, Motion and the app name are already done). Make a new version, wait until it says Ready, and assign it to Beta.
- **Hey Meta first, in Developer Mode:** with the ordinary build, run the glasses check; its last step asks you to say "Hey Meta, start Sidekick". If it fails with "No LaunchApp in 30 s", switch to the release-channel variant (`docs/SIDELOAD.md` step 5), connect it through the Beta channel and run the check again. Then switch back.
- Settings > Controls: turn on "Capture button and touchpad" and "Nod and head shake", pick Photo from = Glasses, then Status > Run the glasses check and follow what it says. `sidekick logs --check` on the PC keeps the result.
- Then try "High-quality photos" on, and take a receipt photo: Status > Glasses > Last glasses photo says "high-quality" if Camera.photo works over Bluetooth Classic.
- An iPhone 17 on iOS 26 may connect hands-free with no audio (known issue); an iPhone 16 should be fine.

## Code review fixes: phone test (2026-12-16)

```powershell
gh run download 49831579231 --name Sidekick-unsigned-ipa --dir builds
```

Sideload it over the old one, and restart `sidekick serve` on the PC first (the backend changed).

1. Say or type "what's the forecast for tomorrow": it answers for where you are, not "I couldn't find a place called tomorrow". The first time, iOS asks for location; take your time answering.
2. Type "remind me to bring an umbrella": it is saved as a reminder, with no location prompt and no forecast.
3. Brain: log two receipts with photos, then "Forget this" on one: only that one goes, and its reply is gone from Home too.
4. Brain > Reminders: tick one: "Done ... Undo" shows for a few seconds, then goes.
5. Glance: tap an example, then Done: the Now card is fresh (spend and reminders), and nothing buzzes on Done.

## Brain and Glance polish, and stage 3: phone test (2026-12-16)

```powershell
gh run download 49749778339 --name Sidekick-unsigned-ipa --dir builds
```

Sideload it over the old one, with `sidekick serve` running on the PC (restart it first: the backend changed).

1. Home screen of the phone: the new icon. Open the app from cold: the lens assembles, then the app is there. Open it again and tap during the animation: it skips.
2. Brain: only saved things, named for what they are, with photo thumbnails on receipts. Tap "All activity": the failed and empty ones appear, greyed. The week strip shows dots on empty days. The "You might have missed" card is at the top either way.
3. Tap a receipt you can spare, then "Forget this" and "Forget": the sheet closes and the row is gone. Check the dashboard on the PC: it is gone there too.
4. Glance: the page is dark blue, the card black. Watch the Now card for a minute: the time changes. The day bar is labelled and the current hour stands out. The chips start at "my last receipt".
5. Status: the ring. Then Settings > Silent controls: tap "Hand signs", "Start the camera test", hold an open palm: the ring fills, turns green, and the line under it says what the sign would do. Change "Idle" for one sign in its menu, and switch one input off and on.

## Polish, live answers and stage 2: phone test (2026-12-16)

```powershell
gh run download 49740406362 --name Sidekick-unsigned-ipa --dir builds
```

Sideload it over the old one, with `sidekick serve` running on the PC.

1. Look at each tab against your screenshots: one chip above the lens, chips above the command bar, no grey slab, Ready glowing faintly, Status in plain words with a folded "Details", one "Settings" title, Silent controls in three groups. Scroll each tab to the end: nothing should show through the tab bar.
2. Ask "what's the weather tomorrow". iOS asks for location once: allow it. You should hear a forecast and see "Open-Meteo (free)" and $0.0000 on the card. Then "what time is it in Tokyo".
3. Ask "what's in the news today". The spoken reply names its source; the card has links you can tap, a cost of about 2 cents and "Web search". Then ask for a share price: the reply ends with "Information only, not trade advice."
4. Stop `sidekick serve`. Ask for the weather again (it still answers, from the phone) and for the news (it says it needs the PC). Start the backend again.
5. Log a receipt, then open Brain: it is under "Today". Search for the shop's name. On Reminders, type one in "Remind me about...", tick it, tap "Undo". Then say "show me my reminders": the Glance tab opens with a card; "Done" takes you back. Open Glance by hand: the "now" card.

## Redesign stage 1: phone test (2026-12-16)

```powershell
gh run download 49729443064 --name Sidekick-unsigned-ipa --dir builds
```

Sideload it over the old one, with `sidekick serve` running on the PC.

1. Open the app. The screen is dark with a round lens; under it "Ready". Hold "Hold to talk" and speak: the lens turns aqua, its ticks move with your voice, and your words appear under "Listening". Let go: violet "On it", then green "Speaking", and the reply appears as a card with cost and seconds. You should feel a tap at press, release and reply.
2. While it is speaking, tap the lens: the speech stops. Tap the pause button at the top right: amber "Paused" and the big button reads "Resume listening". Tap the lens or the button to resume.
3. Stop `sidekick serve`, send a command: grey "Offline", a banner "1 waiting to send" with "Try now". Start the backend again and tap "Try now".
4. Status tab: the month's spend with its bar, four tiles, and the signature's days. Settings tab: four groups; Developer > Visual effects > "Still" should freeze the lens, and "Automatic" brings it back. Turn on Low Power Mode and check the lens gets calmer.
5. Camera on (switch in Settings > Silent controls): start it with the chip, show an open palm. You should now hear the falling two-note sound, and the red "Camera on" card above the lens should go. Try the timeout and the chip too.

## One build to sideload: combined phone test (2026-12-15, evening)

Get the build (PowerShell, repo root). Delete the old files first so the new ones are not mixed with them:

```powershell
Remove-Item builds\*.ipa -ErrorAction SilentlyContinue
gh run download 49717590521 --name Sidekick-unsigned-ipa --dir builds
```

Sideload **`builds\Sidekick-unsigned.ipa`** with Sideloadly, bundle ID exactly `com.collan.sidekick`. (`Sidekick-entitled.ipa` in the same folder is the Wi-Fi variant, only of use with a paid Apple team; `Sidekick-with-widget.ipa` is only for the Lock Screen trial.)

On the PC, before starting: add `SIDEKICK_TRANSLATOR=1` and `SIDEKICK_COST_ROUTING=1` to `.env` if you want to try those two, then run `.venv\Scripts\python -m sidekick serve` and, in a second window, `tailscale serve --bg 8787`. On the phone, open Settings > New features and turn on **Quick-mode chips**, **Read QR codes and barcodes**, **Phone actions** and **Interrupt**. The whole test costs about two cents.

1. **Sample receipt on mock glasses, and the new voice.** Photo from: Mock glasses. Type `log this receipt`, Send. Expect the sample receipt as the photo, the reply spoken in the Kokoro voice, and under the cost a small line saying which model answered.
2. **Spoken words on the dashboard.** Hold the talk button, say "what is the tallest mountain", let go. On the PC open http://127.0.0.1:8787, sign in: the timeline row shows your words and its route.
3. **Latency timings.** Hold the button, say "what is this", let go. Expect the answer to start within about 2 seconds. On the dashboard open **Speed**: the row for that command shows each stage in milliseconds.
4. **Controls editor.** Settings > Controls: turn on "Capture button and touchpad", change what Double press does, and under the inputs to try on mock glasses tap it. Expect the new action. On the dashboard's Controls page the same change shows.
5. **Quick-mode chips.** On the main screen tap the **Log receipt** chip: expect "Already logged". Tap **What is this**. In Settings > New features > Edit the chips, rename one and add one; both show on the main screen.
6. **QR reading.** Settings > Mock glasses: turn on "See through the phone's camera". Point the phone at any QR code (a product box will do), type `scan this code`, Send. Expect "A link to (site). I haven't opened it." spoken, the full link on screen, the route "On the phone", no cost, and nothing opened.
7. **Interrupt.** Type `tell me about the history of the bicycle`, Send. While it is talking tap **Stop and listen**: speech stops at once, the listening tick plays, and what you say next is sent.
8. **A phone action.** Type `set a timer for 1 minute`, Send. Allow notifications. Expect "Timer set for 1 minute." with route "On the phone", and a notification a minute later. Then type `call 555 0100`: expect a "Waiting for your tap" row and no call until you tap it (tap Cancel).
9. **Offline queue (still open from Phase 2).** Stop `serve` on the PC. Type `log this receipt`, Send: it says it can't reach the backend and shows "1 waiting to send". Start `serve` again: within 30 seconds it goes through.
10. **Camera on.** Settings > Controls: turn on "Camera on (for hand signs)". Set Photo from to **Phone camera**. On the main screen tap the **Camera on** chip: expect a rising two-note sound and a red "Camera on for hand signs" row counting down from 30. Hold a thumbs up in front of the phone's back camera for a second: expect its sound, "speech volume" going up in Settings > Controls, and the countdown starting again. Show an open palm: a falling two-note sound and the row goes. Tap the chip again and wait 30 seconds without a sign: it turns itself off. Then type `camera on` and `camera off`. With **Mock glasses** as the source the chip also works, but there is no hand in the mock's video to read.
11. **Pocket mode, phone only (no glasses needed).** Settings > Controls: turn on "Pocket mode (phone locked)" and allow the microphone and speech recognition. The row under it should say **Listening**. Say "Sidekick, what is the tallest mountain": expect a tone after "Sidekick" and a spoken answer. Lock the phone, wait two minutes, say it again. Unlock and open the Status tab: "Finished while locked" should be 1 or more. Leave it locked and unplugged for twenty minutes if you can; "Phone battery use" then shows a figure. Turn the switch off afterwards if you do not want the microphone on.
12. **Optional, if you turned them on.** Translator: type `how do you say thank you in Spanish`. Offline copy: turn on "Offline copy on this phone", run `remember my keys are in the blue bowl`, wait for the note under the switch to say "Updated", stop `serve`, ask `where are my keys`: the answer comes from the phone and says so.

Tell me which steps failed and what the screen said. `.venv\Scripts\python -m sidekick logs --follow` on the PC shows what the app did.

**The five real photos for the accuracy check.** Put them in `data\eval_photos\` (the folder is gitignored and never leaves the PC), named `fridge.jpg`, `shelf.jpg`, `keys.jpg`, `plant.jpg` and `pet.jpg`. Then run `.venv\Scripts\python -m sidekick eval photos`. It sends each through the real model and prints what came back for you to judge; a few cents in total.

## Review fixes manual test (PC only, about five minutes, free)

1. Start the backend: `.venv\Scripts\python -m sidekick serve`. In a second PowerShell window, from the repo root:
   `.venv\Scripts\python -m sidekick say "my rule for today is two trades and stop after one loss"` then
   `.venv\Scripts\python -m sidekick say "my result today: three trades"` then
   `.venv\Scripts\python -m sidekick say "what are my rules"`.
   Expect "Plan saved.", "Result saved." and your rule read back. That these work while `serve` is running is the lock fix.
2. `.venv\Scripts\python -m sidekick say "how much did I spend this month"` and `... "what can I still return"`. Expect totals from your logged receipts (or "No receipts logged this month"), and the cost line to show nothing spent.
3. `.venv\Scripts\python -m sidekick say "forget that"`. Expect it to name what it deleted by kind and time ("the spending question from 3:05 PM"), not a memory frame. Then `... say "forget everything"`: expect a request to confirm. Say anything else (`... say "what are my rules"`) and expect nothing to have been deleted.
4. Open http://127.0.0.1:8787 in a browser. Sign in, open Usage: expect "of a $1.50 daily limit". Open Controls: expect no "Hand over the lens", no "Single tap", no gesture-window setting, and four swipes tagged "may not reach Sidekick". Sign out, press the browser's Back button, reload: expect the sign-in page.
5. Download receipts as CSV from the Receipts page and open it in Excel: no cell should run as a formula.

The phone parts (face blur, pause, backgrounding, the entitlement trial) are under "Waiting on Collan".

## Latency manual test

Needs the new build (see "Current state" for the run number) and the server restarted (`.venv\Scripts\python -m sidekick serve`).

1. On the PC, open the dashboard and click **Speed**. It says there are no timed commands yet.
2. On the phone, set **Photo from** to **Mock glasses**. Hold the talk button, say "what is this", let go. Expect a tick on press, a tick on release, and the answer starting within about 2 seconds, one sentence after another.
3. Hold the button and say "how many calories are in a banana". Expect an answer with no photo in the history row.
4. Type `log this receipt` and tap **Send**. Expect one tick, then the usual receipt reply.
5. Optional, needs the "Capture button and touchpad" switch on in Settings > Controls: under the list of inputs to try on mock glasses, tap **Touchpad: Double tap**. Expect the whole last reply again, every sentence.
6. Refresh **Speed** on the PC. Each command has a row; tell me the numbers in the "first audio" column. That is the time from press to first sound.

## Combined manual test (2026-12-15)

Steps 1 to 4 are on the PC and cost nothing. Step 5 is on the iPhone and costs about a cent.

1. Update and check. From the repo root in PowerShell:
   `.venv\Scripts\python -m pip install -e "backend[dev,voice]"` then `.venv\Scripts\python -m pytest backend`. Expect "146 passed".
2. Free commands. Run each and read the reply:
   - `.venv\Scripts\python -m sidekick say "add eggs and oat milk to my shopping list"`
   - `.venv\Scripts\python -m sidekick say "remember my passport is in the top drawer"`
   - `.venv\Scripts\python -m sidekick say "where is my passport"`: "Passport: in the top drawer, saved today at ..."
   - `.venv\Scripts\python -m sidekick say "remind me to call mom tomorrow"`
   - `.venv\Scripts\python -m sidekick say "save that" --heard "The inspection is on the 22nd."`: "Saved."
   - `.venv\Scripts\python -m sidekick say "what did I miss"`: "1 thing: Call mom."
   Every one should show `Cost: $0.0000`.
3. Dashboard. Start the backend with `.venv\Scripts\python -m sidekick serve` (it should print "Reply audio: Kokoro, default voice af_heart"). Open http://127.0.0.1:8787/ and sign in with the token from `.env`. Check: the timeline shows step 2's commands and the search box finds "passport"; Receipts has your earlier receipts and **Download as CSV** opens in Excel; Inventory shows the shopping list and the passport; Reminders shows "Call mom" and its **Done** button removes it; Usage shows this month's spend.
4. Forget. On the timeline, press **Forget** on the passport row and confirm. Then run `.venv\Scripts\python -m sidekick say "where is my passport"` in a second window: "I don't have a spot saved for passport."
5. iPhone. Download the new build with `gh run download 49484653038 --name Sidekick-unsigned-ipa --dir builds` (delete the old `builds\Sidekick-unsigned.ipa` first) and sideload it. With `serve` and `tailscale serve --bg 8787` running:
   - **Photo from: Mock glasses**, type `log this receipt`, Send. The photo shown should be the sample receipt, not your desk, and the reply should be spoken in the new voice.
   - Hold **Hold to talk**, say "what is the tallest mountain", let go. Then check the dashboard timeline: the row shows your words.
   - Settings > Voice: pick another voice, tap **Play a sample**.
   - Type `add milk to my shopping list` and Send, then `show me my shopping list`.
   - Still to do from Phase 2: stop `serve`, send a command (it queues), restart `serve`, and it goes through within 30 seconds.

Optional, about a cent each: `.venv\Scripts\python -m sidekick eval router` and `.venv\Scripts\python -m sidekick eval brain`.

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

## Ideas

From the outside review, in my words, for you to pick from. Two are built (`spend` and `rules`); none of the others is started.

1. **Board to study cards.** Photograph a whiteboard or slide; get question-and-answer cards to review later.
2. **Career-fair follow-up.** Photograph a business card or name badge you were handed and say a sentence about the conversation; get a follow-up draft the next morning. (Needs care: a badge is someone's name.)
3. **Truck build log.** A running log of parts, part numbers, torque values and what was done when, from photos and one-line notes.
4. **Syllabus to calendar.** Photograph a syllabus; get the due dates as calendar entries to approve.
5. **Morning brief.** One spoken summary when you put the glasses on: what is due, what is running low, what the review found.
6. **Shift helper.** For a work shift: a checklist you tick off by voice, and quick lookups of things you photographed earlier.
7. **Mental-math sprints.** Timed arithmetic drills by voice, with your times tracked. Fits the games mode.
8. **Teach-back.** You explain a topic aloud; Sidekick asks the follow-up questions a tutor would and notes what you could not answer.
9. **Page summariser.** Photograph a page; hear three sentences and keep the full text searchable.
10. **Event calendar card.** Photograph a flyer; get the event as a calendar entry to approve.
11. **Fuel log.** Photograph the pump and the odometer; track cost per mile.
12. **"What left my phone" card.** A page listing exactly what was uploaded today: how many photos, how many words, to where.
13. **Local webhooks.** Let a mode trigger something on your own network, such as a light or a script on the PC.

## Known issues and risks

- **XCTest sometimes waits up to 60 s for its own idle notice in the simulator UI tests.** Decided by Collan on 2026-12-18: not chased further this round; it is XCTest's idle notification, not the app, and a phone is not affected. What the idle probe showed (run 50339336003, the Brain test, 60 s after the tap on Send): the app's main run loop was asleep for that minute apart from two stretches of 3 s, every spinner was a still mark and the lens was pinned still, so neither the run loop, nor a spinner, nor the lens held it. The other 17 UI tests of that run and the 20 glasses-check runs of the fourth 5x run had no wait over 8 s. The wait costs time, not a result, unless it pushes a test's own time limit; CI's single rerun of a failed test stays as the safety net, and the idle probe (`idle_probe/not_idle` in the app log under `--ui-testing`) stays on so the next such wait has its data. Fixed pieces that were the app's: a spinner held XCTest up to 30 s (`Spinner`), and the lens at full rate went with 18-s waits (`-effects.pin still`).
- **Silent controls have only been run on a simulator.** The capture-button path is proven end to end with mock glasses. Hand signs, head gestures, the put-on brief, the Action Button and haptics compile and their logic is unit tested, but none has been seen working on a phone or on glasses.
- **Hand-sign rules are simple geometry and will misfire.** One finger up against pointing is the weak spot: from the glasses' point of view a finger pointing at something often also points up. Pointing is decided by direction and by how short the finger looks. Expect to tune this after "Try it".
- **"Save that" has no words to save yet on the phone.** The 2-minute buffer and the on-device transcript are still to build; they need the phone. No audio will ever be stored.
- **Hand signs outside camera on are still rare.** During an ordinary photo the camera is on for a second or two; camera on (a flag) is the way to use signs on purpose. Reading signs in camera on is tested on mock glasses only as far as starting, staying on through a photo and stopping; no real hand has been in front of a real pair of glasses.
- **Photo to memory uses the stream's photo**, not the standalone high-quality capture, which arrives with Phase 3.
- **Silent mode's two buzzes mean "error or nothing saved".** A reply has no general yes/no flag, so a spoken "no" answer still gets one buzz.
- **Earcons may be silent when the phone's ring switch is off**, until Sidekick has spoken once in that session.
- **The app does not use most of the new backend features yet.** It speaks and shows every reply, but it does not draw glance cards, show the photo for "where are my keys?", read barcodes, or listen in the background. See Next, item 3.
- **The new vision modes are untested against a real model.** Inventory, find, plant, pet, compare and games were checked with FakeClaude only, to stay inside the $1 limit and because there are no real photos to check against. Expect prompt tuning once real photos go through.
- **The nightly review only runs while `serve` is running.** It is queued the first time the backend is up after 3 AM and collected when the batch finishes, usually within the hour. `brain now` runs one at once at full price (about a cent). The nightly run costs about half a cent a night, inside the $15 monthly guard.
- **Kokoro reply audio is not exercised in CI.** CI uses a silent stand-in; the real voice was checked on the PC only (0.3 s for "On it", 1 s for a receipt reply). Playback on the iPhone is in the manual test.
- **A price check cannot read a barcode yet.** The backend accepts one; the app does not send one.
- **Dashboard sign-in lasts 30 days** in that browser, or until the backend restarts or you sign out. The cookie holds a random session ID, not the token.
- **Free signing cannot carry the Hotspot entitlement** that Meta's guide requires for camera streaming (Apple's capability table, read 2026-12-15). Whether a photo from real glasses works without it is unknown. See "Decisions for you".
- **Face blur is not a guarantee.** It misses faces a few pixels across, faces mostly hidden on a person the people pass also missed, and strong motion blur. It does nothing about name badges, tattoos, number plates or voices.
- **Swipes may never reach Sidekick.** On Ray-Ban Meta they also change the glasses' volume. Nothing important is bound to them by default.
- **The app's behaviour in the background is unmeasured.** It asks iOS for the right background modes and logs what happens, but how long iOS keeps it alive in a locked pocket is the first thing to test on Dec 25.
- **Experimental features may need more than Developer Mode.** Voice Invocations needs a project version on the Beta channel, which needs a verified organization. Whether Speech, Inputs and Camera Capture work in Developer Mode alone is not stated in the docs. A release-channel build also uses attestation (bundle ID + Team ID), untested with a free personal team.
- **Public artifacts.** CI artifacts in a public repo can be downloaded by any signed-in GitHub user. Once `META_APP_ID` and `CLIENT_TOKEN` are set as secrets they are written into the app's `Info.plist` inside that artifact. They are app identifiers that ship inside every DAT app, not server secrets, but treat this as a known exposure. Developer Mode builds leave them empty.
- **Sound comes from the phone speaker in Phase 2.** Routing speech to the glasses is Phase 3 audio work.
- **The phone camera source opens Apple's camera screen** and needs a tap on the shutter. A hands-free phone capture was not built, since glasses are the hands-free path.
- **The queue only retries while the app is open.** iOS does not let a sideloaded app upload freely in the background.
- **Battery and thermal warnings are not shown yet.** They come from real hardware (Phase 3); the status row says so.
- **Meta's own sample still has 3 failing simulator tests** (photo and video capture). Sidekick's mock photo capture passes in the same CI setup, so this no longer blocks anything and the sample job was removed.
- **Receipt accuracy is proven on drawn receipts only.** The 10 fixtures are clean renderings with mild tilt, blur, dimming and noise. Real thermal paper, creases and glasses photos are harder; Phase 1 manual test step 5 and Phase 3 are the real check.
- **Photos given to `ingest` are not face-blurred.** Blurring is the phone app's job (Apple Vision, Phase 2). Feed the CLI receipts, not photos of people.
- **Short system prompts are not cached.** Claude caches prefixes of 512 tokens or more; the router and ask prompts are shorter, so they are sent at full price (a fraction of a cent). The cache marker is in place for when prompts grow.
- **Failed commands keep their photo** until the 30-day retention pass removes it, or until "forget that".
- The DAT 1.1.x row of Meta's Version Dependencies page did not come back from doc search; read it on the site before Phase 3.
- `gh` and `tailscale` are installed but were not on PATH in the Phase 0 session. A new PowerShell window fixes this.
- The MockDevice MCP can't be used here: it needs a simulator on the same machine.
- PRIVATE.md still lacks the iPhone model.

## Decisions

- 2026-12-18, "next time" triggers and the MCP server. Collan's: place triggers ask for Always location when first switched on; the found places stay on the phone and the PC gets only the trigger. Mine: "next time I see Jake" is a person (one capitalised word with no article), "next time I see a pharmacy" a thing; a person trigger never goes to the phone. A trigger fires once and the reminder then stays open until ticked, so it is not lost if the moment was missed. A circle set while already standing in it waits for the next visit (two minutes' grace), since "next time" said at Costco means the next visit. Up to three places a trigger, nearest first, within 30 km; when the phone leaves an 8 km circle around its last search it searches again. The place search goes to Apple Maps (the name and the area), like the weather's city lookup goes to Apple; nothing goes to the PC. A fired trigger is said at once and not held for a quiet moment: "you're at Costco" is no use later. "I'm with Jake" also names open promises to Jake. The "fired" call has no body, so the PC cannot be told a place even by mistake. The MCP server's `where_is` answers only from what was saved on purpose, not from passive memory frames (the reviewer's point: a desktop model could otherwise ask where the wearer was). An unknown tool is an `isError` result, not a protocol error, which both clients show as text. "Next time I'm home" is an ordinary reminder: no map knows where home is, and asking the wearer to mark it would be a new feature. "I'm with Jake" said while the PC is off is answered when it is back (the mode is kept like any reminder command), which may be too late to be useful; open to change after the phone test. Known gap: "next time I see Costco" is read as a person (one capitalised word).
- 2026-12-18, Round B, part 2, quiet moments, spaced review and the "What left my phone" card. Mine: "keep that" already saves the last two minutes and "quiz me" already starts the quiz game, so review uses "keep this" and "review me" rather than change what two working commands do; say so if you would rather "keep that" also marked the note it saves. A quiz is due on a day, not at a minute, and "review me" neither obeys nor uses up the three-a-day limit, because it was asked for. "Keep this" marks only something saved in the last hour, and "missed it", "got it" and "drop that one" act only within 15 minutes of a quiz: these are everyday words, and outside those windows they must not reset or retire a quiz or pay for a model call (the reviewer's catch: "I forgot it" weeks later reset a quiz at its fifth step). A spot ("remember that the gate code is 4412" is stored as a thing and its place) can be kept as well as a note. The quiz's card shows the answer at once, while the voice waits six seconds: the card is the record, the voice is the quiz. A quiz counts as asked once the question is in the speaker's queue; cutting it off before the answer still counts. Quiet is 20 seconds without heard words, the longest hold 20 minutes, stale after two hours: fixed numbers, not yet in Tuning, until a phone test says they are wrong. With the microphone off a nudge is said at once, since the phone then knows nothing about the room. Motion is left as a seam: nothing feeds it until DAT Motion works on the glasses. The ledger is kept in the app's settings store, unencrypted, because it holds only counts; it counts requests that carry something of yours and leaves out the app's own fetches (lists, settings, status), which carry the token and nothing else. Weather shows two requests per answer (the place, then the forecast), which is what happens. Opening Maps or the dialer hands data to another app on the phone and is not "left my phone".
- 2026-12-18, Round B, part 2 follow-ups. Mine: the time is said from kept pieces (hour, minute, AM/PM, weekday, month, date: 123 clips, about 4 MB per voice) rather than one clip per minute of the day (1,440 clips) or the phone voice; a seam between words is the price of the PC's voice with the PC off, and the sentence break after "PM." hides the biggest one. The near-misses of "think hard" count only at the start of a command, after an optional "Sidekick" (the recogniser mangles the opening word; "these things hard" mid-sentence is English; a filler before it, "um, thank hard", still goes to the fast model), while "think hard(er)" counts anywhere as before. A deferral from Apple's model is handed on like a decline, not spoken: with direct mode on, Claude answers; with it off, the wearer hears "I can't reach your PC", which says the same thing in fewer words. The ten-question check is a button, not an automatic run, so it costs nothing unasked and the phone test reads its result; its questions are fixed and in the repo, so the log line naming them carries no speech of the wearer's.
- 2026-12-18, Round B, part 2, story reminders. Mine: the user's words were "where and when the promise was made"; "when" is the capture's time, and "where" is the conversation itself, quoted, because the phone sends no location with a note and SPEC section 3 says location is never written down. Rather than start storing places, the story quotes the saved words (which is also what makes a reminder recognisable: "the one where I told Priya..."). When the "next time" triggers give notes a place the wearer named ("home", "the office"), that name can join the story. A finding of the nightly review tells the first capture it was raised from ("From what you saved ..."), since that is where the wearer can place it; the weekly promises line has no capture and no story. A reminder a mode set by itself (plant mode's watering day) says "Set ...", not "You asked", since the wearer asked about the plant, not for the reminder. The heads-up adds the story only to its first item, to keep it short.
- 2026-12-18, Round B, part 2, the commitment catcher. Mine: promises are rows in the `reminders` table (`source = 'promise'`, a `who` column), not a table of their own, so the Brain tab, the tick, "mark ... done", the offline copy, the nightly review's "already on the list" and "forget" all work on them with no new code on either side; the plan said a `promises` table, and a table would have meant a second list on the phone for the same kind of thing. The weekly review uses no model and no batch: kept and missed are counts the database already holds (closed in the last seven days; open and past due), so a Batch API call would have paid for nothing; it runs from housekeeping on Sunday from 6 PM local, catching up until Tuesday 6 PM if the PC was off (the reviewer's point; a first-ever run on a Monday says "(no promises this week)" to itself and nothing aloud), and is stored as a review finding, so the existing heads-up says it once. Kept and missed count my own promises only; something promised to me that is overdue is said as "Still owed to you", and what I did ("I paid Sam back") never closes it, since my words cannot speak for the other person. "I sent Jake the notes" is its own mode (`promise`), reached by a narrow phrase list (I sent/emailed/paid/returned/... ) only when the switch is on, never offered to the router; when no open promise matches, it says so rather than passing the statement on to the ask model, since a statement about having done something is not a question. Facts kept with "remember that ..." are read for promises along with "save that" notes (the user's "saved transcripts and notes"); spots and rules are not. The fake backend finds a canned promise only in a note containing "I'll", so the UI tests' notes stay "Saved.".
- 2026-12-18, Round B. Approved by Collan: the plan for part 1 (the five fixes) and part 2 (Brain 2.0), with my four defaults, and two changes: the deep tier says "Thinking hard, this takes a bit" right away and shows the answer's cost on its card; part 2 is built in the order offline brain, morning brief, deep tier, commitment catcher, then the rest. The defaults: part 2 starts as soon as part 1's build is green, without waiting for its phone test; the Brain MCP server is stdio-only with its token required in its environment; the deep tier's own daily cap is $0.75 and "think hard" is the only voice phrase that reaches it; `pocket/was_suspended` is a warning.
- 2026-12-18, Round B, part 2, the deep tier. Mine: "think hard" is a mode (`deep`), not a flag on the ask mode, so it has its own keyword rule, purpose (for the daily cap) and canned answer, and the router model is never offered it (`routable = False`): the only way in is the phrase, as approved. The opening sentence goes out through the stream only; the plain `/v1/command` reply has no opening, since it arrives with the answer. The stream's blank-line keep-alive is for every mode, not just deep: it costs nothing and any slow answer gains from it. The deep model's client has no retry (one try of up to 120 s), because a retry would double the dearest call; the ordinary tiers keep theirs. The deep row on the dashboard shows only when the switch is on or the month has a deep command, so the table is unchanged for everyone else. Fable is added to the server-side fallback list so a declined request is re-run on an earlier model in the same call, as the smart tier's are. The nightly review goes to the deep tier only when `SIDEKICK_DEEP` is on; its batch price makes it about the smart model's full price. The dearest-rate test (an unpriced model is costed at the dearest known price) now meets Fable's price. No phone switch: the PC's is the one that matters, and the phone has nothing to turn off.
- 2026-12-18, Round B, part 2, the morning brief. Mine: the brief is built on the PC (where the data is) and the phone decides when (the glasses' don event, the hour, once a day), so the PC has no clock rule to keep in step with the phone's; the window is 5 AM to noon, fixed (the Controls "brief" binding keeps its own hours rule for the "what did I miss" brief); the day is marked only on a reply, so a PC that was asleep is asked again at the next don, and a 404 from a PC whose switch is off is logged once per launch, not at every don; the spend line only from a dollar up, so a quiet month is not read out as "$0"; reminder texts are lowercased mid-sentence unless they start with an initialism; UI tests take the brief at any hour (`MorningBriefRule.anyHour` from `--ui-testing`), the hour rule has its own unit test.
- 2026-12-18, Round B, part 2, the offline brain. Mine:
  - The phone's Brain 2.0 switches are their own set (`BrainFlags`, keys `brain.*`), not more `ExtraFlags`: Settings > New features is the December list, and Brain 2.0 is its own screen that the morning brief and the deep tier's row join later.
  - The offline brain answers text questions only, after the phone's copy and before direct mode. A command with a photo never reaches it (the model on the phone has no eyes), nor does one a keyword rule gives to a saving mode. It needs the phone's copy of the PC's rules, as direct mode does; a phone that never got rules queues as before.
  - A question the model declines is handed on like a failure, with no spoken word: Apple's guardrails decline benign questions at times (health, medicines), and a spoken "won't answer" would have dropped a question Claude answers later. The reviewer's call; my first draft spoke a refusal.
  - As for the phone copy and direct mode, the offline answers also run when the PC is reachable but answered with an error the phone would retry (a 500, a bad token), not only when it can't be reached. The live answers tell those two cases apart; the brain does not need to, since the PC is not answering either way.
  - Foundation Models calls follow Apple's documented declarations exactly (the builder forms of the session and the prompt, `GenerationOptions(sampling:temperature:maximumResponseTokens:)`), since no compiler is at hand; the model's reply is capped at 160 tokens and then cut at a sentence end past 60 words.
  - No UI test for the offline brain (see Done).
- 2026-12-18, Round B, part 1. Mine:
  - The HTTP code is dropped from the "PC not reachable" text; the log line keeps the event, and the code was never useful on the card.
  - The PC-offline card shows when the PC can't be reached, or when commands wait and there is no error; a PC that answered with an error keeps the red banner and no card.
  - "Save that" with the PC off stays an error (`save_that_unsent`): it is the one loss the wearer can't get back, and worth counting.
  - The Recent row of a held command says what becomes of it, not why; the card says why.
  - `hold`, `showHeld` and `countHeld` stay in `AppModel.swift` (they touch the queue, Recent, the speaker and the error at once); their rules are in `Outbox` and `OfflineWords`.
  - `history` lost its `private(set)` so the trim in `AppModel+Memory.swift` can assign it; views still only read it.
  - The background's wait for the command in hand is tied to the stay it belongs to (`BackgroundTime.begin()` returns a run number): going back on screen and away again does not let the older wait end the newer time.
  - Memory: the trim runs on leaving the screen and on iOS's warning, not on a timer; the listener and the glasses session are never trimmed (pocket mode needs them). The catch-up wait's three numbers are the existing `hold_*` tuning, so a change needs no build.
- 2026-12-18, Round A.3, at the end. Collan: stop chasing the XCTest idle stall this round (it is XCTest's own idle notification, the phone is not affected); it is logged under Known issues with what the probe showed, the single rerun stays as the safety net, the idle probe stays on, and there are no more 5x runs this round.
- 2026-12-18, Round A.3. Approved by Collan: the plan, with a command that expires still shown in Recent as "not sent", with a Send button; and my three defaults:
  - A command the phone can't sort counts as needing a live answer. Changed the same day by Collan: a command with a photo is always kept, whatever it says.
  - CI keeps each build's symbol files; no tool to read them this round.
  - The 5x run is started by hand only.
- 2026-12-18, Round A.3. Mine:
  - **Kept or live.** Kept: note, receipt, find, brain, spend, inventory, pet, plant, rules, forget. Live: ask, games, live, compare, glance, translate. The PC's rules carry this; a phone that has rules from an older PC uses the same list built in. A phone that never got any rules keeps everything.
  - The kind is decided once, when the command is first sent, and stored with it. Queue entries from an older build have none and are kept.
  - The phone says "I can't reach your PC." at once and nothing when the minute is up. A tap on Send that fails says it again.
  - A not-sent command stays on the phone for 24 hours for the Send button, then it and its photo are deleted.
  - 502, 503 and 504 count as "PC not reachable" (Tailscale answers 502 when the PC is on but Sidekick isn't running).
  - No UI test for the minute running out or the Send button: it would wait over a minute. Unit tests cover the rules with a clock they set.
  - App health: crashes and hangs are counted by when they happened, not when the report arrived. Errors are ERROR lines in the app's log after repeats are merged, at most 500 kept. iOS ending the app for memory or a watchdog is not a crash report; it shows only in the daily `health/exits` line. CPU and disk-write reports are ignored.
  - App health reports wait in UserDefaults (at most 40) until the PC has taken them. "Forget today" does not remove them; they hold nothing of yours.
  - Contract fixtures: times, milliseconds and costs are replaced with fixed values so the files only change when a field does. A null in a fixture is not checked against the fields the app ignores.
  - UI tests crash the app on purpose if face blur runs on the main thread.
  - The three counts are taken with `grep -c` over `ios/Sidekick`, so a count also moves when a line with it moves between files.
  - The glasses check's app side (its waits for an input, the speaker and the controls, and the Hey Meta, say and mock-button helpers) moved out of `AppModel.swift` into `CheckWaits.swift` and `AppModel+GlassesCheck.swift`; the UI-test setup into `UITestMode.swift`. Four `AppModel` members lost `private` for it (`speaker`, `options`, `silent`, `buzz`).
- 2026-12-17, Round A.2. Approved by Collan:
  - My three defaults:
    - The full UI test set runs on every push, split three ways.
    - Tuning overrides live in `data/tuning.json`.
    - The release variant is built only when started by hand.
  - His changes:
    - The phone keeps the last tuning it got, and uses built-in values only if it never got any.
    - The release artifact is kept for one day, and the client token was confirmed as the kind that ships inside apps (DAT_NOTES section 16).
    - Voice Invocation, Inputs, Motion and the app name were already done in the Developer Center.
- 2026-12-17, Round A.2, my choices:
  - The unit tests run first in the second UI group (`unit+ui-2`) instead of on a runner of their own. Right after the simulator boots, the first mock stream can miss DAT's start limit of about 5 s, and GlassesUITests streams in its very first test; the unit tests give the simulator about 3 minutes first, as the single job did before. That helped in some runs and not in others (runs 50238764571 and 50248447495 still timed out), so the order is kept mainly because it saves one runner's setup.
  - Only the precompiled modules are cached, not the whole DerivedData: a fresh checkout dates every file anew, so cached object files would be rebuilt anyway.
  - A bad value in `data/tuning.json` throws out the whole file (defaults, with a warning on the PC). The phone also refuses an out-of-range value on its own, keeping its built-in value for that one number.
  - The tuning reaches the phone with the controls refresh (every 30 s), so a server restart is applied within half a minute. The values are stored on the phone only when they change.
  - `earcon_gain` multiplies the earcon level. A player can't go above full volume, so values above 1 only matter when the speech volume is below full.
  - The Pages site serves the whole `docs/` folder, which is already public in the repo. `.nojekyll` makes Pages serve the files as they are.
  - The app first gives DAT the HTTPS address rebuilt from the redirect, then the `sidekick://` form if DAT refuses it (answers false or throws).
  - The Hey Meta step starts the voice invocation stream for its 30 seconds even with pocket mode off, without asking first. You start the check yourself, and the stream stops after the step. With every switch off, nothing else starts it.
  - Besides `app.py`, the iOS workflow also runs for changes to `__main__.py` (CI starts `serve --fake` and reads `logs`), `config.py` and `pipeline.py` (the reply fields the phone reads). Changes to modes and the database don't start it.
  - The redirect sends the callback's address through GitHub's servers (Pages access logs); only a real universal link, which free signing can't have, would avoid that.
  - The Hey Meta step is last, waits 30 seconds, and passes only when sendSuccess reports the answer delivered. During the check, a Hey Meta does not start a pocket-mode command.
  - The mock buttons show only with mock glasses, only on the step that is running, and not while a Turn on / Skip question is up.
  - The ordinary build no longer receives `APPLE_TEAM_ID`. Developer Mode doesn't check it, and only the release variant needs it.
  - Face blur and code reading run on a background thread. They ran on the main thread, and in CI one photo command kept the app's main thread busy for over 30 seconds, so the test couldn't read the screen (run 50248447495). On a phone, where Vision uses the Neural Engine, the screen would stall more briefly while a photo was checked for faces.
  - A stream that times out while starting gets the same single restart as one the glasses stop. In CI it didn't help (run 50227569584: the restart's start timed out too, on a freshly booted simulator), but on the glasses a slow start can be a one-off, and it costs one try at most. When both tries fail this way, the wearer hears "The glasses camera didn't start" and the reason, not that the glasses stopped it.
  - xcodebuild's own retry (`-retry-tests-on-failure`) never ran a failed test again. Each failure in these async UI tests restarted the test runner, and the restart dropped the retry. Apple calls this a known issue in Xcode 26 (108565878). Its workaround, `continueAfterFailure = true`, didn't stop the restart on Xcode 26.4 (run 50244104273). So CI now runs a group's failed tests once more by themselves when the group is done, and the job fails only if one fails again. A test that passes the second time is named in a warning on the run. These fail the job at once: a test that ran past its time allowance (a hang), a failure the log doesn't name, and more than three failures in one group, which a slow runner doesn't explain. The UI tests keep `continueAfterFailure = true`, so a failed test runs to its end and shows its later errors too. After a failed tap XCTest sends no more taps, so those later errors are mostly consequences: the first one in a log is the one to read. The tests also avoid the races seen:
    - The time allowance is now 7 minutes (10 at most). It sits above any single wait in a test (the longest is 180 s) and only catches a hang. The two glasses check tests stop at the first step that doesn't come or doesn't finish, instead of waiting out every later step.
    - Camera on stops by itself once 30 seconds have passed since it started or since the last hand sign, as soon as no command is running. On a slow runner the camera test tapped Off 72 seconds after camera on started, just after it had stopped (run 50244104273). So CI sets the backend's camera-on time to its longest, 120 seconds.
    - In UI tests the glasses check waits 120 seconds for an answer to its question, not 20. On a slow runner XCTest took 24 seconds to come back from one tap, and by then the check had skipped its next question by itself (run 50248447495).
  - Not avoided, only absorbed by CI's re-run: the first camera stream on a freshly booted simulator often times out twice, so the Glasses group's first test often passes only on its second try.
    - A tab tap was lost once on a slow runner, and the test read the Home screen instead of Status (run 50238764571). The tests open tabs with a helper that taps until the tab is the chosen one.
    - The Glasses tests stop waiting as soon as their command shows Failed.
    - The switches test no longer taps Nod. The step learns for four seconds, less than a tap took on a slow runner (the button went away mid-tap, the test's first failure), and it never learned the mock nod in any run. The other mock buttons are tapped by their place on screen, which records no failure if the button has just gone.
    - A failed test run uploads, with its logs, a screenshot of the screen at the end of each failed test, and the full text of any failure whose message was long.
  - CI installs the backend in the background while the build products download: installing took up to two minutes on the Mac runners. It uses uv, which is quicker than pip. The test runners may take 45 minutes instead of 30, in case xcodebuild does run a failed test again.
- 2026-12-17, Round A.1, my choices:
  - Fragments are dropped without a sound; a held talk button that caught only a fragment shows "too short to send".
  - "Help", "again", "camera on/off", "keep that" and "forget today" count as short commands too.
  - The PC lets a fragment through when it comes with a photo, while a game or translate session is on, or when it matches a keyword or quick-question rule.
  - The PC drops fragments only from spoken commands (the phone sends `heard`); typed text and `sidekick say` always run. The phone also lets through anything that matches the PC's keyword rules ("weather", "read this", "quiz me").
  - Mid-game, a turn that also matches another mode's keyword stays in the game when it is three words or fewer, starts like an answer ("is it…", "I think…"), or is a yes/no question in 20 questions or I spy.
  - "Where is" phrasing never saves people, events or times ("my mom is in the kitchen", "my flight is in an hour"), and "I set…" is not a place verb.
  - While the glasses check runs, glasses inputs it isn't waiting for are ignored.
  - Review notes not changed: a switch you turn on in Settings during the check is still turned off at its end; Status's "pick" time includes reading the photo; a wake word followed by a dropped fragment gets no closing sound.
  - Typing another mode's command mid-game ends the game (it used to keep running underneath).
  - "Will", "did" and "where" questions still go through the routing call; only plain what/who/when/why/how/is/are/can/does questions of up to 15 words with no personal, visual or "now" words skip it.
  - Phone-made answers wait at most 0.8 s for the PC's voice.
  - Soft is the default sound set. The old earcon code in SilentControls.swift is no longer played; it stays until a cleanup.
  - Microphone retries: 1, 5, 15, then every 30 s, with no limit while listening is wanted.
  - Log lines are grouped on the phone when level, source, event and message all match within 60 s.
  - The glasses check waits 20 s for Turn on or Skip, then skips the step.
- 2026-12-17, Round A, my choices:
  - Listening is on by default and stops only on "pause" or its switch (Settings > Controls > Listening). Outside pocket mode it runs only while Sidekick is on screen.
  - Listening mixes with other audio, so music keeps playing; pocket mode keeps its own route as before.
  - SpeechAnalyzer is used when its English model is installed; until then (and on request in Settings) the older recogniser. The model downloads in the background.
  - What was heard is never written to disk, so a "save that" is not kept in the offline queue: with the PC off it says it wasn't saved, and the text stays on the phone for two minutes to try again. "Forget today" also clears what was heard.
  - Speaker labels and sound tags are not added: SpeechAnalyzer does not tell speakers apart, and the backend accepts lines without them.
  - The wake-word answer time counts from the last word heard to the first sound of the reply.
  - High-quality photos stay off until the Dec 25 test proves Camera.photo over Bluetooth Classic.
  - Wi-Fi Aware only in the entitled build; with its switch off, a pairing request is cancelled at once so streams fall back without waiting 60 seconds.
  - Warnings are said at most once every ten minutes per kind; 15% and 5% battery are separate warnings; none while charging. Silent mode buzzes twice instead.
  - Real glasses are now a photo source (Phase 3 used to refuse), so the glasses check can take a real photo on Dec 25.
  - A glasses input the check is waiting for is the check's and does not run its mapped command.
  - The barcode goes with every price check, not only with the QR switch on.
  - The signing reminder is at 9 AM the day before expiry (or at once if that has passed); the steps show on Status from two days left.
  - The latency table keeps the last ten commands, numbers only.
  - In `Sidekick-entitled.ipa` the Wi-Fi Aware service is always declared, so DAT may start a pairing even with the switch off; Sidekick cancels it at once.
  - While paused, a glasses button or "Hey Meta, start Sidekick" opens the microphone for five seconds to hear "resume" only (SPEC section 3, updated).
  - A wake-word command that arrives while another is still running is not queued: Sidekick says "Still working on the last one".
  - Known, not fixed: if the glasses stop a "camera on" stream at the same moment its timer checks, camera on may end instead of restarting. Start it again.

- 2026-12-16, code review fixes, my choices:
  - A saved thing with its own photo is never folded with another, even with the same title and total. Repeats without photos (notes, spots) still fold.
  - The PC stores no location for any command the phone could have attached one to, not only for live questions.
  - "Home", "work" and time words after "in / for / at" mean "where I am" for the weather. A town really called Home needs "weather in Home, Kansas".
  - When the PC answers a live question with an error, the phone says the error instead of asking the weather service. The weather exception is for the PC being off, as you confirmed.
  - The location permission prompt gets 30 seconds; a location fix still gets 4.
  - A photo that cannot be deleted because Windows has it open gives "try again" and deletes nothing, rather than deleting the rows and leaving the photo.

- 2026-12-16, Collan: the weather exception stays (phone asks the weather service directly when the PC is off, city-sized location only). Recorded in SPEC.md.
- 2026-12-16, Brain and Glance polish and stage 3, my choices:
  - "Saved" is decided by what was stored, not by the kind of command. A photo counts when it was kept on purpose with a gesture; passive memory frames never show.
  - Repeats are folded per day, and "Forget this" on a folded row removes all its copies.
  - The Now card's clock is the phone's, so it needs no network to tick; its reminders and spending are as fresh as the last time the tab was opened.
  - Glance's tab icon changed from the design's filled rectangle to outlined squares, to match the other icons' weight as asked.
  - The gesture editor folds "on" per context into the menu ("Nothing" means off), with one switch for the whole input. The group pills default to "All".
  - "Needs 30%" in Try it is the real cut-off the recogniser uses for a joint.
- 2026-12-16, polish, live answers and stage 2, my choices:
  - With the PC unreachable, the phone asks Open-Meteo for weather itself. This is the one exception to "the phone talks only to the PC"; it sends a place name or city-sized coordinates and nothing about you. You asked for weather to work with the PC off, and there is no other way.
  - Live questions are not put in the offline queue.
  - Fahrenheit and mph by default; `SIDEKICK_LIVE_METRIC=1` in `.env` switches to Celsius and km/h.
  - Two web searches per live question, not the three other modes may use.
  - "Show me the weather" still goes to glance (a card), because "show me" means the screen.
  - Idle lens colour is a pale aqua. All tabs use the same pinned title row. Home keeps the "Silent controls: ..." line when a switch is on.
  - The system tab bar stays (UI tests find tabs through it); a fade over the content does the job of the design's custom bar.
  - The Brain timeline lists only things saved on purpose. Five tabs is the most iOS shows without a "More" tab, so nothing else gets a tab.
  - The "now" card is spoken only on request; opening the Glance tab shows it silently.
- 2026-12-16, redesign stage 1, my choices:
  - Three tabs stay (Sidekick, Status, Settings) until stage 2 adds Brain and Glance. The system tab bar is kept, because the UI tests find tabs through it; the floating bar waits for a later stage.
  - The Controls and New features screens keep the system look for now (dark, aqua tint). They are restyled in stage 3 with the gesture editor.
  - "Offline" is shown when the backend did not answer or anything is waiting to send.
  - The error state stays until the next command or a tap on "Dismiss".
  - Thinking says "Usually takes a few seconds", not a number, until the phone's speed is measured.
- 2026-12-15 (night), pocket mode, my choices:
  - Bluetooth Classic is declared in the ordinary build for everyone, because Info.plist keys cannot sit behind a runtime switch. The Wi-Fi path lives on as the entitled build.
  - `processing` (in Meta's list of background modes) is left out: Sidekick schedules no background tasks.
  - The wake word uses Apple's on-device recogniser, not the Silero and wake-word models SPEC describes for Phase 4. It is the smallest thing that works and keeps every audio rule; Phase 4 can replace it.
  - No rolling two-minute audio buffer is kept in pocket mode: audio goes to the recogniser and is gone. That is stricter than SPEC allows, not looser.
  - The background upload is used for commands with a photo sent while the app is off the screen. Text-only commands and anything sent with the app in front keep the sentence-by-sentence stream, which is faster.
  - "Wake-word-only" under 20% also lets go of the capture button and touchpad, as the words say. Tell me if you would rather keep the button.
  - With pocket mode on, replies play through the glasses (hands-free quality) when they are connected, and through the phone speaker otherwise.
  - While Sidekick is speaking it does not listen, so "Sidekick, stop" by voice does not interrupt a reply; the double tap and the interrupt button do.
- 2026-12-15 (night), camera on, my choices:
  - "Capture-button short press (default)" is done by assigning it the first time you turn the switch on, not by changing the factory mapping. With the switch off, a short press still asks "what is this?", so the app behaves as before.
  - The quick-mode chip is a dedicated camera chip that shows whenever the switch is on, even with the other chips off, and doubles as an on/off indicator. The five standard chips are unchanged.
  - An open palm turns the camera off only while Sidekick is idle. While it is answering, the open palm keeps its mapped action, so "stop talking" still works and the mapping stays context-sensitive as you asked.
  - "Low battery" means the phone's battery under 15% or Low Power Mode; "thermal warning" means the phone reports serious or critical heat. The glasses' own battery and heat reach the app only as the stream ending, which also turns camera on off. Whether DAT reports them earlier is a real-glasses check.
  - Turning the switch on also reads hand signs while camera on runs, even if the separate "Hand signs" switch (signs during ordinary photos) is off.
  - A sign that is still being held counts again after its rest, so a held thumbs up keeps raising the volume about every two seconds.
  - The battery figure is a labelled guess, because I have no measured number and will not invent one.
- 2026-12-15 (evening), new features, my choices:
  - Translator and cost-ordered routing are switched in the PC's `.env`, not in the app, because the backend decides them. The app's New features screen shows whether each is on.
  - During a "translate what I say" session everything said is translated, even if it sounds like a command. Only "stop translating" and the forget commands get through. It ends by itself after ten quiet minutes.
  - A reminder with a clock time or "in 20 minutes" goes to the iPhone's Reminders app (when Phone actions is on), because the phone can ring at a time and the backend's reminders only know a day. "Remind me to call the dentist tomorrow" still goes to the backend.
  - "Navigate to X" opens Maps at once when the app is on screen; iOS does not let a locked or backgrounded app open another app, so then it waits for a tap. Calls and messages always wait for a tap.
  - A scanned Wi-Fi code's password is shown on the phone and never spoken, and the network is never joined.
  - The code in a "scan this code" photo is read from the photo as taken; the copy shown in the app is the face-blurred one. Nothing is uploaded.
  - Direct mode answers only when no keyword rule claims the command (or the rule is the plain question mode). A receipt, reminder or note said while the PC is off still waits in the queue, so nothing is lost or half-saved.
  - Direct mode's daily limit starts at 10 cents and can be set from 5 cents to 2 dollars. The real ceiling is the limit you set on the key in the Anthropic Console.
  - The offline copy refreshes with every backend check (every 30 seconds while the app runs) and after each command. Turning its switch off deletes the copy and its key.
  - While the interrupt switch is on, a capture press or double tap during speech interrupts instead of doing what the Controls screen assigns to it. When Sidekick is quiet they do their usual job.

- 2026-12-15, latency pass, my choices:
  - A tick on press and on release replaces the spoken "On it". Saying it took half a second and would have delayed the first sentence. SPEC section 3 is changed to match.
  - "What is this?"-style questions (a question word followed by this, that, these or those) skip the routing call. A keyword rule still wins, so "is this a good price?" goes to compare. The risk is a question that should have gone to another mode and has no keyword; the routing check's phrases showed one ("what do other shops charge for this", which already missed the compare keywords).
  - The camera starts on press even though some commands turn out to need no photo. The LED shows it, and the stream is closed straight away when no photo is needed. No frame is kept.
  - When no keyword rule matches, the phone sends a 1600 px photo: small enough to upload quickly, large enough that a receipt still reads if the backend routes there.
  - The streamed command runs to the end on the backend even if the phone hangs up, so a retry with the same ID gets the stored reply and nothing runs twice.

- 2026-12-15 (evening), from Collan: "save that" is text only. This reverses the decision made earlier the same day to keep the clip. Clip storage, playback and their tests are removed.
- 2026-12-15, silent controls, my choices:
  - The mapping uses the backend's input and action names end to end, and the app has no built-in copy of the defaults. Until the phone has reached the backend once, gestures do nothing and Settings says why.
  - Hand signs are only read during a gesture window, never continuously, so the camera is not left running and the LED is not left on.
  - "One finger = what is this" and "four fingers = log receipt" take their photo from the gesture window's own stream, so the camera does not restart.
  - A nod is off while idle by default; nodding along in conversation would set it off. A head shake while idle stops Sidekick talking.
  - The put-on brief only fires on a real change from "not worn" to "worn", not on the first report after connecting.
  - Swipes get no action, because the glasses use them for their own volume.
  - A covered lens counts only after a bright frame in the same window, so a dark room is not a privacy pause. Privacy pause stays on until "resume".
  - A false trigger is counted when a "stop" follows another input within 5 seconds.
  - "Three fingers = ask the assistant" starts listening, the same as push-to-talk.
  - Options are sent as the words "option 2"; yes and no as "yes" and "no".
- 2026-12-15, from Collan: listening changes to the middle-ground design, now in SPEC sections 3 and 6. The microphone is on for the whole session, audio lives only in a rolling 2-minute RAM buffer on the phone, and it is kept only on "Sidekick, save that" or a command. Audio never goes to Claude or the backend. "Pause" and "resume" replace auto-pause places. Checked in the docs first (DAT_NOTES section 6): Meta documents no time limit for HFP and says nothing about background use; Apple's SpeechAnalyzer needs iOS 26 and takes live audio with no stated length limit. Neither confirms that it works for hours, so it has to be tried on the phone.
  - My reading, open to correction: "save that" keeps the transcript of the buffer, not the audio.
  - Apple's `SpeechDetector` may be able to replace Silero VAD. To be decided on the device.
- 2026-12-15, voice:
  - Kokoro through `kokoro-onnx`, default voice `af_heart`. The model (about 350 MB) lives in `data/voice`, which is ignored by git.
  - Audio comes back inside the reply as a WAV. If speech fails, the command still succeeds and the phone uses its own voice.
  - Only the first 600 characters of a reply are spoken.
  - Stock phrases such as "On it" are fetched once per voice and kept on the phone, so they play with no delay.
- 2026-12-15, modes:
  - Commands that need no model (shopping list, lookups, reminders, notes, forget, most "show me" requests) still work when the monthly budget is used up.
  - compare makes two calls: a web search on Sonnet, then a small Haiku call to put the result into fields, because structured output and web-search citations cannot be combined. Web searches are costed at 1 cent each, 3 at most.
  - An offer with no link is dropped, and with no priced offer at all the reply is "I couldn't find prices for that."
  - The inventory comparison is per place; the fridge and the pantry never mix.
  - A plant check that names no plant ("check my plant") is filed under "plant"; say the name ("check my fern") to keep plants apart.
  - The review sends text only, never photos. It covers the last 14 days, returns at most 8 findings, and skips anything already on the list.
  - The review goes through the Message Batches API (half price). Batches cannot use the server-side fallback, so a declined batch is marked failed and tried again the next night.
  - Review findings are spoken once, at the start of the next reply, except during games and after forget, note and brain commands.
  - "Forget that" skips earlier forget commands. Shopping-list items and reminders are tied to the command that made them and go with it.
  - Memory frames are compared with a 64-bit difference hash; a frame within 6 bits of the last one is dropped.
  - glance cards are data in the reply (`data.cards`), sized for a 600 px square so the same cards can go to display glasses later.
  - Lyrics are never taken from the model. The card waits for a licensed service.
- 2026-12-15, dashboard:
  - Served by the same process and port as the phone API, so it is reachable only on the PC and over Tailscale.
  - Sign-in is the bearer token; the browser keeps a hash of it in an HttpOnly cookie.
  - htmx 2.0.4 is stored in the repo (the same file from two CDNs matched), so no page loads code from another site.
  - `GET /v1/captures/{id}/image` lets the phone fetch a stored photo with the bearer token.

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
- 2026-12-15, review fixes, my choices:
  - "Forget everything" asks for a spoken yes within 60 seconds. Any other command cancels it, so a stray "yes" later cannot delete everything.
  - Usage rows (what each call cost) are kept when their capture is forgotten, with the link to it removed, so the budget still adds up.
  - Daily cap $1.50, hard stop at 120% of the daily or monthly cap. An unknown model is refused before the call; an answer from an unpriced model is costed at the dearest rate.
  - The SDK retries once with a 20-second limit per try. A web search gets one 40-second try.
  - Price links: https only, and only on a site the search returned (subdomains allowed either way).
  - Dashboard sessions live in memory, so restarting the backend signs every browser out.
  - A session paused on the glasses is resumed only by the wearer. A photo command during a pause fails with "The glasses are paused" instead of resuming.
  - Controls defaults: "stop" on a double tap (a verified input). Swipes carry only extras. Hand signs default to stop and volume only.
  - The routing shortcut for quick questions stands aside when the words mention prices, stores, lists or memory.
  - Entitlements: only Hotspot Configuration is requested, as Meta's guide requires. Meta's sample also asks for Wi-Fi information; Sidekick does not use it.
  - The dashboard stays reachable from the phone through Tailscale.
- Commits go directly to `main`.
- Python 3.12 through a local `.venv` (`py -3.12`); the system default is 3.13.
- Secret scanning is a small shell script shared by the hook and CI, with no extra tool to install.
- DAT telemetry will be opted out in Sidekick's `Info.plist` (`MWDAT > Analytics > OptOut`).
- MockDevice MCP is not used; mock flows run as UI tests in CI.
