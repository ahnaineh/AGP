#!/usr/bin/python3
"""Exercise the native notes overlay with a private X11 and PipeWire desktop."""

import ctypes as c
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


class Keyboard:
    def __init__(self, screen):
        self.screen = screen
        screen.x11.XStringToKeysym.argtypes = [c.c_char_p]
        screen.x11.XStringToKeysym.restype = c.c_ulong
        screen.x11.XKeysymToKeycode.argtypes = [c.c_void_p, c.c_ulong]
        screen.xtst.XTestFakeKeyEvent.argtypes = [
            c.c_void_p, c.c_uint, c.c_int, c.c_ulong,
        ]

    def focus(self, window):
        screen = self.screen
        screen.x11.XSetInputFocus.argtypes = [c.c_void_p, c.c_ulong, c.c_int, c.c_ulong]
        screen.x11.XSetInputFocus(screen.display, window, 1, 0)
        screen.x11.XFlush(screen.display)

    def key(self, symbol, down):
        screen = self.screen
        keysym = screen.x11.XStringToKeysym(symbol.encode())
        code = screen.x11.XKeysymToKeycode(screen.display, keysym)
        assert code, symbol
        screen.xtst.XTestFakeKeyEvent(screen.display, code, down, 0)
        screen.x11.XFlush(screen.display)

    def type(self, text, replace=False):
        if replace:
            self.key("Control_L", 1)
            self.key("a", 1)
            self.key("a", 0)
            self.key("Control_L", 0)
        for char in text:
            symbol = "space" if char == " " else char
            self.key(symbol, 1)
            self.key(symbol, 0)


def active_window():
    output = subprocess.check_output(["xprop", "-root", "_NET_ACTIVE_WINDOW"], text=True)
    match = re.search(r"window id # (0x[0-9a-f]+)", output)
    return int(match[1], 16) if match else None


def widget_at(screen, label, dy=0):
    x, y = screen.see(label)
    screen.click_at(x, y + dy)


def save_overlay_note(screen):
    x, y = screen.see("Clear editor")
    screen.click_at(x + 120, y)


def seed_routes(fixture):
    graph = fixture.graph()
    core = next(item for item in graph if item["type"] == "PipeWire:Interface:Core")
    source = next(item for item in graph if
                  item.get("info", {}).get("props", {}).get("node.description") == "Synthetic Mic")
    fixture.selection.parent.mkdir(parents=True, exist_ok=True)
    fixture.selection.write_text(json.dumps({"version": 1, "routes": [{
        "kind": "microphone",
        "channels": 1,
        "cookie": core["info"]["cookie"],
        "serial": source["info"]["props"]["object.serial"],
    }]}))


def run(binary, output, runtime, wm):
    fixture = Fixture(runtime, output)
    screen = Screen(output)
    keyboard = Keyboard(screen)
    tray = None

    def query(filename, sql, values=()):
        path = fixture.selection.parent / filename
        with sqlite3.connect(f"file:{path}?mode=ro", uri=True) as db:
            return db.execute(sql, values).fetchall()

    def note(text):
        rows = query("meeting-notes.sqlite", """
          SELECT meeting_id, offset_ms, epoch FROM notes WHERE body=?
        """, (text,))
        return rows[0] if rows else None

    try:
        fixture.spawn([wm], "window-manager", dict(os.environ, OPENBOX_HOME=str(runtime)))
        wait(lambda: "_NET_SUPPORTING_WM_CHECK(WINDOW)" in subprocess.check_output(
            ["xprop", "-root", "_NET_SUPPORTING_WM_CHECK"], text=True
        ), "active window manager")
        fixture.start_graph()
        seed_routes(fixture)
        tray = TrayWatcher()
        app = fixture.spawn([str(binary)], "first-launch")
        wait(lambda: screen.window(NOTEBOOK), "notebook")
        fixture.spawn(["xmessage", "-title", "Other app", "-geometry", "1580x820+0+0",
                       "Another desktop app"], "other-app")
        other = wait(lambda: screen.window("Other app"), "other app")
        wait(lambda: active_window() == other, "other app focused")
        tray.click("Start meeting")
        wait(lambda: screen.window(OVERLAY), "recording overlay")
        assert active_window() == other
        screen.click("Notes")
        screen.see("Meeting note")
        widget_at(screen, "Meeting note", 35)
        keyboard.type("first note")
        screen.see("Attach audio time")
        time.sleep(1.1)
        save_overlay_note(screen)
        first = wait(lambda: note("first note"), "first note saved")
        assert first[1] > 0 and first[2] == "initial", first

        screen.click("Prior notes")
        screen.see("first note")
        screen.click("Edit note")
        keyboard.type("edited note", replace=True)
        save_overlay_note(screen)
        assert wait(lambda: note("edited note"), "edit saved") == first
        screen.screenshot("01-overlay-over-other-app")

        screen.click("Pause")
        screen.see("Recording paused")
        wait(lambda: not fixture.nodes("agp-capture-"), "paused recorders")
        widget_at(screen, "Meeting note", 35)
        keyboard.type("paused note")
        screen.see("No recording time")
        save_overlay_note(screen)
        assert wait(lambda: note("paused note"), "paused note") == (first[0], None, None)

        pause_started = time.monotonic()
        time.sleep(3)
        screen.click("Resume")
        screen.see("Recording meeting")
        wait(lambda: len(fixture.nodes("agp-capture-")) == 1, "resumed recorder")
        widget_at(screen, "Meeting note", 35)
        keyboard.type("resumed note")
        screen.see("Attach audio time")
        save_overlay_note(screen)
        resumed = wait(lambda: note("resumed note"), "resumed note saved")
        assert resumed[0] == first[0] and resumed[2].startswith("resume-"), resumed
        assert time.monotonic() - pause_started >= 3
        tray.click("Stop capture")
        wait(lambda: not screen.window(OVERLAY), "capture ended")
        epochs = fixture.catalog()
        assert len(epochs) == 2 and all(row[1] == "ready" for row in epochs), epochs
        before = next(row for row in epochs if row[0]["epochId"] == "initial")
        after = next(row for row in epochs if row[0]["epochId"].startswith("resume-"))
        assert after[0]["startFrame"] == before[2], epochs
        assert before[2] * 1000 // 48000 <= resumed[1] <= (before[2] + after[2]) * 1000 // 48000
        tray.click("Quit AGP")
        assert_clean_exit(app)

        registrations = len(tray.registrations)
        app = fixture.spawn([str(binary)], "reopened")
        wait(lambda: len(tray.registrations) > registrations, "new tray registration")
        tray.click("Open notebook")
        screen.see("Recording started")
        screen.see("Recording ended")
        screen.see("Saved 2 audio segments")
        assert note("edited note") == first
        assert note("resumed note") == resumed
        assert note("paused note") == (first[0], None, None)
        screen.screenshot("02-chat-after-relaunch")
        screen.click("Notes")
        screen.see("resumed note")
        x, y = screen.see("Add a meeting note")
        screen.click_at(x, y)
        wait(lambda: active_window() == screen.window(NOTEBOOK), "notebook editor focused")
        keyboard.focus(screen.window(NOTEBOOK))
        keyboard.type("postmeeting note")
        screen.see("postmeeting note")
        # The theme uses white lettering against the filled button.
        screen.click_at(x + 360, y + 72)
        assert wait(lambda: note("postmeeting note"), "postmeeting note") == (first[0], None, None)
        screen.screenshot("03-postmeeting-notes")
        screen.click("Close")
        screen.close_notebook()
        wait(lambda: not screen.window(NOTEBOOK), "notebook hidden to tray")

        tray.click("Start meeting")
        wait(lambda: screen.window(OVERLAY), "new recording overlay")
        screen.click("Notes")
        screen.click("Prior notes")
        screen.see("No saved notes yet")
        widget_at(screen, "Meeting note", 35)
        keyboard.type("new capture")
        screen.see("Attach audio time")
        x, y = screen.see("Attach audio time")
        screen.click_at(x - 65, y)
        save_overlay_note(screen)
        new_capture = wait(lambda: note("new capture"), "new capture's unanchored note")
        assert new_capture[0] != first[0] and new_capture[1:] == (None, None)
        tray.click("Stop capture")
        wait(lambda: not screen.window(OVERLAY), "second capture ended")
        (output / "verified.json").write_text(json.dumps({
            "first_anchor_ms": first[1],
            "resumed_anchor_ms": resumed[1],
            "before_pause_frames": before[2],
            "after_resume_frames": after[2],
            "paused_and_manual_anchors": None,
            "restart_used_new_recording": True,
        }, indent=2) + "\n")
        tray.click("Quit AGP")
        assert_clean_exit(app)
        print("Native overlay, pause/resume, edit, persistent timeline and manual note verified.", flush=True)
    except Exception:
        screen.screenshot("failure")
        raise
    finally:
        if tray is not None:
            tray.close()
        fixture.close()


if __name__ == "__main__":
    if len(sys.argv) == 4:
        binary, output, wm = (Path(value).resolve() for value in sys.argv[1:])
        output.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(prefix="agp-notes-desktop-", ignore_cleanup_errors=True) as directory:
            env = dict(os.environ, XDG_RUNTIME_DIR=directory,
                       AGP_PRIVATE_NOTES_CHECK=directory)
            subprocess.run([
                "xvfb-run", "-a", "-s", "-screen 0 1600x900x24",
                "dbus-run-session", "--", sys.executable, __file__,
                str(binary), str(output), directory, str(wm),
            ], env=env, check=True)
    elif len(sys.argv) == 5 and os.environ.get("AGP_PRIVATE_NOTES_CHECK") == sys.argv[3]:
        run(Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3]), sys.argv[4])
    else:
        sys.exit("Usage: verify_desktop_notes.py APP_BINARY OUTPUT_DIR WINDOW_MANAGER")
