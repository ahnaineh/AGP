#!/usr/bin/python3
"""Drive the default Linux app with synthetic keys on a private Secret Service."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

from gi.repository import Gio, GLib
from PIL import ImageGrab

from verify_desktop_capture import assert_clean_exit, stop, wait
from verify_desktop_organizer import OrganizerScreen


SERVICE = "org.freedesktop.secrets"
SERVICE_PATH = "/org/freedesktop/secrets"
SCHEMA = "org.agp.notebook.ProviderKey"
KEYS = ("synthetic-native-first", "synthetic-native-next", "synthetic-native-session")
PASSWORD = b"ephemeral-keyring-fixture\n"
MARKER = "AGP_PRIVATE_KEYRING_FIXTURE"


class ProfilesScreen(OrganizerScreen):
    def locate(self, label, occurrence=0, **options):
        if options:
            return super().locate(label, occurrence, **options)
        return super().locate(label, occurrence) or super().locate(
            label, occurrence, bounds=(340, 55, 940, 665), scale=2,
        )

    def primary(self):
        # Filled buttons have white text on indigo, which the shared dark-text
        # OCR pass does not reliably recover. Match a solid interior row.
        def locate():
            image = ImageGrab.grab().convert("RGB")
            start = image.height // 4
            pixels = image.load()
            for y in range(image.height - 8, start, -1):
                run = 0
                for x in range(image.width // 2, image.width):
                    run = run + 1 if pixels[x, y] == (64, 70, 138) else 0
                    if run >= 54:
                        return x - run // 2, y - 3
            return None

        self.click_at(*wait(locate, "primary provider button"))

    def submit_inline(self):
        x, y = self.see_in("Cancel", (315, 190, 398, 700))
        self.click_filled((x + 38, y - 18, x + 210, y + 19))

    def enter(self, label, value, *, replace=False, bounds=(420, 90, 835, 650)):
        # Crop out the input outlines, which can absorb the field labels.
        self.click_at(*wait(
            lambda: super(ProfilesScreen, self).locate(
                label, bounds=bounds, scale=2,
            ),
            repr(label),
        ))
        if replace:
            # The fixture edits the known model ID only.
            self.type_keys("End", *["BackSpace"] * len("offline-model"))
        self.type_text(value)

    def type_text(self, value):
        self.type_keys(*[{"-": "minus", " ": "space"}.get(char, char) for char in value])

    def settings(self):
        self.click("Settings")
        self.click("Chat provider")


def run(binary, output, runtime):
    # Standard service activation is disabled on this bus. Start the only
    # keyring daemon by hand, with its own home, data and control socket.
    bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)

    def call(method, parameters=None, interface="org.freedesktop.Secret.Service"):
        return bus.call_sync(
            SERVICE, SERVICE_PATH, interface, method, parameters,
            None, Gio.DBusCallFlags.NO_AUTO_START, 5000, None,
        ).unpack()

    def matches(slot):
        unlocked, locked = call("SearchItems", GLib.Variant(
            "(a{ss})", ({"xdg:schema": SCHEMA, "slot": slot},),
        ))
        return unlocked, locked

    screen = ProfilesScreen(output)
    workspace = runtime / "data/org.agp.notebook/workspace-v1"
    metadata = workspace / "provider-profiles-v1.json"

    def saved():
        return json.loads(metadata.read_text()) if metadata.exists() else None

    def launch(name):
        with (output / f"{name}.log").open("wb") as log:
            return subprocess.Popen([binary], stdout=log, stderr=subprocess.STDOUT)

    def service_running():
        return bus.call_sync(
            "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
            "NameHasOwner", GLib.Variant("(s)", (SERVICE,)), None,
            Gio.DBusCallFlags.NONE, 5000, None,
        ).unpack()[0]

    def start_keyring(name):
        with (output / f"{name}.log").open("wb") as log:
            process = subprocess.Popen(
                ["gnome-keyring-daemon", "--foreground", "--unlock",
                 "--components=secrets", "--control-directory", str(runtime / "keyring")],
                stdin=subprocess.PIPE, stdout=log, stderr=subprocess.STDOUT,
            )
            process.stdin.write(PASSWORD)
            process.stdin.close()
        try:
            wait(service_running, "private Secret Service")
        except Exception:
            stop(process)
            raise
        return process

    app = daemon = None
    try:
        app = launch("01-onboarding")
        wait(lambda: screen.window("AGP Meeting notebook"), "AGP window", seconds=120)
        screen.click("Connect provider")
        screen.see("No saved profiles")
        screen.click("Add profile")
        screen.enter("Profile name", "native openai")
        screen.enter("Model ID", "offline-model")
        # Checkbox position in the fixture's 1280x720 add-profile form.
        screen.click_at(430, 450)
        screen.enter("API key", KEYS[0], bounds=(420, 452, 835, 530))
        screen.primary()
        screen.see("The system keyring is unavailable")
        assert saved()["profiles"] == []
        screen.screenshot("01-keyring-unavailable")

        daemon = start_keyring("keyring")
        session, = call("ReadAlias", GLib.Variant("(s)", ("session",)))
        collection, = call("ReadAlias", GLib.Variant("(s)", ("default",)))
        if collection in ("/", session):
            collections, = call(
                "Get", GLib.Variant(
                    "(ss)", ("org.freedesktop.Secret.Service", "Collections"),
                ),
                interface="org.freedesktop.DBus.Properties",
            )
            [collection] = [path for path in collections if path != session]
            call("SetAlias", GLib.Variant("(so)", ("default", collection)))
        print("Private Secret Service has a persistent default collection.", flush=True)
        screen.primary()
        wait(lambda: saved()["profiles"], "first saved keyring profile")
        screen.see("native openai")
        old_slot = saved()["profiles"][0]["keyringId"]
        assert len(matches(old_slot)[0]) == 1

        screen.click("Connect", occurrence=0)
        screen.see("Review background synthesis")
        screen.screenshot("02-connected-profile")
        screen.click("Review background synthesis")
        screen.see("Off")
        screen.primary()
        screen.see("waiting for eligible transcripts")
        screen.screenshot("03-explicit-synthesis-consent")
        screen.type_keys("Escape")
        screen.primary()

        screen.settings()
        screen.click("Edit")
        screen.enter("Model ID", "changed-model", replace=True, bounds=(268, 155, 990, 570))
        screen.click("Keep remembered key")
        screen.click("Replace remembered key")
        screen.enter("API key", KEYS[1], bounds=(268, 165, 990, 660))
        screen.submit_inline()
        wait(
            lambda: saved()["profiles"][0]["model"] == "changed-model",
            "edited profile metadata",
        )
        screen.see("Disconnected")
        screen.see("changed-model")
        new_slot = saved()["profiles"][0]["keyringId"]
        assert new_slot != old_slot
        wait(lambda: matches(old_slot) == ([], []), "replacement key cleanup")
        assert len(matches(new_slot)[0]) == 1
        screen.click("Connect")
        screen.click("Advanced")
        screen.see("Off")
        screen.click("Chat provider")
        screen.screenshot("04-edited-connected-profile")

        screen.close_notebook()
        assert_clean_exit(app)
        app = launch("02-reopened")
        screen.settings()
        screen.see("Disconnected")
        screen.see("changed-model")
        screen.click("Connect")
        screen.see("Disconnect")
        screen.click("Advanced")
        screen.see("Off")
        screen.click("Chat provider")

        call("Lock", GLib.Variant("(ao)", ([collection],)))
        assert len(matches(new_slot)[1]) == 1
        screen.click("Connect")
        screen.see("The system keyring is locked")
        screen.screenshot("05-locked-keyring")
        # The failed keyring read leaves the prior explicit connection intact.
        # Disconnect on the stable locked-state form before the session override.
        screen.click("Disconnect")
        screen.see("Disconnected")
        screen.click("Use session key")
        screen.see("for this session")
        screen.enter("API key", KEYS[2], bounds=(270, 130, 1000, 665))
        screen.submit_inline()
        screen.see("Disconnect")
        assert saved()["profiles"][0]["keyringId"] == new_slot
        assert len(matches(new_slot)[1]) == 1

        screen.click("Delete")
        screen.primary()
        screen.see("Keyring cleanup pending")
        screen.see("Disconnected")
        assert saved()["profiles"] == []
        assert saved()["retiredKeyringIds"] == [new_slot]
        screen.close_notebook()
        assert_clean_exit(app)

        # Load the same persistent collection in an unlocked daemon. Confirm
        # the item survived the keyring restart before retrying AGP's cleanup.
        stop(daemon)
        wait(lambda: not service_running(), "private Secret Service to stop")
        daemon = start_keyring("keyring-reopened")
        wait(lambda: len(matches(new_slot)[0]) == 1, "unlocked retired key")
        app = launch("03-retry-cleanup")
        screen.settings()
        screen.see("Keyring cleanup pending")
        screen.click("Retry keyring cleanup")
        screen.see("Profile name")
        wait(lambda: saved()["retiredKeyringIds"] == [], "retired key clean-up")
        assert matches(new_slot) == ([], [])
        screen.screenshot("06-keyring-cleanup-complete")
        screen.close_notebook()
        assert_clean_exit(app)

        for folder in (workspace, output):
            for path in folder.rglob("*"):
                if path.is_file() and path.suffix != ".png":
                    data = path.read_bytes()
                    assert all(key.encode() not in data for key in KEYS), path
        print("Verified Linux onboarding, Settings, Secret Service writes and replacement, "
              "restart, synthesis consent reset, locked and unavailable errors, session "
              "override, and removal retry. No provider requests.")
    except Exception:
        screen.screenshot("failure")
        raise
    finally:
        for process in (app, daemon):
            if process is not None:
                stop(process)
        for intermediate in ("ocr.png", "last-screen.png"):
            (output / intermediate).unlink(missing_ok=True)


if __name__ == "__main__":
    if len(sys.argv) == 3:
        binary = Path(sys.argv[1]).resolve(strict=True)
        output = Path(sys.argv[2]).resolve()
        output.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(prefix="agp-private-keyring-", dir="/dev/shm") as tmp:
            root = Path(tmp)
            for child in ("home", "config", "data", "cache", "runtime", "keyring"):
                (root / child).mkdir(mode=0o700)
            config = root / "bus.conf"
            config.write_text("""<!DOCTYPE busconfig PUBLIC "-//freedesktop//DTD D-Bus Bus Configuration 1.0//EN"
            "http://www.freedesktop.org/standards/dbus/1.0/busconfig.dtd">
            <busconfig><type>session</type><listen>unix:tmpdir=/tmp</listen><policy context="default">
              <allow send_destination="*"/><allow receive_sender="*"/><allow own="*"/>
            </policy></busconfig>""")
            env = {key: os.environ[key] for key in ("PATH", "LANG", "USER", "LOGNAME")
                   if key in os.environ}
            env.update({
                "HOME": str(root / "home"),
                "XDG_CONFIG_HOME": str(root / "config"),
                "XDG_DATA_HOME": str(root / "data"),
                "XDG_CACHE_HOME": str(output / "cache"),
                "XDG_RUNTIME_DIR": str(root / "runtime"),
                "PIPEWIRE_REMOTE": "agp-private-provider-fixture",
                "PIPEWIRE_RUNTIME_DIR": str(root / "runtime"),
                "MESA_SHADER_CACHE_DISABLE": "true",
                "http_proxy": "http://127.0.0.1:1",
                "https_proxy": "http://127.0.0.1:1",
                MARKER: tmp,
            })
            subprocess.run([
                "xvfb-run", "-a", "-s", "-screen 0 1280x720x24",
                "dbus-run-session", f"--config-file={config}", "--",
                sys.executable, __file__, str(binary), str(output), tmp,
            ], env=env, check=True)
    elif len(sys.argv) == 4 and os.environ.get(MARKER) == sys.argv[3]:
        run(Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3]))
    else:
        sys.exit("Usage: verify_desktop_provider_profiles.py APP_BINARY OUTPUT_DIRECTORY")
