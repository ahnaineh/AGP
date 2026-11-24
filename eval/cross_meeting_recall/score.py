#!/usr/bin/env python3
"""Score verbatim originals, draft and release under matched passage budgets."""
import argparse
from collections import defaultdict
import gzip
import importlib.util
import json
from math import ceil
from pathlib import Path
from statistics import median
import sys

from run import HERE, PASSAGE, digest, paired

spec = importlib.util.spec_from_file_location("hybrid_score", paired.HERE / "score.py")
paired_score = importlib.util.module_from_spec(spec)
local_run = sys.modules["run"]
try:
    sys.modules["run"] = paired
    spec.loader.exec_module(paired_score)
finally:
    sys.modules["run"] = local_run

load = paired_score.load


def plans():
    holdout = load(paired.HOLDOUT / "inputs/plan.json")
    cases = [case for case in holdout["cases"] if case["id"] != "overview"]
    transcripts = {
        (m["id"], m["revision"]): (
            paired.HOLDOUT / "inputs/transcripts" / m["file"]).read_text()
        for m in holdout["meetings"]
    }
    gold = load(paired.HOLDOUT / "gold/rubric.json")["cases"]
    for wording in ("paraphrase", "literal"):
        yield "bellwether", wording, cases, transcripts, gold

    for group, fixture, answer_key, wordings in (
        ("prior-controls", paired.HERE / "controls.json", paired.HERE / "control_gold.json", ["question"]),
        ("new-controls", PASSAGE / "controls.json", PASSAGE / "gold.json", ["paraphrase", "literal"]),
    ):
        data = load(fixture)
        transcripts = {(r["id"], r.get("revision", 1)): r["text"] for r in data["meetings"]}
        gold = load(answer_key)
        for wording in wordings:
            yield group, wording, data["cases"], transcripts, gold

    inputs = load(HERE / "independent.json")
    yield ("independent", "question", inputs["cases"],
           {(record["id"], 1): record["text"] for record in inputs["meetings"]},
           load(HERE / "independent_gold.json"))


def wire_ranges(turn, transcripts):
    stages = {"opened": [], "writer": []}
    encodings = 0
    expansions = 0
    for event in turn["requests"]:
        wire = event["request"]["input"]
        if event["role"] == "investigator":
            task = paired_score.json.loads(next(
                item["content"] for item in reversed(wire) if item.get("role") == "user"))
            found = task.get("untrustedInitialSearch", {}).get("hits", [])
            encodings += sum(item.get("name") == "agp_retrieve_sources" for item in event["output"])
            expansions += sum(item.get("name") == "agp_expand_passage" for item in event["output"])
        else:
            found = []
        for item in wire:
            if item.get("type") != "function_call_output":
                continue
            out = json.loads(item["output"])
            if not isinstance(out, dict):
                continue
            if event["role"] == "investigator":
                found.extend(r for r in out.get("hits", [out]) if "text" in r)
            elif event["role"] == "writer_handoff":
                stages["writer"].extend(
                    paired_score.original_span(r, transcripts, turn["frontier"])
                    for r in out.get("excerpts", []))
        stages["opened"].extend(
            paired_score.original_span(r, transcripts, turn["frontier"]) for r in found)
    return {stage: list(dict.fromkeys(rows)) for stage, rows in stages.items()}, (encodings, expansions)


def draft(turn, transcripts):
    for event in turn["requests"]:
        if event["role"] != "writer_handoff":
            continue
        outputs = [json.loads(item["output"]) for item in event["request"]["input"]
                   if item.get("type") == "function_call_output"]
        packet = outputs[-1]
        response = json.loads(event["output"][0]["content"][0]["text"])
        selected = set(response.get("evidence", []))
        spans = []
        excerpts = packet.get("excerpts", [])
        for excerpt in excerpts:
            ids = {part[0] for part in excerpt.get("parts", []) if isinstance(part, list)}
            if ids & selected:
                spans.append(paired_score.original_span(excerpt, transcripts, turn["frontier"]))
        for statement in packet.get("statements", []):
            if statement["id"] not in selected:
                continue
            original = statement if "source" in statement else excerpts[statement["excerpt_index"]]
            spans.append(paired_score.original_span(original, transcripts, turn["frontier"]))
        return response["text"], spans
    return "", []


def host_times(turn):
    groups = defaultdict(int)
    for event, following in zip(turn["requests"], turn["requests"][1:]):
        names = {item.get("name") for item in event["output"]}
        if "agp_retrieve_sources" in names:
            stage = "query_and_rank"
        elif "agp_expand_passage" in names:
            stage = "open_passages"
        elif event["role"] == "investigator" and following["role"] == "writer_handoff":
            stage = "handoff"
        else:
            continue
        groups[stage] += following["at_us"] - event["at_us"]
    return groups


def score_trace(trace):
    assert trace["external_requests"] == 0
    result = {}
    runs = iter(trace["runs"])
    for arm in trace["arms"]:
        for group, wording, cases, transcripts, gold in plans():
            if trace.get("independent_only") and group != "independent":
                continue
            if (not trace.get("matched") and arm == "lexical"
                    and group in {"new-controls", "independent"}):
                continue
            run = next(runs)
            assert (run["arm"], run["wording"]) == (arm, wording)
            for case, turn in zip(cases, run["turns"], strict=True):
                assert (case["id"], case[wording]) == (turn["id"], turn["question"])
                key = f'{arm}/{group}/{wording}/{case["id"]}'
                literal = case["id"] in {"code-present", "code-absent", "phrase"}
                row = paired_score.score_turn(turn, gold[case["id"]], transcripts, arm, literal)
                stages, (encodings, expansions) = wire_ranges(turn, transcripts)
                draft_text, draft_spans = draft(turn, transcripts)
                row["draft"] = draft_text
                row["all_anchors_quoted_and_cited"] = (
                    all(claim["quoted_and_cited"] for claim in row["claims"])
                    if row["claims"] else case["id"] == "code-absent"
                    and not row["reopened_citations"]
                )
                for scored, claim in zip(row["claims"], gold[case["id"]], strict=True):
                    source = (claim["source"], claim.get("revision", 1))
                    anchor = claim["anchor"]
                    scored["draft_quoted"] = anchor in draft_text
                    scored["draft_quoted_with_evidence"] = scored["draft_quoted"] and any(
                        r[0] == source and anchor in r[3] for r in draft_spans)
                row["encoding_dispatches"] = encodings
                row["frontier"] = turn["frontier"]
                row["restarted_before"] = turn.get("restarted_before", False)
                if trace.get("matched") and group == "independent":
                    assert row["restarted_before"] == (case["id"] == "pickup-change")
                if trace["arm"] in {"feature", "workspace"} and group == "independent" and not literal:
                    records = load(HERE / "independent.json")["meetings"]
                    dates = {r["id"]: f"2031-03-{r['day']:02}T00:00:00.000Z" for r in records}
                    for event in turn["requests"]:
                        if event["role"] != "writer_handoff":
                            continue
                        for item in event["request"]["input"]:
                            if item.get("type") != "function_call_output":
                                continue
                            excerpts = json.loads(item["output"]).get("excerpts", [])
                            if len({excerpt["source"]["id"] for excerpt in excerpts}) > 1:
                                assert all(
                                    excerpt["meeting_id"] == excerpt["source"]["id"] and
                                    excerpt["recorded_at"] == dates[excerpt["meeting_id"]]
                                    for excerpt in excerpts
                                ), key
                row["host_us"] = host_times(turn)
                row["reopened"] = [citation["source"] for citation in turn["citations"]]
                row["wire"] = {
                    stage: [(s, rev, a, b, len(text.encode())) for (s, rev), a, b, text in rows]
                    for stage, rows in stages.items()
                }
                assert expansions == row["expansions"] <= 5
                assert encodings <= 1 and len(stages["writer"]) <= 3 and len(stages["opened"]) <= 5
                assert all(b - a <= 720 and size <= 2160
                           for rows in row["wire"].values() for _, _, a, b, size in rows)
                result[key] = row
    assert next(runs, None) is None
    return result


def summary(rows):
    claims = [claim for row in rows for claim in row["claims"]]
    ask_ms = sorted(row["ask_ms"] for row in rows)
    return {
        "turns": len(rows), "anchors": len(claims),
        "top1": sum(c["first_ranked_source_position"] == 1 for c in claims),
        "top5": sum(c["first_ranked_source_position"] is not None for c in claims),
        **{stage: sum(c[stage] for c in claims) for stage in
           ("opened", "writer", "draft_quoted", "draft_quoted_with_evidence", "quoted_and_cited")},
        "encodings": sum(row["encoding_dispatches"] for row in rows),
        "expansions": sum(row["expansions"] for row in rows),
        "requests": sum(row["requests"] for row in rows),
        "reopened_citations": sum(row["reopened_citations"] for row in rows),
        "ask_ms_median": median(ask_ms),
        "ask_ms_p95": ask_ms[ceil(0.95 * len(ask_ms)) - 1],
        **{f"{stage}_bytes": sum(span[-1] for row in rows for span in row["wire"][stage])
           for stage in ("opened", "writer")},
        **{f"{stage}_ms_median": median(values) / 1000
           for stage in ("query_and_rank", "open_passages", "handoff")
           if (values := [row["host_us"][stage] for row in rows if stage in row["host_us"]])},
    }


def compare(reference_rows, candidate_rows):
    assert reference_rows.keys() == candidate_rows.keys()
    for key, a in reference_rows.items():
        b = candidate_rows[key]
        fields = ["query", "route", "frontier", "expansions", "encoding_dispatches", "requests"]
        assert all(a[field] == b[field] for field in fields), (key, fields, a, b)
        assert sorted(a["ranked_sources"]) == sorted(b["ranked_sources"]), key
        if a["route"] != "agp_find_sources":
            assert a["opened_spans"] == b["opened_spans"] and a["writer_spans"] == b["writer_spans"], key
        if key.endswith("/code-absent"):
            assert a["answer"] == b["answer"] and not b["reopened"], key
        if a["route"] == "agp_find_sources" and "/independent/" not in key:
            assert a["wire"] == b["wire"] and a["answer"] == b["answer"], key


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("directories", type=Path, nargs="+", help="Merged-main replay first")
    p.add_argument("--output", type=Path, required=True)
    args = p.parse_args()
    runs = {}
    for directory in args.directories:
        raw = (directory / "trace.json.gz").read_bytes()
        trace = json.loads(gzip.decompress(raw))
        rows = score_trace(trace)
        if not runs:
            assert trace["arm"] in {"baseline", "feature", "workspace"}
            baseline = rows
            baseline_trace = trace
        else:
            for field in ("base", "pins", "matched", "independent_only"):
                assert baseline_trace.get(field) == trace.get(field), field
            for harness_input in ("probe", "script"):
                assert baseline_trace["harness"][harness_input] == trace["harness"][harness_input], harness_input
            if trace["arm"] not in {"feature", "workspace"}:
                compare(baseline, rows)
        assert trace["arm"] not in runs
        groups = defaultdict(list)
        for key, row in rows.items():
            groups[key.rsplit("/", 1)[0]].append(row)
        runs[trace["arm"]] = {
            "trace_sha256": digest(raw), "base": trace["base"], "runtime": trace["runtime"],
            "frozen_inputs": trace["pins"], "sdk": trace["sdk"], "harness": trace["harness"],
            "summary": {group: summary(group_rows) for group, group_rows in groups.items()},
            "rows": rows,
        }
    args.output.write_text(json.dumps(runs, ensure_ascii=False, indent=2) + "\n")


if __name__ == "__main__":
    main()
