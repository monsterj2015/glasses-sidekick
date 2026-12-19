# History: Phases 0 to 6, the redesign and the review rounds (2026-12-14 to 16)

Moved from PROGRESS.md in Round B.3, Part B.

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
