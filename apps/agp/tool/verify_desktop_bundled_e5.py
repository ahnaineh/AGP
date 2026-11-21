#!/usr/bin/python3
"""Exercise the extracted Linux x64 release in an isolated, offline workspace."""

import json
import math
from pathlib import Path
import sqlite3
import subprocess
import sys
import time

from verify_desktop_capture import NOTEBOOK, assert_clean_exit, stop, wait
from verify_desktop_organizer import OrganizerScreen


class EmbeddingScreen(OrganizerScreen):
    def see(self, label, occurrence=0):
        return wait(lambda: self.locate(label, occurrence), repr(label), seconds=60)


def run(binary, output, workspace):
    screen = EmbeddingScreen(output)
    preferences = workspace / "embeddings.json"
    database = workspace / "memory.sqlite"
    timings = {}
    process = None

    def launch(name):
        with (output / f"{name}.log").open("wb") as log:
            return subprocess.Popen([binary], stdout=log, stderr=subprocess.STDOUT)

    def coverage():
        if not database.exists():
            return None
        try:
            with sqlite3.connect(f"file:{database}?mode=ro", uri=True) as db:
                active = db.execute("SELECT generation_id FROM embedding_active").fetchone()
                if not active:
                    return None
                chunks = db.execute(
                    "SELECT source_id, vector FROM embedding_chunks "
                    "WHERE generation_id = ? AND vector IS NOT NULL ORDER BY ordinal",
                    active,
                ).fetchall()
                return active[0], chunks
        except sqlite3.OperationalError:
            return None

    def local_settings():
        screen.click("Settings")
        screen.click("Local embeddings")

    def search():
        screen.click("Meetings")
        screen.click("Find exact words across transcripts")
        screen.type_keys(*"telescope", "Return")
        screen.see("transcript matches")
        screen.see("synthetic-planning-transcript")

    def peak_rss(app):
        status = Path(f"/proc/{app.pid}/status").read_text()
        return int(next(line for line in status.splitlines()
                        if line.startswith("VmHWM:")).split()[1])

    def assert_local_worker(app, expected):
        maps = Path(f"/proc/{app.pid}/maps").read_text()
        mapped = [line.split(maxsplit=5)[-1] for line in maps.splitlines()
                  if "libonnxruntime.so.1.24.4" in line]
        if not expected:
            assert not mapped
            return
        model_dir = binary.parent / "data/embedding-models"
        assert mapped and all(Path(path).is_relative_to(model_dir) for path in mapped)

    assert not workspace.exists()
    assert [line.split(":")[0].strip() for line in
            Path("/proc/net/dev").read_text().splitlines()[2:]] == ["lo"]
    try:
        started = time.monotonic()
        process = launch("first-launch")
        wait(lambda: screen.window(NOTEBOOK), "notebook window", seconds=180)
        timings["launch_to_window_seconds"] = time.monotonic() - started
        wait(coverage, "automatic empty index", seconds=120)
        timings["launch_to_empty_index_seconds"] = time.monotonic() - started
        assert_local_worker(process, True)
        bundled_sqlite = binary.parent / "lib/libsqlite3.so"
        maps = Path(f"/proc/{process.pid}/maps").read_text().splitlines()
        assert any(line.split(maxsplit=5)[-1] == str(bundled_sqlite) for line in maps)
        timings["bundled_sqlite_loaded"] = True
        assert json.loads(preferences.read_text())["enabled"] is True
        assert "modelRoot" not in json.loads(preferences.read_text())

        screen.click("Meetings")
        screen.see("Import a transcript or add an example")
        # The standard Linux window is 1280x720 at the origin under Xvfb.
        # Tesseract can omit the label inside this outlined button.
        started = time.monotonic()
        screen.click_at(315, 253)
        generation, chunks = wait(
            lambda: (index if (index := coverage()) and index[1] else None),
            "automatic native vector", seconds=120,
        )
        timings["example_click_to_indexed_seconds"] = time.monotonic() - started
        assert len(chunks) == 1 and chunks[0][0] == "synthetic-planning-transcript"
        vector = json.loads(chunks[0][1])
        assert len(vector) == 384 and all(map(math.isfinite, vector))
        assert math.isclose(math.hypot(*vector), 1, abs_tol=1e-5)
        assert not (workspace / "embedding-models").exists()

        search()
        screen.screenshot("01-exact-search")
        local_settings()
        screen.see("sources indexed")
        _, header_y = screen.see("Local semantic retrieval")
        screen.click_at(470, header_y + 161)
        screen.see("Local model test passed")
        screen.screenshot("02-model-and-index")
        timings["first_process_peak_rss_kib"] = peak_rss(process)
        screen.close_notebook()
        assert_clean_exit(process)

        process = launch("reopened")
        local_settings()
        screen.see("sources indexed")
        assert_local_worker(process, True)
        assert coverage() == (generation, chunks)
        screen.screenshot("03-reopened-model")
        timings["reopened_process_peak_rss_kib"] = peak_rss(process)
        _, header_y = screen.see("Local semantic retrieval")
        screen.click_at(850, header_y + 267)
        wait(lambda: json.loads(preferences.read_text())["enabled"] is False,
             "saved opt-out")
        screen.close_notebook()
        assert_clean_exit(process)

        process = launch("off-reopened")
        local_settings()
        screen.see("Local embeddings off")
        screen.screenshot("04-off-after-restart")
        assert_local_worker(process, False)
        assert coverage() == (generation, chunks)
        screen.close_notebook()
        assert_clean_exit(process)
        timings.update(dimensions=len(vector), sources=1, chunks=len(chunks),
                       generation_id=generation, network_interfaces=["lo"])
        (output / "native-measurements.json").write_text(json.dumps(timings, indent=2) + "\n")
        print(json.dumps(timings, indent=2))
    except Exception:
        screen.screenshot("failure")
        raise
    finally:
        if process is not None:
            stop(process)


if __name__ == "__main__":
    binary_path, evidence, app_workspace = (Path(arg).resolve() for arg in sys.argv[1:])
    evidence.mkdir(parents=True, exist_ok=True)
    run(binary_path, evidence, app_workspace)
