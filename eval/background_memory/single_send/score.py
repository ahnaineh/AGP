#!/usr/bin/env python3
"""Bind desktop requests, writer IDs, saved points and exact spans to frozen gold."""

import argparse
import gzip
from hashlib import sha256
import json
from pathlib import Path
import re
import runpy

HERE = Path(__file__).resolve().parent
BASE = HERE.parent
frozen = runpy.run_path(str(BASE / "score.py"))
require = frozen["require"]
span = frozen["validate_span"]
matched = frozen["matched"]
normalized = frozen["normalized"]


def read_trace(path):
    return json.loads(gzip.decompress(path.read_bytes()))


def sha(path):
    return sha256(path.read_bytes()).hexdigest()


def user_task(request):
    text = next(item["content"] for item in reversed(request["input"])
                if item.get("role") == "user")
    return json.loads(text) if text.startswith("{") else {}


def points(entry):
    return json.loads(entry["output"][0]["content"][0]["text"])["points"]


def ledgers(entries, events, expected="received"):
    admissions = [row for row in events if row["event"] == "admission"]
    outcomes = [row for row in events if row["event"] == "outcome"]
    attempts = list(range(1, len(entries) + 1))
    require([row["attempt"] for row in admissions] == attempts ==
            [row["attempt"] for row in outcomes], "Request journal cardinality/order")
    require(all(row["transport"]["client"] == "injected" for row in outcomes),
            "Request outside injected transport")
    wanted = ["received"] * len(entries)
    if wanted:
        wanted[-1] = expected
    require([row["status"] for row in outcomes] == wanted, "Request journal outcome")
    for entry, outcome in zip(entries, outcomes, strict=True):
        require(entry["request"]["store"] is False, "Request enabled provider storage")
        if outcome["status"] != "cancelled":
            require(entry["http_status"] == outcome["transport"]["http_status"],
                    "HTTP status differs from journal")


def archive_wire(turn, heads, question, archived_points=()):
    ordered = sorted(heads.values(), key=lambda row: (-row["day"], row["id"]))
    revisions = {(row["id"], row["revision"]): row["text"] for row in ordered}
    opened, batches, via, offered, selected = [], [], [], [], []
    candidates = list(archived_points)
    for entry in turn["chat_dispatches"]:
        task = user_task(entry["request"])
        require(task.get("originalQuestion") == question, "Question differs from frozen fixture")
        if "untrustedMeetingExcerpts" in task:
            refs = {}
            numbers = set()
            for excerpt in task["untrustedMeetingExcerpts"]:
                number = excerpt["meeting_number"]
                require(1 <= number <= len(ordered), "Bad meeting ordinal")
                row = ordered[number - 1]
                text = excerpt["text"]
                require(bool(text) and row["text"].count(text) == 1, "Ambiguous batch excerpt")
                offset = row["text"].index(text)
                start = len(row["text"][:offset].encode("utf-16-le")) // 2
                end = start + len(text.encode("utf-16-le")) // 2
                ref = {"type": "source", "id": row["id"], "revision": row["revision"],
                       "start_utf16": start, "end_utf16": end}
                item = {"source": ref, "text": text}
                span(item, revisions)
                require(excerpt["passage_id"] not in refs, "Duplicate passage ID")
                refs[excerpt["passage_id"]] = item
                opened.append(item)
                numbers.add(number)
                if excerpt["via_account"]:
                    via.append(item)
            batches.append(sorted(numbers))
            for point in points(entry) if "output" in entry else []:
                [passage_id] = point["evidence"]
                item = refs[passage_id]
                require(point["text"] in normalized_whitespace(item["text"]),
                        "Batch candidate lacks verbatim support")
                candidates.append({**item, "point": point["text"]})
        else:
            require("untrustedCandidates" in task and not offered and
                    entry is turn["chat_dispatches"][-1], "Unexpected overview dispatch")
            for index, candidate in enumerate(task["untrustedCandidates"], 1):
                require(candidate["id"] == index, "Bad writer candidate ID")
                bindings = [item for item in candidates
                            if (item["point"], item["text"]) ==
                               (candidate["text"], candidate["original_excerpt"])]
                require(len(bindings) == 1, "Writer candidate source is missing or ambiguous")
                offered.append(bindings[0])
            ids = points(entry)
            require(len(ids) <= 10 and len(ids) == len(set(ids)) and
                    all(type(i) is int and 1 <= i <= len(offered) for i in ids),
                    "Invalid final selection")
            selected = [offered[i - 1] for i in ids]
    return opened, batches, via, candidates, offered, selected


def normalized_whitespace(text):
    return " ".join(text.split())


def overview(turn, heads, question, rubric, archived_points, previous_opened):
    revisions = {(row["id"], row["revision"]): row["text"] for row in heads.values()}
    opened, batches, via, candidates, offered, selected = archive_wire(
        turn, heads, question, archived_points)
    by_stage = {
        "opened": [span(row, revisions) for row in [*previous_opened, *opened]],
        "writer_handoff": [span(row, revisions) for row in offered],
        "cited": [span(row, revisions) for row in turn["exact_originals"]],
    }
    answer = turn["answer"]
    expected_refs = []
    for row in selected:
        if row["source"] not in expected_refs:
            expected_refs.append(row["source"])
    require(answer["evidence"] == expected_refs ==
            [item["source"] for item in turn["exact_originals"]],
            "Released citations differ from selected/wire/reopened refs")
    released = re.findall(r"^\d+\. (.+)$", answer["text"], re.M)
    require(released == [row["point"] for row in selected],
            "Released lines differ from selected writer IDs")
    claims = []
    for claim in rubric["claims"]:
        require(claim["quote"] in revisions[(claim["source"], claim["revision"])],
                "Broken gold source binding")
        claims.append({
            "id": claim["id"], "quote": claim["quote"],
            **{stage: matched(claim, items) for stage, items in by_stage.items()},
            "released": any(normalized(row["point"]) == normalized(claim["quote"]) and
                            matched(claim, [span(row, revisions)]) for row in selected),
            "citation_refs": [row["source"] for row in turn["exact_originals"]
                              if matched(claim, [span(row, revisions)])],
        })
    forbidden = [word for word in rubric["forbidden"]
                 if normalized(word) in normalized(answer["text"])]
    require(not forbidden, f"Forbidden overview wording: {forbidden}")
    eligible = len(heads)
    checkpoint = json.loads(answer["meetingOverviewCheckpoint"])
    require((checkpoint["offset"], checkpoint["total"], checkpoint["reviewed"],
             checkpoint["partial"], checkpoint["complete"]) ==
            (eligible, eligible, eligible, 0, True),
            "Unexpected full overview coverage/checkpoint")
    require(f"visited {eligible} of {eligible} eligible meetings and reviewed original excerpts "
            f"from {eligible}. 0 visited meetings had partial or no transcript coverage."
            in answer["text"], "Released coverage differs from saved checkpoint")
    require(checkpoint["points"] == [[row["point"], row["source"]] for row in selected],
            "Published checkpoint differs from the selected points")
    nums = [number for batch in batches for number in batch]
    require(len(nums) == len(set(nums)) and
            len({row["source"]["id"] for row in [*previous_opened, *opened]}) == eligible and
            len({row["source"]["id"] for row in opened}) == len(nums),
            "Inconsistent distinct source coverage")
    require(turn["pending_overview"] is None, "Completed overview is still pending")
    return {
        "eligible": eligible, "visited": checkpoint["offset"], "reviewed": checkpoint["reviewed"],
        "partial_meetings": checkpoint["partial"], "archived_candidate_count": len(archived_points),
        "batches": batches, "originals_on_wire": opened, "via_account": len(via),
        "originals_on_wire_in_completed_prior_batches": previous_opened,
        "batch_candidates": len(candidates), "writer_candidates": len(offered),
        "candidate_limit_hit": checkpoint["candidatesLimited"],
        "released_citations": len(expected_refs), "released_lines": released,
        "unexpected_lines": [line for line in released
                             if normalized(line) not in {normalized(c["quote"]) for c in claims}],
        "claims": claims,
    }


def account_count(turn, heads, treatment):
    records = {row["meeting_id"]: row for row in turn["accounts"]}
    require(records.keys() == heads.keys(), "Account archive membership differs from fixture")
    for source, row in records.items():
        if not treatment:
            require(row["page"] is None and
                    all(job["status"] in {"pending", "cancelled"} for job in row["jobs"]),
                    "Background-off job ran or published")
            continue
        refs = [ref for block in row["page"]["blocks"] for ref in block["evidence"]]
        require(row["health"] == "supported" and refs and
                all((ref["id"], ref["revision"]) == (source, heads[source]["revision"])
                    and not ref.get("historical", False) for ref in refs) and
                all(job["status"] == "completed" for job in row["jobs"]),
                "Background-on account failed or points to the wrong revision")
    return sum(row["page"] is not None for row in records.values())


def evaluate(trace, prior, inputs, gold, old_cells):
    histories = {row["id"]: row for row in inputs["histories"]}
    rubrics = {row["id"]: row["cases"] for row in gold["histories"]}
    keys = [(name, arm) for name in histories for arm in (False, True)]
    require([(run["id"], run["accounts_enabled"]) for run in trace["runs"]] == keys ==
            [(run["id"], run["accounts_enabled"]) for run in trace["controls"]],
            "Missing or unpaired arms")
    prior_runs = {(run["id"], run["accounts_enabled"]): run for run in prior["runs"]}
    baseline_cells = {(row["history"], row["accounts_enabled"], row["turn"]): row
                      for row in old_cells}
    rows, controls = [], []
    for run in trace["runs"] + trace["controls"]:
        name, arm = run["id"], run["accounts_enabled"]
        history = histories[name]
        control = run.get("interruption")
        baseline = prior_runs[name, arm]
        questions = history["questions"][:2] if control else history["questions"]
        synth_count = 0
        require(run["pending_after_final_reopen"] is None, "Pending overview after final reopen")
        for turn, question, old in zip(run["turns"], questions, baseline["turns"][:len(questions)],
                                       strict=True):
            key = turn["id"]
            require((key, turn["through"]) == (question["id"], question["through"]),
                    "Question frontier differs from fixture")
            heads = {row["id"]: row for row in history["meetings"][:question["through"]]}
            require(turn["status"] == "succeeded" and not turn["partial_evidence"],
                    f"Unexpected turn failure {name}/{arm}/{key}")
            ledgers(turn["chat_dispatches"], turn["request_journal"])
            require(turn["answer"]["modelCalls"] == len(turn["chat_dispatches"]) <= 8,
                    "Model/request count or cap")
            accounts = account_count(turn, heads, arm)
            synth = len(turn["synthesis_dispatches"])
            require(synth == len(old["synthesis_dispatches"]), "Synthesis request count changed")
            synth_count += synth
            row = {
                "history": name, "accounts_enabled": arm, "turn": key, "status": turn["status"],
                "chat_requests": len(turn["chat_dispatches"]), "synthesis_requests": synth,
                "current_accounts": accounts, "released_citations": len(turn["exact_originals"]),
                "baseline": baseline_cells[name, arm, key],
            }
            if key == "overview":
                saved, previous_opened = [], []
                if control:
                    stopped = run["interrupted_attempt"]
                    wanted = {"cancel": ("cancelled", "cancelled"),
                              "http_503": ("failed", "provider_http")}
                    require((stopped["status"], stopped["reason"]) == wanted[control] and
                            stopped["answer"] is None and not stopped["partial_evidence"],
                            "Interrupted turn released evidence or reported wrong status")
                    ledgers(stopped["chat_dispatches"], stopped["request_journal"], stopped["reason"])
                    checkpoint = stopped["checkpoint"]["checkpoint"]
                    require(stopped["pending_before_reopen"] == stopped["pending_after_reopen"] ==
                            {"visited": 6, "total": 13} and not checkpoint["complete"],
                            "Saved incomplete checkpoint did not reopen")
                    _, batches, _, candidates, offered, _ = archive_wire(stopped, heads, question["text"])
                    completed = {"chat_dispatches": stopped["chat_dispatches"][:2]}
                    previous_opened, _, _, _, _, _ = archive_wire(completed, heads, question["text"])
                    require([event["checkpoint"]["offset"]
                             for event in stopped["progress_checkpoints"]] == [0, 3, 6],
                            "Interrupted checkpoint progress")
                    require(batches == [[1, 2, 3], [4, 5, 6], [7, 8, 9]] and not offered and
                            len(stopped["chat_dispatches"]) == 3 and
                            checkpoint["points"] == [[c["point"], c["source"]] for c in candidates]
                            and len(candidates) == 3, "Unverified interrupted checkpoint")
                    saved = candidates
                    row["interrupted"] = {
                        "kind": control, "status": stopped["status"], "reason": stopped["reason"],
                        "requests": 3, "visited": checkpoint["offset"],
                        "retained_candidates": len(saved),
                        "checkpoint_bytes": stopped["checkpoint"]["file_bytes"],
                    }
                row["overview"] = overview(turn, heads, question["text"], rubrics[name][key],
                                           saved, previous_opened)
                offsets = [6, 9, 12, 13] if control else [0, 3, 6, 9, 12, 13]
                require([event["checkpoint"]["offset"] for event in turn["progress_checkpoints"]]
                        == offsets, "Unexpected saved overview progress")
                expected = list(range(7 if control else 1, 14))
                require([p for batch in row["overview"]["batches"] for p in batch] == expected,
                        "Overview skipped or repeated a meeting in its Send")
                require(turn["answer"]["toolCalls"] == 0, "Overview called a model tool")
                require(run["checkpoint_after_final_reopen"] == turn["overview_file"],
                        "Overview checkpoint differs after reopen")
            else:
                fields = ("text", "evidence")
                require(all(turn["answer"][k] == old["answer"][k] for k in fields) and
                        turn["exact_originals"] == old["exact_originals"],
                        f"Focused regression {name}/{arm}/{key}")
                row["same_focused_answer_citations_as_baseline"] = True
            (controls if control else rows).append(row)
        journals = run["synthesis_journals"]
        require(len(journals) == synth_count, "Synthesis journal count differs from transport")
        for journal in journals:
            # Each account dispatch in these short fixtures has its own ledger.
            events = journal["events"]
            require([(row["event"], row["attempt"]) for row in events] ==
                    [("admission", 1), ("outcome", 1)] and
                    events[-1]["status"] == "received" and
                    events[-1]["transport"]["client"] == "injected",
                    "Unexpected synthesis journal")
    return rows, controls


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("trace", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    verify_baseline = runpy.run_path(str(HERE / "run.py"))["verify_baseline"]
    manifest_sha = verify_baseline()
    trace = read_trace(args.trace)
    prior = read_trace(BASE / "trace.json.gz")
    inputs = frozen["read_frozen"]("inputs/histories.json")
    gold = frozen["read_frozen"]("gold/rubric.json")
    baseline_results = json.loads((BASE / "results.json").read_bytes())
    baseline_cells, _ = frozen["mechanical"](prior, json.loads(inputs), json.loads(gold))
    require(baseline_results["cells"] == baseline_cells and
            baseline_results["trace_sha256"] == sha(BASE / "trace.json.gz"),
            "Frozen score no longer reproduces")
    prior_dispatches = sum(len(turn[k]) for run in prior["runs"] for turn in run["turns"]
                           for k in ("chat_dispatches", "synthesis_dispatches"))
    require(trace["version"] == 1 and trace["external_dispatches"] == 0 and
            trace["network_interfaces"] == ["lo"] and
            trace["legacy_requests_reproduced"] == prior_dispatches and
            trace["baseline_trace_sha256"] == baseline_results["trace_sha256"] and
            trace["baseline_manifest_sha256"] == manifest_sha and
            trace["input_sha256"] == prior["input_sha256"] == sha(BASE / "inputs/histories.json") and
            trace["gold_sha256"] == baseline_results["gold_sha256"] == sha(BASE / "gold/rubric.json"),
            "Trace integrity mismatch")
    for name, path in (("probe.dart", BASE / "probe.dart"),
                       ("replay_test.dart", HERE / "replay_test.dart"),
                       ("protocol.dart", HERE / "protocol.dart")):
        require(trace["replay_sources"][name] == sha(path), f"Replay helper changed: {name}")
    rows, controls = evaluate(trace, prior, json.loads(inputs), json.loads(gold), baseline_cells)
    old, new = prior["runtime"]["files"], trace["runtime"]["files"]
    out = {
        "trace_sha256": sha(args.trace), "baseline_trace_sha256": trace["baseline_trace_sha256"],
        "input_sha256": trace["input_sha256"], "gold_sha256": trace["gold_sha256"],
        "runtime_comparison": {
            "prior_head": prior["runtime"]["head"], "candidate_head": trace["runtime"]["head"],
            "identical": sum(old.get(path) == checksum for path, checksum in new.items()),
            "changed": sorted(path for path in old.keys() & new.keys() if old[path] != new[path]),
            "candidate_only": sorted(new.keys() - old.keys()),
            "baseline_only": sorted(old.keys() - new.keys()),
        },
        "legacy_requests_reproduced": prior_dispatches,
        "turns": rows, "interruption_controls": controls,
    }
    with args.output.open("x") as stream:
        print(json.dumps(out, ensure_ascii=False, indent=2), file=stream)
    print(f"Validated {len(rows)} ordinary turns and {len(controls) // 2} interruption profiles")


if __name__ == "__main__":
    main()
