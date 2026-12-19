"""The screenshot tour's data and pictures: scripts/tour_seed.py and scripts/ci_screenshots.py."""

import importlib.util
import json
from pathlib import Path

from sidekick import brain_job

ROOT = Path(__file__).resolve().parents[2]


def _load(name: str):
    spec = importlib.util.spec_from_file_location(name, ROOT / "scripts" / f"{name}.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


tour_seed = _load("tour_seed")
shots = _load("ci_screenshots")

UUID = "0A1B2C3D-4E5F-6071-8293-A4B5C6D7E8F9"


def test_the_tour_seed_fills_a_new_folder_with_reminders_and_saves(tmp_path):
    folder = tmp_path / "tour"
    assert tour_seed.main([str(folder)]) == 0
    from sidekick.config import Settings
    from sidekick.db import connect

    conn = connect(Settings(bearer_token="t", data_dir=folder).db_path)
    texts = [r["text"] for r in brain_job.open_reminders(conn)]
    captures = conn.execute("SELECT COUNT(*) FROM captures").fetchone()[0]
    conn.close()
    assert captures >= 10
    assert any("stained receipt" in t for t in texts), texts
    assert "Call the dentist about the cleaning" in texts


def test_the_tour_seed_refuses_a_folder_that_has_data(tmp_path):
    (tmp_path / "sidekick.db").write_text("real data")
    assert tour_seed.main([str(tmp_path)]) == 1
    assert (tmp_path / "sidekick.db").read_text() == "real data"


def _export(folder: Path, test: str, names: list[str], ext: str = ".png") -> None:
    folder.mkdir(parents=True, exist_ok=True)
    attachments = []
    for index, name in enumerate(names):
        exported = f"{index:02d}-{UUID}{ext}"
        (folder / exported).write_bytes(b"\x89PNG" + name.encode())
        human = f"{name}_{index}_{UUID}{ext}"
        attachments.append({"exportedFileName": exported, "suggestedHumanReadableName": human})
    manifest = [{"testIdentifier": test, "attachments": attachments}]
    (folder / "manifest.json").write_text(json.dumps(manifest), encoding="utf-8")


def test_tour_pictures_keep_the_names_the_test_gave_them(tmp_path):
    test = tmp_path / "test"
    _export(test, "ScreenshotTour/testTour()", ["01 Home ready", "10 Status: top"])
    other = tmp_path / "other"
    _export(other, "RoundAUITests/testSaveThat()", ["Screen after the failure"])
    out = tmp_path / "out"
    names = shots.collect([test, other], out)
    assert names == ["01 Home ready", "10 Status- top"]
    assert (out / "01 Home ready.png").read_bytes() == b"\x89PNG01 Home ready"
    assert not (out / "Screen after the failure.png").exists()


def test_a_retry_only_fills_in_pictures_the_first_run_lacked(tmp_path):
    first = tmp_path / "test"
    _export(first, "ScreenshotTour/testTour()", ["01 Home ready"])
    retry = tmp_path / "retry"
    _export(retry, "ScreenshotTour/testTour()", ["01 Home ready", "02 Home listening"])
    out = tmp_path / "out"
    names = shots.collect([first, retry, tmp_path / "missing"], out)
    assert names == ["01 Home ready", "02 Home listening"]
    assert (out / "01 Home ready.png").read_bytes() == b"\x89PNG01 Home ready"


def test_move_takes_the_tour_pictures_out_of_the_logs(tmp_path):
    """--move: the full-size tour pictures leave the exported folder, so the logs artifact
    doesn't upload them a second time. Other tests' attachments stay."""
    test = tmp_path / "test"
    _export(test, "ScreenshotTour/testTour2()", ["01 Home ready"])
    other = tmp_path / "other"
    _export(other, "RoundAUITests/testSaveThat()", ["Screen after the failure"])
    out = tmp_path / "out"
    assert shots.main(["--move", str(test), str(other), str(out)]) == 0
    assert (out / "01 Home ready.png").exists()
    assert not list(test.glob("*.png"))
    assert len(list(other.glob("*.png"))) == 1


def test_pictures_that_are_not_png_keep_their_type(tmp_path):
    test = tmp_path / "test"
    _export(test, "ScreenshotTour/testTour2()", ["01 Home ready"], ext=".jpeg")
    out = tmp_path / "out"
    assert shots.collect([test], out) == ["01 Home ready"]
    assert (out / "01 Home ready.jpeg").exists()
