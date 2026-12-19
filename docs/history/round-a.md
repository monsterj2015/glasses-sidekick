# History: Round A, A.1, A.2 and A.3 (2026-12-17 and 18)

Moved from PROGRESS.md in Round B.3, Part B.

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
