# Decisions

Every decision taken so far, newest first in the list at the end; the early ones that needed Collan are first. Moved from PROGRESS.md in Round B.3, Part B; new decisions are added here.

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


## Decisions

- 2026-12-19, Round C, the tour's cut-text check. Collan's (after two red runs on Settings at the largest size, where the screenshot showed nothing cut): the tour still fails on cut text, but not on text lying partly past the screen or under the tab bar, nor on an item the audit gives no element for; both are printed as AUDIT lines. Mine: the "Voice" rows' change from the first red run stays (the voices listed in the section at those sizes), as it reads better either way.
- 2026-12-19, Round C, Part 1A (the model policy). Mine: the policy names a reason per call purpose and keeps the tier each caller asks for (no call site changed models except the nightly review, Sonnet to Opus 5.5 per Collan's list, about twice the cost: under a cent a night at the batch rate); escalation stays where a check exists today (a quick answer the fast model passes up), one step and never when the budget warning is on, and if the smart model's own day is spent the quick answer is kept; the per-model daily caps (Haiku 20¢, Sonnet 60¢, Opus 50¢, Fable 75¢) refuse with a spoken reason and sit inside the $1.50 day and $15 month; Haiku's cap stopping routing is accepted as a runaway stop (about 2,000 commands); a Fable fallback counts as thinking hard, not as the plan tier; the card shows "Why this model: …" under the footer; the dashboard's plan row appears once a command used it. Opus 5.5 priced $4 / $20 / cache read $0.20 per million tokens, and the 50% batch rate for Opus 5.5 and Fable 5.2, both read on Anthropic's pricing page on Dec 19.
- 2026-12-19, Round C, Part 0. Collan's: the Round C plan as proposed (Part 0, then Part 1, then Part 2's plug-ins in order, stop Dec 24 6 PM Central); the chief of staff uses only place names saved on reminders, never live location; chess, Show me once and the RTX 4060 readers are written up in NEXT.md, not built; dashboard pages get Playwright tests in CI with screenshots, and nothing signs in to an outside site without asking. Mine: a time typed with no zone (`report --since 2026-12-19`) is Central time; days for budgets and "today" still follow the PC's own zone (Collan's PC is Central), only what is shown is pinned to Central, so a PC in another zone would not move a budget day; "what time is it" on the PC and the phone says Central time, "in Tokyo" keeps Tokyo's; a model's prompt keeps its own ISO form ("Saved at 2026-12-19 15:13"), not shown to anyone; "thank card"/"think card" count only opening a command and followed by "about", punctuation or nothing, so "thank card for grandma" stays a note; a promise already listed is said with the list's own words, kept ones (last 24 h) included; every pushed page gets the tabs' night-tinted bar (not only Phone test, which looked grey because all pushed pages used the plain system material); text fields stop growing at the first accessibility size instead of wrapping (a vertical field would make Return insert a new line rather than send); the tour fails on clipped text but still only prints weak labels (the "$0.04" spend reads as not human-readable to the audit; fixing labels is not this round); Recent keeps 25 cards (Home shows 21); Vision's hand and face models and the mock glasses' idle session are not released (no Vision call frees them, and real glasses replace the mock on Dec 25); the background handling moved from AppModel.swift to AppModel+Memory.swift, which made six of AppModel's private members internal. From the review: texts cut to one line on purpose (Glance's "Show … again" and Now-card reminder lines, Brain's "Done:" rows) wrap at the accessibility sizes instead of being let through the audit; Glance scrolls only at those sizes, so at ordinary sizes its card still shrinks to fit; the background trim is skipped if the app is back on screen before pocket mode's listener has started; the measuring order, the engine reset and the cache clearing have no unit test that could fail without them (the simulator's footprint is not the phone's), so the phone test's `settled_mb` is their check.
- 2026-12-19, Round B.3 Part C, items 1 to 12. Mine: a silent control with nothing chosen (One finger up) can't be on, so its switch shows the pickers and picking an action turns it on; switched off, the pickers hide. Short picker names come from the PC (`short` on each action), so a new mode needs no new build; the menu still lists the full titles. The swipe warning is gone from "Check these" (also on the dashboard): it is said once at the top of the inputs and as an "Untested" chip. The glasses check folds only when every step passed (a skipped step keeps it open), and its facts are no longer listed under it: the Glasses card has them once, and the check still logs them. Money is "<$0.01" for a cost above zero that rounds to nothing, so a paid reply never reads $0.00. A reminder found by the nightly review now has a short title (at most seven words) and a separate `why`; reviews stored before it have no `why`, and the spoken heads-up still says the title. "Overdue" is its own section, before "Due soon". Glance's "Next up" is the soonest open reminder and the morning brief, if on. Each kind has its own colour (note, reminder, promise, spot, receipt, inventory, brief), none of them red, amber or the aqua accent. Red stays for errors, a reached budget, an expired signature and Forget; the running camera, the live-camera dot and the PC being unreachable are amber now. One haptic vocabulary (`Haptics`): light tap = heard (once per command), success = saved (from the reply's `saved`, no longer for every reply), warning = PC offline, error, heavy = pause; a Glance deck arriving has none of its own; silent mode's counted buzzes are unchanged. Every Form section is drawn on the Theme surface (a Form-wide `listRowBackground` did not reach the rows, which is why Silent controls was grey); pushed pages get a material navigation bar, and the tab headers and tab bar a blurred backdrop that fades on its inner edge and is plain night colour when the effects step down. The `.env` lines moved into a folded "PC setup" row. Items 1-12 went in one push, not two: they were written together and share files, and one CI cycle saves about 50 runner minutes. The lens (Collan's motion list): the pulse fires on thinking to speaking or Ready (mint) and on thinking or listening to PC offline (amber), not on an error, which has its own broken ring; "thinking hard" is read on the phone from the command's words with the PC's own rule, since the reply says "Thought hard" only once it has landed; breathing is Full only, so Low Power Mode (Calm) gives a still Ready lens; the lens's frames come from its own schedule (fast until 1.5 s after a change, then breathing or nothing). The UI tests now wait for the app to write the mock server's port before making its client, which reads the file once (run 50519316627 read port 0 after a 60 s idle stall and could not connect); no unit test can make that race, so the fix is checked by the runs. The large-text tour logs Apple's accessibility audit (labels, clipped text) as AUDIT lines instead of failing, so pictures are never lost to it.
- 2026-12-19, Round B.3 Part C (design polish). Collan's: the Part C plan as written, with a rule on the PC for a saved note's title (no model); the image classifier keeps its 47 MB once used, until the app is relaunched (option b); our own small Core ML classifier only if Round C builds "when I see" watching between commands. Mine: the screenshot tour runs against a second `serve --fake` on port 8788 with its own made-up fortnight (`scripts/tour_seed.py`, which refuses a folder that already has data), so the other UI tests keep their empty backend; it runs in shard ui-1 (the lightest); its pictures are scaled to 1000 pixels high and kept 14 days; the listening state is photographed with a UI-test-only pinned state (a test can't hold the talk button and take a picture), and Bold Text with a UI-test-only environment value (iOS has no launch argument for it). The mock clip writer now waits for the encoder's own ready signal with one 90-second limit for the whole clip, instead of polling every 5 ms with a 10-second limit per frame.
- 2026-12-19, Round B.3 Part B. Collan's: the image classifier stays on the phone (a "when I see" reminder has to work on what the glasses see, not only command photos); it loads only while such a reminder waits. Found while building: Vision cannot unload its built-in model, so "released" means not used again; the memory stays until iOS ends the app. Truly freeing it would need our own Core ML model; not built, offered in the Part B report. Also found: today the classifier only sees command photos; watching the glasses' view between commands would be a new feature (the stream keeps the capture light on and costs battery), for Round C if wanted. Mine: CI runs on `work` only, so a promoted `main` never needs a second run; `promote.py` accepts an older green iOS run when nothing since touches a file that starts ios.yml (read from its `paths:` list); the phone-test steps live in `PHONE_TEST.md` and only the steps above its first "##" heading are served; a step's note is the one free text the phone sends, typed for the test and cut at 200 characters; eval runs keep their spend in `data/eval_spend.jsonl`, because their usage rows go to a throwaway database; `ruff check` covers `scripts/` in CI.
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
