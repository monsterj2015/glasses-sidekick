# Phone test: Round C, Parts 1 and 2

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
