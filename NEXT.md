# Next: where to pick up

Updated at every stop, so a new session or a compaction starts here. Read CLAUDE.md, then this, then PROGRESS.md.

**Where:** Round C+ (Opus 5.6 and Sonnet 5.6; from `builds/prompt-opus-5-6.md`, approved "Start the plan" Dec 21; Parts 0-2 due Dec 24, 6 PM Central). Parts 1 and 2 are on main as 8d55661 (Dec 22): backend run 50986635109 and iOS run 50986635136 green, no retries of tests (GitHub cancelled a job once for lack of Macs). **Phone-test build: iOS run 50986635136**, in `builds\run-50986635136`; it has the pause and queue fixes too, so all 14 steps can be done on it. The screenshot tour missed the thinking line (it looked a moment too late) and the "What left my phone" card (off by default); fixed since, in the tour only, not the app: run 50996228987 (green) shows the thinking line on the card and under the lens, and it looks right. The card's picture ("03 Status, what left my phone") is still to be seen in the next run.

**Then:** Collan (1) picks the better answers on the dashboard's /compare (Chief > "Think hard, side by side"; two of six pairs answered); (2) the other four pairs (about 65¢, past the $1.00 limit) are on hold until those two are picked; ask then (`sidekick eval compare` goes on where it stopped); (3) confirms Sonnet 5.6 stays the first reader; (4) restarts `sidekick serve`, which still runs the old models; (5) phone-tests PHONE_TEST.md: all 14 steps with iOS run 50986635136 (then `scripts/tested.py 50986635136`). Still waiting on the six warm cube photos (`data\coach_photos\warm`). Open: Glance doesn't show the "Heard" line yet.

**Written up, not built this round (Collan, Dec 19):** chess and local readers on the RTX 4060. Each is a plan, not a promise; each is behind its own switch when built.

- **Chess (a coach puzzle).** Reader: the board from above as 64 squares (piece letters, FEN), checked by python-chess (legal position, one king each, side to move asked if unclear), an Opus 5.6 re-read on failure, like every puzzle. Solver: Stockfish (a local binary, the PC only) for the best move and the evaluation; Maia-2 (a network trained on human games at a chosen rating) for "what a player at your level would play", so a hint can be a move you'd find. Ladder: "look at your knight", then the move, then the line. Tracking: the move made since the last photo is the diff of two FENs. Rules: competitive (asks once), and refused outright for rated online games and over-the-board tournaments (NO_HELP already says "rated", "tournament"). Cost: the reader as the cube (about half a cent a photo); Stockfish and Maia are free. Risk: reading a real board from a glasses angle; synthetic board photos first, then Collan's board.
- **Local readers on the RTX 4060.** A small vision model on the PC's GPU (8 GB) as the first reader for the coach's easy cases (a cube face's nine colours, a printed Sudoku), with Sonnet as the fallback when the rules check fails, the same ladder as Sonnet to Opus now. Candidates: a 7-8B vision-language model in 4-bit (fits in 8 GB), served locally; measured against `sidekick eval photos` and a coach eval before any switch. Saves about half a cent per photo; costs setup time and some speed. Nothing leaves the PC either way.

**Part 3: written up only, for after the Dec 25 glasses test.** Nothing here is built. Each gets its own switch, off by default. Costs are estimates from this round's real numbers (a photo read is about 0.6¢ on Sonnet 5.6 and 1.1¢ on Opus 5.6; a nightly batch on Opus 5.6 was 4¢).

Recommended order: 1. 3D cube, 2. Read this page, 3. Check my work, 4. Show me once, 5. Class mode, 6. Show me how it works. The first is free and safe; the second is useful every week and feeds Class mode; the last has the most risk.

1. **A 3D cube on Glance** (a switch on the phone; nothing new on the PC).
   - Say: nothing new. "Help me solve this cube", then "next".
   - Hear and see: the same spoken move; the cube on Glance turns the layer that moves, then waits.
   - Cost: none. The moves come from the solver already on the PC.
   - Risks: battery and heat if it runs all the time (draw only while a move plays); Reduce Motion needs the flat diagram; the turn must match the move exactly, so each of the 18 moves gets a test against the solver's own cube.
   - Smallest version: one cube in SceneKit, today's colours, one animated layer turn per move, a tap to replay. The flat diagram stays as the fallback.
2. **Read this page for me** (`SIDEKICK_PAGES`).
   - Say: "read this page for me", then "add the due dates".
   - Hear and see: two sentences on what the page is, the detail on Glance. For dates: "I found six. Save them?" with the list on Glance; nothing is saved until you say yes, and you can drop one first.
   - Cost: about 1¢ a page on Sonnet 5.6; an Opus 5.6 second read when a date doesn't parse or the weekday doesn't match it, about 2¢.
   - Risks: a misread date is worse than none, so dates are checked by code (real date, weekday matches, inside the term) and doubtful ones are marked; small print at glasses resolution; text on a page is read as content, never followed as an instruction.
   - Smallest version: one photo, a summary, and due dates into the reminders that exist now. No calendar entries.
3. **Check my work** (`SIDEKICK_CHECK_WORK`).
   - Say: "check my work" with the instructions in view, then again with what you built.
   - Hear and see: the first thing that doesn't match ("The bracket is on backwards; the tab faces out in step 4"), or "I can't tell from this angle". Both photos side by side on Glance.
   - Cost: 2 to 4¢ (two photos on Opus 5.6).
   - Risks: a confident "looks right" on brakes or steering. It never says something is safe; it names a mismatch, says it can't tell, or says it found none in what it can see. Torque and size numbers come only from a page you photographed: code checks that every number spoken is in that page's reading, and drops the sentence if not.
   - Smallest version: one page, one photo, one mismatch, no memory between jobs.
4. **Show me once** (`SIDEKICK_SHOW_ONCE`; updated from Dec 19).
   - Say: talk through a job while doing it, "Sidekick, save that" as now, photos by the talk button; later "show me how I did the brakes" and "next step".
   - Hear and see: one step at a time on Glance with its photo and the values you said.
   - Cost: 4 to 6¢ a guide, once, as a nightly batch.
   - Fable? **No.** Opus 5.6 writes it: the work is putting your own words in order, and it reads the hard photos as well as Fable for less than half the price.
   - Risks: a step you did but didn't say is missing (it says "nothing noted between 3 and 4"); values only from your words or photos; no audio is kept, faces are blurred on the phone, as now.
   - Smallest version: one saved session to one guide, no editing.
5. **Class mode's lecture guides** (`SIDEKICK_CLASS`; there was no earlier write-up in the repo, only a line in `policy.py`, so this is new).
   - Say: "start class" and "class is over"; "quiz me on today's class" uses the spaced review that exists.
   - Hear and see: nothing during class. Next morning a one-page guide: main ideas, terms, what the professor stressed, likely exam questions, and due dates offered as in item 2.
   - Cost: 5 to 8¢ for a one-hour class as a nightly batch on Opus 5.6; about twice that on Fable.
   - Fable? **Not by default.** Start on Opus 5.6 and compare one real lecture unlabelled on /compare before paying double.
   - Risks: the biggest is the rules. The hard rules keep a 2-minute buffer and only "save that" keeps words. A whole lecture's transcript is a new decision for you, and recording rules differ by school and professor: ask first. Audio still never leaves the phone or is stored.
   - Smallest version: no new listening. "Save that" during class plus photos of the board become the guide.
6. **"Show me how it works"** (`SIDEKICK_EXPLAINERS`).
   - Say: "show me how a differential works".
   - Hear and see: the short version by voice within a couple of seconds; the animation follows on Glance after about 20 to 40 seconds.
   - Cost: 10 to 20¢ each on Opus 5.6 (several thousand tokens of code), so it needs a daily limit like think hard's. The same question again is free from a saved copy.
   - Risks: the page is untrusted code. It runs in its own web view with a non-persistent data store, no network (a content rule list that blocks everything, and a strict content policy in the page), no bridge to the app, no navigation, no pop-ups, at most 200 KB, and is closed after 60 seconds or when Glance closes. A wrong animation looks convincing, so it's labelled "made by AI, may be wrong".
   - Smallest version: one self-contained page, no controls but replay, no saved copies.

**Fast mode for Opus 5.6** isn't on the Claude API yet (Google Cloud only; Anthropic says it's coming). Nothing is built for it. When it's there, think hard is the place to try it.

**Tools (Dec 20):** graphify's map of the repo is in `graphify-out/` (gitignored; `.graphifyignore` keeps out `.env`, PRIVATE.md, data/, builds/, logs and photos). Use it before searching files; after code changes, `graphify update .`. Ponytail keeps changes small but never cuts tests, the hard rules, error handling or logging. Its review of AppModel.swift (Dec 20) found two bugs; both are fixed in 40f191b with `PauseAndQueueTests`. The pause and talk path is still in AppModel (DECISIONS, Dec 20).

**Ponytail debt** (every `shortcut:` / `ponytail:` comment in the code, with its limit): none yet.

**Don't:** push to main by hand (use `py -3.12 scripts/promote.py`); set GitHub secrets; chase XCTest's idle stall; read `.env` or copy PRIVATE.md; use the marketing-skills plugins, or the humanizer for anything but Sidekick's spoken style; sign in to or change an outside site without asking.
