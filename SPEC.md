# SPEC: "Sidekick", a personal AI assistant for my Ray-Ban Meta (Gen 2) glasses

## 0. Setup facts
- My phone: iPhone on iOS 17.2 or later (model and version are in PRIVATE.md).
- Build setup: Windows PC, NO Mac. iOS builds run on GitHub Actions macOS runners in this public repo, and I install them with Sideloadly using a free Apple ID (7-day signing). Give me PowerShell commands.
- GitHub repo (public): https://github.com/monsterj2015/glasses-sidekick
- Bundle ID, identical in Meta's Developer Center, the app and Sideloadly: com.collan.sidekick
- App name, spoken as "Hey Meta, start ___": Sidekick
- In-app wake word: "Sidekick"
- Backend host: my PC, reached from the phone over Tailscale
- Monthly Claude API budget: $15
- Personal details (phone model, my PC's Tailscale name) live in PRIVATE.md, which is gitignored. Read it, but never copy its contents into tracked files.

## 1. How to work with me
- I'm a finance student. Solid in Python (I've built trading bots with you); new to mobile dev. Explain mobile-specific steps in a sentence or two, then do them.
- I have no Mac, so never ask me to open Xcode. Every iOS build and test runs in CI. If a step seems to need a Mac, find a CI or command-line route, or tell me there isn't one.
- Ask me ONE question at a time, and only for real decisions. Otherwise pick a sensible default and log it in PROGRESS.md under "Decisions".
- Work phase by phase (section 7). Plan each phase first and wait for my OK before editing.
- End of every phase: tests pass, PROGRESS.md updated (done / next / known issues / decisions), git commit, then a 5-step manual test for me. Stop and wait for "next".
- This SPEC.md is the source of truth; update it when scope changes. Keep CLAUDE.md short: build/test commands plus the hard rules in section 6.
- For bugs, find the root cause before patching. If something here is impossible, say so and propose the closest workaround. Never fake a feature.

## 2. Ground truth (read before writing code)
- The glasses are reachable ONLY through Meta's Wearables Device Access Toolkit (DAT) 1.x. Meta's mwdat-ios plugin is installed: use its skills and the search_dat_docs tool for every DAT question. Never write DAT calls from memory.
- Target Ray-Ban Meta Gen 2 on iPhone only. Gen 2 has no in-lens display, so visual output goes to the phone's Glance screen (mode 10), laid out so it can move to Meta Ray-Ban Display later.
- Phase 0 deliverable, docs/DAT_NOTES.md, with doc links: registration and permissions, session lifecycle (pause/resume, thermal and battery errors), camera streaming, in-stream capturePhoto vs. standalone Camera Capture, microphones and speakers, Audio Streaming, Speech, Inputs (capture button), Voice Invocations, MockDeviceKit and the MockDevice MCP, Developer Mode limits, which features are experimental and need switching on in Wearables Developer Center, and anything tied to the signing team (such as the MWDAT TeamID key).
- Verified in Phase 0 (details and open questions in docs/DAT_NOTES.md): streams run at 360x640, 504x896 or 720x1280 and at 2, 7, 15, 24 or 30 fps only, and the SDK lowers quality when bandwidth drops. Meta's iOS guide says streaming uses a Wi-Fi network hosted by the glasses and needs the Hotspot Configuration entitlement, which a free Apple ID may not be able to sign; the Phase 0 sideload test decides this. Standalone Camera Capture gives high-quality photos but can't run during a stream. The mic is HFP voice audio (8 or 16 kHz mono); HFP and A2DP are mutually exclusive, and HFP must be started and settled before a camera stream starts or audio can fail silently. Speech, Inputs, Voice Invocations, Camera Capture and Audio Streaming are experimental: allowed in development and testing channels, not production. That's OK; this app is only for me. Voice Invocations needs a project version on the Beta release channel, which needs a verified organization; whether the others work in Developer Mode alone is still open. Developer Mode allows one registered third-party app at a time and, since Dec 9, 2026, needs a verified developer account plus a designated test account. Closing the hinges, taking the glasses off or tapping them can pause or stop a session.
- Build facts: the DAT iOS SDK needs Xcode 26.4+ (verified). CI uses the `macos-26` GitHub runner, which ships Xcode 26.4.1; `macos-15` stops at Xcode 26.3. Standard GitHub-hosted runners are free on public repos. A free Apple ID signs apps for 7 days and allows 3 sideloaded apps and 10 new App IDs per 7 days, so the bundle ID never changes.
- Claude API: read the current docs at platform.claude.com/docs for vision, structured outputs/tool use, the web search tool and prompt caching. Get model IDs from GET /v1/models and keep them in config. Defaults: claude-haiku-5-5 for routing and quick looks; claude-sonnet-5-5 for receipts, shopping, plants and pets.

## 3. Architecture
iPhone app (Swift + SwiftUI): the glasses' eyes, ears and voice. Keep it THIN: modes, prompts, routing rules and settings live in the backend, so most changes ship without a new app build.
- CaptureSource interface with three implementations: GlassesSource (DAT), MockGlassesSource (MockDeviceKit), PhoneCameraSource (fallback). Everything above it is source-agnostic.
- Triggers: "Hey Meta, start Sidekick" (Voice Invocations) opens the app and a command window; a capture-button press (Inputs) means snap + listen; DAT Speech transcribes commands; an in-app push-to-talk button always works as the fallback.
- Listening rule (the middle ground, chosen 2026-12-15; full rules in section 6): during a session the glasses' microphone stays on. Audio is held only in a rolling 2-minute buffer in the phone's memory. Nothing in it is written to disk or leaves the phone unless I say "Sidekick, save that" or give a command.
- "Save that" keeps text only (decided 2026-12-15; for a few hours that day it also kept the audio clip, and that was taken out again): a rich transcript made on the phone, with speaker labels ("Speaker 1", "Speaker 2"; never a name, never voice recognition), timestamps, and sound-event tags from Apple SoundAnalysis ("door", "dog bark"). The audio itself never leaves the phone's memory: it is not written to disk, not uploaded, not stored on the backend and not sent to Claude.
- Listening pipeline, all on the phone: Silero VAD decides whether anyone is speaking; a wake-word check looks for "Sidekick"; Apple SpeechAnalyzer (iOS 26+) turns speech into text. On older iOS, or if the speech model isn't installed, only push-to-talk works. Audio is never sent to Claude. It never reaches the backend either: only text is sent.
- "Sidekick, pause" turns the microphone off and "resume" (said after a button press or "Hey Meta, start Sidekick", since the mic is off) turns it back on. The phone shows which state it is in. There are no auto-pause places.
- Silent controls, for when I can't speak. All experimental and behind feature flags that default to off.
  - Inputs the glasses really expose (DAT 1.1, see docs/DAT_NOTES.md section 9): capture button short press, double press and hold (Inputs); touchpad double tap (Inputs); nod and head shake (Motion, the gyroscope); glasses put on (device state). Touchpad swipes are listed by Meta's docs but also change the glasses' own volume, so they are bindable and marked "may not reach Sidekick" until seen on real glasses. Never bound: touchpad single tap and tap-and-hold (the glasses keep them to pause and stop their session), and volume (Sidekick only changes its own speech volume). Sidekick asks the glasses only for the surfaces that have something assigned.
  - Hand signs: Apple Vision hand pose on the phone. They are read only from the frames of a camera stream that is already running because a photo is being taken; Sidekick never switches the camera on to look for a sign (the 5-second gesture window was removed 2026-12-15). A sign counts once held for 0.5 s, one sign per stream, each with its own earcon. One to four fingers, open palm, thumbs up and down, pointing, and a two-hand frame. There is no hand-over-the-lens sign: covering the lens also covers the capture LED, which Meta's rules forbid. Because a command is already running while the camera is on, signs suit quick actions (stop, volume); one that would start a new command is ignored, and the editor warns about it.
  - The mapping is context-sensitive: every input has one action for when Sidekick is idle and one for when it is waiting on an answer (pick option 1 to 5, yes or no).
  - Defaults: capture button short press = "what is this?", double = save that, hold = push-to-talk. Touchpad double tap = stop talking. Head shake = stop (idle) or no (answering); nod = yes (answering only). Swipes, if they arrive: up and down = Sidekick's voice volume, left = privacy pause, right = repeat the last reply. Hand signs: open palm = stop, thumbs = voice volume; the rest are unassigned. Glasses put on = a spoken "what did I miss" brief, at most once every 4 hours.
  - iPhone: an App Intent lets the Action Button trigger Sidekick. In silent mode replies are buzzes: one for yes or done, two for no or an error.
  - The mapping lives on the backend and syncs to the app. It is edited in the app (Settings > Controls) or on the dashboard, with no new build: a switch and an action per input and context, hold time, a live "Try it" for each sign, conflict warnings and "Reset to defaults". The action list comes from the backend's mode registry, so a new mode appears by itself, plus a custom spoken command I type in.
  - The phone logs every recognised input; one that I stop within 5 seconds counts as a likely false trigger, and the dashboard shows the rate.
- Camera rule: low-res stream frames for quick looks and memory snaps; standalone high-quality photo for receipts, labels and barcodes (stop the stream first).
- Blur faces on-device (Apple Vision) before any image is stored or uploaded.
- Speak replies through the glasses. The backend makes the audio with Kokoro TTS (local and free) and returns it with the reply; the app plays it. When there is no backend audio (offline, or Kokoro not set up) the app uses AVSpeechSynthesizer with the best installed Premium or Enhanced en-US voice. Settings has a voice picker. Show full text, photo and links on the phone.
- Acknowledge a command at once: a tick when the talk button goes down and another when it is let go (these replaced the spoken "On it", which delayed the reply). Offline queue: keep captures and retry when the backend is reachable.
- Speed: the goal is the first spoken word about 1.5 seconds after a quick question.
  - The reply is streamed: the backend sends each sentence with its audio as soon as it exists, and the app plays them in order. The first sentence is kept very short so it can be spoken while the rest is written.
  - Pressing the talk button starts the glasses' camera and opens the connection, so the photo is ready when the button is let go. The capture LED is on from the press, as for any capture.
  - The backend's keyword rules are also applied on the phone. A command that needs no photo takes none; a quick look sends a small photo (the backend reads quick looks at 768 px); receipts and labels stay full size.
  - A plain question about what is in view ("what is this?") goes straight to ask mode on the fast model, with no routing call.
  - Every command records how long each stage took, on the phone and on the backend. The dashboard's Speed page shows them.
- Remote logs: the app sends structured logs, every DAT state change and every error to the backend, so you can debug from my PC without Xcode. Add a `python -m sidekick logs --follow` command.
- Status screen: connection, session state, battery/thermal warnings, last error, today's API spend, build number and days left before the signature expires.
- First launch asks for the backend URL and bearer token and keeps them in the Keychain. No secrets are compiled into the app.

Build pipeline (GitHub Actions):
- ios.yml on a macOS runner: resolve packages, build, run unit tests and MockDeviceKit UI tests on the simulator, then upload an UNSIGNED .ipa artifact for Sideloadly to sign. Artifacts expire after 3 days.
- backend.yml on Ubuntu: lint and pytest.
- Meta's MetaAppID and ClientToken and my Apple Team ID come from GitHub Actions secrets and are injected into Info.plist at build time. The Team ID should match the Apple ID that Sideloadly signs with; confirm this in Phase 0.

Backend (Python 3.12, FastAPI, SQLite + FTS5, Pydantic):
- POST /v1/command takes image(s), transcript, time, GPS and place label -> router -> mode -> reply {speech, display, data}. POST /v1/logs takes app logs.
- Router: keyword rules first; fall back to the fast model with a JSON intent schema.
- Cost-ordered routing: every reply carries `data.route`, which says what answered it: no model (free), the fast model or the smart model, and the phone and dashboard show it beside the cost. With `SIDEKICK_COST_ROUTING=1` an open question is tried on the fast model first, which may pass it up to the smart model; it is not passed up once the budget warning is on. Off by default.
- Modes are plugins: backend/modes/<name>.py with name, example phrases, system prompt, output schema, camera path (stream or HQ photo), model tier and handle(). A new mode = one new file + one registry line.
- Claude client wrapper: downscale images (long edge about 1024 px for quick looks; larger for receipts, within the vision docs' limits), retries with backoff, prompt caching on system prompts, structured outputs, and token + cost logging per call to a usage table.
- Budget guard: monthly cap from config. At 80%, warn in replies; at 100%, refuse non-essential calls and say why.
- Storage: images in data/images/YYYY/MM/, metadata in SQLite, FTS5 over captions, objects, OCR text and transcripts.
- Web dashboard (FastAPI + Jinja + HTMX, no JS build step): timeline, receipts with CSV export, inventory, item locations, plant/pet logs, the silent-controls mapping, usage and costs.
- Security: phone and backend talk only over Tailscale with a bearer token. The API key lives only in the backend .env (gitignored). No public ports.

Extras (added 2026-12-15; ideas borrowed from the VisionClaude and RayBanClaude projects, no code copied). Each has its own switch in the app under Settings > New features, and every one is off by default. With all of them off the app behaves as before.
- Quick-mode chips: a row of one-tap commands on the main screen (What is this, Log receipt, Save that, Translate, Price check), editable in Settings.
- QR codes and barcodes: "scan this code" reads the code on the phone with Apple Vision and no model. A link is read out by its site name and shown in full; it is never opened. What a code holds is untrusted: it is shown and read, never acted on. A Wi-Fi password is shown, not spoken. A shop barcode found in a "price check" photo is sent along with it.
- Phone actions, by keyword rule and with no model: a timer, an alarm (both are notifications, not Clock alarms), a reminder with a time (Reminders app), a calendar event, directions in Maps, "where am I". A call or a message is only prepared: nothing happens until I tap on the phone, and a message still needs Send pressed in Messages. A reminder with only a day stays with the backend.
- Interrupt: while Sidekick is speaking, the on-screen button, a capture-button press or a touchpad double tap stops the speech at once and listens.
- Offline copy: the phone keeps an AES-GCM encrypted copy of where things are, open reminders and the shopping list (`GET /v1/phone-copy`), its key in the Keychain on this device only. When the PC can't be reached, "where are my keys", the shopping list and reminders are answered from it and labelled with its age. Turning the switch off deletes the copy and the key.
- Direct mode: when the PC can't be reached, the phone asks Claude itself with a separate, low-limit API key kept in the Keychain. Questions only; anything that must be saved still waits in the queue. It has its own daily limit on the phone, and its answers are outside the PC's budget, dashboard, memory and "forget that". The app shows this trade-off before the switch can be turned on. This is the one exception to "the API key lives only in the backend": it is a different key, on the phone, by choice. Faces are still blurred first and audio is never sent.
- Not built: a route through a Claude subscription (Claude Code channels). It is a research preview that needs a "dangerously" flag, and Anthropic's consumer terms do not clearly allow it.

## 4. Modes and acceptance tests
1. receipt: "log this receipt". HQ photo -> merchant, date, items (name, qty, price), subtotal, tax, tip, total, payment type (card last 4 only if printed), category, return-by date if printed. Null for anything unreadable, never a guess; ask me to retake if the total is unreadable. Duplicate check on merchant + date + total. Speaks: "$23.41 at Walmart, groceries. Saved." Test: 10 synthetic or scrubbed receipts in tests/fixtures/receipts -> total and date exactly right on at least 9.
2. find: "remember my keys are here" saves a tagged snap. Opt-in "memory mode" keeps one low-res frame every 20 s, skips near-duplicates (perceptual hash) and labels frames on-device for free; Claude sees them only when I ask. "Where are my keys?" -> last place and time seen, with the photo on my phone. Test: remember 5 items; each query returns the right photo first.
3. inventory: "inventory the fridge / toolbox / pantry". Item list with counts per named location; diff vs. the last snapshot ("out of eggs since Tuesday"); "add X to my shopping list". Test: 5 fixture photos; clearly visible items listed; the diff names what was added and removed.
4. compare: "compare this" / "is this a good price?". On-device barcode read (Apple Vision) or label read -> product -> web search tool (1 to 3 cents a check, accepted 2026-12-15) -> speak the best price, store and unit price; links on the phone; save to a watchlist. Test: 3+ priced sources with links, or a clear "couldn't find it".
5. plant: "check my plant". Species with confidence, visible issues (water, light, pests), care steps, per-plant profile with photo history and watering reminders.
6. pet: "check on [pet name]". Visible observations only (coat, eyes, posture, food and water bowls), logged over time. Anything worrying -> "worth a vet visit", never a diagnosis.
7. games: "trivia about this", "I spy", "20 questions", "quiz me on [class topic]". Audio-first, one short turn at a time, keeps score.
8. ask (default): anything else about what I'm looking at. Spoken answer of 2 sentences max; full answer on the phone.
9. brain (MUST-HAVE, the "second brain"): a running memory of everything I log on purpose (receipts, memory snaps, board notes, cards, commands). A nightly job asks Claude what I might have missed: return-by dates, follow-ups I said I'd do, deadlines on flyers, items running low, repeat spending. It speaks a short heads-up at my next trigger and lists everything on the phone. "What did I miss?" and "remind me about X" work any time. Uses only what was saved on purpose: captures, commands and "save that" notes. The nightly job runs through the Message Batches API (half price, no rush) with the instructions in a cached prompt. Test: 10 fixture captures with 3 planted follow-ups; the nightly job surfaces all 3.
10. glance (MUST-HAVE, the display): "show me X" puts the answer on a full-screen phone view built from cards (text, list, image, map, timer, lyrics) plus an iOS Live Activity on the Lock Screen. Cards are sized for a 600x600 in-lens screen so the same layouts can move to Meta Ray-Ban Display. Lyrics come only from a licensed lyrics API with its required attribution, synced to what's playing; never scraped. (Skipped for now, decided 2026-12-15: "show me the lyrics" replies that it isn't set up.) Test: 5 "show me" requests each render the right card.
11. spend ("ask your receipts"): "how much did I spend this week", "what did I spend at Walmart last month", "on groceries", "my biggest purchase", "when did I last shop at Costco", "what can I still return". Answered from the receipts table with SQL. No model call, no photo, free, and it works with the budget used up. It understands a fixed set of questions and says which when it gets another.
12. rules (rule check-in): "my rule for today is …" records a plan and "my result today: …" records how it went, both in my own words, with no model call. The nightly review sets the result beside the plan ("You planned two trades and reported three"). It uses nothing but my own words: no market data, no judgement of the trade, no advice.
13. translate (off until `SIDEKICK_TRANSLATOR=1`): "translate this" reads a sign, menu or label in the photo and says it in English, or in a language I name. "How do you say X in French" and "translate X to French" translate one sentence with no photo. "Translate what I say to Spanish" starts a session: each thing I say is translated, one sentence at a time, until "stop translating" or ten quiet minutes. Fast model. The words are only ever translated, never obeyed. A reply in another language is spoken by the phone with a voice for that language. Test: a synthetic sign photo comes back in English; "how do you say thank you in Japanese" makes one fast-model call with no photo; with the setting off "translate this" is an ordinary question.

## 5. Speed and cost targets
- Quick modes reply within 4 s; receipts and shopping within 12 s.
- Never stream video to Claude. Send single frames on command only.
- Show the cost of each command on the status screen and in the dashboard.

## 6. Hard rules
- Never identify people or run face recognition.
- Never interfere with the glasses' capture LED or other privacy indicators.
- Listening (the middle ground). During a session the microphone is on and audio sits in a rolling 2-minute buffer in the phone's RAM. It is never written to disk and never uploaded. Only words leave the buffer, and only when I say "Sidekick, save that" (its transcript is saved) or give a command (the command's words are sent). Everything else falls out of the buffer and is gone.
- Audio never goes to Claude, in any form. No audio is stored anywhere, on the phone or the PC. Speech becomes text on the phone, and text is all that a model sees. Speaker labels are "Speaker 1", "Speaker 2": never a name, and never matched to a known voice. Act only on speech that starts with the wake word or follows a trigger.
- "Pause" turns the microphone off until "resume". There are no auto-pause places. Other people's voices can land in the buffer, and recording-consent rules differ by place, so pausing is on me.
- Use the HFP microphone, which beamforms to my voice. Don't use in-stream Audio Streaming: it picks up ambient sound at full level.
- Raw images auto-delete after 30 days (configurable); extracted data and transcripts stay. "Forget that" deletes the last capture; "forget today" deletes today's.
- A gesture never does more than the same words spoken aloud would. Hand signs are read only while the camera is already on for a photo, from frames that are examined in memory and dropped. Nothing covers or interferes with the capture LED. A session paused on the glasses (a tap on the touchpad) stays paused until I resume it myself: another tap, or the Resume button in the app. Sidekick never resumes it.
- The repo is PUBLIC: never commit secrets, tokens, .env, PRIVATE.md, data/, logs, my photos or real receipts. Test fixtures must be synthetic or scrubbed. Add a pre-commit secret scan.
- Tests use a FakeClaude client so they cost nothing. Mock-glasses flows run as MockDeviceKit UI tests in CI; use the MockDevice MCP only if the docs show it can reach an app on my iPhone.
- Experimental DAT features sit behind feature flags; with all of them off, the app still works via push-to-talk and the phone camera.
- Small commits. Link the doc page in a comment for any non-obvious DAT call.

## 7. Phases
0. Prove the pipeline: confirm the mwdat-ios skills and search_dat_docs are available; write docs/DAT_NOTES.md; scaffold the repo (backend/, ios/, docs/, .github/workflows/, CLAUDE.md, PROGRESS.md); get CI to build Meta's CameraAccess sample as an unsigned .ipa; I sideload it and it launches; list the Developer Center switches I still need to flip. If free signing breaks the DAT sample, stop and tell me why.
1. Backend core + receipt mode, with a CLI: python -m sidekick ingest <photo> "<command>". It runs on my PC, so no iOS build is needed.
2. iPhone app on MockDeviceKit: CaptureSource, push-to-talk, text-to-speech, upload, offline queue, remote logs, status screen. Demo: a receipt logged end-to-end from a mocked glasses photo.
3. Real glasses: registration through the Meta AI app, session lifecycle, stream, both photo paths, audio routing, thermal/battery/disconnect handling.
4. Hands-free: Voice Invocations, Speech command window + wake word, capture-button trigger, router; find and inventory modes.
5. compare, plant, pet, games, brain and glance modes.
6. Dashboard, CSV export, retention job, forget commands, budget page.
7. Polish: battery and latency profiling, README "how to use", then a subagent review of the whole build against this SPEC.

Start with Phase 0 in plan mode. If anything in section 0 or PRIVATE.md is still blank, ask me for it first, one question at a time.
