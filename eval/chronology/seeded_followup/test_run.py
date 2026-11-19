import hashlib
import json
from pathlib import Path
import sqlite3
import tempfile
import unittest

from run import FIRST, first_turn, historical_timing, seed_prior, verified


def event(kind, **payload):
    return kind, json.dumps({"runId": "first", **payload})


class SeedGuardsTest(unittest.TestCase):
    def test_failed_turn_reads_only_through_its_terminal_event(self):
        def history():
            yield event("userSubmitted", text=FIRST)
            yield event("runChanged", status="running")
            yield "partialInvestigationEvidence", "CANARY_UNPARSED_PARTIAL"
            yield event("runChanged", status="failed", reason="deadline")
            self.fail("Later event was read")

        self.assertEqual(first_turn(history(), "failed", "deadline"), {
            "question": FIRST, "status": "failed", "reason": "deadline",
            "answer": None,
        })

    def test_completed_seed_discards_checkpoints_and_later_answer(self):
        answer = {
            "version": 2, "text": "Exact prior answer é", "evidence": [],
            "provider": "openai", "model": "historical", "modelCalls": 4,
            "toolCalls": 2, "internalOperations": 10, "sourceSequence": 2,
            "investigationCheckpoints": ["CANARY_CHECKPOINT"],
            "unexpected": "CANARY_UNKNOWN_HINT",
        }
        first = {"question": FIRST, "status": "succeeded", "reason": "", "answer": answer}
        profile = {"status": "succeeded", "reason": ""}
        recorded = {"controller": {"reopened_first": first, "reopened_followup": {
            "answer": "CANARY_LATE_ANSWER",
        }}}
        rows = [
            event("userSubmitted", text=FIRST),
            event("runChanged", status="running"),
            event("textAppended", text=json.dumps(answer)),
            event("runChanged", status="succeeded", reason=""),
            ("userSubmitted", "CANARY_LATE_TURN"),
            ("textAppended", "CANARY_LATE_ANSWER"),
        ]
        db = sqlite3.connect(":memory:")
        try:
            db.execute("CREATE TABLE events (sequence, conversation_id, branch_id, type, payload)")
            db.executemany("INSERT INTO events VALUES (?, 'desktop', 'desktop-main', ?, ?)",
                           [(i, *row) for i, row in enumerate(rows, 2)])
            payload = db.serialize()
        finally:
            db.close()
        seed = seed_prior(payload, profile, recorded)
        self.assertEqual(seed["answer"]["text"], answer["text"])
        self.assertNotIn("CANARY", json.dumps(seed))
        first["answer"] = {**answer, "text": "drift"}
        with self.assertRaisesRegex(ValueError, "disagrees with trace"):
            seed_prior(payload, profile, recorded)

    def test_rejects_wrong_status_wrong_question_and_interleaved_turn(self):
        submitted = event("userSubmitted", text=FIRST)
        running = event("runChanged", status="running")
        failed = event("runChanged", status="failed", reason="deadline")
        for rows in (
            [event("userSubmitted", text="Other project"), running, failed],
            [submitted, running, event("runChanged", status="succeeded", reason="")],
            [submitted, running, event("userSubmitted", text=FIRST), failed],
            [submitted, running],
        ):
            with self.subTest(rows=rows), self.assertRaises(ValueError):
                first_turn(rows, "failed", "deadline")

    def test_frozen_byte_guard_rejects_a_one_byte_change(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "input"
            path.write_bytes(b"abc")
            digest = hashlib.sha256(b"abc").hexdigest()
            self.assertEqual(verified(path, digest), b"abc")
            path.write_bytes(b"abd")
            with self.assertRaisesRegex(ValueError, "SHA-256 mismatch"):
                verified(path, digest)

    def test_historical_trace_does_not_invent_transport_timing(self):
        timing = historical_timing()
        self.assertEqual(timing["saved_turn_reason"], "deadline")
        self.assertEqual([r["adapter_outcome"] for r in timing["dispatches"]],
                         ["received", "received", "cancelled"])
        self.assertEqual(timing["dispatches"][-1]["guard_outcome"], "response_unverified")
        self.assertFalse(timing["dispatches"][-1]["response_verified"])
        self.assertTrue(all(r["elapsed_us"] is None for r in timing["dispatches"]))


if __name__ == "__main__":
    unittest.main()
