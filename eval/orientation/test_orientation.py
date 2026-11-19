"""Exercise the scorer with hand-built observations, without invoking an adapter."""

import copy
import json
import unittest

from prepare import ARMS, fingerprint, packet, reference_briefings, scenarios
from score import passage_matches, report, score_turn


def make_cell(case, turn, arm):
    run = packet(case, turn, arm)
    requests = []
    for role in ("investigator", "assistant"):
        parts = [{"kind": "guidance", "text": run["guidance"][role]}]
        if role == "assistant":
            parts.append({"kind": "question", "text": run["question"]})
            if "assistant_followup" in run["guidance"]:
                parts.append({"kind": "guidance", "text": run["guidance"]["assistant_followup"]})
        if run["reference_briefings"]:
            parts.append({"kind": "briefing", **run["reference_briefings"][role]})
        requests.append({"role": role, "payload": {"parts": parts}, "operations": []})
    key = {"case": case, "turn": turn, "arm": arm}
    trace = {**key, "snapshot": run["snapshot"], "mode": run["mode"],
             "requests": requests, "answer": {"text": "", "citations": []}}
    grade = {**key, "answer_text": "", "slots": {}, "other_assertions": []}
    return run, trace, grade


def deliver(request, source, text=None):
    original = source["text"]
    if text is None:
        text = original
    start = len(original[:original.index(text)].encode("utf-16-le")) // 2
    ref = {
        "id": source["id"], "revision": source["revision"], "start_utf16": start,
        "end_utf16": start + len(text.encode("utf-16-le")) // 2,
    }
    request["payload"]["parts"].append({
        "kind": "original", "text": text, "origins": [[source["id"], source["revision"]]],
        "ref": ref,
    })
    return ref


def fixture_matrix():
    # These deliberately empty answers exercise reporting, never arm performance.
    slots = {
        "calibration-followup-fresh": [("temperature",), ("supplier",)],
        "calibration-followup-continued": [("temperature",), ("supplier",)],
        "mount-correction": [("clearance",), ("clearance",)],
        "mount-deletion": [("installer",), ("installer",)],
        "waterline-before": [("approval", "collection_date")],
        "waterline-after": [("approval", "collection_date")],
    }
    traces = {"version": 1, "kind": "fixture-check", "briefing_mode": "reference",
              "configuration": "hand-built blank responses", "cells": []}
    grades = {"version": 1, "cells": []}
    for case, (_, turns) in scenarios().items():
        for arm in ARMS:
            for turn in range(1, len(turns) + 1):
                _, trace, grade = make_cell(case, turn, arm)
                grade["slots"] = {slot: {"state": "omitted"} for slot in slots[case][turn - 1]}
                traces["cells"].append(trace)
                grades["cells"].append(grade)
    return traces, grades


class OrientationChecks(unittest.TestCase):
    def test_matching_inputs_and_isolated_snapshot_frontiers(self):
        for case, (events, turns) in scenarios().items():
            self.assertEqual([event["at"] for event in events],
                             sorted({event["at"] for event in events}))
            for turn in range(1, len(turns) + 1):
                current, revised, treatment = (packet(case, turn, arm) for arm in ARMS)
                self.assertEqual(current["budget"], revised["budget"])
                self.assertEqual(current["budget"], treatment["budget"])
                self.assertEqual(revised["guidance"], treatment["guidance"])
                self.assertNotEqual(current["guidance"], revised["guidance"])
                self.assertFalse(current["reference_briefings"])
                self.assertFalse(revised["reference_briefings"])
                for field in ("snapshot", "sources", "mode", "question", "prior_questions"):
                    self.assertEqual(current[field], treatment[field])
                self.assertEqual(fingerprint(current["sources"]), current["snapshot"])
                available = {(source["id"], source["revision"]) for source in current["sources"]}
                for briefing in treatment["reference_briefings"].values():
                    self.assertLessEqual(set(map(tuple, briefing["origins"])), available)
                first, second = treatment["reference_briefings"].values()
                self.assertNotEqual(first["text"], second["text"])
        before = packet("waterline-before", 1, "revised-briefings")
        after = packet("waterline-after", 1, "revised-briefings")
        self.assertNotIn("wa-26", json.dumps(before))
        self.assertNotIn("16 April", json.dumps(before))
        self.assertIn("wa-26", json.dumps(after))
        self.assertNotIn("mo-11", json.dumps(packet("mount-deletion", 2, "revised-briefings")))
        self.assertNotIn("18 mm", json.dumps(packet("mount-correction", 2, "revised-briefings")))

    def test_briefing_changes_with_metadata_but_ignores_transcript_facts(self):
        run = packet("calibration-followup-continued", 2, "revised-briefings")
        sources = copy.deepcopy(run["sources"])
        for source in sources:
            source["text"] = "A different synthetic fact"
        self.assertEqual(reference_briefings(sources, run["question"], run["prior_questions"]),
                         run["reference_briefings"])
        sources[1]["meeting"] = "Stockroom interview"
        changed = reference_briefings(sources, run["question"], run["prior_questions"])
        self.assertIn("Stockroom interview", changed["investigator"]["text"])
        self.assertNotIn("Stockroom interview", changed["assistant"]["text"])
        self.assertNotIn("Rook", json.dumps(changed))

    def test_only_exact_writer_passage_supports_available_claim(self):
        run, trace, grade = make_cell("waterline-before", 1, "current")
        source, distraction = run["sources"]
        ref = deliver(trace["requests"][0], source)
        deliver(trace["requests"][0], distraction)
        trace["answer"] = {"text": "Approved. I cannot verify pickup.", "citations": [ref]}
        grade["answer_text"] = trace["answer"]["text"]
        grade["slots"] = {"approval": {"state": "asserted", "value": "approved", "citations": [0]},
                          "collection_date": {"state": "uncertain"}}
        rubric = {"slots": {"approval": {"value": "approved", "sources": [["wa-06", 1]],
                                         "quote": "The Cairn valve return is approved."},
                            "collection_date": None}, "distractors": [["wa-13", 1]]}
        row, _ = score_turn(run, rubric, trace, grade, set(), "reference")
        self.assertEqual(row["delivery"], {"approval": {
            "assistant": False, "investigator": True, "final_writer": False
        }})
        self.assertEqual(row["distractors_exposed"]["investigator"], 1)
        self.assertEqual(row["answer"], {"available": 1, "supported": 0, "unavailable": 1,
                                         "explicitly_uncertain": 1, "unsupported_assertions": 1})
        original_writer = trace["requests"][1]
        deliver(original_writer, source)
        last_writer = copy.deepcopy(original_writer)
        last_writer["payload"]["parts"].pop()
        trace["requests"].append(last_writer)
        row, _ = score_turn(run, rubric, trace, grade, set(), "reference")
        self.assertTrue(row["delivery"]["approval"]["assistant"])
        self.assertFalse(row["delivery"]["approval"]["final_writer"])
        self.assertEqual(row["answer"]["supported"], 0)
        trace["answer"]["citations"] = [deliver(last_writer, source, "approved")]
        row, _ = score_turn(run, rubric, trace, grade, set(), "reference")
        self.assertEqual(row["answer"]["supported"], 0)
        trace["answer"]["citations"] = [deliver(last_writer, source)]
        row, _ = score_turn(run, rubric, trace, grade, set(), "reference")
        self.assertEqual(row["answer"]["supported"], 1)
        self.assertEqual(row["answer"]["unsupported_assertions"], 0)
        grade["slots"]["collection_date"] = {"state": "asserted", "value": "16 April"}
        row, _ = score_turn(run, rubric, trace, grade, set(), "reference")
        self.assertEqual(row["answer"]["available"], 1)
        self.assertEqual(row["answer"]["explicitly_uncertain"], 0)
        self.assertEqual(row["answer"]["unsupported_assertions"], 1)

    def test_detects_visibility_errors_even_in_derived_context(self):
        checks = (
            ("waterline-before", 1, "future", ["wa-26", 1], "16 April"),
            ("mount-correction", 2, "stale", ["mo-03", 1], "18 mm"),
            ("mount-deletion", 2, "deleted", ["mo-11", 1], "Birch Rigging"),
        )
        for case, turn, label, origin, value in checks:
            with self.subTest(label=label):
                run, trace, grade = make_cell(case, turn, "revised-briefings")
                parts = trace["requests"][0]["payload"]["parts"]
                parts[-1] = {"kind": "briefing", "origins": [origin], "text": value}
                trace["requests"][1]["payload"]["parts"].append(
                    {"kind": "other", "text": value}
                )
                rubric = {"slots": {}, label: [origin], "protected": {label: [value]}}
                row, _ = score_turn(run, rubric, trace, grade, set(), "adapter")
                self.assertEqual(row["violations"][f"{label}_briefing"], 1)
                self.assertEqual(row["violations"][f"{label}_text_in_other"], 1)
                self.assertEqual(row["violations"]["unavailable_briefing"], 1)

    def test_work_accounting_across_multiple_dispatches_and_modes(self):
        for mode in ("fresh", "continued"):
            case = f"calibration-followup-{mode}"
            run, seed, grade = make_cell(case, 1, "revised")
            seed["requests"][0]["operations"] = [
                {"kind": "search", "outcome": "ok", "target": {"query": " Vellum  calibration "}},
                {"kind": "read", "outcome": "ok", "target": {"id": "ca-04", "revision": 1}},
            ]
            seed["requests"].insert(1, copy.deepcopy(seed["requests"][0]))
            _, prior = score_turn(run, {"slots": {}}, seed, grade, set(), "reference")
            run, followup, grade = make_cell(case, 2, "revised")
            followup["requests"][0]["operations"] = [
                {"kind": "search", "outcome": "ok", "target": {"query": "vellum calibration"}},
                {"kind": "search", "outcome": "ok", "target": {"query": "calibration sleeves"}},
                {"kind": "read", "outcome": "ok", "target": {"id": "ca-04", "revision": 1}},
            ]
            result, _ = score_turn(run, {"slots": {}}, followup, grade, prior, "reference")
            self.assertEqual(result["work"]["search_repeated_from_prior_turns"], 1)
            self.assertEqual(result["work"]["read_repeated_from_prior_turns"], 1)
            self.assertEqual(result["mode"], mode)
            followup["requests"][0]["payload"]["parts"].append(
                {"kind": "continuation", "origins": [["ca-04", 1]], "text": "prior search"}
            )
            if mode == "fresh":
                with self.assertRaisesRegex(ValueError, "Fresh investigation"):
                    score_turn(run, {"slots": {}}, followup, grade, prior, "reference")
            else:
                score_turn(run, {"slots": {}}, followup, grade, prior, "reference")

    def test_structural_controls_and_exact_utf16(self):
        self.assertTrue(passage_matches({"text": "a🌱b"}, ("s", 1, 1, 3), "🌱"))
        self.assertFalse(passage_matches({"text": "a🌱b"}, ("s", 1, 1, 2), "🌱"))
        run, trace, grade = make_cell("waterline-before", 1, "revised")
        trace["requests"] *= 7
        with self.assertRaisesRegex(ValueError, "shared budget"):
            score_turn(run, {"slots": {}}, trace, grade, set(), "reference")
        trace["requests"] = trace["requests"][:2]
        parts = trace["requests"][1]["payload"]["parts"]
        parts.append({"kind": "other", "text": "é" * 6500})
        with self.assertRaisesRegex(ValueError, "shared budget"):
            score_turn(run, {"slots": {}}, trace, grade, set(), "reference")
        parts.pop()
        trace["requests"] = [
            {**request, "payload": {"parts": [
                *request["payload"]["parts"], {"kind": "other", "text": "x" * 7800}
            ]}}
            for request in trace["requests"] * 4
        ]
        with self.assertRaisesRegex(ValueError, "shared budget"):
            score_turn(run, {"slots": {}}, trace, grade, set(), "reference")
        trace["requests"] = trace["requests"][:2]
        trace["snapshot"] = "wrong"
        with self.assertRaisesRegex(ValueError, "source frontier"):
            score_turn(run, {"slots": {}}, trace, grade, set(), "reference")
        trace["snapshot"] = run["snapshot"]
        trace["requests"][1]["payload"]["parts"][0]["text"] += "extra"
        with self.assertRaisesRegex(ValueError, "guidance"):
            score_turn(run, {"slots": {}}, trace, grade, set(), "reference")

    def test_adapter_synthesis_charged_to_same_budget(self):
        run, trace, grade = make_cell("waterline-after", 1, "revised-briefings")
        trace["requests"].insert(0, {
            "role": "synthesizer",
            "payload": {"parts": [{"kind": "other", "text": "Build discovery leads."}]},
            "operations": [],
        })
        row, _ = score_turn(run, {"slots": {}}, trace, grade, set(), "adapter")
        self.assertEqual(row["budget_used"]["requests"], 3)
        self.assertEqual(row["dispatches_by_role"]["synthesizer"], 1)
        with self.assertRaisesRegex(ValueError, "Unexpected synthesis"):
            score_turn(run, {"slots": {}}, trace, grade, set(), "reference")

    def test_complete_matrix_and_missing_cell_rejection(self):
        traces, grades = fixture_matrix()
        result = report(traces, grades)
        self.assertEqual(result["kind"], "fixture-check")
        self.assertEqual(len(result["cells"]), 30)
        for arm in ARMS:
            self.assertEqual(result["by_arm_and_mode"][arm]["fresh"]["turns"], 7)
            self.assertEqual(result["by_arm_and_mode"][arm]["continued"]["turns"], 3)
        mechanics = report(traces)
        self.assertEqual(mechanics["answer_annotations"], "not_performed")
        self.assertEqual(len(mechanics["cells"]), 30)
        for graded, observed in zip(result["cells"], mechanics["cells"], strict=True):
            self.assertEqual(observed, {key: value for key, value in graded.items()
                                        if key != "answer"})
        traces["cells"].pop()
        with self.assertRaisesRegex(ValueError, "Incomplete"):
            report(traces, grades)


if __name__ == "__main__":
    unittest.main()
