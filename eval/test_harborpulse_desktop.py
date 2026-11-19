import unittest

from harborpulse import Gold, InvalidFixture, artifact_json, coverage
from harborpulse_desktop import (
    Case, Source, TEMPORAL_FALLBACKS, make_packet, read_locator, report_for,
    score_case, utf16,
)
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

    def test_exact_handoff_survives_a_temporal_release_fallback(self):
        source = Source("meeting", "2026-11-18T00:00:00.000Z", "John: Decision.", 1)
        ref = {
            "type": "source", "id": source.id, "revision": 1,
            "start_utf16": 0, "end_utf16": len(source.text),
        }
        window = {
            "source": ref, "meeting_id": source.id, "recorded_at": source.recorded_at,
            "start_utf16": 0, "end_utf16": len(source.text), "text": source.text,
        }
        excerpt = {"source": ref, "text": source.text}
        case = Case("Q001:original", "When was the decision?", "Q001")
        answer = {
            "text": next(iter(TEMPORAL_FALLBACKS)), "evidence": [],
            "modelCalls": 5, "toolCalls": 3,
        }
        observed = {
            **case.wire(), "status": "succeeded", "failure": None,
            "search": {"hits": [window], "scan_limited": False}, "expansion": window,
            "saved_answer": answer, "child_evidence": [ref],
            "requests": [[]] * 5, "request_bytes": [1000] * 5, "initial_search": None,
            "writer_excerpts": [excerpt], "reopened_citations": [],
        }
        sources = {source.id: source}
        gold = {"Q001": Gold("direct", frozenset({(source.id, "John")}))}
        result = score_case(case, observed, sources, gold, staged=True)
        self.assertTrue(result["writer_exact_first_hit"])
        self.assertFalse(result["reopened_exact_first_hit"])
        self.assertEqual(result["temporal_fallback"], "timeline")
        self.assertTrue(result["locator_at"]["1"]["all_meeting_speakers"])

        with self.assertRaisesRegex(InvalidFixture, "exact text differs"):
            score_case(
                case, {**observed, "writer_excerpts": [{**excerpt, "text": "altered"}]},
                sources, gold, staged=True,
            )
        with self.assertRaisesRegex(InvalidFixture, "incomplete successful"):
            score_case(case, observed, sources, gold)
        with self.assertRaisesRegex(InvalidFixture, "window source"):
            read_locator({**window, "source": {**ref, "start_utf16": 1}}, sources)

        observed.update(
            saved_answer={**answer, "text": "Offline retrieval probe.", "evidence": [ref]},
            reopened_citations=[excerpt],
        )
        result = score_case(case, observed, sources, gold, staged=True)
        self.assertTrue(result["reopened_exact_first_hit"])
        self.assertIsNone(result["temporal_fallback"])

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
