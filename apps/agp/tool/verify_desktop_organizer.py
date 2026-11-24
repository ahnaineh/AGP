#!/usr/bin/python3
"""Verify the built Linux organizer against a persisted workspace on private X11."""
import ctypes as c
import os
from pathlib import Path
import sqlite3
import subprocess
import sys
import tempfile
import time

from verify_desktop_capture import NOTEBOOK, Screen, assert_clean_exit, stop, wait


CAPTURE = "capture-1795080000000000-abc123"
MEETING = "rollover review"


class OrganizerScreen(Screen):
    def type_keys(self, *keys):
        self.x11.XSetInputFocus.argtypes = [c.c_void_p, c.c_ulong, c.c_int, c.c_ulong]
        self.x11.XStringToKeysym.argtypes = [c.c_char_p]
        self.x11.XStringToKeysym.restype = c.c_ulong
        self.x11.XKeysymToKeycode.argtypes = [c.c_void_p, c.c_ulong]
        self.x11.XKeysymToKeycode.restype = c.c_uint
        self.xtst.XTestFakeKeyEvent.argtypes = [c.c_void_p, c.c_uint, c.c_int, c.c_ulong]
        self.x11.XSetInputFocus(self.display, self.window(NOTEBOOK), 1, 0)
        for key in keys:
            keysym = self.x11.XStringToKeysym(key.encode())
            keycode = self.x11.XKeysymToKeycode(self.display, keysym)
            assert keycode, key
            self.xtst.XTestFakeKeyEvent(self.display, keycode, 1, 0)
            self.xtst.XTestFakeKeyEvent(self.display, keycode, 0, 0)
        self.x11.XFlush(self.display)
        time.sleep(0.25)


def read_membership(database):
    with sqlite3.connect(database) as connection:
        rows = connection.execute(
            "SELECT meeting_id, recording_id, start_ms, end_ms "
            "FROM current_membership ORDER BY 1, 2, 3"
        ).fetchall()
        archive = connection.execute(
            "SELECT recording_id, start_ms, end_ms, text, track_id, revision "
            "FROM current_segments ORDER BY recording_id"
        ).fetchall()
        return rows, archive


def run(binary, output, runtime):
    database = runtime / "data/org.agp.notebook/workspace-v1/meeting-records-v1.sqlite"
    before, archive = read_membership(database)
    assert len(before) == len(archive) == 2
    screen = OrganizerScreen(output)
    process = None

    def launch(name):
        with (output / f"{name}.log").open("wb") as log:
            return subprocess.Popen([binary], stdout=log, stderr=subprocess.STDOUT)

    try:
        process = launch("first-launch")
        screen.click_in("Meetings", (48, 150, 195, 218))
        screen.click("Meeting records")
        screen.see("Saved speaker correction")
        screen.see("Alex")
        screen.screenshot("01-archive")

        # GTK/X11 has no window manager in this fixture. The native window is
        # 1280x720 at the origin. Detect filled buttons by the app theme color.
        screen.click_filled((10, 52, 300, 140))
        screen.see("New meeting")
        screen.type_keys(*["space" if key == " " else key for key in MEETING], "Return")
        screen.see("This meeting has no recordings yet")

        screen.click_at(210, 188)
        screen.see("2 track timelines")
        screen.screenshot("02-capture-picker")
        screen.click("2 track timelines")
        screen.see("Recording intervals")
        screen.see("of known audio")
        screen.click_at(480, 376)
        screen.type_keys("End", "BackSpace", "2", "9")
        screen.click_at(720, 376)
        screen.type_keys("End", *(["BackSpace"] * len("60.25")), "3", "1")
        screen.screenshot("03-cross-boundary-edit")
        screen.click_at(835, 478)

        expected = before + [(MEETING, f"capture/{CAPTURE}", 29000, 31000)]
        wait(lambda: read_membership(database) == (expected, archive), "saved 29–31 s interval")
        screen.see("gap from frame 1440000")
        screen.see("across 2 WAVs")
        screen.see("frames 1392000-1439999")
        screen.screenshot("04-saved-gap-and-coverage")
        screen.close_notebook()
        assert_clean_exit(process)

        process = launch("reopened")
        screen.click_in("Meetings", (48, 150, 195, 218))
        screen.click("Meeting records")
        screen.see(MEETING)
        screen.see("gap from frame 1440000")
        screen.see("across 2 WAVs")
        screen.screenshot("05-reopened")
        screen.close_notebook()
        assert_clean_exit(process)
        assert read_membership(database) == (expected, archive)
        print("Native Linux organizer saved 29–31 s across two microphone WAVs, "
              "showed the playback gap, and retained the archive and interval after restart.")
    except Exception:
        screen.screenshot("failure")
        raise
    finally:
        if process is not None:
            stop(process)


if __name__ == "__main__":
    if len(sys.argv) == 3:
        binary = Path(sys.argv[1]).resolve(strict=True)
        output = Path(sys.argv[2]).resolve()
        output.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(prefix="agp-organizer-native-") as directory:
            runtime = Path(directory)
            workspace = runtime / "data/org.agp.notebook/workspace-v1"
            subprocess.run(
                ["dart", "run", "tool/fixtures/organizer_media.dart", workspace],
                check=True,
            )
            env = {key: value for key, value in os.environ.items()
                   if key in ("PATH", "LANG", "USER", "LOGNAME", "HOME")}
            env.update(
                XDG_RUNTIME_DIR=directory,
                XDG_DATA_HOME=str(runtime / "data"),
                PIPEWIRE_RUNTIME_DIR=directory,
                PIPEWIRE_REMOTE="no-audio",
                AGP_PRIVATE_ORGANIZER_CHECK=directory,
            )
            subprocess.run([
                "xvfb-run", "-a", "-s", "-screen 0 1600x900x24",
                "dbus-run-session", "--", sys.executable, __file__,
                binary, output, runtime,
            ], env=env, check=True)
    elif len(sys.argv) == 4 and os.environ.get("AGP_PRIVATE_ORGANIZER_CHECK") == sys.argv[3]:
        run(*(Path(arg) for arg in sys.argv[1:]))
    else:
        sys.exit("Usage: verify_desktop_organizer.py APP_BINARY OUTPUT_DIRECTORY")
