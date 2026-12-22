# Phone test: Round C finish (autocorrect, the phone's own lines, pause and queue fixes)

1. Status > Phone test shows these steps. Tap Pass or Fail, and type a note if something's off.
2. With listening on and the deep tier on, say "Sidekick, think card about whether to refinance". It's answered as a think-hard question, and the Recent card shows "Heard: think card → think hard".
3. Say "Sidekick, what's the capital of Austria", then within 10 seconds say "Sidekick, what's the capital of Australia". The second one is answered, and the first card says "Said again with the words put right".
4. With no think-hard answer in the last 5 minutes, say "Sidekick, bank card about whether to refinance" (say "bank" on purpose). It's answered as an ordinary question, with no "Heard" line. Then say "Sidekick, think hard about the lease", and right after its answer say "Sidekick, bank card about the lease": it asks "Think hard about the lease?". Say "yes" and it thinks hard (from then on "bank card" is taken as "think hard" without asking).
5. Say something, then "Sidekick, no, I said ..." with different words: the new words are answered and the first card is marked.
6. The phone's own lines: stop `sidekick serve` on the PC, say "Sidekick, save that" and hear "Got it. I'll send it once your PC's back."; start it again. Does that line, and any other the phone says on its own ("I'm listening again.", "Hang on, I'm still on the last one…"), sound like a friend? A note on any that don't helps.
7. Next morning (after 3 AM, PC on, self-tuning on): if you corrected the same mishearing twice, the dashboard's Tuning page proposes it under "When I hear …". Approving it is optional.
8. Pause drops the words: hold the talk button, say "remember to buy milk", and while still holding, pause (your pause gesture, or the switch in Settings). Let go. You hear "Paused." and nothing is sent: no new card in Recent. Resume afterwards.
9. The queue sends once: stop `sidekick serve`, say "Sidekick, remember the car is on level 3" ("Got it. I'll send it once your PC's back."), then start it again. Within a minute the note is sent by itself and its reply is said once.
10. The queue and a question don't mix: do step 9 again, and as soon as the note's reply starts, say "Sidekick, what's the capital of Austria". You hear the note's reply and then either the answer or "Hang on, I'm still on the last one", never two replies mixed together.
11. New build (Opus 5.6 round; restart `sidekick serve` first). With the deep tier on, say "Sidekick, think hard about whether to buy or lease my next truck". After "Thinking hard, this takes a bit", a short line under the lens and on the card says what it's working on, and may change. It's never read out, and it's gone when the answer starts.
12. Look at that answer's card in Recent, and at Brain: the answer and its cost are there, and none of the lines you saw while it was thinking.
13. Turn on Settings > Brain 2.0 > What left my phone, then find that card on Status: the last lines say Anthropic keeps what think hard, plans and the nightly review need for 30 days. They read clearly and nothing is cut off.
14. Log a receipt and ask one quick question, as you usually do. Both feel as fast as before, and the receipt's card says Sonnet 5.6.

## Later: the coach steps (skipped Dec 20, no cube on hand; not passed)

These are the Round C fixes' steps 2-6, still to do when a cube, a Sudoku and a parking sign are at hand.
2. Say "can I park here" with a parking sign in view, then "help me with this sudoku" with a printed Sudoku in view: the second answer is about the Sudoku (where to look first), with no question before it. Say "stop coaching": "Okay, coaching's off."
3. Say "help me solve this cube" holding the cube with green toward the glasses and white on top, and follow the voice through the six faces. Under your usual indoor light, the diagram's colours match the cube.
4. If a square is wrong (or to try it, make one wrong): tap the cube on Glance. "Fix colours" opens; pick the face, tap the square until it's right, and see the message change; tap Done. After the last fix it says how many moves and the first move.
5. Follow the moves for a few steps, then show the front and say "check my cube": it says how far along you are.
6. For the PC test (on the PC, once): take six photos of your cube under warm indoor light, one per face in the order the coach asks, and put them in `data\coach_photos\warm` as F.jpg, R.jpg, B.jpg, L.jpg, U.jpg, D.jpg. I'll write the truth file and run the test.

## Earlier: Round C fixes (build from run 50578940561, Dec 20: 7 and 8 passed; 2-6 skipped, see Later; 9 open)

1. Status > Phone test shows these steps. Tap Pass or Fail, then type a note if something is off (a note typed after the tap is sent when you leave the field). On the PC, `sidekick report --test` shows each step once, with its note.
2. Say "can I park here" with a parking sign in view, then "help me with this sudoku" with a printed Sudoku in view: the second answer is about the Sudoku (where to look first), with no question before it. Say "stop coaching": "Okay, coaching's off."
3. Say "help me solve this cube" holding the cube with green toward the glasses and white on top, and follow the voice through the six faces. Under your usual indoor light, the diagram's colours match the cube.
4. If a square is wrong (or to try it, make one wrong): tap the cube on Glance. "Fix colours" opens; pick the face, tap the square until it's right, and see the message change; tap Done. After the last fix it says how many moves and the first move.
5. Follow the moves for a few steps, then show the front and say "check my cube": it says how far along you are.
6. For the PC test (on the PC, once): take six photos of your cube under warm indoor light, one per face in the order the coach asks, and put them in `data\coach_photos\warm` as F.jpg, R.jpg, B.jpg, L.jpg, U.jpg, D.jpg. I'll write the truth file and run the test.
7. Conversation: with listening on, say "Sidekick, what's the weather". After the answer you hear a soft tick and the lens ring shows; say "what about tomorrow" (no wake word): it answers. Say "thanks": a soft settle and the ring goes away. Then let a reply end and say nothing: after about 8 seconds the ring goes.
8. Short replies: "Sidekick, how do I look after a monstera": a sentence or two, then "Want more?". Say "yes" (in the follow-up window): the next part. Is the voice natural, like a friend? A note on any line that sounds stiff helps.
9. Next morning (after 3 AM with the PC on), the last round's step 9: the dashboard's Chief page shows two briefs side by side; tap "This one was better" on one.

## Earlier: Round C, Parts 1 and 2 (build from run 50567851286, Dec 19: 1-5 and 8 passed, 6 and 7 failed, 9 next morning)

1. Status > Phone test shows these steps. Answer each one here; when something is off, type a note first, then tap Pass or Fail. Each step should say "On the PC" a moment after you tap it.
2. On the PC, in `.env`: `SIDEKICK_COACH=1`, `SIDEKICK_CHIEF=1`, `SIDEKICK_SELF_TUNING=1`; restart `sidekick serve`. Turn Wi-Fi off on the phone, tap Pass on this step, and see "Waiting to reach the PC"; turn Wi-Fi back on and open this screen again: it says "On the PC".
3. Show a restaurant receipt or bill and say "split this bill three ways with 20 percent tip": you hear the tip, the total and each share, and Glance opens on a table of them. Then say "make it 18 percent": the shares change without a new photo.
4. Show a recipe card or page and say "make this recipe for six" (or "halve this recipe"): Glance shows each ingredient's new amount; a spoon or cup amount is exact (no quarter cup standing in for 4 1/2 tablespoons).
5. Show a parking sign (a photo of one on a screen is fine) and say "can I park here": you hear yes or no and until when, in Central time.
6. Show a printed Sudoku and say "help me with this sudoku": you're asked "Is outside help OK here?" first. Say "Sidekick, help is OK" with the grid in view: you hear where to look. Say "give me a hint" twice: the cell and why, then the whole grid on Glance.
7. Say "help me solve this cube" with a Rubik's cube in view and follow the voice through the six faces ("next face" with each): each face's colours appear on Glance's diagram. After the sixth it says the first move, and Glance shows the cube with the next moves. Say "give me a hint" for the next three, make them, then show the front and say "check my cube": it says how far along you are.
8. Mid-trivia ("let's play trivia"), say "give me a hint": the quiz gives the hint and the game goes on (the coach doesn't take it).
9. Next morning (after 3 AM with the PC on): the dashboard's Chief page shows two briefs side by side; tap "This one was better" on one. The Tuning page lists any proposals with their evidence; approving one is optional.

## Earlier: Round C, Part 0 (build 84, Dec 19: all 7 passed)


1. Status > Phone test shows these steps. Answer each one here; when something is off, type a note first, then tap Pass or Fail.
2. Make sure no "next time I see …" reminder is waiting. Swipe the app away, open it, then leave it in the background for a minute: `sidekick report` shows the background line with settled_mb under 60. Then use it for a few minutes (a few questions, "save that", one receipt), and leave it in the background for a minute again: settled_mb under 60. If not, the line's graphics_mb, media_mb and neural_mb say what holds it.
3. iPhone Settings > Accessibility > Display & Text Size: Larger Text at the largest size and Bold Text on. Home: "Sidekick" is on one line; on the newest Recent card "You said" is above your words and the cost is whole. Settings: the offline voice is just a name ("Lee"), and the PC voice opens as a list. Glance: Next up wraps instead of cutting off, and no Try chip runs off the screen. Status > Phone test: the top bar is the same dark blur as the tabs. Then put both settings back.
4. Every time in the app is Central and 12-hour ("3:13 PM"): a Recent card, Brain, Glance's clock, Status. On the PC, `sidekick report` and the dashboard show the same.
5. Listening on, and without the talk button (just say it near the phone; a held button makes it a command): say "I'll send Priya the lab report by Thursday", then "Sidekick, save that". Say the same sentence and "Sidekick, save that" again: you hear "Saved. Already noted: Send the lab report (Priya)." and Brain shows the promise once.
6. With the deep tier on, say "Thank card about whether to refinance" (or say "think hard" and see what you're heard as): it is answered as a think-hard question.
7. Settings > Brain 2.0 > Try the offline questions: the result names anything put off, and the capital of Australia is answered both ways.

## Notes for me

Round C Part 0 (fixes from the Round B.3 phone test of build 81). The PC serves the steps above the first "##" heading.
