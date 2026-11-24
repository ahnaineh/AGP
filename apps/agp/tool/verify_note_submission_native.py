#!/usr/bin/python3
"""Replay a saved note against the relocated synthetic AOT desktop build."""
import ctypes
import json
import os
import re
from pathlib import Path
import sqlite3
import subprocess
import sys
import tempfile
import time

from verify_desktop_capture import Fixture, NOTEBOOK, OVERLAY, Screen, TrayWatcher, assert_clean_exit, wait
from verify_desktop_notes import Keyboard, seed_routes

RAW = "we needs send report before noon"
REVISED = "We need to send the report before noon."


def run(binary, output, runtime):
    fixture = Fixture(runtime, output)
    data = output / "workspace-data"
    fixture.env.update({
        "XDG_DATA_HOME": str(data),
        "XDG_CONFIG_HOME": str(output / "config"),
        "XDG_CACHE_HOME": str(output / "cache"),
        "AGP_NATIVE_NOTE_REPLAY": str(output),
        "GIO_USE_VFS": "local",
    })
    workspace = data / "org.agp.notebook" / "workspace-v1"
    fixture.media = workspace / "media"
    fixture.selection = workspace / "capture-routes-v1.json"
    screen = Screen(output)
    keyboard = Keyboard(screen)
    tray = None

    def rows(sql, args=()):
        with sqlite3.connect(f"file:{workspace / 'meeting-notes.sqlite'}?mode=ro", uri=True) as db:
            return db.execute(sql, args).fetchall()

    def note(body):
        result = rows(
            "SELECT id, meeting_id, revision, offset_ms, epoch, author FROM notes WHERE body=?",
            (body,),
        )
        return result[0] if result else None

    def focus(window):
        screen.x11.XRaiseWindow.argtypes = [ctypes.c_void_p, ctypes.c_ulong]
        screen.x11.XRaiseWindow(screen.display, window)
        keyboard.focus(window)

    def window_bounds(window):
        geometry = subprocess.check_output(["xwininfo", "-id", hex(window)], text=True)
        x, y, width, height = (
            int(re.search(label + r":\s+(-?\d+)", geometry)[1])
            for label in ("Absolute upper-left X", "Absolute upper-left Y", "Width", "Height")
        )
        return x, y, x + width, y + height

    def overlay_point(label, overlay):
        return wait(
            lambda: screen.locate(
                label, bounds=window_bounds(overlay), scale=3, contrast=True,
            ),
            f"{label!r} in capture overlay",
        )

    try:
        fixture.start_graph()
        seed_routes(fixture)
        tray = TrayWatcher()
        app = fixture.spawn([str(binary)], "release-app")
        notebook = wait(lambda: screen.window(NOTEBOOK), "notebook window")
        focus(notebook)
        screen.click_in("Settings", (48, 660, 180, 718))
        # Crop the settings text so OCR keeps the label on a single line.
        screen.click("Memory & notes")
        screen.click("Suggest note wording on save")
        screen.screenshot("01-session-opt-in")
        screen.click_in("Chat", (47, 130, 135, 174))

        tray.click("Start meeting")
        overlay = wait(lambda: screen.window(OVERLAY), "capture overlay")
        # There is no desktop window manager on this private Xvfb server.
        # Leave room for GTK to grow its overlay as the editor and list open.
        screen.x11.XMoveWindow.argtypes = [
            ctypes.c_void_p, ctypes.c_ulong, ctypes.c_int, ctypes.c_int,
        ]
        screen.x11.XMoveWindow(screen.display, overlay, 900, 120)
        focus(overlay)
        screen.click_at(*overlay_point("Notes", overlay))
        x, y = overlay_point("Meeting note", overlay)
        screen.click_at(x, y + 35)
        keyboard.focus(overlay)
        keyboard.type(RAW)
        overlay_point("Attach audio time", overlay)
        time.sleep(0.8)
        x, y = overlay_point("Clear editor", overlay)
        screen.click_at(x + 120, y)
        saved = wait(lambda: note(RAW), "original saved during recording")
        assert saved[3] > 0 and saved[4] == "initial" and saved[5] == "user", saved
        overlay_point("Prior notes", overlay)
        overlay_point("we needs send report", overlay)
        assert len(fixture.nodes("agp-capture-")) == 1
        assert not (output / "mock-request.json").exists()
        screen.screenshot("02-prior-notes-while-recording")

        tray.click("Stop capture")
        wait(lambda: not screen.window(OVERLAY), "capture stopped")
        wait(lambda: (output / "mock-request.json").exists(), "automatic suggestion request")
        assert note(RAW) == saved
        tray.click("Open notebook")
        focus(notebook)
        screen.see("Recording ended")
        screen.screenshot("03-ready-nonmodal")
        screen.click_in("Notes", (900, 0, 1200, 185))
        screen.see_in("Suggestion ready", (270, 190, 980, 650))
        screen.click_in("Review", (270, 190, 980, 650))
        screen.see("Review note wording")
        screen.see("We need to send the report before noon")
        screen.see("Transcript context")
        assert note(RAW) == saved and note(REVISED) is None
        screen.screenshot("04-review-before-accept")
        screen.click_filled((806, 530, 917, 570))
        updated = wait(lambda: note(REVISED), "accepted revision")
        assert updated[:2] == saved[:2] and updated[2] != saved[2]
        assert updated[3:] == saved[3:]
        lineage = rows(
            "SELECT previous_revision, previous_body, context FROM note_suggestion_revisions",
        )
        assert len(lineage) == 1 and lineage[0][:2] == (saved[2], RAW)
        assert json.loads(lineage[0][2])[0]["id"].startswith("asr/")
        screen.see_in("Open accepted transcript context", (290, 240, 935, 650))
        screen.screenshot("05-accepted-meeting-note")
        tray.click("Quit AGP")
        assert_clean_exit(app)
        (output / "verified.json").write_text(json.dumps({
            "anchor_ms": saved[3],
            "original": RAW,
            "accepted": REVISED,
            "original_revision": saved[2],
            "accepted_revision": updated[2],
            "recording_previous_list": True,
            "requests": 1,
            "transport": "deterministic fixture",
            "clean_exit": True,
        }, indent=2) + "\n")
    except Exception:
        screen.screenshot("failure")
        raise
    finally:
        if tray is not None:
            tray.close()
        fixture.close()


if __name__ == "__main__":
    if len(sys.argv) == 3:
        binary, output = map(lambda arg: Path(arg).resolve(), sys.argv[1:])
        output.mkdir(parents=True, exist_ok=False)
        # PipeWire and X11 require UNIX-domain sockets. All test data stays
        # with the staged output.
        with tempfile.TemporaryDirectory(prefix="agp-note-sockets-", dir="/dev/shm") as runtime:
            subprocess.run([
                "xvfb-run", "-a", "-s", "-screen 0 1600x950x24", "dbus-run-session", "--",
                sys.executable, __file__, str(binary), str(output), runtime,
            ], env=dict(os.environ, XDG_RUNTIME_DIR=runtime, TMPDIR=runtime,
                        GDK_BACKEND="x11", GSETTINGS_BACKEND="memory",
                        GTK_THEME="Adwaita"), check=True)
    elif len(sys.argv) == 4:
        run(Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3]))
    else:
        sys.exit("Usage: verify_note_submission_native.py APP_BINARY NEW_OUTPUT_DIR")
