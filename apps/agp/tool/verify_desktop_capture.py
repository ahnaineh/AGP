#!/usr/bin/python3
"""Exercise the built default Linux entrypoint on private X11, D-Bus and PipeWire."""
import ctypes as c
import csv
import hashlib
import io
import json
import math
import os
from pathlib import Path
import re
import shutil
import sqlite3
import struct
import subprocess
import sys
import threading
import time
import wave

from gi.repository import Gio, GLib
from PIL import ImageChops, ImageGrab, ImageOps


REMOTE = "agp-desktop-test"
NOTEBOOK = "AGP Meeting notebook"
OVERLAY = "AGP Meeting capture"


def wait(condition, description, seconds=15):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        result = condition()
        if result:
            return result
        time.sleep(0.15)
    raise AssertionError(f"Timed out waiting for {description}")


def assert_clean_exit(process):
    status = process.wait(12)
    assert status == 0, f"AGP exited with status {status}"


def stop(process):
    if process.poll() is None:
        process.terminate()
        try:
            process.wait(3)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait(3)


class ClientMessage(c.Structure):
    _fields_ = [
        ("type", c.c_int), ("serial", c.c_ulong), ("send_event", c.c_int),
        ("display", c.c_void_p), ("window", c.c_ulong),
        ("message_type", c.c_ulong), ("format", c.c_int), ("data", c.c_long * 5),
    ]


class Event(c.Union):
    _fields_ = [("message", ClientMessage), ("padding", c.c_long * 24)]


class Screen:
    def __init__(self, results):
        self.results = results
        self.x11 = c.CDLL("libX11.so.6")
        self.xtst = c.CDLL("libXtst.so.6")
        self.x11.XOpenDisplay.restype = c.c_void_p
        self.display = self.x11.XOpenDisplay(None)
        assert self.display
        self.x11.XInternAtom.argtypes = [c.c_void_p, c.c_char_p, c.c_int]
        self.x11.XInternAtom.restype = c.c_ulong
        self.x11.XSendEvent.argtypes = [
            c.c_void_p, c.c_ulong, c.c_int, c.c_long, c.POINTER(Event),
        ]
        self.x11.XFlush.argtypes = [c.c_void_p]
        self.xtst.XTestFakeMotionEvent.argtypes = [
            c.c_void_p, c.c_int, c.c_int, c.c_int, c.c_ulong,
        ]
        self.xtst.XTestFakeButtonEvent.argtypes = [
            c.c_void_p, c.c_uint, c.c_int, c.c_ulong,
        ]

    @staticmethod
    def window(title):
        tree = subprocess.check_output(["xwininfo", "-root", "-tree"], text=True)
        for match in re.finditer(r'(0x[0-9a-f]+) "' + re.escape(title) + r'"', tree):
            attributes = subprocess.run(["xwininfo", "-id", match[1]], text=True, capture_output=True)
            if "IsViewable" in attributes.stdout:
                return int(match[1], 16)
        return None

    def click_overlay_primary(self):
        window = wait(lambda: self.window(OVERLAY), OVERLAY)
        geometry = subprocess.check_output(["xwininfo", "-id", hex(window)], text=True)
        dimensions = [
            int(re.search(label + r":\s+(-?\d+)", geometry)[1])
            for label in ("Absolute upper-left X", "Absolute upper-left Y", "Width", "Height")
        ]
        x, y, width, height = dimensions
        self.click_at(x + width - 63, y + height - 30)

    def close_notebook(self):
        window = wait(lambda: self.window(NOTEBOOK), NOTEBOOK)
        event = Event()
        event.message.type = 33  # ClientMessage
        event.message.display = self.display
        event.message.window = window
        event.message.message_type = self.x11.XInternAtom(self.display, b"WM_PROTOCOLS", 0)
        event.message.format = 32
        event.message.data[0] = self.x11.XInternAtom(self.display, b"WM_DELETE_WINDOW", 0)
        assert self.x11.XSendEvent(self.display, window, 0, 0, c.byref(event))
        self.x11.XFlush(self.display)

    def screenshot(self, name):
        ImageGrab.grab().save(self.results / f"{name}.png")

    def locate(self, label, occurrence=0, *, bounds=None, scale=1, contrast=False):
        image = ImageGrab.grab(bbox=bounds)
        image.save(self.results / "last-screen.png")
        ocr = self.results / "ocr.png"
        image = ImageOps.grayscale(image)
        if contrast:
            image = ImageOps.autocontrast(image)
        if scale == 1 and not contrast:
            image = image.point(lambda value: 0 if 25 < value < 205 else 255)
        else:
            image = image.resize((image.width * scale, image.height * scale))
        image.save(ocr)
        output = subprocess.check_output(
            ["tesseract", str(ocr), "stdout", "--psm", "11", "tsv"],
            text=True, stderr=subprocess.DEVNULL,
        )
        lines = {}
        for row in csv.DictReader(io.StringIO(output), delimiter="\t", quoting=csv.QUOTE_NONE):
            if row["text"].strip():
                key = tuple(row[field] for field in ("block_num", "par_num", "line_num"))
                lines.setdefault(key, []).append(row)
        matches = []
        phrase = label.casefold().split()
        for words in lines.values():
            for index in range(len(words) - len(phrase) + 1):
                span = words[index:index + len(phrase)]
                if [word["text"].strip(".,?").casefold() for word in span] == phrase:
                    left = int(span[0]["left"])
                    right = int(span[-1]["left"]) + int(span[-1]["width"])
                    y = int(span[0]["top"]) + int(span[0]["height"]) // 2
                    matches.append(((left + right) // 2, y))
        matches.sort(key=lambda point: (point[1], point[0]))
        if len(matches) <= occurrence:
            return None
        x, y = matches[occurrence]
        left, top = bounds[:2] if bounds else (0, 0)
        return left + x // scale, top + y // scale

    def see(self, label, occurrence=0):
        return wait(lambda: self.locate(label, occurrence) or self.locate(label, occurrence, scale=2), repr(label))

    def click(self, label, occurrence=0):
        self.click_at(*self.see(label, occurrence))

    def see_in(self, label, bounds):
        return wait(
            lambda: self.locate(label, bounds=bounds, scale=3, contrast=True),
            f"{label!r} in {bounds}",
        )
    def click_in(self, label, bounds):
        self.click_at(*self.see_in(label, bounds))

    def close_dialog(self):
        self.x11.XKeysymToKeycode.argtypes = [c.c_void_p, c.c_ulong]
        self.xtst.XTestFakeKeyEvent.argtypes = [
            c.c_void_p, c.c_uint, c.c_int, c.c_ulong,
        ]
        key = self.x11.XKeysymToKeycode(self.display, 0xFF1B)
        self.xtst.XTestFakeKeyEvent(self.display, key, True, 0)
        self.xtst.XTestFakeKeyEvent(self.display, key, False, 0)
        self.x11.XFlush(self.display)
        time.sleep(0.35)

    def click_filled(self, bounds):
        # White lettering on the Flutter theme's blue buttons can defeat OCR.
        def button():
            region = ImageGrab.grab().crop(bounds).convert("RGB")
            red, green, blue = region.split()
            mask = ImageChops.multiply(
                red.point(lambda value: 255 if 60 <= value <= 68 else 0),
                ImageChops.multiply(
                    green.point(lambda value: 255 if 66 <= value <= 74 else 0),
                    blue.point(lambda value: 255 if 134 <= value <= 142 else 0),
                ),
            )
            box = mask.getbbox()
            if box and box[2] - box[0] > 50 and box[3] - box[1] > 20:
                return bounds[0] + (box[0] + box[2]) // 2, bounds[1] + (box[1] + box[3]) // 2

        self.click_at(*wait(button, "filled Flutter button"))

    def click_at(self, x, y):
        self.xtst.XTestFakeMotionEvent(self.display, -1, x, y, 0)
        self.xtst.XTestFakeButtonEvent(self.display, 1, 1, 0)
        self.xtst.XTestFakeButtonEvent(self.display, 1, 0, 0)
        self.x11.XFlush(self.display)
        time.sleep(0.25)


class TrayWatcher:
    interface = "org.kde.StatusNotifierWatcher"

    def __init__(self):
        self.registrations = []
        self.loop = GLib.MainLoop()
        self.bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)
        self.info = Gio.DBusNodeInfo.new_for_xml(f"""<node><interface name="{self.interface}">
          <method name="RegisterStatusNotifierItem"><arg type="s" direction="in"/></method>
          <property name="IsStatusNotifierHostRegistered" type="b" access="read"/>
          <property name="RegisteredStatusNotifierItems" type="as" access="read"/>
          <property name="ProtocolVersion" type="i" access="read"/>
        </interface></node>""")
        self.bus.register_object(
            "/StatusNotifierWatcher", self.info.interfaces[0], self.register, self.property,
        )
        self.owner = Gio.bus_own_name_on_connection(
            self.bus, self.interface, Gio.BusNameOwnerFlags.NONE, None, None,
        )
        self.worker = threading.Thread(target=self.loop.run, daemon=True)
        self.worker.start()

    def register(self, _connection, sender, _path, _interface, _method, args, invocation):
        self.registrations.append((sender, args.unpack()[0]))
        invocation.return_value(None)

    @staticmethod
    def property(_connection, _sender, _path, _interface, name):
        return {
            "IsStatusNotifierHostRegistered": GLib.Variant("b", True),
            "RegisteredStatusNotifierItems": GLib.Variant("as", []),
            "ProtocolVersion": GLib.Variant("i", 0),
        }[name]

    def call(self, dest, path, interface, method, arguments):
        return self.bus.call_sync(
            dest, path, interface, method, arguments, None,
            Gio.DBusCallFlags.NONE, 3000, None,
        )

    def menu(self):
        dest, item = wait(lambda: self.registrations[-1:] and self.registrations[-1],
                          "native StatusNotifier registration")
        menu, = self.call(
            dest, item, "org.freedesktop.DBus.Properties", "Get",
            GLib.Variant("(ss)", ("org.kde.StatusNotifierItem", "Menu")),
        ).unpack()
        return dest, menu

    def click(self, label):
        dest, menu = self.menu()

        def item_id():
            _, (_, _, entries) = self.call(
                dest, menu, "com.canonical.dbusmenu", "GetLayout",
                GLib.Variant("(iias)", (0, 1, [])),
            ).unpack()
            return next((node[0] for node in entries
                         if node[1].get("label") == label
                         and node[1].get("enabled", True)), None)

        self.call(
            dest, menu, "com.canonical.dbusmenu", "Event",
            GLib.Variant("(isvu)", (wait(item_id, label), "clicked", GLib.Variant("s", ""), 0)),
        )

    def close(self):
        Gio.bus_unown_name(self.owner)
        self.loop.quit()
        self.worker.join(3)


class Fixture:
    def __init__(self, runtime, results):
        self.runtime = runtime
        self.results = results
        self.children = []
        self.env = dict(os.environ, PIPEWIRE_REMOTE=REMOTE, PIPEWIRE_RUNTIME_DIR=str(runtime),
                        PIPEWIRE_AUTOCONNECT="false", XDG_RUNTIME_DIR=str(runtime),
                        XDG_DATA_HOME=str(runtime / "data"), XDG_CONFIG_HOME=str(runtime / "config"),
                        XDG_CACHE_HOME=str(runtime / "cache"), LIBGL_ALWAYS_SOFTWARE="1",
                        GDK_BACKEND="x11", NO_AT_BRIDGE="1")
        self.env.pop("PIPEWIRE_CONFIG_DIR", None)
        self.env.pop("WAYLAND_DISPLAY", None)
        self.media = runtime / "data/org.agp.notebook/workspace-v1/media"
        self.selection = self.media.parent / "capture-routes-v1.json"

    def spawn(self, arguments, label, env=None, stdin=None):
        with (self.results / f"{label}.log").open("w") as log:
            child = subprocess.Popen(
                arguments, env=env or self.env, stdin=stdin,
                stdout=log, stderr=subprocess.STDOUT,
            )
        self.children.append(child)
        return child

    def graph(self):
        return json.loads(subprocess.check_output(
            ["pw-dump", "-N", "-r", REMOTE], env=self.env, timeout=4,
        ))

    def nodes(self, text):
        return [
            item for item in self.graph()
            if item["type"] == "PipeWire:Interface:Node"
            and text in item["info"]["props"].get("node.name", "")
        ]

    def start_graph(self):
        config = Path(__file__).with_name("private_capture_graph.conf")
        self.spawn(["pipewire", "-c", str(config)], "pipewire")
        wait(lambda: (self.runtime / REMOTE).is_socket(), "private PipeWire socket")

    def playback(self, label):
        pcm = b"".join(
            struct.pack("<hh", *(round(16000 * math.sin(2 * math.pi * hz * i / 48000))
                                  for hz in (660, 990)))
            for i in range(48000)
        )
        child = self.spawn([
            "pw-play", f"--remote={REMOTE}", "--target=0", "--raw", "--rate=48000",
            "--channels=2", "--channel-map=FL,FR", "--format=s16",
            '--properties={"node.name":"agp-test-playback","node.description":"Synthetic Zoom",'
            '"application.name":"Zoom","node.always-process":true,'
            '"adapter.auto-port-config":{"mode":"dsp","position":"preserve"}}', "-",
        ], label, stdin=subprocess.PIPE)

        def feed():
            try:
                while child.poll() is None:
                    child.stdin.write(pcm)
            except BrokenPipeError:
                pass
            finally:
                try:
                    child.stdin.close()
                except BrokenPipeError:
                    pass

        threading.Thread(target=feed, daemon=True).start()
        wait(lambda: self.nodes("agp-test-playback"), "synthetic Zoom stream")
        return child

    def catalog(self):
        if not self.media.exists():
            return []
        with sqlite3.connect(f"file:{self.media / '.agp-media.sqlite'}?mode=ro", uri=True) as db:
            return [(json.loads(metadata), state, frames, digest)
                    for metadata, state, frames, digest in db.execute(
                        "SELECT metadata, state, frames, digest FROM assets ORDER BY identity"
                    )]

    def close(self):
        for child in reversed(self.children):
            stop(child)


def verify_media(catalog, root):
    results = []
    for spec, state, frames, digest in catalog:
        final = root / spec["relativePath"]
        assert state in ("pending", "ready"), state
        result = {
            "file": spec["relativePath"],
            "session": spec["sessionId"],
            "track": spec["trackId"],
            "epoch": spec["epochId"],
            "state": state,
        }
        if state == "pending":
            assert not final.exists()
            assert final.with_suffix(".wav.partial").is_file()
            results.append(result | {"state": "interrupted"})
            continue
        assert hashlib.sha256(final.read_bytes()).hexdigest() == digest
        with wave.open(str(final)) as wav:
            channels = wav.getnchannels()
            assert wav.getframerate() == 48000 and wav.getsampwidth() == 2
            assert wav.getnframes() == frames and frames >= 4800
            wav.setpos(frames - 4800)
            pcm = struct.unpack("<" + "h" * 4800 * channels, wav.readframes(4800))
        levels = []
        for channel in range(channels):
            channel_pcm = pcm[channel::channels]
            amplitudes = {}
            for hz in (440, 660, 990):
                power = sum(sample * complex(math.cos(angle), math.sin(angle))
                            for i, sample in enumerate(channel_pcm)
                            for angle in [2 * math.pi * hz * i / 48000])
                amplitudes[hz] = round(abs(power) / len(channel_pcm))
            levels.append(amplitudes)
        if spec["trackId"] == "microphone":
            assert channels == 1 and levels[0][440] > 1000
            assert max(levels[0][660], levels[0][990]) < 150
        else:
            assert channels == 2 and levels[0][660] > 4000 and levels[1][990] > 4000
            assert max(levels[0][440], levels[0][990], levels[1][440], levels[1][660]) < 150
        results.append(result | {"frames": frames, "channels": channels, "sampleRate": 48000, "sha256": digest, "toneLevels": levels})
    return results


def recording_note(fixture):
    path = fixture.selection.parent / "meeting-notes.sqlite"
    with sqlite3.connect(f"file:{path}?mode=ro", uri=True) as database:
        row = database.execute(
            """SELECT id, meeting_id, track, epoch, frame, offset_ms, anchor_lost
               FROM notes WHERE body = ?""",
            ("dual route note",),
        ).fetchone()
    keys = ("id", "meeting_id", "track", "epoch", "frame", "offset_ms", "anchor_lost")
    return dict(zip(keys, row)) if row else None


def run(app_binary, results, runtime):
    from verify_desktop_notes import Keyboard

    fixture = Fixture(runtime, results)
    screen = Screen(results)
    tray = None
    keyboard = Keyboard(screen)
    controls = (365, 288, 915, 440)
    try:
        fixture.start_graph()
        sources = [item["info"]["props"]["node.name"] for item in fixture.graph()
                   if item.get("info", {}).get("props", {}).get("media.class") == "Audio/Source"]
        assert sources == ["agp-test-mic"], sources
        playback = fixture.playback("playback-first")
        fixture.selection.parent.mkdir(parents=True)
        (fixture.selection.parent / "capture-preferences").write_text("auto_start_verified_meetings=1\n")
        app = fixture.spawn([str(app_binary)], "app-no-tray")
        screen.see("Zoom may be in a meeting")
        wait(lambda: screen.window(OVERLAY), "native presence overlay")
        wait(lambda: screen.window(NOTEBOOK), "notebook first frame")
        screen.screenshot("01-presence")
        screen.click_filled((12, 70, 202, 138))
        screen.see("Select audio routes to enable capture")
        screen.see("Open notebook")  # Native overlay routes the user to setup.
        screen.click("Start capture")  # Disabled in the notebook until routes are saved.
        assert not fixture.nodes("agp-capture-") and not fixture.catalog()
        screen.click("Dismiss", 1)
        wait(lambda: not screen.window(OVERLAY), "dismissed native offer")
        time.sleep(4.3)  # More than two discovery periods.
        assert not screen.window(OVERLAY)
        print("Native Zoom presence only offered capture; dismissal survived repeated polls.", flush=True)

        screen.click("Audio routes")
        screen.click_at(871, 340)
        screen.click("Synthetic Mic")
        time.sleep(0.35)
        screen.click_at(871, 427)
        screen.click("Synthetic Zoom")
        time.sleep(0.35)
        screen.screenshot("02-routes")
        screen.click_filled((730, 400, 930, 620))
        wait(fixture.selection.is_file, "persisted route selection")
        selected = json.loads(fixture.selection.read_text())
        assert {(route["kind"], route["channels"]) for route in selected["routes"]} == {
            ("microphone", 1), ("playbackStream", 2),
        }
        (results / "original-routes.json").write_text(json.dumps(selected, indent=2) + "\n")
        screen.screenshot("03-start-ready")
        screen.click_in("Start meeting", (558, 317, 682, 341))
        screen.see("Recording meeting")
        wait(lambda: len(fixture.nodes("agp-capture-")) == 2, "both explicit recorders")
        print("Both recorder nodes appeared after the notebook Start meeting click.", flush=True)
        screen.screenshot("04-recording")
        (results / "recording-graph.json").write_text(json.dumps(fixture.graph(), indent=2) + "\n")
        # Without a window manager, Xvfb does not keep an expanding GTK
        # utility window inside the work area. Leave space below the overlay.
        overlay = wait(lambda: screen.window(OVERLAY), "recording overlay")
        screen.x11.XMoveWindow.argtypes = [c.c_void_p, c.c_ulong, c.c_int, c.c_int]
        screen.x11.XMoveWindow(screen.display, overlay, 1190, 270)
        screen.x11.XFlush(screen.display)
        screen.click_in("Notes", (1195, 310, 1350, 356))
        x, y = screen.see_in("Meeting note", (1198, 352, 1340, 380))
        screen.click_at(x, y + 35)
        keyboard.focus(overlay)
        keyboard.type("dual route note")
        screen.see_in("Attach audio time", (1198, 455, 1570, 515))
        # GTK uses white-on-green for Save note. Use the adjacent dark label.
        x, y = screen.see_in("Clear editor", (1342, 488, 1461, 563))
        screen.click_at(x + 121, y)
        anchor = wait(lambda: recording_note(fixture), "anchored dual-route note")
        assert anchor["epoch"] == "initial" and anchor["offset_ms"] > 0, anchor
        print(f"Saved note at frame {anchor['frame']} on {anchor['track']}.", flush=True)
        # Saving a note now expands Prior notes. Check the visible row.
        screen.see_in("dual route note", (1198, 545, 1598, 820))
        screen.screenshot("05-anchored-note")

        screen.click_filled(controls)
        wait(lambda: len(fixture.catalog()) == 2
             and all(row[1] == "ready" for row in fixture.catalog()), "both ready WAV files")
        wait(lambda: not screen.window(OVERLAY), "recording overlay closed")
        screen.click_in("Saved media", (380, 343, 499, 371))
        screen.see_in("Ready", (330, 248, 610, 492))
        screen.screenshot("06-saved-media")
        media = verify_media(fixture.catalog(), fixture.media)
        anchored_audio, = [item for item in media if
                           (item["session"], item["track"], item["epoch"]) ==
                           (anchor["meeting_id"], anchor["track"], anchor["epoch"])]
        assert 0 < anchor["frame"] < anchored_audio["frames"], (anchor, anchored_audio)
        assert recording_note(fixture) == anchor and anchor["anchor_lost"] == 0
        print("Notebook start/stop saved separate mono and stereo WAVs and a matching anchored note.", flush=True)

        screen.close_notebook()
        assert_clean_exit(app)
        app = fixture.spawn([str(app_binary)], "app-restored-routes")
        screen.see("Zoom may be in a meeting")
        screen.see("Recording ended")
        assert recording_note(fixture) == anchor
        screen.click_in("Notes", (900, 0, 1200, 185))
        screen.see("dual route note")
        screen.screenshot("07-notebook-reopened")
        screen.click("Close")
        (results / "note.json").write_text(json.dumps(
            anchor | {"ready_asset_frames": anchored_audio["frames"], "verified_after_restart": True},
            indent=2,
        ) + "\n")
        time.sleep(4.3)
        assert json.loads(fixture.selection.read_text()) == selected
        assert not fixture.nodes("agp-capture-") and len(fixture.catalog()) == 2
        print("Same graph restored both routes. Presence with auto-start enabled recorded nothing.", flush=True)
        screen.click_filled((12, 70, 202, 138))
        screen.click_filled(controls)
        wait(lambda: len(fixture.nodes("agp-capture-")) == 2, "both restored route recorders")
        screen.see("Recording meeting")
        time.sleep(1)
        stop(playback)
        screen.see_in("changed or disappeared", (375, 387, 897, 428))
        wait(lambda: not fixture.nodes("agp-capture-"), "route-loss teardown")
        screen.screenshot("08a-route-loss-notice")
        screen.click_in("Saved media", (382, 322, 495, 353))
        screen.see_in("Interrupted", (332, 325, 920, 490))
        screen.screenshot("08-route-loss")
        screen.click_in("Close", (884, 539, 936, 575))
        assert [state for _, state, _, _ in fixture.catalog()].count("pending") == 1
        print("Playback loss stopped both tracks and exposed the interrupted track in Saved media.", flush=True)

        time.sleep(4.3)
        fixture.playback("playback-recreated")
        screen.see_in("Zoom may be in a meeting", (375, 340, 611, 366))
        screen.screenshot("08b-recreated-offer")
        assert not fixture.nodes("agp-capture-")
        print("Returning presence created a fresh offer in the same app process.", flush=True)
        screen.close_notebook()
        assert_clean_exit(app)
        tray = TrayWatcher()
        app = fixture.spawn([str(app_binary)], "app-with-tray")
        screen.see("Zoom may be in a meeting")
        tray.click("Open notebook")
        wait(lambda: screen.window(NOTEBOOK), "notebook opened from tray")
        screen.click_filled((12, 70, 202, 138))
        screen.see_in("saved audio route is unavailable", (375, 350, 768, 418))
        tray.menu()
        assert json.loads(fixture.selection.read_text()) == selected
        assert not fixture.nodes("agp-capture-")
        screen.screenshot("09-stale-route")

        screen.click_in("Audio routes", (382, 322, 500, 377))
        # The stale playback field shows helper text, so locate it by its label.
        x, y = screen.see_in("App playback", (391, 390, 491, 415))
        screen.click_at(x, y + 35)
        screen.click("Synthetic Zoom")
        time.sleep(0.35)
        screen.click_filled((730, 400, 930, 620))
        wait(lambda: json.loads(fixture.selection.read_text()) != selected, "explicit reselection")
        reselected = json.loads(fixture.selection.read_text())
        assert reselected["routes"][0] == selected["routes"][0]
        assert reselected["routes"][1]["serial"] != selected["routes"][1]["serial"]
        print("Route setup saved the replacement playback serial.", flush=True)
        (results / "reselected-routes.json").write_text(json.dumps(reselected, indent=2) + "\n")
        # The same occurrence can be accepted in the native overlay after the route is saved.
        screen.click_overlay_primary()
        screen.see("Recording meeting")
        wait(lambda: len(fixture.nodes("agp-capture-")) == 2, "native start")
        time.sleep(1)
        screen.screenshot("10-overlay-reselected")
        screen.close_notebook()
        wait(lambda: not screen.window(NOTEBOOK), "Close hiding notebook with tray")
        tray.click("Quit AGP")
        assert_clean_exit(app)
        assert not fixture.nodes("agp-capture-")
        results_list = verify_media(fixture.catalog(), fixture.media)
        assert len(results_list) == 6
        assert [entry["state"] for entry in results_list].count("ready") == 5
        sessions = {entry["session"] for entry in results_list}
        assert len(sessions) == 3
        for session in sessions:
            tracks = [entry for entry in results_list if entry["session"] == session]
            assert {entry["track"] for entry in tracks} == {"microphone", "playbackStream"}, tracks
            assert next(entry for entry in tracks if entry["track"] == "microphone")["state"] == "ready"
        (results / "media.json").write_text(json.dumps(results_list, indent=2) + "\n")
        for entry in results_list:
            if entry["state"] == "ready":
                destination = results / "wav" / entry["file"]
                destination.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(fixture.media / entry["file"], destination)
        print("Restart rejected the reused label. Overlay Start and tray Quit finalized both tracks.", flush=True)
    except Exception:
        screen.screenshot("failure")
        (results / "windows.txt").write_text(
            subprocess.check_output(["xwininfo", "-root", "-tree"], text=True)
        )
        raise
    finally:
        if tray:
            tray.close()
        fixture.close()


if __name__ == "__main__":
    binary, output, runtime = map(Path, sys.argv[1:])
    assert os.environ.get("AGP_PRIVATE_CAPTURE_CHECK") == str(runtime)
    run(binary, output, runtime)
