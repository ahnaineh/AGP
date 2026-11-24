#!/usr/bin/env python3
"""Score exact eligible originals at discovery, handoff and release."""
import argparse
import gzip
import json
from pathlib import Path
from statistics import median

from run import HERE, HOLDOUT, controls, digest, frozen


def load(path):
    return json.loads(path.read_text())


def original_span(row, transcripts, frontier):
    source = row["source"]
    key = source["id"], source["revision"]
    if frontier.get(key[0]) != key[1]:
        raise ValueError(f"Wrong revision in evidence: {source}")
    start, end = source["start_utf16"], source["end_utf16"]
    original = transcripts[key].encode("utf-16-le")
    excerpt = row["text"] if "text" in row else "".join(
        part[1] if isinstance(part, list) else part for part in row["parts"]
    )
    if not 0 <= start < end <= len(original) // 2:
        raise ValueError(f"Invalid original offsets: {source}")
    if excerpt != original[2 * start:2 * end].decode("utf-16-le"):
        raise ValueError(f"Non-verbatim original: {source}")
    return key, start, end, excerpt


def score_turn(turn, gold, transcripts, mode, expect_literal):
    frontier = turn["frontier"]
    opened, writer = set(), set()
    ranked_sources = None
    tools, search, coverage = None, [], []
    primed = False
    for event in turn["requests"]:
        wire = event["request"]["input"]
        outputs = [json.loads(item["output"]) for item in wire
                   if item.get("type") == "function_call_output"]
        if event["role"] == "investigator":
            if tools is None:
                tools = {tool["name"] for tool in event["request"]["tools"]}
                task = json.loads(next(item["content"] for item in reversed(wire)
                                       if item.get("role") == "user"))
                initial = task.get("untrustedInitialSearch", {}).get("hits", [])
                opened.update(original_span(row, transcripts, frontier) for row in initial)
                primed = "untrustedInitialSearch" in task
                if task["originalQuestion"] != turn["question"]:
                    raise ValueError("The investigator did not see the frozen question")
            if outputs and ranked_sources is None:
                first = outputs[0]
                hits = first if isinstance(first, list) else first.get("hits", [])
                ranked_sources = [(row["source"]["id"], row["source"]["revision"]) for row in hits]
            for output in outputs:
                if isinstance(output, dict):
                    if output.get("mode") == "hybrid":
                        coverage.append(output["coverage"])
                    rows = output.get("hits", [output])
                    opened.update(original_span(row, transcripts, frontier) for row in rows
                                  if "text" in row)
            search.extend((item["name"], json.loads(item["arguments"]))
                          for item in event["output"] if item["type"] == "function_call")
        if event["role"] == "writer_handoff":
            for output in outputs:
                writer.update(original_span(row, transcripts, frontier)
                              for row in output.get("excerpts", []))
    hybrid = mode == "hybrid"
    expected_tool = (
        "agp_find_sources" if expect_literal else
        "agp_retrieve_sources" if hybrid else "agp_search_passages"
    )
    if (tools is None or ("agp_retrieve_sources" in tools) != hybrid or
        not search or search[0][0] != expected_tool or search[0][1]["limit"] != 5):
        raise ValueError(f"Unexpected tool availability or route for {turn['id']}")
    # The same result can reappear in successive Responses requests.
    if hybrid:
        active = turn["coverage"]
        if not active["complete"] or active["indexed"] != len(frontier):
            raise ValueError("The hybrid index does not cover this frontier")
        if not expect_literal and (not coverage or any(item != active for item in coverage)):
            raise ValueError("No hybrid result from the complete active index")
    cited = {original_span(row, transcripts, frontier) for row in turn["citations"]}
    if not cited <= writer or not writer <= opened:
        raise ValueError("Evidence crossed a stage without an observed original")
    if expect_literal and (coverage or turn["status"] != "succeeded"):
        raise ValueError(f"Literal lookup did not complete independently of hybrid: {turn['id']}")
    if turn["id"] == "code-absent" and (ranked_sources or opened or writer or cited):
        raise ValueError("The absent identifier matched a near miss")
    answer = (turn["answer"] or {}).get("text", "")
    claims = []
    for claim in gold:
        key = claim["source"], claim.get("revision", 1)
        anchor = claim["anchor"]
        if frontier.get(key[0]) != key[1] or anchor not in transcripts[key]:
            raise ValueError(f"Gold does not match the frozen frontier: {claim}")

        def contains(rows):
            return any(row[0] == key and anchor in row[3] for row in rows)

        claims.append({
            "anchor": claim.get("id", anchor),
            "first_ranked_source_position": (
                ranked_sources.index(key) + 1 if key in (ranked_sources or []) else None
            ),
            "opened": contains(opened),
            "writer": contains(writer),
            "cited": contains(cited),
            "quoted_and_cited": contains(cited) and anchor in answer,
        })
    return {
        "id": turn["id"],
        "question": turn["question"],
        "route": expected_tool,
        "query": search[0][1]["query"],
        "primed": primed,
        "status": turn["status"],
        "reason": turn["reason"],
        "ask_ms": round(turn["ask_us"] / 1000, 3),
        "requests": len(turn["requests"]),
        "expansions": sum(name == "agp_expand_passage" for name, _ in search),
        "ranked_sources": ranked_sources or [],
        "opened_spans": len(opened),
        "writer_spans": len(writer),
        "reopened_citations": len(cited),
        "claims": claims,
        "answer": answer,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("run", type=Path)
    args = parser.parse_args()
    trace = json.loads(gzip.decompress((args.run / "trace.json.gz").read_bytes()))
    if (trace["fixtures"] != frozen() or trace["controls"] != controls()
        or trace["external_requests"] != 0
        or trace["runtime_archive_sha256"] != digest((args.run / "runtime.tar.gz").read_bytes())):
        raise ValueError("Replay provenance does not match")
    plans = {}
    holdout = load(HOLDOUT / "inputs/plan.json")
    for wording in ("literal", "paraphrase"):
        plans[wording] = (
            holdout["meetings"],
            [case for case in holdout["cases"] if case["id"] != "overview"],
            load(HOLDOUT / "gold/rubric.json")["cases"],
            {(record["id"], record["revision"]):
             (HOLDOUT / "inputs/transcripts" / record["file"]).read_text()
             for record in holdout["meetings"]},
        )
    independent = load(HERE / "controls.json")
    plans["question"] = (independent["meetings"], independent["cases"],
                         load(HERE / "control_gold.json"),
                         {(record["id"], 1): record["text"] for record in independent["meetings"]})
    results = {}
    for run in trace["runs"]:
        arm, wording = run["arm"], run["wording"]
        records, cases, gold, transcripts = plans[wording]
        rows = []
        for turn, case in zip(run["turns"], cases, strict=True):
            frontier = {m["id"]: m.get("revision", 1)
                        for m in records[:case.get("through", len(records))]}
            if (turn["id"], turn["question"], turn["frontier"]) != (
                case["id"], case[wording], frontier
            ):
                raise ValueError("Question or frontier changed during replay")
            rows.append(score_turn(turn, gold[case["id"]], transcripts, arm,
                                   case["id"] in {"code-present", "code-absent", "phrase"}))
        claims = [claim for row in rows for claim in row["claims"]]
        results[f"{arm}/{wording}"] = {
            "anchors": len(claims),
            "opened": sum(c["opened"] for c in claims),
            "writer": sum(c["writer"] for c in claims),
            "cited": sum(c["cited"] for c in claims),
            "quoted_and_cited": sum(c["quoted_and_cited"] for c in claims),
            "completed": sum(r["status"] == "succeeded" for r in rows),
            "reopened_citations": sum(r["reopened_citations"] for r in rows),
            "median_ask_ms": median(r["ask_ms"] for r in rows),
            "prepare_ms": sum(t["prepare_ms"] for t in run["turns"]),
            "setup_ms": run["setup_ms"],
            "rows": rows,
        }
    if set(results) != {f"{arm}/{wording}" for arm in trace["arms"] for wording in plans}:
        raise ValueError("Replay matrix is incomplete")
    if "hybrid" in trace["arms"]:
        for wording in plans:
            for a, b in zip(results[f"lexical/{wording}"]["rows"],
                            results[f"hybrid/{wording}"]["rows"], strict=True):
                if a["query"] != b["query"]:
                    raise ValueError(f"Arms used different search queries: {wording}/{a['id']}")
    (args.run / "metrics.json").write_text(json.dumps(results, indent=2) + "\n")


if __name__ == "__main__":
    main()
