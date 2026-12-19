"""Fill a new data folder with the screenshot tour's synthetic fortnight (CI only).

    python scripts/tour_seed.py <folder>

CI then starts a second `serve --fake` on that folder for the ScreenshotTour UI test, so the
other UI tests keep their empty backend. Refuses a folder that already holds a database, so it
can never write made-up data into a real one.
"""

from __future__ import annotations

import sys
from pathlib import Path


def main(argv: list[str]) -> int:
    if len(argv) != 1:
        print(__doc__.strip(), file=sys.stderr)
        return 2
    folder = Path(argv[0])
    if folder.exists() and any(folder.iterdir()):
        print(
            f"{folder} is not empty; the tour seeds only a new folder.", file=sys.stderr
        )
        return 1
    folder.mkdir(parents=True, exist_ok=True)
    from sidekick.demo_data import seed_tour

    conn = seed_tour(folder)
    reminders = conn.execute(
        "SELECT COUNT(*) FROM reminders WHERE done_at IS NULL"
    ).fetchone()[0]
    captures = conn.execute("SELECT COUNT(*) FROM captures").fetchone()[0]
    conn.close()
    print(f"Seeded {folder}: {captures} captures, {reminders} open reminders.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
