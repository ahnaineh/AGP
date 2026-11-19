"""Compare the two admitted desktop paths on a digest-verified historical seed."""
import argparse
import json
from pathlib import Path

from replay_calls import Original, request_passages, run


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--delay-ms", type=int, default=250)
    parser.add_argument("--direct", action="store_true")
    parser.add_argument("--completed", action="store_true")
    parser.add_argument("--explicit-referent", action="store_true",
                        help="Replay the writer and first search arguments from ff23f01.")
    args = parser.parse_args()
    trace = json.loads(run.verified(
        run.HERE / "run-2488714/evidence.json",
        "d58bf7a77f0c2cf3dc75cc900846314be26cbe4d51a185fe9a61c43e25b3c2a0"))
    calls = trace["search_and_tool_calls"]
    if args.explicit_referent:
        recorded = json.loads(run.verified(
            run.HERE / "run-ff23f01/evidence.json", "c642d3af306afec35b59937eeaf78433eaac9b99d01810cfcd22bb6c45701f72"))
        calls = recorded["tool_calls"][:2]
    run.verified(run.CHRONOLOGY / "README.md", run.RUBRIC)
    run.verified(run.CHRONOLOGY / "score.py", run.SCORER)
    seed = "completed" if args.completed else "failed"
    report = {"seed": seed, "direct": args.direct, "delay_ms_per_mock_dispatch": args.delay_ms}
    for arm in ("baseline", "candidate"):
        observation = run.run_attempt(
            run.PROFILES[seed], args.source, calls,
            comparison={"prime": arm == "candidate", "delay_ms": args.delay_ms, "direct": args.direct})
        original = Original(args.source / "original.txt")
        row = observation["evidence"]
        report[arm] = {
            key: row[key] for key in ("model_calls", "tool_calls", "internal_operations",
                                      "answer", "dispatches", "selected_statements")}
        report[arm]["total_request_bytes"] = sum(d["request_bytes"] for d in row["dispatches"])
        first = next(i for i, d in enumerate(row["dispatches"]) if d["contains_original_hits"])
        report[arm]["first_original_dispatch"] = first + 1
        report[arm]["first_original_mock_entry_us"] = observation["timing"]["dispatches"][first]["mock_entered_us"]
        report[arm]["ask_elapsed_us"] = observation["timing"]["ask_elapsed_us"]
        for stage, rows in (("first_hits", row["retrieval"][:3]),
                            ("expanded", row["retrieval"][3:]),
                            ("writer", row["writer"]), ("reopened", row["reopened"])):
            packets = request_passages(original, rows)
            run.require(len(packets) == len(rows), f"Missing original at {stage}")
            report[arm][stage] = {
                "spans": [[p["start_utf16"], p["end_utf16"]] for p in packets],
                "coverage": original.coverage(packets)}
    baseline, candidate = report["baseline"], report["candidate"]
    run.require(baseline["first_original_dispatch"] == 3 and candidate["first_original_dispatch"] == 2,
                "Unexpected first dispatch containing originals")
    for stage in ("first_hits", "expanded", "writer", "reopened"):
        run.require(baseline[stage] == candidate[stage], f"Originals differ at {stage}")
    for stage in ("first_hits", "writer", "reopened"):
        for facet in ("original_target", "replacement"):
            run.require(candidate[stage]["coverage"][facet]["complete_required_range"],
                        f"{stage} lost {facet}")
    run.require(candidate["model_calls"] + 1 == baseline["model_calls"], "Expected one saved request")
    run.require(candidate["total_request_bytes"] < baseline["total_request_bytes"], "Wire bytes increased")
    run.require(candidate["answer"] == baseline["answer"], "Scripted release changed")
    with args.output.open("x") as output:
        print(json.dumps(report, ensure_ascii=False, indent=2), file=output)


if __name__ == "__main__":
    main()
