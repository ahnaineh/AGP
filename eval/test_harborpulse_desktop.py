import unittest

from harborpulse import Gold, InvalidFixture, artifact_json, coverage
from harborpulse_desktop import Source, make_packet, read_locator, report_for, utf16
from test_harborpulse import fixtures


class DesktopHarborPulseTests(unittest.TestCase):
    def test_gold_mutations_leave_packet_bytes_unchanged(self):
        transcript, key = fixtures()
        altered = (
            key.replace("PRIVATEANSWER", "ANSWER_CANARY")
            .replace("[direct]", "[gold-canary]")
            .replace("Evidence: harborpulse-a — John.", "Evidence: harborpulse-b — Mira.")
        )
        _, _, cases, packet = make_packet(transcript, key)
        _, _, _, mutated = make_packet(transcript, altered)
        self.assertEqual(artifact_json(packet), artifact_json(mutated))
        self.assertEqual(len(packet["sources"]), 15)
        self.assertEqual(len([case for case in cases if case.typo]), 110)
        self.assertEqual(len(set(case.query for case in cases if case.expected_literal is False)), 15)
        self.assertEqual(
            packet["sources"][0]["text"],
            "John: Sensor HP-101 arrived.\n\nMira: The shipment arrived on Tuesday.",
        )
        self.assertEqual(set(packet["cases"][0]), {"id", "query"})

    def test_locator_offsets_and_literals_respect_original_boundaries(self):
        lines = ("John: 🌊 Initial unit HP-102.", "Mira: Reserve unit HP-102-R.")
        source = Source("meeting", "2026-11-18T00:00:00.000Z", "\n".join(lines), 11)
        start = len(utf16(lines[0] + "\n")) // 2
        clipped = lines[1].removesuffix("-R.")
        window = {
            "source": {"type": "source", "id": source.id, "revision": 1},
            "meeting_id": source.id,
            "recorded_at": source.recorded_at,
            "start_utf16": start,
            "end_utf16": start + len(utf16(clipped)) // 2,
            "text": clipped,
        }
        locator, detail = read_locator(window, {source.id: source})
        measured = coverage([locator], Gold("direct", frozenset({(source.id, "Mira")})))
        self.assertTrue(measured["all_meetings"])
        self.assertFalse(measured["all_meeting_speakers"])
        self.assertEqual(detail["first_line"], 12)
        self.assertEqual(detail["last_line"], 12)
        self.assertEqual(detail["exact_identifiers"], [])
        self.assertEqual(detail["speakers_of_complete_lines"], [])
        window.update(text=lines[1], end_utf16=start + len(utf16(lines[1])) // 2)
        _, detail = read_locator(window, {source.id: source})
        self.assertEqual(detail["exact_identifiers"], ["HP-102-R"])
        self.assertEqual(detail["speakers_of_complete_lines"], ["Mira"])
        with self.assertRaises(InvalidFixture):
            read_locator({**window, "start_utf16": start - 1}, {source.id: source})

    def test_trace_requires_the_exact_packet_digest(self):
        transcript, key = fixtures()
        _, _, cases, _ = make_packet(transcript, key)
        trace = {
            "schema": "harborpulse-desktop-trace-v1",
            "route": "desktop-bounded-passages",
            "packet_sha256": "unrelated",
            "cases": [{}] * len(cases),
        }
        with self.assertRaisesRegex(InvalidFixture, "complete desktop replay trace"):
            report_for(transcript.encode(), key.encode(), artifact_json(trace).encode())


if __name__ == "__main__":
    unittest.main()
