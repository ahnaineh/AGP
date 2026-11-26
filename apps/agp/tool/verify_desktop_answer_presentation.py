#!/usr/bin/python3
"""Drive the packaged synthetic catalog target through the Desktop Send UI."""

import ctypes as c
import json
import os
from pathlib import Path
import sqlite3
import subprocess
import sys
import time

from verify_desktop_capture import NOTEBOOK, assert_clean_exit, stop, wait
from verify_desktop_organizer import OrganizerScreen


class CatalogScreen(OrganizerScreen):
    def resize_notebook(self):
        window = wait(lambda: self.window(NOTEBOOK), NOTEBOOK)
        self.x11.XResizeWindow.argtypes = [c.c_void_p, c.c_ulong, c.c_uint, c.c_uint]
        self.x11.XResizeWindow(self.display, window, 1280, 900)
        self.x11.XFlush(self.display)
        time.sleep(0.4)

    def type_text(self, text):
        keys = {" ": "space", "-": "minus"}
        self.type_keys(*(keys.get(character, character) for character in text))

    def submit(self, prompt=None):
        if prompt is not None:
            self.click("Ask a question or follow up")
            self.type_text(prompt)
        self.click_filled((950, 780, 1278, 900))


def run(binary, output, workspace):
    screen = CatalogScreen(output)
    process = None
    output.mkdir(parents=True, exist_ok=True)
    # This replay runs on Xvfb. Avoid the Mesa llvmpipe LLVM shutdown race.
    env = dict(os.environ)
    env.setdefault("LIBGL_ALWAYS_SOFTWARE", "1")
    env.setdefault("GALLIUM_DRIVER", "softpipe")

    def launch(name):
        log = output / f"{name}.log"
        with log.open("wb") as stream:
            process = subprocess.Popen(
                [binary, workspace], stdout=stream, stderr=subprocess.STDOUT, env=env
            )
        screen.resize_notebook()
        return process, log

    def results(log):
        return [
            data
            for line in log.read_text().splitlines()
            if line.startswith("{")
            and "question" in (data := json.loads(line))
        ]

    def completed(log, index, presentation, quote=None):
        row = wait(lambda: (results(log) + [None] * index)[index - 1],
                   f"published turn {index}", seconds=25)
        assert row["status"] == "succeeded", row
        assert row["presentation"] == presentation, row
        assert row["requests"] == 4 and row["fixture_error"] is None, row
        with sqlite3.connect(workspace / "chat.sqlite") as chat:
            chunks = chat.execute(
                """SELECT json_extract(payload,'$.text') FROM events
                WHERE type='textAppended' AND json_extract(payload,'$.runId')=(
                  SELECT json_extract(payload,'$.runId') FROM events
                  WHERE type='userSubmitted' AND json_extract(payload,'$.text')=?
                  ORDER BY sequence DESC LIMIT 1
                ) ORDER BY sequence""",
                (row["question"],),
            ).fetchall()
        saved = json.loads("".join(chunk[0] for chunk in chunks))
        row["text"], row["evidence"] = saved["text"], saved["evidence"]
        if quote is not None:
            assert quote in row["question"], row
        observed.append(row)
        return row

    observed = []

    try:
        process, log = launch("first-launch")
        screen.submit("show a timeline of triage reviews")
        completed(log, 1, "timeline")
        screen.see("Dates mentioned")
        early = screen.see("19 May 2031")
        late = screen.see("22 May 2031")
        assert early[1] < late[1]
        screen.screenshot("01-timeline")

        screen.submit("show a table of open tickets")
        completed(log, 2, "table")
        screen.see("Evidence table")
        screen.see("Original statement")
        screen.screenshot("02-table")

        screen.submit("chart the open tickets")
        completed(log, 3, "chart")
        screen.see("Reported open tickets")
        screen.screenshot("03-chart")
        screen.click("Filter entries")
        screen.type_text("monday")
        screen.click("Triage Monday")
        screen.see("Draft follow-up")
        assert screen.locate("Triage Thursday") is None
        screen.screenshot("04-filter-selection")

        screen.click("Open source")
        screen.see("revision 1")
        screen.screenshot("05-exact-citation")
        screen.click("Close")
        screen.click("Copy excerpt")
        clipboard = subprocess.check_output(
            ["/usr/bin/python3", "-c",
             "import gi; gi.require_version('Gtk', '3.0'); gi.require_version('Gdk', '3.0'); "
             "from gi.repository import Gdk, Gtk; "
             "print(Gtk.Clipboard.get(Gdk.SELECTION_CLIPBOARD).wait_for_text())"],
            text=True, timeout=5,
        ).strip()
        assert clipboard == "Jo: We have 12 open tickets.", clipboard
        assert len(results(log)) == 3
        screen.click("Draft follow-up")
        screen.see("What does the meeting record say about this excerpt")
        assert len(results(log)) == 3
        screen.submit()
        follow_up = completed(log, 4, None, "Jo: We have 12 open tickets.")
        assert "Jo: We have 12 open tickets." in follow_up["text"], follow_up
        assert follow_up["evidence"][0]["id"] == "triage-transcript-0", follow_up
        screen.see("have 12 open")

        screen.submit("chart invalid open tickets")
        fallback = completed(log, 5, None)
        assert "Kai: We have 8 open tickets." in fallback["text"], fallback
        screen.see("have 8 open")
        screen.screenshot("06-text-fallback")
        # Bookmark the latest valid table so it can be isolated on reopening.
        screen.submit("show a table of open tickets")
        completed(log, 6, "table")
        screen.click_in("Bookmark", (840, 595, 990, 745))
        screen.see("Bookmarks")
        screen.click("Bookmarks")
        screen.see("Evidence table")
        screen.screenshot("07-bookmarked")
        screen.close_notebook()
        assert_clean_exit(process)
        first = results(log)
        assert len(first) == 6

        process, log = launch("reopened")
        screen.click("Bookmarks")
        screen.see("Evidence table")
        screen.see("Remove bookmark")
        screen.screenshot("08-reopened")
        screen.click("Remove bookmark")
        screen.see("No bookmarked answers")
        assert results(log) == []
        screen.close_notebook()
        assert_clean_exit(process)

        (output / "native-results.json").write_text(json.dumps({
            "turns": observed,
            "assertions": [
                "timeline is sorted on full dates copied from original transcript",
                "filter and row selection are local",
                "opened exact revision, copied exact excerpt",
                "draft used explicit Desktop Send",
                "invalid numeric value preserved text fallback",
                "table and bookmark reopened with zero provider requests",
                "bookmark removal updated the list",
            ],
        }, indent=2) + "\n")
    except Exception:
        screen.screenshot("failure")
        raise
    finally:
        if process is not None:
            stop(process)


if __name__ == "__main__":
    run(Path(sys.argv[1]).resolve(strict=True), Path(sys.argv[2]).resolve(),
        Path(sys.argv[3]).resolve())
