#!/usr/bin/python3
"""Run the desktop speech fixture with two synthetic voices on one playback route."""
import json
import subprocess
import sqlite3
import sys
import threading
import time
from pathlib import Path

from verify_desktop_capture import Fixture, NOTEBOOK, REMOTE, Screen, assert_clean_exit, wait
from verify_desktop_notes import Keyboard


def generate_voices(path):
    one = "The orchard plan needs a decision before Friday."
    two = "The cedar budget should include new equipment."
    subprocess.run([
        "ffmpeg", "-hide_banner", "-loglevel", "error", "-y",
        "-f", "lavfi", "-i", f"flite=text={one}:voice=slt",
        "-f", "lavfi", "-i", f"flite=text={two}:voice=awb",
        "-filter_complex", "concat=n=2:v=0:a=1", "-ar", "48000", "-ac", "2", str(path),
    ], check=True)


def play(fixture, path):
    pcm = subprocess.check_output([
        "ffmpeg", "-hide_banner", "-loglevel", "error", "-i", str(path), "-f", "s16le", "-",
    ])
    child = fixture.spawn([
        "pw-play", f"--remote={REMOTE}", "--target=0", "--raw", "--rate=48000",
        "--channels=2", "--channel-map=FL,FR", "--format=s16",
        '--properties={"node.name":"agp-test-playback","node.description":"Synthetic speakers",'
        '"application.name":"Playback Test","node.always-process":true,'
        '"adapter.auto-port-config":{"mode":"dsp","position":"preserve"}}', "-",
    ], "speech-playback", stdin=subprocess.PIPE)

    def feed():
        try:
            while child.poll() is None:
                child.stdin.write(pcm)
        except BrokenPipeError:
            pass

    threading.Thread(target=feed, daemon=True).start()
    node, = wait(lambda: fixture.nodes("agp-test-playback"), "voice playback node")
    graph = fixture.graph()
    core = next(item for item in graph if item["type"] == "PipeWire:Interface:Core")
    fixture.selection.parent.mkdir(parents=True)
    fixture.selection.write_text(json.dumps({
        "version": 1,
        "routes": [{
            "kind": "playbackStream",
            "channels": 2,
            "cookie": core["info"]["cookie"],
            "serial": node["info"]["props"]["object.serial"],
        }],
    }))


def run(binary, release, output, runtime):
    fixture = Fixture(runtime, output)
    screen = Screen(output)
    keyboard = Keyboard(screen)
    expected = {"Orchard plan": "Speaker 1", "Cedar budget": "Speaker 2"}

    def archived():
        path = fixture.selection.parent / "memory.sqlite"
        try:
            with sqlite3.connect(f"file:{path}?mode=ro", uri=True) as db:
                return [
                    json.loads(row[0]) for row in db.execute(
                        "SELECT payload FROM source_versions WHERE source_id LIKE 'asr/%'"
                    )
                ]
        except sqlite3.Error:
            return []

    def key(symbol):
        keyboard.key(symbol, 1)
        keyboard.key(symbol, 0)

    def settings():
        screen.click_in("Settings", (48, 660, 195, 718))
        screen.see("Chat provider")
        screen.screenshot("01-settings")
        screen.click("Transcription")

    def launch(app_path, name):
        proc = fixture.spawn([str(app_path)], name)
        keyboard.focus(wait(lambda: screen.window(NOTEBOOK), "AGP window", seconds=120))
        return proc

    try:
        fixture.start_graph()
        voices = output / "two-voices.wav"
        generate_voices(voices)
        play(fixture, voices)
        app = launch(binary, "fixture-first")
        settings()
        screen.see("On this computer")
        screen.screenshot("02-local-batch-only")
        screen.click("On this computer")
        screen.click("Deepgram")
        x, y = screen.see("English")
        screen.click_at(x, y)
        screen.click("Arabic + English")
        screen.click("Deepgram API key")
        keyboard.type("fixture")
        key("minus")
        keyboard.type("dg")
        time.sleep(0.5)
        screen.screenshot("03-masked-api-key")
        screen.click_filled((300, 405, 735, 525))
        screen.see("API key validated for this session")
        screen.click_in("start manually", (325, 540, 970, 610))
        screen.click("Live")
        time.sleep(0.4)
        screen.screenshot("04a-live-consent")
        screen.click_filled((625, 350, 1075, 515))
        screen.screenshot("04-live-enabled")
        screen.click_at(102, 98)
        screen.click_at(619, 333)
        wait(lambda: fixture.nodes("agp-capture-"), "active PipeWire recorder")
        screen.see("Recording meeting")
        screen.see_in("Speaker 2", (376, 370, 903, 456))
        screen.screenshot("05-live-final-speaker-labels")
        assert not archived()
        screen.click_filled((355, 200, 915, 460))
        screen.see("live transcript passages")
        rows = wait(archived, "searchable transcript rows")
        assert {row["content"]: row["speaker_label"] for row in rows} == expected
        assert all("/playbackStream/initial/live/stereo-mix/" in row["source_id"]
                   and "speaker_person_id" not in row for row in rows)
        assets = fixture.catalog()
        assert assets and all(spec["trackId"] == "playbackStream" and state == "ready"
                              for spec, state, _, _ in assets)
        screen.click("Close")
        screen.close_notebook()
        assert_clean_exit(app)
        print("Native PipeWire capture sent one stereo playback route as mono, then archived two distinct speaker labels.", flush=True)

        app = launch(release, "packaged-restart")
        settings()
        screen.see("Needs validation")
        screen.click_in("Meetings", (48, 160, 195, 218))
        x, y = screen.see("Find exact words across transcripts")
        screen.click_at(x, y + 12)
        keyboard.type("Cedar budget")
        key("Return")
        screen.see("transcript matches")
        screen.see("Speaker 2")
        screen.screenshot("06-packaged-restart-search")
        assert archived() == rows
        screen.close_notebook()
        assert_clean_exit(app)
        (output / "archived-transcript.json").write_text(json.dumps(rows, indent=2) + "\n")
        print("Packaged default entrypoint reopened the same archive, displayed the saved speaker label in search and required revalidation for the session key.", flush=True)
    except Exception:
        screen.screenshot("failure")
        raise
    finally:
        fixture.close()


if __name__ == "__main__":
    run(*map(Path, sys.argv[1:]))
