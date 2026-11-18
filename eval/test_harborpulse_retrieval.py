from dataclasses import replace
import unittest

from harborpulse import Gold, InvalidFixture, artifact_json, coverage
from harborpulse_desktop import utf16
import harborpulse_retrieval as retrieval
from test_harborpulse import fixtures


class HarborPulseRetrievalTests(unittest.TestCase):
    def test_key_mutations_do_not_change_either_native_packet(self):
        transcript, key = fixtures()
        altered = (
            key.replace("PRIVATEANSWER", "ANSWER_CANARY")
            .replace("[direct]", "[CATEGORY-CANARY]".lower())
            .replace("Evidence: harborpulse-a — John.", "Evidence: harborpulse-b — Mira.")
        )
        for unit, sources in (("passage", 30), ("meeting", 15)):
            with self.subTest(unit=unit):
                packet, _, cases, _ = retrieval.prepare(transcript, key, unit)
                mutated, _, _, _ = retrieval.prepare(transcript, altered, unit)
                serialized = artifact_json(packet)
                self.assertEqual(serialized, artifact_json(mutated))
                self.assertEqual(len(packet["sources"]), sources)
                self.assertEqual(sum(case.question_id is not None for case in cases), 110)
                self.assertEqual(sum(case.expected_literal is True for case in cases), 15)
                self.assertEqual(sum(case.expected_literal is False for case in cases), 15)
                self.assertTrue(all(set(case) == {"id", "query"} for case in packet["cases"]))
                for canary in ("ANSWER_CANARY", "PRIVATEANSWER", "category-canary",
                               "unanswerable", "Ground Truth", "Evidence:", "key_sha256"):
                    self.assertNotIn(canary, serialized)

    def test_line_evidence_requires_each_span_in_one_alternative(self):
        _, documents, _, _ = retrieval.prepare(*fixtures(), "passage")
        first, second, alternate = documents[:3]
        expected = Gold("direct", frozenset({(first.meeting_id, "John")}))
        facts = {
            "one fact": [
                [[first.first_line, first.last_line], [second.first_line, second.last_line]],
                [[alternate.first_line, alternate.last_line]],
            ],
        }
        self.assertTrue(coverage([first], expected)["all_meeting_speakers"])
        self.assertFalse(retrieval.evidence_coverage([first], facts)["all_facts_supported"])
        self.assertTrue(retrieval.evidence_coverage([first, second], facts)["all_facts_supported"])
        self.assertTrue(retrieval.evidence_coverage([alternate], facts)["all_facts_supported"])
        self.assertIsNone(coverage([first], Gold("unanswerable", frozenset())))

    def test_trace_rejects_duplicate_sources_and_split_surrogates(self):
        _, documents, _, _ = retrieval.prepare(*fixtures(), "passage")
        doc = replace(documents[0], text="🌊a")
        args = ({doc.id: doc}, {doc.id: utf16(doc.text)}, 2048)
        chunk = {"start_utf16": 0, "end_utf16": 2, "ordinal": 0, "score": 1.0}
        hit = {"source_id": doc.id, "source_revision": 1, "score": 1.0,
               "matching_chunks": [chunk]}
        self.assertEqual(retrieval.check_hits([hit], "vector", *args), [doc])
        with self.assertRaises(UnicodeError):
            retrieval.check_hits(
                [{**hit, "matching_chunks": [{**chunk, "end_utf16": 1}]}], "vector", *args,
            )
        lexical = {**hit, "matching_chunks": []}
        with self.assertRaises(InvalidFixture):
            retrieval.check_hits([lexical, lexical], "lexical", *args)


if __name__ == "__main__":
    unittest.main()
