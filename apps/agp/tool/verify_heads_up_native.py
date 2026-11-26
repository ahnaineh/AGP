#!/usr/bin/python3
"""Exercise the Linux capture overlay and Meetings review with synthetic input."""
import ctypes
import json
import os
from pathlib import Path
import re
import sqlite3
import subprocess
import sys
import tempfile
import time

from verify_desktop_capture import (
    Fixture, NOTEBOOK, OVERLAY, Screen, TrayWatcher, assert_clean_exit, wait,
)
from verify_desktop_notes import Keyboard, seed_routes


def run(binary, output, runtime):
    fixture = Fixture(runtime, output)
    # Keep the isolated X11 replay off the LLVM software renderer. Its worker
    # crashed intermittently during tray shutdown on this verification host.
    fixture.env.setdefault("GALLIUM_DRIVER", "softpipe")
    data = output / "workspace-data"
    fixture.env.update({
        "XDG_DATA_HOME": str(data),
        "XDG_CONFIG_HOME": str(output / "config"),
        "XDG_CACHE_HOME": str(output / "cache"),
        "AGP_HEADS_UP_REPLAY": str(output),
    })
    workspace = data / "org.agp.notebook" / "workspace-v1"
    fixture.selection = workspace / "capture-routes-v1.json"
    screen = Screen(output)
    keyboard = Keyboard(screen)
    tray = None

    def rows(sql):
        path = workspace / "heads-up-v1.sqlite"
        try:
            with sqlite3.connect(f"file:{path}?mode=ro", uri=True) as db:
                return db.execute(sql).fetchall()
        except sqlite3.OperationalError:
            return []

    def items():
        return [json.loads(value) for value, in rows("SELECT payload FROM items")]

    def release(n):
        path = output / "release-turn"
        staging = path.with_suffix(".tmp")
        staging.write_text(str(n))
        staging.replace(path)

    def current_kind(kind):
        return next((item for item in items() if item["history"][-1]["kind"] == kind), None)

    def window_bounds(window):
        geometry = subprocess.check_output(["xwininfo", "-id", hex(window)], text=True)
        x, y, width, height = (
            int(re.search(label + r":\s+(-?\d+)", geometry)[1])
            for label in ("Absolute upper-left X", "Absolute upper-left Y", "Width", "Height")
        )
        return x, y, x + width, y + height

    def see_review(label):
        return screen.see_in(label, (300, 30, 980, 690))

    def click_review(label):
        screen.click_at(*see_review(label))
        time.sleep(0.35)

    def focus(window):
        screen.x11.XRaiseWindow.argtypes = [ctypes.c_void_p, ctypes.c_ulong]
        screen.x11.XRaiseWindow(screen.display, window)
        keyboard.focus(window)

    try:
        release(0)
        fixture.start_graph()
        seed_routes(fixture)
        tray = TrayWatcher()
        app = fixture.spawn([str(binary)], "native")
        notebook = wait(lambda: screen.window(NOTEBOOK), "notebook window", 60)
        focus(notebook)
        _, toolbar_top, toolbar_right, _ = window_bounds(notebook)
        screen.click_at(toolbar_right - 90, toolbar_top + 24)
        screen.click("Live heads-up")
        wait(lambda: rows("SELECT enabled FROM options") == [(1,)], "heads-up opt-in")
        screen.click("Close")
        tray.click("Start meeting")
        overlay = wait(lambda: screen.window(OVERLAY), "capture overlay")
        screen.x11.XMoveWindow.argtypes = [
            ctypes.c_void_p, ctypes.c_ulong, ctypes.c_int, ctypes.c_int,
        ]
        screen.x11.XMoveWindow(screen.display, overlay, 910, 78)
        wait(lambda: fixture.nodes("agp-capture-"), "PipeWire recorder")
        release(1)
        proposal = wait(lambda: current_kind("proposal"), "durable proposal")
        screen.x11.XMoveWindow(screen.display, overlay, 825, 725)
        screen.x11.XFlush(screen.display)
        assert not screen.locate("follow-up", bounds=window_bounds(overlay), scale=3)
        assert not screen.locate("Meeting heads-up", bounds=(220, 100, 880, 670))
        screen.screenshot("01-proposal-quiet")
        release(2)
        agreement = wait(lambda: current_kind("agreed"), "durable agreement")
        assert agreement["id"] == proposal["id"]
        point = screen.see_in("1 follow-up", window_bounds(overlay))
        assert not screen.locate("Meeting heads-up", bounds=(220, 100, 880, 670))
        screen.screenshot("02-quiet-overlay")
        screen.click_at(*point)
        focus(notebook)
        see_review("Meeting heads-up")
        see_review("Agreement")
        click_review("Book the venue for Friday")
        assert "Friday is agreed" in agreement["history"][-1]["sources"][-1]["quote"]
        click_review("Earlier versions")
        screen.screenshot("03-agreement-with-proposal")
        click_review("Earlier versions")
        release(3)
        correction = wait(lambda: current_kind("corrected"), "durable correction")
        assert correction["id"] == proposal["id"]
        see_review("Venue moved to Monday")
        screen.screenshot("04-correction")
        click_review("Venue moved to Monday")
        release(4)
        action = wait(lambda: current_kind("action"), "durable action")
        click_review("Send the agenda")
        see_review("will send the agenda to")
        click_review("Edit title")
        see_review("Edit follow-up title")
        screen.click_at(620, 350)
        keyboard.type("send agenda to team", replace=True)
        keyboard.key("Return", 1)
        keyboard.key("Return", 0)
        wait(lambda: any(item["id"] == action["id"] and item["edit"] == "send agenda to team"
                         for item in items()), "saved user edit")
        release(5)
        conflict = wait(lambda: current_kind("conflict"), "durable conflict")
        assert conflict["id"] == proposal["id"]
        release(7)
        wait(lambda: rows("SELECT outcome FROM metrics WHERE outcome='quiet'"), "quiet chatter")
        click_review("Close")
        tray.click("Stop capture")
        wait(lambda: not screen.window(OVERLAY), "capture stopped")
        wait(lambda: ready_archive(workspace), "archived live transcript")
        screen.click_in("Meetings", (80, 0, 380, 55))
        screen.see_in("1 meeting in library", (0, 142, 270, 415))
        tray.click("Quit AGP")
        assert_clean_exit(app)

        app = fixture.spawn([str(binary)], "reopened")
        focus(wait(lambda: screen.window(NOTEBOOK), "reopened notebook", 60))
        screen.click_in("Meetings", (80, 0, 380, 55))
        screen.click("Meeting heads-up")
        see_review("send agenda to team")
        see_review("Venue date needs confirmation")
        click_review("Venue date needs confirmation")
        see_review("Conflicting accounts")
        see_review("confirmation says Tuesday")
        screen.screenshot("05-reopened-conflict-and-action")
        click_review("Venue date needs confirmation")
        click_review("send agenda to team")
        see_review("will send the agenda to")
        click_review("Dismiss")
        wait(lambda: any(item["id"] == action["id"] and item["dismissed"] for item in items()), "dismissal")
        click_review("Show dismissed")
        see_review("Dismissed")
        screen.screenshot("06-dismissed")
        click_review("Close")
        tray.click("Quit AGP")
        assert_clean_exit(app)
        requests = [
            json.loads(line) for line in (output / "detector-inputs.jsonl").read_text().splitlines()
        ]
        assert len(requests) == 6
        assert all(
            "unknown voice" not in turn["text"] and "interim-preview" not in turn["text"]
            for request in requests for turn in request["turns"]
        )
        evidence = {
            "transport": "scripted OpenAI Responses and Deepgram WebSocket",
            "stable_ids": {"venue": proposal["id"], "agenda": action["id"]},
            "requests": len(requests),
            "native_capture_passages": rows_from_archive(workspace),
            "metrics": [
                dict(zip(("outcome", "elapsed_ms", "received", "accepted"), row))
                for row in rows("SELECT outcome,elapsed_ms,received,accepted FROM metrics ORDER BY id")
            ],
        }
        (output / "verified.json").write_text(json.dumps(evidence, indent=2) + "\n")
    except Exception:
        screen.screenshot("failure")
        raise
    finally:
        if tray is not None:
            tray.close()
        fixture.close()


def ready_archive(workspace):
    try:
        return rows_from_archive(workspace) >= 6
    except sqlite3.OperationalError:
        return False


def rows_from_archive(workspace):
    with sqlite3.connect(f"file:{workspace / 'memory.sqlite'}?mode=ro", uri=True) as db:
        return db.execute("SELECT COUNT(*) FROM source_versions WHERE source_id LIKE 'asr/%'").fetchone()[0]


if __name__ == "__main__":
    if len(sys.argv) == 3:
        binary, output = map(lambda arg: Path(arg).resolve(), sys.argv[1:])
        output.mkdir(parents=True, exist_ok=False)
        with tempfile.TemporaryDirectory(prefix="agp-hu-", dir="/dev/shm") as runtime:
            subprocess.run([
                "xvfb-run", "-a", "-s", "-screen 0 1280x950x24", "dbus-run-session", "--",
                sys.executable, __file__, str(binary), str(output), runtime,
            ], env=dict(os.environ, XDG_RUNTIME_DIR=runtime, GTK_THEME="Adwaita",
                        GDK_BACKEND="x11", GSETTINGS_BACKEND="memory"), check=True)
    elif len(sys.argv) == 4:
        run(Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3]))
    else:
        sys.exit("Usage: verify_heads_up_native.py APP_BINARY NEW_OUTPUT_DIR")
