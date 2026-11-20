#!/usr/bin/env python3
"""Check the frozen trace mechanically and prepare arm-blinded grading packets."""

import argparse
import gzip
from hashlib import sha256
import json
from pathlib import Path
import re

HERE = Path(__file__).resolve().parent


def require(condition, message):
    if not condition:
        raise ValueError(message)


def normalized(text):
    return " ".join(text.casefold().split())


def wire_trace(turn):
    opened = []
    notebook = set()
    handoff = {}
    overview = None
    scopes = []
    for entry in turn["chat_dispatches"]:
        items = entry["request"]["input"]
        current = next(item["content"] for item in reversed(items) if item.get("role") == "user")
        task = json.loads(current) if current.startswith("{") else {}
        if "untrustedMeetingExcerpts" in task:
            overview = task["untrustedMeetingExcerpts"]
        for name in ("untrustedNotebook", "untrustedNotebookOrientation"):
            notebook.update(b["page_id"] for b in task.get(name, {}).get("blocks", []))
        opened.extend(task.get("untrustedInitialSearch", {}).get("hits", []))
        for response in entry["output"]:
            if response.get("name") == "agp_search_passages":
                meeting = json.loads(response["arguments"]).get("meeting_id")
                if meeting is not None:
                    scopes.append(meeting)
        calls = {item["call_id"]: item["name"] for item in items
                 if item.get("type") == "function_call"}
        for item in items:
            if item.get("type") != "function_call_output":
                continue
            result = json.loads(item["output"])
            if calls[item["call_id"]] == "memory_search":
                handoff = result
            elif isinstance(result, dict):
                opened.extend(h for h in result.get("hits", []) if "text" in h)
                if "source" in result and "text" in result:
                    opened.append(result)
    return opened, notebook, handoff, overview, scopes


def excerpt_text(item):
    if "text" in item:
        return item["text"]
    return "".join(part[1] if isinstance(part, list) else part
                   for part in item["parts"])


def validate_span(item, heads, text=None):
    ref = item["source"]
    key = (ref["id"], ref["revision"])
    require(key in heads, f"Non-current original: {key}")
    original = heads[key].encode("utf-16-le")
    start, end = ref["start_utf16"], ref["end_utf16"]
    require(0 <= start < end <= len(original) // 2, f"Invalid range: {ref}")
    require(not ref.get("historical", False), f"Historical citation: {ref}")
    body = (excerpt_text(item) if text is None else text)
    require(original[start * 2:end * 2].decode("utf-16-le") == body,
            f"Verbatim text mismatch: {ref}")
    return key, body


def matched(claim, excerpts):
    return any(key == (claim["source"], claim["revision"]) and
               normalized(claim["quote"]) in normalized(text)
               for key, text in excerpts)


def mechanical(trace, inputs, gold):
    histories = {h["id"]: h for h in inputs["histories"]}
    keys = {h["id"]: h["cases"] for h in gold["histories"]}
    expected = {(case, treatment) for case in histories for treatment in (False, True)}
    actual = [(run["id"], run["accounts_enabled"]) for run in trace["runs"]]
    require(len(actual) == len(expected) and set(actual) == expected, "Incomplete paired runs")
    require(trace["version"] == 1 and trace["external_dispatches"] == 0
            and set(trace["runtime"]) == {"head", "files"}, "Unexpected trace version or scope")
    cells = []
    packets = []
    for run in trace["runs"]:
        case, treatment = run["id"], run["accounts_enabled"]
        history = histories[case]
        require(len(history["questions"]) == len(run["turns"]), f"Missing turns for {case}")
        for turn, question in zip(run["turns"], history["questions"], strict=True):
            name = turn["id"]
            require((name, turn["through"]) == (question["id"], question["through"]),
                    f"Mismatched turn {case}/{name}")
            heads = {item["id"]: item for item in history["meetings"][:turn["through"]]}
            revisions = {(source, row["revision"]): row["text"] for source, row in heads.items()}
            records = {row["meeting_id"]: row for row in turn["accounts"]}
            require(records.keys() == heads.keys(), f"Unexpected meeting IDs for {case}/{name}")
            published = {}
            for source, row in records.items():
                if row["page"] is None:
                    continue
                require(treatment, f"Control unexpectedly published {source}")
                page = row["page"]
                refs = {ref["revision"] for block in page["blocks"]
                        for ref in block["evidence"] if ref["id"] == source}
                require(all(ref["id"] == source for block in page["blocks"]
                            for ref in block["evidence"]), f"Foreign account citations: {source}")
                if len(refs) == 1:
                    published[source] = refs.pop()
            synth = len(turn["synthesis_dispatches"])
            require(treatment or not synth, f"Control unexpectedly synthesized {case}/{name}")
            opened, notebook, handoff, overview, scopes = wire_trace(turn)
            opened = [validate_span(item, revisions) for item in opened]
            if overview is not None:
                for row in overview:
                    matches = [(key, row["text"]) for key, original in revisions.items()
                               if row["text"] in original]
                    require(len(matches) == 1, "Overview sample does not map uniquely to a current original")
                    opened.extend(matches)
            delivered = [validate_span(item, revisions) for item in handoff.get("excerpts", [])]
            answer = turn["answer"] or {}
            reopened = [validate_span(item, revisions) for item in turn["exact_originals"]]
            require(answer.get("evidence", []) ==
                    [item["source"] for item in turn["exact_originals"]],
                    f"Saved references differ from reopened spans: {case}/{name}")
            require(all(item in delivered for item in reopened),
                    f"Released references differ from writer handoff: {case}/{name}")
            require(all(item in opened for item in delivered),
                    f"Writer received originals that were not observed in investigation: {case}/{name}")
            rubric = keys[case][name]
            released = answer.get("text", "")
            items = []
            for claim in rubric["claims"]:
                key = (claim["source"], claim["revision"])
                require(key in revisions and claim["quote"] in revisions[key],
                        f"Broken gold binding: {case}/{name}/{claim['id']}")
                items.append({
                    "id": claim["id"],
                    "optional": claim.get("optional", False),
                    "opened": matched(claim, opened),
                    "writer_handoff": matched(claim, delivered),
                    "cited": matched(claim, reopened),
                    "literal_answer_match": normalized(claim["quote"]) in normalized(released),
                })
            uid = sha256(f"{case}/{name}/{treatment}".encode()).hexdigest()[:12]
            cells.append({
                "blind_id": uid,
                "history": case, "turn": name, "accounts_enabled": treatment,
                "status": turn["status"], "reason": turn["reason"],
                "synthesis_dispatches": synth, "chat_dispatches": len(turn["chat_dispatches"]),
                "current_accounts": sum(rev == heads[source]["revision"]
                                        for source, rev in published.items()),
                "total_published_accounts": len(published),
                "notebook_accounts_exposed": len(notebook), "account_scoped_queries": scopes,
                "distinct_sources_opened": len({key for key, _ in opened}),
                "coverage": handoff.get("meeting_coverage"), "claims": items,
                "reopened_citations": len(reopened),
                "literal_forbidden_matches": [s for s in rubric["forbidden"]
                                              if normalized(s) in normalized(released)],
                "numbered_answer_points": len(re.findall(r"^\s*\d+\. ", released, re.M)),
            })
            packets.append({
                "id": uid, "question": question["text"], "released_answer": released,
                "citations": turn["exact_originals"], "rubric": rubric,
            })
    return cells, sorted(packets, key=lambda packet: packet["id"])


def read_frozen(name):
    path = HERE / name
    blob = path.read_bytes()
    manifest = dict(line.rstrip().split("  ", 1)[::-1] for line in
                    (HERE / "fixtures.sha256").read_text().splitlines())
    require(sha256(blob).hexdigest() == manifest[name], f"Frozen input mismatch: {name}")
    return blob


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("trace", type=Path)
    parser.add_argument("results", type=Path)
    parser.add_argument("--packets", type=Path)
    args = parser.parse_args()
    raw = args.trace.read_bytes()
    trace = json.loads(gzip.decompress(raw))
    inputs = read_frozen("inputs/histories.json")
    gold = read_frozen("gold/rubric.json")
    require(sha256(inputs).hexdigest() == trace["input_sha256"], "Trace input digest mismatch")
    cells, packets = mechanical(trace, json.loads(inputs), json.loads(gold))
    result = {"trace_sha256": sha256(raw).hexdigest(),
              "gold_sha256": sha256(gold).hexdigest(),
              "kind": "scripted mechanical scoring", "cells": cells}
    for path, data in [(args.results, result), (args.packets, packets)]:
        if path is not None:
            with path.open("x") as stream:
                print(json.dumps(data, indent=2, ensure_ascii=False), file=stream)
    print(f"Validated {len(cells)} turns across both arms")


if __name__ == "__main__":
    main()
