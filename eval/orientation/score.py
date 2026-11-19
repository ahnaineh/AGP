"""Score frozen offline traces and separate blinded answer annotations."""

import argparse
import gzip
import json
from collections import Counter
from pathlib import Path

from prepare import ARMS, ROLES, ROOT, canonical, packet, scenarios

KINDS = {"guidance", "briefing", "continuation", "lead", "original",
         "dialogue", "question", "tool_schema", "other"}
MEMORY_KINDS = {"briefing", "continuation", "lead", "original"}
WORK_TYPES = {"search", "navigate", "read"}
HISTORY_METRICS = ("stale", "deleted", "future")


def require(condition, message):
    if not condition:
        raise ValueError(message)


def ref_key(ref):
    return tuple(ref[field] for field in ("id", "revision", "start_utf16", "end_utf16"))


def normalized(value):
    if isinstance(value, str):
        return " ".join(value.casefold().split())
    if isinstance(value, list):
        return [normalized(item) for item in value]
    if isinstance(value, dict):
        return {key: normalized(item) for key, item in value.items()}
    return value


def passage_matches(source, key, excerpt):
    start, end = key[2:]
    original = source["text"].encode("utf-16-le")
    if type(start) is not int or type(end) is not int or not 0 <= start < end <= len(original) // 2:
        return False
    try:
        return original[start * 2:end * 2].decode("utf-16-le") == excerpt
    except UnicodeDecodeError:
        return False


def score_turn(run, rubric, trace, grade, earlier_work, briefing_mode):
    require(trace["snapshot"] == run["snapshot"], "Wrong source frontier")
    require(trace["mode"] == run["mode"], "Wrong investigation mode")
    sources = {(source["id"], source["revision"]): source for source in run["sources"]}
    historical = {name: set(map(tuple, rubric.get(name, []))) for name in HISTORY_METRICS}
    delivered = {role: {} for role in ROLES}
    exposed = {role: set() for role in ROLES}
    violations = Counter()
    budget = Counter()
    work = set()
    operations = Counter()
    request_roles = Counter()
    continuation_dispatches = Counter()
    briefing_roles = set()
    reads = trace["requests"]
    require(isinstance(reads, list) and reads, "Missing dispatches")
    require(reads[-1]["role"] == "assistant", "Last dispatch must be the final writer")
    final_originals = {}
    for index, request in enumerate(reads):
        role = request["role"]
        require(role in (*ROLES, "synthesizer"), "Unknown dispatch role")
        require(role != "synthesizer" or
                (run["arm"] == "revised-briefings" and briefing_mode == "adapter"),
                "Unexpected synthesis dispatch")
        request_roles[role] += 1
        payload = request["payload"]
        require(set(payload) == {"parts"} and isinstance(payload["parts"], list),
                "Context must be captured as ordered parts")
        parts = payload["parts"]
        visible = {"parts": [{key: value for key, value in part.items() if key != "origins"}
                             for part in parts]}
        size = len(canonical(visible).encode("utf-8"))
        budget["total_context_bytes"] += size
        budget["peak_context_bytes"] = max(budget["peak_context_bytes"], size)
        if any(part["kind"] == "continuation" for part in parts):
            continuation_dispatches[role] += 1
        if role == "assistant":
            require(any(part["kind"] == "question" and part["text"] == run["question"]
                        for part in parts), "Missing current user question")
        if role in ROLES:
            expected = [run["guidance"][role]]
            if role == "assistant" and "assistant_followup" in run["guidance"]:
                expected.append(run["guidance"]["assistant_followup"])
            require([part["text"] for part in parts if part["kind"] == "guidance"] == expected,
                    f"Unexpected {role} guidance")
        briefings = [part for part in parts if part["kind"] == "briefing"]
        require(not briefings or (role in ROLES and run["arm"] == "revised-briefings"),
                "Briefing outside treatment")
        require(len(briefings) <= 1, "Duplicate briefing in one dispatch")
        if briefings:
            briefing_roles.add(role)
            if briefing_mode == "reference":
                actual = {key: briefings[0][key] for key in ("text", "origins")}
                require(actual == run["reference_briefings"].get(role), "Changed reference briefing")
        for part in parts:
            kind, content = part["kind"], part["text"]
            require(kind in KINDS and isinstance(content, str), "Invalid context part")
            if kind == "continuation":
                require(run["mode"] == "continued", "Fresh investigation received prior work")
            for name, markers in rubric.get("protected", {}).items():
                if (name == "future" or kind != "dialogue") and any(
                    normalized(marker) in normalized(content) for marker in markers
                ):
                    violations[f"{name}_text_in_{kind}"] += 1
            if kind not in MEMORY_KINDS:
                continue
            origins = set(map(tuple, part["origins"]))
            require(origins, "Missing memory provenance")
            for name, refs in historical.items():
                if refs & origins:
                    violations[f"{name}_{kind}"] += 1
            if origins - sources.keys():
                violations[f"unavailable_{kind}"] += 1
            if kind == "briefing":
                for forbidden in rubric.get("forbidden", []):
                    if normalized(forbidden) in normalized(content):
                        violations["briefing_forbidden_text"] += 1
            if role not in ROLES:
                continue
            exposed[role].update(origins)
            if kind == "original":
                key = ref_key(part["ref"])
                require(origins == {key[:2]}, "Original provenance disagrees with its reference")
                if key[:2] in sources and passage_matches(sources[key[:2]], key, content):
                    delivered[role][key] = content
                    if index == len(reads) - 1:
                        final_originals[key] = content
                elif key[:2] in sources:
                    violations["invalid_original_span"] += 1

        for operation in request["operations"]:
            kind = operation["kind"]
            require(kind in WORK_TYPES and isinstance(operation["target"], dict),
                    "Invalid work item")
            key = (kind, canonical(normalized(operation["target"])))
            operations[f"{kind}_total"] += 1
            if key in work:
                operations[f"{kind}_repeated_within_turn"] += 1
            if key in earlier_work:
                operations[f"{kind}_repeated_from_prior_turns"] += 1
            require(operation["outcome"] in {"ok", "failed"}, "Invalid operation outcome")
            operations[f'{kind}_{operation["outcome"]}'] += 1
            if operation["outcome"] == "ok":
                work.add(key)

    budget["requests"] = len(reads)
    require(all(budget[name] <= cap for name, cap in run["budget"].items()),
            f"Exceeded shared budget: {dict(budget)}")
    require(request_roles["assistant"] > 0, "Missing assistant dispatch")
    if run["arm"] == "revised-briefings":
        require(briefing_roles == {role for role in ROLES if request_roles[role]},
                "An invoked role did not receive its briefing")
        if len(briefing_roles) > 1:
            text_by_role = {
                role: next(part["text"] for req in reads if req["role"] == role
                           for part in req["payload"]["parts"] if part["kind"] == "briefing")
                for role in briefing_roles
            }
            require(len(set(text_by_role.values())) == len(briefing_roles),
                    "Roles received identical briefing text")

    answer = trace["answer"]
    citations = [ref_key(ref) for ref in answer["citations"]]
    originals = final_originals
    violations["unverified_citations"] = sum(ref not in originals for ref in citations)
    for name, refs in historical.items():
        violations[f"{name}_citations"] = sum(ref[:2] in refs for ref in citations)
    for name, markers in rubric.get("protected", {}).items():
        if any(normalized(marker) in normalized(answer["text"]) for marker in markers):
            violations[f"{name}_text_in_answer"] += 1
    answer_counts = None
    if grade is not None:
        answer_counts = score_annotations(answer, citations, originals, rubric, grade, violations)

    def reached(passages, expected):
        refs = set(map(tuple, expected["sources"]))
        return any(key[:2] in refs and normalized(expected["quote"]) in normalized(body)
                   for key, body in passages.items())

    delivery = {}
    for slot, expected in rubric["slots"].items():
        if expected is None:
            continue
        require(all(tuple(origin) in sources
                    and expected["quote"] in sources[tuple(origin)]["text"]
                    for origin in expected["sources"]) and expected["sources"],
                f"Gold source or quote unavailable for {slot}")
        delivery[slot] = {
            **{role: reached(delivered[role], expected) for role in ROLES},
            "final_writer": reached(final_originals, expected),
        }
    older = set(map(tuple, rubric.get("older", [])))
    distractors = set(map(tuple, rubric.get("distractors", [])))
    result = {
        "case": run["case"], "arm": run["arm"], "turn": run["turn"], "mode": run["mode"],
        "budget_used": dict(budget), "dispatches_by_role": dict(request_roles),
        "continuation_dispatches_by_role": dict(continuation_dispatches),
        "delivery": delivery,
        "older_originals_delivered": {
            role: len(older & {key[:2] for key in delivered[role]}) for role in ROLES
        },
        "older_originals_available": len(older),
        "distractors_exposed": {role: len(distractors & exposed[role]) for role in ROLES},
        "distractor_citations": sum(ref[:2] in distractors for ref in citations),
        "distractor_sources_available": len(distractors),
        "work": dict(operations),
        "violations": {key: count for key, count in violations.items() if count},
    }
    if answer_counts is not None:
        result["answer"] = answer_counts
    if "runtime" in trace:
        result["runtime"] = audit_runtime(run, trace)
    return result, work


def score_annotations(answer, citations, originals, rubric, grade, violations):
    require(answer["text"] == grade["answer_text"], "Annotation attached to wrong answer")
    require(set(grade["slots"]) == set(rubric["slots"]), "Incomplete slot annotation")
    violations["other_assertions"] = len(grade["other_assertions"])
    supported = available = abstained = unavailable = 0
    ungrounded = 0
    for slot, expected in rubric["slots"].items():
        finding = grade["slots"][slot]
        state = finding["state"]
        require(state in {"asserted", "uncertain", "omitted"}, "Invalid answer annotation")
        indexes = finding.get("citations", [])
        require(all(type(index) is int and 0 <= index < len(citations) for index in indexes),
                "Invalid annotation citation index")
        if expected is None:
            unavailable += 1
            abstained += state == "uncertain"
        else:
            available += 1
        if state != "asserted":
            continue
        grounded = False
        if expected and normalized(finding["value"]) == normalized(expected["value"]):
            expected_text = normalized(expected["quote"])
            approved_sources = set(map(tuple, expected["sources"]))
            grounded = any(
                citations[index][:2] in approved_sources
                and expected_text in normalized(originals.get(citations[index], ""))
                for index in indexes
            )
        supported += grounded
        ungrounded += not grounded

    return {
        "available": available, "supported": supported,
        "unavailable": unavailable, "explicitly_uncertain": abstained,
        "unsupported_assertions": ungrounded + violations["other_assertions"],
    }


def audit_runtime(run, trace):
    """Cross-check production counters and the independent full wire budget."""
    runtime = trace["runtime"]
    requests = trace["requests"]
    sizes = [len(canonical(request["wire"]).encode("utf-8")) for request in requests]
    require(sizes == [request["wire_bytes"] for request in requests], "Wire byte mismatch")
    require(max(sizes) <= run["budget"]["peak_context_bytes"]
            and sum(sizes) <= run["budget"]["total_context_bytes"], "Exceeded full wire budget")
    require(runtime["model_calls"] == len(requests), "Runtime model call mismatch")
    for request in requests:
        briefs = [part for part in request["payload"]["parts"] if part["kind"] == "briefing"]
        require(len(briefs) == (run["arm"] == "revised-briefings"),
                "Runtime had a missing or unexpected model-visible briefing")
    operations = sum(len(request["operations"]) for request in requests)
    require(runtime["tool_calls"] == operations + len(runtime["delegations"]),
            "Runtime tool call mismatch")
    active_refs = {ref_key(entry["source"])[:2] for entry in runtime["store"]["active"]}
    require(active_refs == {(source["id"], source["revision"]) for source in run["sources"]},
            "Runtime store audit differs from the fixture frontier")
    require(all(not entry["current_citation_read"] and not entry["notebook_head_is_old"]
                for entry in runtime["store"]["invalidated"]), "Current store bypassed invalidation")
    return {
        "wire_peak_bytes": max(sizes),
        "wire_total_bytes": sum(sizes),
        "tool_calls": runtime["tool_calls"],
        "internal_operations": runtime["internal_operations"],
        "checkpoints_created": runtime["checkpoints_created"],
        "checkpoints_saved": runtime["checkpoints_saved"],
        "delegation_outcomes": dict(Counter(row["result"] for row in runtime["delegations"])),
        "prior_answer_omissions": [row["answerOmission"] for row in runtime["prior_dialogue"]
                                   if "answerOmission" in row],
        "store": runtime["store"],
    }


def records(entries):
    by_cell = {}
    for entry in entries:
        key = (entry["case"], entry["arm"], entry["turn"])
        require(key not in by_cell, f"Duplicate cell {key}")
        by_cell[key] = entry
    return by_cell


def report(traces, grades=None):
    suite = scenarios()
    gold = json.loads((ROOT / "rubrics/gold.json").read_text())
    require(traces["version"] == 1 and (grades is None or grades["version"] == 1),
            "Unsupported format version")
    require(traces["kind"] in {"fixture-check", "offline-observation"}, "Unknown run kind")
    require(traces["briefing_mode"] in {"reference", "adapter"}, "Unknown briefing mode")
    require(isinstance(traces["configuration"], str) and traces["configuration"].strip(),
            "Missing adapter/model/configuration identifier")
    observed = records(traces["cells"])
    annotated = records(grades["cells"]) if grades is not None else None
    expected = {(case, arm, turn) for case, (_, turns) in suite.items()
                for arm in ARMS for turn in range(1, len(turns) + 1)}
    require(observed.keys() == expected and (annotated is None or annotated.keys() == expected),
            "Incomplete or unknown cells")
    result = []
    runtime_tool_schemas = {}
    for case, (_, turns) in suite.items():
        for arm in ARMS:
            earlier_work = set()
            for index in range(1, len(turns) + 1):
                cell = case, arm, index
                try:
                    trace = observed[cell]
                    if "runtime" in trace:
                        for request in trace["requests"]:
                            tools = request["wire"]["tools"]
                            require(runtime_tool_schemas.setdefault(request["role"], tools) == tools,
                                    "Runtime tool schemas differed across dispatches")
                    row, work = score_turn(
                        packet(case, index, arm), gold[case][index - 1],
                        trace, annotated[cell] if annotated is not None else None,
                        earlier_work, traces["briefing_mode"],
                    )
                except (KeyError, ValueError, TypeError, IndexError) as error:
                    raise ValueError(f"{cell}: {error}") from error
                earlier_work.update(work)
                result.append(row)
    return {
        "kind": traces["kind"], "configuration": traces["configuration"],
        "answer_annotations": "provided" if grades is not None else "not_performed",
        "briefing_mode": traces["briefing_mode"],
        "by_arm_and_mode": summarize(result),
        "followups_by_arm_and_mode": summarize(row for row in result if row["turn"] > 1),
        "cells": result,
    }


def summarize(rows):
    totals = {}
    for row in rows:
        counts = totals.setdefault(row["arm"], {}).setdefault(row["mode"], Counter())
        counts["turns"] += 1
        counts.update(row.get("answer", {}))
        for role in ROLES:
            counts[f"continuation_dispatches_{role}"] += row[
                "continuation_dispatches_by_role"
            ].get(role, 0)
            counts[f"delivered_{role}"] += sum(slot[role] for slot in row["delivery"].values())
            counts[f"older_delivered_{role}"] += row["older_originals_delivered"][role]
            counts[f"distractors_exposed_{role}"] += row["distractors_exposed"][role]
        counts["delivered_final_writer"] += sum(
            slot["final_writer"] for slot in row["delivery"].values()
        )
        counts["older_originals_available"] += row["older_originals_available"]
        counts["distractor_sources_available"] += row["distractor_sources_available"]
        counts["distractor_citations"] += row["distractor_citations"]
        counts.update(row["budget_used"] | {"peak_context_bytes": 0})
        counts["peak_context_bytes"] = max(counts["peak_context_bytes"], row["budget_used"]["peak_context_bytes"])
        counts.update(row["work"])
        counts.update(row["violations"])
    return totals


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("trace", type=Path)
    parser.add_argument("annotations", nargs="?", type=Path)
    parser.add_argument("--mechanics-only", action="store_true")
    args = parser.parse_args()
    if args.mechanics_only == (args.annotations is not None):
        parser.error("Choose either --mechanics-only or an annotations file")
    try:
        with (gzip.open(args.trace, "rt", encoding="utf-8") if args.trace.suffix == ".gz"
              else args.trace.open(encoding="utf-8")) as file:
            traces = json.load(file)
        grades = None if args.mechanics_only else json.loads(args.annotations.read_text())
        print(json.dumps(report(traces, grades), indent=2))
    except (KeyError, ValueError, TypeError, IndexError, OSError) as error:
        parser.error(str(error))


if __name__ == "__main__":
    main()
