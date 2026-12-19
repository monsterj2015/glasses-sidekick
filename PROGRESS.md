# Progress

## Current state (2026-12-19)

- **Round B.3 is under way** (approved by Collan on Dec 19): Part A is done (green in run 50473084734); Part B (the workflow round) is done (green in run 50501701600, main promoted to it); Part C (design polish) is built and green (iOS run 50529001449, every test on its first try; main promoted to 444dfeb): step 0 (the screenshot tour, the mock clip waiting for its encoder), items 1-12, motion and the lens. Before and after pictures: the `screenshots` artifact of runs 50515196568 (before) and 50529001449 (after), kept 14 days. CI on the way: run 50519316627 failed one contract test (the heads-up now holds the review's finding; the test was out of date) and needed a second try for a mock-glasses test (the client read the server's port before the app wrote it; fixed in all four UI test classes) and a large-text tour tap (a row under a bar); run 50523782053 ran out of time after my fix for that tap made the tour skip Settings rows (reverted to a drag-into-view tap, and ui-1 now has 55 minutes). Waiting: Collan's phone test; then motion and the phone test in `PHONE_TEST.md` (steps 8-14 walk each tab). Motion (item 13), within its half day: the reminder tick, the glasses check folding, the controls' pickers sliding in; on the lens (Collan's list of Dec 19), Ready breathes (Full level only), the ring thickens with your voice while listening (the ticks already were the meter), a thin arc turns while the PC thinks, one mint pulse when a reply lands (amber when it is kept for the PC), and a slower, deeper glow while thinking hard (the phone reads the same "think hard" rule as the PC, and only when the PC's deep tier is on). Every animation is off under Reduce Motion (`Theme.Motion.unlessReduced`, or the lens's Still level); Low Power Mode (Calm) stops the breathing; the lens draws only while on screen, and in a state that doesn't move it stops once settled (1.5 s), so a Ready lens below Full costs nothing. Not done, for a later round: Ready still draws 30 times a second at Full to breathe (a Core Animation layer could breathe for nothing); the speaking ring follows a fixed curve, not the reply's audio level; from the large-text tour's accessibility audit (run 50519316627): the one-line text fields cut their placeholder short at the largest sizes (Home's command field, Brain's search and "Remind me about…", the PC address, the phone-test note) and the spend on Status reads as "$0.04" to the audit; Brain's two segments (which broke mid-word) now stack, and the budget ring drops its "of budget" caption at those sizes; an entrance for a new reply card on Home (the card is updated in place today, so it needs its own identity first), and transitions between tabs and for Glance's deck. Round C (model policy, Visual Coach) must be done by Dec 24 night; real glasses arrive Dec 25.
- **Round B part 2 phone test, build 72, Dec 19:** story reminders, the commitment catcher, the deep tier (with and without a photo) and the offline lines in the PC's voice passed. Its four findings were Round B.3 Part A.
- **The build to sideload** is the iOS run of the commit `main` points to (main has no runs of its own now). From Part B on, `main` only moves to a `work` commit whose CI is green (`scripts/promote.py`), and each phone-tested build is tagged `tested-<run id>`, its .ipa kept in `builds/known-good/` (`scripts/tested.py`).
- **Background memory:** Vision's image classifier holds about 47 MB once it has run, and nothing lets it go; it runs only while a "next time I see …" reminder waits (Collan's decision of Dec 19). Vision cannot release it, and Collan accepted that on Dec 19 (option b): the target is under 60 MB in the background when no such reminder has waited since the app was launched, checked in the Round B.3 phone test.
- Older status lines: [docs/history/state-before-round-b3.md](docs/history/state-before-round-b3.md).

## Waiting on Collan

Round A.3 (2026-12-18):

- **GitHub Pages is on.** I read the "Yes" at the end of your go-ahead as the answer to last round's Pages question and turned it on: it serves the repo's `docs/` folder from `main`, and the link page answers at `https://monsterj2015.github.io/glasses-sidekick/meta/`. To turn it off: the repo on GitHub > Settings > Pages > Unpublish site.

Round A.2 (2026-12-17):

- **GitHub Pages:** it has to be on for the universal link `https://monsterj2015.github.io/glasses-sidekick/meta/` to exist. It serves the repo's `docs/` folder from `main`.
- **Developer Center, Round A.2** ([docs/DEVELOPER_CENTER.md](docs/DEVELOPER_CENTER.md)): bundle ID, Team ID and universal link, then a new version on Beta.
- **Secrets, only if the release-channel variant is needed:** `docs/SIDELOAD.md` step 5. You run the three `gh secret set` lines yourself.
- **Dec 25:** "Hey Meta, start Sidekick" through the glasses check, in Developer Mode first (see "Dec 25 with the glasses").

Needs real hardware:

- Phase 0 manual test step 5 (real glasses stream under free signing), the Sideloadly log with the Team ID, and the Developer Center checklist ([docs/DEVELOPER_CENTER.md](docs/DEVELOPER_CENTER.md)). Phase 3 needs all three.
- Approval of the Phase 3 plan.
- Always-on listening on the phone: the glasses microphone over HFP, battery drain, whether iOS keeps the microphone running in the background, the SpeechAnalyzer model download, Silero VAD and the wake word. None of this can be tried on a simulator in a useful way. The backend side ("save that" takes the text the phone heard) is done.
- Memory-mode frames from the glasses. The backend endpoint (`POST /v1/frames`) is done and drops near-duplicates; nothing sends to it yet.
- Voice Invocations, Inputs and Speech from DAT (Phase 4), each behind a feature flag.
- Speech through the glasses speakers instead of the phone.
- The combined manual test and the offline-queue step from the Phase 2 test, which are still to do ([docs/history/phases-0-to-6.md](docs/history/phases-0-to-6.md)).
- The latency check on the phone (the "Latency manual test" in [docs/history/phases-0-to-6.md](docs/history/phases-0-to-6.md)), so the phone's share of a reply's time is measured.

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

Older rounds: [docs/history](docs/history). Decisions: [docs/DECISIONS.md](docs/DECISIONS.md). Ideas: [docs/IDEAS.md](docs/IDEAS.md). Developer Center checklist: [docs/DEVELOPER_CENTER.md](docs/DEVELOPER_CENTER.md). Where to pick up: [NEXT.md](NEXT.md).

### Round B.3, Part B: the workflow round (2026-12-19, on the `work` branch)

1. **The classifier for "when I see" reminders** has its own type (`ThingSpotter`): never loaded unless such a reminder waits, not used after the last one is done or deleted, and `app/background` logs `image_classifier` (no, in_use, stopped) and `image_classifier_mb` (what its first run cost). Vision has no call to unload its built-in model, so the memory stays until iOS ends the app. Test: `RoundB3Tests`.
2. **Work branch.** CI runs on pushes to `work`. `scripts/promote.py` fast-forwards `main` to `work` only when the backend run on that commit and an iOS run on it (or on an earlier `work` commit with no change since to a file that starts ios.yml) are green. `scripts/tested.py <run id>` tags `tested-<run id>` and keeps that run's .ipa in `builds/known-good/`. Tests: `test_workflow_scripts.py`.
3. **`sidekick report [--since 30m]`**: each command (how, length, route, state, models and cost, timings), warnings and errors grouped with counts, the background memory lines, App health, and kinds of log line new since the last report. `--cost` gives the model spend, served and evals (evals now keep theirs in `data/eval_spend.jsonl`). Tests: `test_report.py`.
4. **Phone test.** `PHONE_TEST.md` holds the round's steps; `GET /v1/phone-test` serves them (fixture `phone_test.json`); Status > Phone test shows each with Pass / Fail and a note, sent to the PC log; `sidekick report --test` prints the newest answer per step. Tests: `PhoneTestTests`, `ContractTests.testThePhoneTestSteps`, the UI test `testThePhoneTestScreenListsTheStepsAndTakesAnAnswer`, and `test_report.py`.
5. **Notes.** PROGRESS.md went from 1,346 lines to about 230: older rounds in `docs/history/`, decisions in `docs/DECISIONS.md`, ideas in `docs/IDEAS.md`, the Developer Center checklist in `docs/DEVELOPER_CENTER.md`, and `NEXT.md` with the resume point.
6. **CLAUDE.md**: the branch flow, the two-run time box, checking quoted numbers, `sidekick report` for phone tests, small notes and NEXT.md, and the cost line. `scripts/ci_minutes.py` sums runner minutes.

7. **CI and the branch flow, for real:** run 50501701600 on `work` is green (387 unit and 21 UI tests; backend run 50501701626 green), and `scripts/promote.py` moved `main` to 662971b with no second run. One test passed only on its second try: `SidekickTests.testMockClipIsWrittenAsAPlayableVideo` ("The mock video writer stalled."), an older test; it is a bug to fix, first thing in Part C.

Cost line (Round B.3, Parts A and B): real-model spend by my checks $0.00 (no eval run; `report --cost` since Dec 19 shows $0.22 served, from Collan's phone use); CI 150 runner minutes over 7 runs (`scripts/ci_minutes.py`).

### Round B.3, Part A: fixes from the Round B part 2 phone test (2026-12-19)

1. **A promise listed twice.** "Save that" a minute after a save sent the whole two minutes again, and the PC's check for a promise already listed compared exact wording, so "Send the lab report by Thursday (Priya)" got past "Send the lab report (Priya)". The phone now sends only what was heard since the last save the PC answered (`SaveThat`, its own type, and `Heard.savedUpTo`), and says "Nothing new since you last saved." when that is nothing, without asking the PC. A save the PC did not get marks nothing, so "say save that again once your PC is back" still has the words (the reviewer's catch: the first version marked at send time). The PC skips a promise that is open, or was kept in the last 24 hours, for the same person with the same content words or one wording's words inside the other's, the person's name left out of the count so a bare "Email (Priya)" does not swallow "Email the invoice (Priya)" (`promises.known`, `same_promise`). Tests: `test_promises.py` (four), `RoundATests` (two).
2. **The offline brain answered, then put off, the same question.** Apple's model sampled at random. It now uses greedy sampling, which Apple documents as "always produces the same output for a given input" for a given model version. Questions only the PC can answer (the wearer's own things such as "where are my keys" or "what did I say", news, prices, today's weather, what is in view) are put off by rule before the model is asked (`OfflineBrain.needsPC`), so the same question is put off every time; the reviewer tried 36 questions on the first version and "how do I unclog my drain", "what note is middle C" and "who sang Yesterday" were caught by it, so the rule names the wearer's things rather than any "my", and those are now tests. A plain question the model puts off gets one firmer second try. Each deferral logs a reason code (`needs_pc_rule`, or `model_twice` with the wording's code for each try), never words. "Try the offline questions" (was "Try ten questions") asks twelve, the two Dec 19 wordings added, each twice, and names any that came out differently. Tests in `BrainTests.swift`.
3. **A held note's photo.** Read in the code, not guessed: a held command's photo is written to the queue on disk (`hold`) before its card is marked queued, and until then the card is in flight; the trim never drops the photo of a card in flight, queued or not sent, only of older answered or failed ones. So the Dec 19 `photos_dropped 1` was an older answered card. To make that visible rather than inferred, the background log now has `photos_kept_queued` (photos kept because their command is not finished) next to `photos_dropped`. Test: `RoundBTests.testAPhotoThePCHasNotGotIsNeverDropped`.
4. **Background memory.** Measured first: the background log now says what each trim step gave back (`freed`: recent photos, thumbnails, recognisers) and what Recent holds (`recent_cards`, `recent_photos`, `recent_photo_kb`), and a new test in the app's own process (`MemoryProbeTests`) loads each part added in Round B part 2 (Vision's classifier, MapKit, CoreLocation's monitor, the speech voices and recogniser, Apple's model) and prints the footprint change; the CI summary lists them under "Memory in the simulator". First numbers (run 50471169175, simulator test host, baseline 60 MB): Vision's image classifier +47 MB on its first use and kept after (a second use +1); MapKit, CoreLocation's monitor, the speech voices and recogniser and Apple's model 0 to 3 MB each; twenty photo cards +6 MB, all given back by the trim. So the one big holder is the classifier, which runs only while a "when I see …" reminder waits (as on Dec 19). It now runs inside an autorelease pool so Vision's objects go as soon as it ends, and the background log says `image_classifier: loaded` once it has run. It did not: run 50473084734 measured the same +47 MB, kept. Vision holds its model for the life of the app and has no call to let it go, so the fix is a decision for Collan (Part B plan, Dec 19).
6. **CI:** run 50471169175 had one failure, a test of mine expecting a save mark it never set (the code was right; fixed). Run 50473084734 is green: 382 unit and 20 UI tests, every test passed on its first try.
5. **What passed stays covered:** story reminders (`test_story.py`), the commitment catcher (`test_promises.py`), the deep tier with and without a photo (`test_deep.py`), the offline lines in the PC's voice (`ExtrasTests`): all have tests already.

**Round B.3 Part C cost:** model spend $0.00 for Part C itself (`sidekick report --cost --since 2026-12-19` shows $0.22 for the whole day, all from the Part B phone checks; no evals); CI 287 runner minutes for Part C (`scripts/ci_minutes.py --since 2026-12-19T16:30`: four iOS runs of 68, 71, 79 and 66 minutes, the second red and the third cancelled), 703 for the whole of Round B.3 so far.

## The three counts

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
| B.3, Part B | 2,282 | 30 | 108 |
| B.3, Part C (items 1-12) | 2,283 | 29 | 108 |

`Task.sleep` is down by three: the hold's 50-ms poll, the talk button's 50-ms poll and the background's half-second poll now wait for the event. `try?` is down by three with them. Counted with `grep -c` over `ios/Sidekick`.

## Next

The exact resume point is in [NEXT.md](NEXT.md).

1. Me: Round B.3 Part C (design polish, approved Dec 19): the screenshot tour first, then items 1-12 in their own commits, then motion (half a day at most).
2. Collan: the Round B.3 phone test (`PHONE_TEST.md`, answered under Status > Phone test) after Part C.
3. Me: Round C (model policy, Visual Coach), done by Dec 24 night. Only if Round C builds "when I see" watching between commands: our own small Core ML classifier, which can really be unloaded (Vision's built-in one keeps 47 MB).
4. Collan, Dec 25: the glasses (see "Dec 25 with the glasses" below, and "Waiting on Collan").
5. Not run yet: `sidekick eval review` (under a cent).
6. The older manual tests (combined, latency, Live Activity trial) are in [docs/history](docs/history); their open items are under "Waiting on Collan".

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

## Dec 25 with the glasses

- Update the Meta AI app (V302 or newer) and the glasses firmware (V130 or newer), then **restart the glasses**: photos can fail until then.
- Developer Center: the Round A.2 steps in the checklist ([docs/DEVELOPER_CENTER.md](docs/DEVELOPER_CENTER.md)) (Voice Invocation, Inputs, Motion and the app name are already done). Make a new version, wait until it says Ready, and assign it to Beta.
- **Hey Meta first, in Developer Mode:** with the ordinary build, run the glasses check; its last step asks you to say "Hey Meta, start Sidekick". If it fails with "No LaunchApp in 30 s", switch to the release-channel variant (`docs/SIDELOAD.md` step 5), connect it through the Beta channel and run the check again. Then switch back.
- Settings > Controls: turn on "Capture button and touchpad" and "Nod and head shake", pick Photo from = Glasses, then Status > Run the glasses check and follow what it says. `sidekick logs --check` on the PC keeps the result.
- Then try "High-quality photos" on, and take a receipt photo: Status > Glasses > Last glasses photo says "high-quality" if Camera.photo works over Bluetooth Classic.
- An iPhone 17 on iOS 26 may connect hands-free with no audio (known issue); an iPhone 16 should be fine.

## Known issues and risks

- **XCTest sometimes waits up to 60 s for its own idle notice in the simulator UI tests.** Decided by Collan on 2026-12-18: not chased further this round; it is XCTest's idle notification, not the app, and a phone is not affected. What the idle probe showed (run 50339336003, the Brain test, 60 s after the tap on Send): the app's main run loop was asleep for that minute apart from two stretches of 3 s, every spinner was a still mark and the lens was pinned still, so neither the run loop, nor a spinner, nor the lens held it. The other 17 UI tests of that run and the 20 glasses-check runs of the fourth 5x run had no wait over 8 s. The wait costs time, not a result, unless it pushes a test's own time limit; CI's single rerun of a failed test stays as the safety net, and the idle probe (`idle_probe/not_idle` in the app log under `--ui-testing`) stays on so the next such wait has its data. Fixed pieces that were the app's: a spinner held XCTest up to 30 s (`Spinner`), and the lens at full rate went with 18-s waits (`-effects.pin still`).
- **Silent controls have only been run on a simulator.** The capture-button path is proven end to end with mock glasses. Hand signs, head gestures, the put-on brief, the Action Button and haptics compile and their logic is unit tested, but none has been seen working on a phone or on glasses.
- **Hand-sign rules are simple geometry and will misfire.** One finger up against pointing is the weak spot: from the glasses' point of view a finger pointing at something often also points up. Pointing is decided by direction and by how short the finger looks. Expect to tune this after "Try it".
- **"Save that" has no words to save yet on the phone.** The 2-minute buffer and the on-device transcript are still to build; they need the phone. No audio will ever be stored.
- **Hand signs outside camera on are still rare.** During an ordinary photo the camera is on for a second or two; camera on (a flag) is the way to use signs on purpose. Reading signs in camera on is tested on mock glasses only as far as starting, staying on through a photo and stopping; no real hand has been in front of a real pair of glasses.
- **Photo to memory uses the stream's photo**, not the standalone high-quality capture, which arrives with Phase 3.
- **Silent mode's two buzzes mean "error or nothing saved".** A reply has no general yes/no flag, so a spoken "no" answer still gets one buzz.
- **Earcons may be silent when the phone's ring switch is off**, until Sidekick has spoken once in that session.
- **The app does not use most of the new backend features yet.** It speaks and shows every reply, but it does not draw glance cards, show the photo for "where are my keys?", read barcodes, or listen in the background. Not planned yet; see [docs/IDEAS.md](docs/IDEAS.md).
- **The new vision modes are untested against a real model.** Inventory, find, plant, pet, compare and games were checked with FakeClaude only, to stay inside the $1 limit and because there are no real photos to check against. Expect prompt tuning once real photos go through.
- **The nightly review only runs while `serve` is running.** It is queued the first time the backend is up after 3 AM and collected when the batch finishes, usually within the hour. `brain now` runs one at once at full price (about a cent). The nightly run costs about half a cent a night, inside the $15 monthly guard.
- **Kokoro reply audio is not exercised in CI.** CI uses a silent stand-in; the real voice was checked on the PC only (0.3 s for "On it", 1 s for a receipt reply). Playback on the iPhone is in the manual test.
- **A price check cannot read a barcode yet.** The backend accepts one; the app does not send one.
- **Dashboard sign-in lasts 30 days** in that browser, or until the backend restarts or you sign out. The cookie holds a random session ID, not the token.
- **Free signing cannot carry the Hotspot entitlement** that Meta's guide requires for camera streaming (Apple's capability table, read 2026-12-15). Whether a photo from real glasses works without it is unknown. See [docs/DECISIONS.md](docs/DECISIONS.md), "Decisions for you".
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
