import json
from pathlib import Path
import tempfile
import unittest

import harborpulse as hp


def fixtures():
    names = [f"harborpulse-{chr(97 + i)}" for i in range(hp.MEETING_COUNT)]
    meetings = [
        f"Meeting: {name}\nRecorded: 2026-11-{i:02}T09:00:00.000Z\n"
        f"Speaker identity: unassigned\n\nJohn: Sensor HP-{100 + i} arrived.\n\n"
        "Mira: The shipment arrived on Tuesday."
        for i, name in enumerate(names, 1)
    ]
    transcript = "\n\n".join([
        "synthetic-harborpulse-transcript / revision 2\nSYNTHETIC EXPLORATION FIXTURE.",
        *meetings,
    ])
    records = [
        f"{qid} [direct] When did sensor HP-101 arrive?\n"
        f"A: PRIVATEANSWER.\nEvidence: {names[0]} — John."
        for qid in hp.QUESTION_IDS
    ]
    records[104] = (
        "Q105 [unanswerable] What is the serial number inside the chipset?\n"
        "A: PRIVATEANSWER.\nEvidence: No source statement."
    )
    key = "\n\n".join([
        "HarborPulse Retrieval Evaluation — Ground Truth / revision 1\nSynthetic key.",
        *records,
    ]) + "\n\n---\nEvaluation notes:\nNotes.\n"
    return transcript, key


class HarborPulseTests(unittest.TestCase):
    def setUp(self):
        self.transcript, self.key = fixtures()
        self.passages = hp.parse_transcript(self.transcript)
        self.queries = hp.project_queries(self.key)
        self.index = hp.LexicalIndex(self.passages)

    def test_transcript_parser_retains_speakers_and_exact_source_lines(self):
        self.assertEqual(len(self.passages), 30)
        first = self.passages[0]
        self.assertEqual(first.passage_id, "harborpulse-a-p01")
        self.assertEqual(first.speakers, {"John"})
        self.assertEqual(
            first.text, self.transcript.splitlines()[first.first_line - 1 : first.last_line][0],
        )
        with self.assertRaises(hp.InvalidFixture):
            hp.parse_transcript(self.transcript + "\n\n" + self.key)
        with self.assertRaises(hp.InvalidFixture):
            hp.parse_transcript(self.key)

    def test_lexical_rank_uses_whole_identifiers_and_stable_ties(self):
        hits = self.index.rank("HP-109 arrived", 3)
        self.assertEqual([p.passage_id for p, _ in hits], [
            "harborpulse-i-p01", "harborpulse-a-p01", "harborpulse-a-p02",
        ])
        self.assertEqual(self.index.rank("HP-999", 3), [])

    def test_gold_changes_do_not_change_retrieval_or_replay(self):
        altered = (
            self.key.replace("PRIVATEANSWER", "ANSWER_CANARY")
            .replace("[direct]", "[gold-canary]")
            .replace("Evidence: harborpulse-a — John.", "Evidence: harborpulse-b — Mira.")
        )
        projected = hp.project_queries(altered)
        self.assertEqual(projected, self.queries)
        original_packet = hp.prepare_replay(self.index, self.queries, "transcript-hash")
        altered_packet = hp.prepare_replay(self.index, projected, "transcript-hash")
        self.assertEqual(altered_packet, original_packet)
        serialized = hp.canonical_json(original_packet)
        for private in (b"PRIVATEANSWER", b"ANSWER_CANARY", b"gold-canary", b"unanswerable",
                        b"Ground Truth", b"Evidence:", b"key_sha256"):
            self.assertNotIn(private, serialized)
        self.assertEqual(len(original_packet["requests"]), hp.REPLAY_LIMITS["max_requests_total"])
        self.assertEqual(original_packet["limits"]["max_retries"], 0)
        for request in original_packet["requests"]:
            self.assertLessEqual(len(hp.canonical_json(request["payload"])), 12000)
            self.assertLessEqual(len(request["payload"]["passages"]), 8)
        before = hp.baseline_report(self.index, self.queries, self.key, "source", "key-1")
        after = hp.baseline_report(self.index, projected, altered, "source", "key-2")
        self.assertEqual(
            [q["retrieved"] for q in before["questions"]],
            [q["retrieved"] for q in after["questions"]],
        )
        self.assertNotEqual(before["coverage_at"]["1"], after["coverage_at"]["1"])
        self.assertIsNone(before["questions"][104]["coverage_at"]["20"])
        self.assertEqual(before["coverage_at"]["20"]["excluded_unanswerable"], 1)

    def test_duplicate_question_and_evidence_are_rejected(self):
        with self.assertRaises(hp.InvalidFixture):
            hp.project_queries(self.key.replace("Q002", "Q001", 1))
        with self.assertRaises(hp.InvalidFixture):
            hp.load_gold(self.key.replace("— John.", "— John, John.", 1), self.passages)

    def test_replay_counts_missing_and_failed_and_fences_citations(self):
        packet = hp.prepare_replay(self.index, self.queries, "transcript-hash")
        packet_bytes = hp.artifact_json(packet).encode()
        first = packet["requests"][0]
        visible = first["payload"]["passages"][0]["passage_id"]
        unseen = self.passages[-1].passage_id
        self.assertNotIn(unseen, [p["passage_id"] for p in first["payload"]["passages"]])
        results = {
            "packet_sha256": hp.sha256(packet_bytes),
            "results": [
                {"question_id": first["question_id"], "status": "answered",
                 "answer": "Answer prose", "citations": [visible, visible, unseen]},
                {"question_id": hp.REPLAY_IDS[1], "status": "failed"},
            ],
        }
        report = hp.score_replay(self.index, packet, packet_bytes, results, self.key, "hash")
        self.assertEqual(report["statuses"], {"answered": 1, "failed": 1, "missing": 6})
        self.assertEqual(report["questions"][0]["citation_validity"], 0.5)
        self.assertTrue(report["questions"][0]["citation_coverage"]["all_meeting_speakers"])
        self.assertFalse(report["questions"][1]["citation_coverage"]["any_meeting"])
        self.assertIsNone(report["questions"][1]["citation_validity"])
        self.assertNotIn("Answer prose", json.dumps(report))
        with self.assertRaises(hp.InvalidFixture):
            hp.score_replay(self.index, packet, packet_bytes + b" ", results, self.key, "hash")
        with self.assertRaises(hp.InvalidFixture):
            hp.score_replay(self.index, packet, packet_bytes, {}, self.key, "hash")

    def test_output_never_overwrites_an_existing_file(self):
        runs = Path(__file__).parent / "runs"
        runs.mkdir(exist_ok=True)
        with tempfile.TemporaryDirectory(dir=runs) as directory:
            path = Path(directory) / "report.json"
            hp.write_new(path, {"result": "original"})
            with self.assertRaises(FileExistsError):
                hp.write_new(path, {"result": "replacement"})
            self.assertEqual(json.loads(path.read_bytes()), {"result": "original"})


if __name__ == "__main__":
    unittest.main()
