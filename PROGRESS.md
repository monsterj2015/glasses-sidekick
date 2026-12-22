# Progress

## Current state (2026-12-19)

- **Round C is under way** (approved by Collan on Dec 19; hard stop Dec 24, 6 PM Central: main green with a tested build). Part 0, the fixes from the Round B.3 phone test (build 81, 12 of 14 passed), is built: see "Round C, Part 0" under Done. Then Part 1 (the model policy, the nightly chief of staff, self-tuning) and Part 2 (the Visual Coach: the engine, the Rubik's cube, bills, recipes and parking signs, then Sudoku if there is time). Chess, Show me once and the RTX 4060 readers are written up in NEXT.md rather than built (Collan, Dec 19). Round B.3 is in [docs/history/round-b3.md](docs/history/round-b3.md).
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

### Round C+: Opus 5.6 and Sonnet 5.6 (2026-12-21)

- **Models.** Sonnet 5.6 reads and answers; Opus 5.6 does the nightly review, plans, tuning and a coach photo's second read; think hard stays on Fable 5.2. The stop reason is read before any answer, live or batch; a garbled answer gets one retry. The chief's comparison week starts again as Opus 5.6 against Fable 5.2. To go back: `SIDEKICK_SMART_MODEL`, `SIDEKICK_PLAN_MODEL` in `.env`.
- **Checked with the real models.** Receipts 10/10, coach 5/5, promises 3/3, the same as on 5.5. One real nightly batch came back on Opus 5.6 at the batch price (4¢, 1 finding), run on a copy of the database that is deleted. Reply speed (medians of five runs): first audio 1,105 ms before, 1,121 after; all done 2,158 before, 2,253 after.
- **`eval models`** (cents a photo as if nothing was cached): Sonnet 5.5 0.54, Sonnet 5.6 0.56, Opus 5.6 low 1.10. All read everything right.
- **Think hard, side by side** on the dashboard's /compare: two of six pairs answered, names hidden until a pick.
- **Think hard shows what it's working on**, on the card and under the lens. The first title came about 2 s in on real questions that took 16 to 29 s. New line in the reply stream, with its fixture.
- **"What left my phone"** says Anthropic keeps some requests for 30 days; the think-hard setting no longer says the nightly review uses the deep model.
- Backend tests: 974 passed, 1 skipped; dashboard browser tests 5 passed. iOS run 50986635136: 474 tests passed, none on a second try. The tour shows the thinking line and the 30-day note (run 51011226392, main 2265e83).
- **Cost:** real models $0.90 of the $1.00 limit. Since Dec 19: 89 runs, 1689 runner minutes (`ci_minutes.py`, Dec 22; 1,421 minutes before this round's pushes).

### Round C: pause and queue fixes (2026-12-20)

From the AppModel review. 1. **A pause sent the words heard so far** (`setPaused` → `talkReleased` → `send`): now dropped, logged as `talk/paused_dropped` with the character count only. 2. **The offline queue sent without `busy`**, so a queued reply and a live one could run at once and mix: the drain and the Send button now take `busy` like a live command, in `QueueSender.swift` (moved out of AppModel). Tests: `PauseAndQueueTests`. Phone test: PHONE_TEST.md steps 8-10.

### Round C, Part 0: fixes from the Round B.3 phone test (2026-12-19)

1. **Background memory (step 7).** Read from the logs first: the 67 MB was taken the moment the app went to the background, before the microphone had stopped; a minute later the same launch was at 30 MB (Dec 18's 36 MB was also a minute later; at the same early moment that day it read 78). The real regression is after use: 78-102 MB a minute into the background, against 53-61 on Dec 18, and the trim freed nothing. Now: the background line is taken after the microphone stops; every memory line splits the footprint by the kernel's tags (`graphics_mb`, `media_mb`, `neural_mb`) and says `limit_left_mb`; `sidekick report` shows each background line with `settled_mb`, the last footprint before the app came back; Recent keeps its newest 25 cards (it only ever grew); the photos on Glance and in a Brain item are decoded at screen size, not whole (a glasses photo is about 17 MB whole); the listener's audio engine is reset when it stops; URLSession's memory cache is emptied. Vision's hand and face models are framework-held and can't be released (they would show under `neural_mb`). The phone test says whether it is under 60 now; if not, the split names the holder. Tests: `RoundCMemoryTests`, `test_report.py`.
2. **Largest text with Bold Text (step 14).** The tab titles stay on one line and shrink ("Side-" over "kick"); the Recent card puts "You said" above the words, and its footer stacks, at the accessibility sizes (the stray "✦ <" was the cost "<$0.01" cut off); the offline voice reads "Lee" (iOS already writes "(Premium)" into the name; the app added another); the PC voice picker opens as a list at those sizes; Glance scrolls when it doesn't fit, Next up wraps, and the Try chips stack; every pushed page has the tabs' night-tinted bar (the system material alone read as grey on Phone test); the five cut placeholders are shorter and the fields' type stops growing at the first accessibility size. The screenshot tour now fails on any text cut off at the largest size (the audit only printed before), checks the title is one line, "You said" is above the words and no Try chip runs off the screen, and sends a command first so the Recent card is seen at that size.
3. **Every time shown is US Central, 12-hour.** One formatter on the PC (`sidekick/clock.py`: the dashboard, `sidekick report` and its `--since`, the Brain timeline, the Glance clock, spoken times) and one on the phone (`Clock.swift`: Recent, Brain, Glance, Status, alarms and reminders). "What time is it in Tokyo" keeps Tokyo's time. `test_times_are_central.py` fails when any other code formats a time of day. Windows needs the `tzdata` package for the zone; it is now a backend dependency.
4. **"Already noted".** A saved note whose promise is already on the list says "Saved. Already noted: Send the lab report (Priya)." and adds nothing; the reply's data has `already` (fixture `command_reply_note_already.json`). Tests: `test_promises.py`, `ContractTests`.
5. **"Thank card" / "think card"** open a think-hard question (only opening the command, and followed by "about", punctuation or nothing, so "thank card for grandma" stays a note), on the PC and in the phone's copy; the shared phrases are in `think_hard.json`.
6. **The offline check** logs its whole summary, so the PC log and `sidekick report` name each question put off. On Dec 19 two of the twelve were put off both times, both "the capital of Australia" ("what's …" and "what is …"); "tell me the capital city of Australia" was answered. They should be answered offline (general knowledge). The second, firmer try no longer contains the words that count as putting a question off ("until the computer is back"), which the model was copying. CI has no Apple model, so the phone test is the real check.

### Round C, Part 1A: the model policy (2026-12-19)

One policy (`sidekick/policy.py`): routing and quick answers on Haiku 5.5, photo reads on Sonnet 5.5, nightly and weekly batches and plans on Opus 5.5 (new, priced in `config.py` from the pricing page), think hard on Fable 5.2. Every call logs why (`usage.reason`); the reply's route carries it (`data.route.reason`, in the fixtures), the phone card shows "Why this model: …", and `sidekick report` prints it after each model's cost. A quick answer moves up one step only when the fast model passes it up, never once the budget warning is on, and keeps its own answer if the smart model's day is spent. Each model family has a daily cap inside the guards. The nightly review now runs on Opus. Tests: `test_policy.py`, `test_routes.py`, `test_report.py`, `ContractTests`.

CI for Part 0 and 1A: run 50546549188 red (the new cut-text check found "Voice" on Settings at the largest size, and two phone tests counted the old number of deep photo rules), run 50551257979 red on the same tour screen (two unplaced items where the list runs under the tab bar; nothing cut in the screenshot; time box reached, Collan chose to filter those), run 50555824803 green with every test on its first try; `main` promoted to 26789d4.

**Part 0 phone test, build 84 (run 50555824803), Dec 19: all 7 passed;** tagged `tested-50555824803`. Memory settled at 29 MB fresh and 34 MB after use (was 78-102); the offline check 12 of 12; large text, Central times and the promise dedupe good. The recogniser heard "Bank card about whether to refinance", rightly not deep ("bank card" stays out of the rule, Collan). Two findings: (1) step 5 replied "Saved." rather than "Already noted": read in the logs, the promise sentence was given with the talk button, so it went as a command (the router sent it to Brain, which listed the reminders) and was never in the listening buffer; the 149-word "save that" had no promise in it, so the model found none (9 output tokens). The PC side is right; the step's wording now says to say the sentence without the talk button. (2) Only step 1's answer reached the PC: the PC stopped hearing from the phone at 01:00:42 and ordinary log lines wait in memory, so answers tapped after that were lost when the app closed. Phone-test answers now have their own durable send (below), and step 5's wording says to speak without the button.

### Round C: phone-test answers reach the PC (2026-12-19)

Each Pass/Fail/note is written to an outbox in the app's settings store and sent on its own at once (not with the 5-second log batch), again when the screen opens, with the next answer and after the next log batch that reaches the PC, until the PC takes it. Each step shows "On the PC" or "Waiting to reach the PC; it is kept and sent again." An answer the PC refuses (a 4xx) is dropped and logged once rather than retried forever; "forget today" empties the outbox. Tests: `RoundCTests` (`PhoneTestOutboxTests`), the phone-test UI test waits for "On the PC".

### Round C, Part 1B: the chief of staff (2026-12-19)

Off unless `SIDEKICK_CHIEF=1`. After 3 AM the PC sends one digest of the last 30 hours (what was said and saved, notes and receipts, promises, open reminders with the place names saved on them; never where a capture was taken, so the replies that can hold a place, such as "where are my keys", give only what was said) to the batch API on Opus 5.5 and Fable 5.2, for the first seven nights both; then only the one picked more often. The dashboard's new Chief page shows the two side by side for the last seven days with "This one was better". The morning brief opens with the chief's brief (the picked one, else Opus), cut at 40 words so the due reminders still fit. A model refused for the night (its daily cap) is recorded with the reason and tried again on the next pass; each nightly job now has its own error, so one failing doesn't stop the others. Expected cost at the batch rate: about 1¢ (Opus) plus 2¢ (Fable) a night for the comparison week, then 1-2¢. Tests: `test_chief.py`.

### Round C, Part 1C: self-tuning (2026-12-19)

Off unless `SIDEKICK_SELF_TUNING=1`. After 3 AM an Opus 5.5 batch reads the week's evidence (commands the routing model had to decide and what it chose, the phone's counts of ignored fragments, empty holds and wake words alone, the release-to-send time, the tuning in use) and proposes at most three changes with their evidence: one `tuning.json` value, or a routing rule (a phrase of plain words and a mode; never a pattern, so nothing a model wrote can run slowly). A value out of range, or a phrase that would send any router test phrase or mode example elsewhere, is refused before it is shown. The dashboard's new Tuning page lists them with Approve and Reject; nothing changes until approved; an approved change is used by the PC at once (no restart), reaches the phone with its next settings fetch (a learned phrase is in the phone's photo rules, so it takes the photo its mode needs) and has Undo while it is still the one in use; the page is the change log. Tests: `test_selftune.py`.

### Round C: the dashboard in a real browser (2026-12-19)

`backend/e2e` drives the dashboard in Chromium with Playwright on made-up data and FakeClaude: Usage shows the chief's nightly spend, the Chief page shows both briefs and takes a pick, and a tuning proposal is approved (the file and the PC's tuning change) and undone. CI's new `dashboard` job runs it and keeps the screenshots (artifact `dashboard-screenshots`, 14 days). Locally: see CLAUDE.md.

### Round C, Part 2: the Visual Coach (2026-12-19)

Off unless `SIDEKICK_COACH=1`. One engine (`sidekick/coach/engine.py`) for every puzzle: Sonnet 5.5 reads the photo into the puzzle's own form; the puzzle's rules check it; a reading that breaks them is read again by Fable 5.2 with the problems listed; an exact solver on the PC (no model) works out the answer; it is given as a ladder (a nudge, then more, then all of it), spoken and drawn as a Glance diagram. The diagram is a PNG served by the same route as a photo (`/v1/captures/diagram-<id>/image`), so the phone shows it in Glance's photo card; a coach reply opens Glance by itself (the one iOS change, in `GlanceDeck`). Puzzles:
- **Rubik's cube**: six photos, the voice says how to hold it for each ("next face"); colours counted; solved with kociemba; first move, then the next three, then all of them; a front photo while solving says how far along the plan you are (and asks for the top when the front alone can't tell, as after a back-face turn). The moves are worked out from each sticker's place in space, and CI checks kociemba's answers solve our model's cube.
- **Bills**: items, subtotal, tax, service and total checked against each other; tip on the subtotal (or the total), each share in whole cents with who pays the odd cent; "make it 18 percent" changes the split without a new photo.
- **Recipes**: exact fractions, kitchen sizes, a cup only when it's exact.
- **Parking signs**: each panel's rule against the time now (Central): no, until when; yes, until when; yes, but move by.
- **Sudoku**: clashes and the 17-digit floor checked, solved by backtracking (and whether the answer is unique), a wrong handwritten digit pointed out; asks "Is outside help OK here?" once per session.
Live help is refused for rated games, exams and betting (phrases, not bare words). Follow-ups ("hint", "the answer", "18 percent") reach the coach only while a session is live, so they never take an ordinary command or a quiz's hint. "Forget that" removes the diagram; "forget today" and "forget everything" the sessions. The dashboard's new Coach page shows the latest diagrams. Tests: `test_coach.py`, `test_coach_puzzles.py`, the browser test, the `command_reply_coach.json` fixture read by `ContractTests`. Real model: `sidekick eval coach` reads five synthetic photos (a cube face, a bill, a recipe card, a parking sign, a Sudoku): 5 of 5 on Dec 19, 3 cents.

**The cube solver** (kociemba) needs a C compiler to install; Collan installed Microsoft's Build Tools on Dec 19, so it runs on his PC as well as in CI, and the solver-agreement test runs on both.

### Round C fixes after the Dec 19 phone test (steps 6 and 7, results)

- **Coach sessions switch.** Step 6's "sudoku" was misheard three times, and the open parking session answered. A photo with no puzzle named is now looked at first (fast model). A new puzzle ends the old session, as do 10 idle minutes (`coach_idle_minutes`) and "stop coaching".
- **No confirmation step.** "Is outside help OK here?" is gone. The refusal stays for clear phrases only ("my test", "for money", "rated", "tournament").
- **Cube colours.**
  - The cube is held the standard way, so each centre's colour is known.
  - The photo's own pixels decide the colours under the room's light, worked out from all six centres.
  - Tapping the cube on Glance opens "Fix colours". A tap changes a square, and the PC checks the cube again and solves it.
  - A count that doesn't add up names the faces to show again.
  - Tests: drawn faces under warm light (CI), and Collan's own photos in `data\coach_photos\warm` (his PC only).
- **Phone-test results.** The PC drops a repeated answer. A note typed after the tap is now sent.
- **Conversation mode** (`Conversation.swift`, its own type). After each reply, a soft earcon and the lens ring show the mic is open for `followup_s` (8 s), and a follow-up needs no wake word. Silence, "thanks", "that's all", "stop" or a new wake word ends the conversation. A follow-up much quieter than the first command is taken for another voice, which ends it too. Only a loudness number is kept, never audio.
- **Short replies** (`brevity.py`). Speech is at most `spoken_words` (25) words, in whole sentences, and the rest is on the phone. "Want more?" is said only when there's more, and "tell me more" or "go on" says the next part for free. A streamed reply holds back what's past the limit. Translations, game turns and quiz questions are never cut.
- **Sidekick's voice.** All six speech prompts share one rule: "talk like a friend who gets to the point". The stiff fixed lines were rewritten (the 10 approved examples and the error lines). A test reads the source and keeps every fixed line within the limit, with no "Sure!" or "I'd be happy to".

### Round C finish: autocorrect and the phone's own lines (2026-12-20)

- **Autocorrect** (`heard.py`, `autocorrect.py`; phone: `Autocorrect.swift`). A heard command close to one of Sidekick's phrases or a Brain name is put right before routing ("thank card" → "think hard", "next fase" → "next face", "Bria" → "Priya"), using the last reply, an open coach session or a game; the fast model only breaks ties. The card says "Heard: thank card → think hard". A loose guess that would think hard or delete is asked about once ("Think hard about the lease?"). Saying it again within 10 seconds with a word put right, or "no, I said …", redoes it and keeps the pair (words only); a pair corrected twice is proposed on the Tuning page. "Bank card about whether to refinance" stays an ordinary question unless the context says think hard.
- **The recogniser's words.** The PC serves the command phrases, puzzle words and the Brain's names (`/v1/vocabulary`); the phone gives them to both of Apple's recognisers and fetches them again when the Brain changes.
- **The phone's own lines** are in the new voice ("I'm back.", "Your PC isn't answering, so that didn't save.").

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
| C, Part 0 | 2,240 | 29 | 108 |
| C, Parts 1 and 2 | 2,240 | 29 | 108 |
| C, fixes and finish | 2,296 | 29 | 109 |
| C, pause and queue fixes | 2,291 | 29 | 109 |
| C+, Opus 5.6 | 2,291 | 29 | 109 |

`Task.sleep` is down by three: the hold's 50-ms poll, the talk button's 50-ms poll and the background's half-second poll now wait for the event. `try?` is down by three with them. Counted with `grep -c` over `ios/Sidekick`.

## Next

The exact resume point is in [NEXT.md](NEXT.md).

1. Collan: the Round C Part 0 phone test (`PHONE_TEST.md`, under Status > Phone test).
2. Me: Round C Part 1 (model policy, chief of staff, self-tuning), then Part 2 (the Visual Coach), until Dec 24, 6 PM Central. Only if Round C builds "when I see" watching between commands: our own small Core ML classifier, which can really be unloaded (Vision's built-in one keeps 47 MB).
4. Collan, Dec 25: the glasses (see "Dec 25 with the glasses" below, and "Waiting on Collan").
5. Not run yet: `sidekick eval review` (under a cent).
6. The older manual tests (combined, latency, Live Activity trial) are in [docs/history](docs/history); their open items are under "Waiting on Collan".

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
