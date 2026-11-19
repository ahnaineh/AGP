"""Replay the published tool choices on a privately staged archive, offline."""

import argparse
import json
from pathlib import Path
import sys

import run

sys.path.insert(0, str(run.CHRONOLOGY))
from score import Original, request_passages

TRACE_HASH = "f709e3710d2f75cc4972191c5c57ac0eddb650b95b9e3dfb21f3c72546ae0c5d"


def recorded_calls(trace):
    writer, search, *expands = trace["search_and_tool_calls"]
    run.require([call["tool"] for call in [writer, search, *expands]] == [
        "memory_search", "agp_search_passages", "agp_expand_passage", "agp_expand_passage",
    ], "Unexpected recorded tool sequence")
    hits = trace["dispatches"][2]["tool_outputs"][0]["result"]["hits"]
    ids = [hit["passage_id"] for hit in hits]
    ranks = [{"rank": ids.index(call["arguments"]["passage_id"]) + 1} for call in expands]
    return [writer, search, *ranks]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--topic-only-control", action="store_true",
                        help="remove only the writer decision wording and verify original ranks")
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    trace_path = run.HERE / "run-5a713be/evidence.json"
    trace = json.loads(run.verified(trace_path, TRACE_HASH))
    run.verified(run.CHRONOLOGY / "README.md", run.RUBRIC)
    run.verified(run.CHRONOLOGY / "score.py", run.SCORER)
    calls = recorded_calls(trace)
    if args.topic_only_control:
        calls[0]["arguments"]["query"] = calls[1]["arguments"]["query"]

    evidence = run.run_attempt(run.PROFILES["failed"], args.source, calls)["evidence"]
    original = Original(args.source / "original.txt")
    report = {
        "recorded_calls": calls,
        "mock_dispatches": evidence["model_calls"],
        "tool_calls": evidence["tool_calls"],
        "internal_operations": evidence["internal_operations"],
        "released_text": evidence["answer"],
        "stages": {},
    }
    for stage, rows in (
        ("hits", evidence["retrieval"][:3]),
        ("expanded", evidence["retrieval"][3:]),
        ("writer", evidence["writer"]),
        ("reopened", evidence["reopened"]),
    ):
        packets = request_passages(original, rows)
        run.require(len(packets) == len(rows), f"Missing original at {stage}")
        report["stages"][stage] = {
            "spans": [[p["start_utf16"], p["end_utf16"]] for p in packets],
            "coverage": original.coverage(packets),
        }
    if args.topic_only_control:
        published = [[p["start_utf16"], p["end_utf16"]] for p in trace["opened_originals"]]
        actual = report["stages"]["hits"]["spans"] + report["stages"]["expanded"]["spans"]
        run.require(actual == published, "Topic-only control did not reproduce published openings")
    with args.output.open("x") as file:
        print(json.dumps(report, ensure_ascii=False, indent=2), file=file)


if __name__ == "__main__":
    main()
