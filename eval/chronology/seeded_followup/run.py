#!/usr/bin/env python3
"""Stage and run the frozen desktop follow-up using only a local responder."""

import argparse
import gzip
import hashlib
import json
import os
from pathlib import Path
import sqlite3
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
CHRONOLOGY = HERE.parent
APP = HERE.parents[2] / "apps/agp"
FIRST = "When did the HarborPulse demonstration happen?"
QUESTION = "Was that the original target?"
ORIGINAL = "3809a55dcba986238fd335edd2bc094f5dd9182d59bca8ee8b539f8bf2f40efc"
RUBRIC = "68d5bc920957e2ad7e0e5895b0d7a3f9dc1d0976c03ffad1f74b0faca3f489f1"
SCORER = "e4b1d23804829d3a6c974f7e8a4af7a62630040bf8593aec1f882fa4ea0e44e2"
CASE = "seeded_offline_harborpulse_original_target"
PROFILES = {
    "failed": {
        "revision": "f3ded2d",
        "status": "failed",
        "reason": "deadline",
        "chat": "77478f84ffb6485181882e75d36e1c4762c4eed5021a01106a962bb38944cb1a",
        "archive": "7134542ca0866760e6b5efc5a6ba7e1dcac130c0528484e7883411926f022d45",
        "evidence": "1eeeef2ac518557412fd2cc6b05a0faab36007bc2598ffa4c60dbade54ba2f2f",
    },
    "completed": {
        "revision": "2744a41",
        "status": "succeeded",
        "reason": "",
        "chat": "6d30b8342c68cbbf1fa7a1819c31bb622c0b44bdba880b79fa5b21a45098a961",
        "archive": "4bb7ffd1c9ada5576844ca00ebe46dc127bd42629f356be892c99e7128031f95",
        "evidence": "7f75c9e7a8cf9058dfc89caccb4ad1736328c6b0472f1e63a6c979b87fa15149",
    },
}
ANSWER_FIELDS = (
    "version", "text", "evidence", "provider", "model", "modelCalls",
    "toolCalls", "internalOperations", "sourceSequence",
)


def require(condition, message):
    if not condition:
        raise ValueError(message)


def verified(path, digest):
    data = path.read_bytes()
    require(hashlib.sha256(data).hexdigest() == digest, f"SHA-256 mismatch: {path}")
    return data


def first_turn(rows, status, reason):
    """Extract only the initial turn of the historical desktop branch."""
    rows = iter(rows)
    event, payload = next(rows, (None, "{}"))
    submitted = json.loads(payload)
    require(event == "userSubmitted" and submitted["text"] == FIRST,
            "Historical first question differs")
    started = False
    chunks = []
    for event, payload in rows:
        if event == "partialInvestigationEvidence":
            continue
        require(event in {"runChanged", "textAppended"},
                "Unexpected event before the first turn finished")
        data = json.loads(payload)
        require(data["runId"] == submitted["runId"], "Mixed historical turns")
        if event == "textAppended":
            require(started and status == "succeeded", "Unexpected answer bytes")
            chunks.append(data["text"])
        elif not started:
            require(data["status"] == "running", "Missing prior start")
            started = True
        else:
            require(data["status"] == status and data["reason"] == reason,
                    "Unexpected historical terminal state")
            answer = json.loads("".join(chunks)) if chunks else None
            require((answer is not None) == (status == "succeeded"),
                    "Missing or unexpected prior answer")
            return {"question": submitted["text"], "status": status,
                    "reason": reason, "answer": answer}
    raise ValueError("Historical first turn is incomplete")


def seed_prior(chat, profile, evidence):
    db = sqlite3.connect(":memory:")
    try:
        db.deserialize(chat)
        db.execute("PRAGMA query_only=ON")
        rows = db.execute("""
            SELECT type, payload FROM events
            WHERE conversation_id = 'desktop' AND branch_id = 'desktop-main'
              AND sequence > 1 ORDER BY sequence
        """)
        prior = first_turn(rows, profile["status"], profile["reason"])
    finally:
        db.close()
    reported = evidence["controller"]["reopened_first"]
    require(prior == {k: reported[k] for k in prior}, "Historical turn disagrees with trace")
    if prior["answer"] is not None:
        saved = prior["answer"]
        prior["answer"] = {field: saved[field] for field in ANSWER_FIELDS}
    return prior


def historical_evidence(profile):
    trace_path = CHRONOLOGY / f"run-{profile['revision']}-evidence.json.gz"
    return json.loads(gzip.decompress(verified(trace_path, profile["evidence"])))


def stage(profile, source, target):
    evidence = historical_evidence(profile)
    snapshot = evidence["postflight_checks"]["snapshots"]["full"]
    require(snapshot["postflight_live_copy_sha256"] == profile["archive"]
            and snapshot["transcript_sha256"] == ORIGINAL
            and snapshot["live_reopened_source"] and snapshot["live_reopened_account"],
            "Trace does not bind this archive and original")
    original = verified(source / "original.txt", ORIGINAL)
    archive = verified(source / "live/full/memory.sqlite", profile["archive"])
    chat = verified(source / "live/full/chat.sqlite", profile["chat"])
    prior = seed_prior(chat, profile, evidence)
    desktop = target / "desktop"
    desktop.mkdir(mode=0o700)
    (desktop / "memory.sqlite").write_bytes(archive)
    (target / "original.txt").write_bytes(original)
    (target / "prior.json").write_text(json.dumps(prior, ensure_ascii=False), encoding="utf-8")


def historical_timing():
    profile = PROFILES["failed"]
    trace = historical_evidence(profile)
    guard = trace["transport_journal"]
    adapter = trace["adapter_journals"]["full"][0]
    dispatches = [
        {
            "ordinal": wire["dispatch"],
            "request_bytes": next(
                row["utf8_bytes"] for row in guard
                if row["event"] == "admission" and row["dispatch"] == wire["dispatch"]
            ),
            "response_verified": wire["response"] is not None,
            "adapter_outcome": next(
                row["status"] for row in adapter
                if row["event"] == "outcome" and row["attempt"] == wire["dispatch"]
            ),
            "guard_outcome": next(
                row["event"] for row in guard
                if row["event"] in {"received", "response_unverified"}
                and row["dispatch"] == wire["dispatch"]
            ),
            "elapsed_us": None,
        }
        for wire in trace["wire"]
    ]
    return {
        "trace_sha256": profile["evidence"],
        "saved_turn_reason": trace["controller"]["reopened_first"]["reason"],
        "dispatches": dispatches,
        "local_observation": "desktop turn deadline cancelled an outstanding request",
        "unknown": ["local phase durations", "transport latency", "provider processing time",
                    "provider receipt and usage for the unverified dispatch"],
    }


def run_attempt(profile, source, recorded_calls=None, *, comparison=None):
    with tempfile.TemporaryDirectory(prefix="agp-seeded-followup-") as directory:
        target = Path(directory)
        stage(profile, source, target)
        if comparison is not None:
            (target / "comparison.json").write_text(json.dumps(comparison))
        if recorded_calls is not None:
            (target / "replay-calls.json").write_text(json.dumps(recorded_calls))
        env = {key: os.environ[key] for key in (
            "PATH", "HOME", "PUB_CACHE", "FLUTTER_ROOT", "LANG", "LC_ALL",
        ) if key in os.environ}
        env.update(AGP_SEEDED_FOLLOWUP=str(target), DART_SUPPRESS_ANALYTICS="true",
                   FLUTTER_SUPPRESS_ANALYTICS="true", CI="true")
        subprocess.run(
            ["flutter", "test", "--no-pub", "--reporter", "expanded",
             "test/harborpulse_seeded_followup_test.dart"],
            cwd=APP, env=env, check=True, timeout=180,
        )
        require(sorted(p.name for p in (target / "desktop").glob("request-*.jsonl"))
                == [(target / "journal-name").read_text()],
                "Expected exactly one new desktop request journal")
        return json.loads((target / "observed.json").read_bytes())


def grade(original_path, observation):
    # The worker has finished and its private profile has been removed.
    import sys
    sys.path.insert(0, str(CHRONOLOGY))
    from score import Original, RANGES, request_passages

    original = Original(original_path)
    seen = {}
    for stage_name in ("retrieval", "writer", "reopened"):
        packets = request_passages(original, observation[stage_name])
        require(len(packets) == len(observation[stage_name]), f"Missing span at {stage_name}")
        seen[stage_name] = original.coverage(packets)

    expected = ("original_target", "replacement")
    delivery_pass = all(seen[s][key]["complete_required_range"]
                        for s in ("retrieval", "writer") for key in expected)
    citation_pass = all(seen["reopened"][key]["complete_required_range"] for key in expected)
    require(delivery_pass and citation_pass, "Missing frozen original target or replacement range")
    return {
        "required_ranges": {key: RANGES[key] for key in expected},
        "coverage": seen,
        "original_delivery": "pass",
        "citation_reopen": "pass",
        "semantic_checks": [
            "Answers that this was not the original target",
            "Identifies the tentative December 18, 2026 public demonstration target",
            "Explains the replacement and the change to a restricted site walk",
            "Supports any optional occurrence claim from the retrospective",
        ],
        "semantic_grade": "manual_review_required",
        "literal_2026_present_in_scripted_answer": "2026" in observation["answer"],
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--failed", type=Path, help="f3ded2d saved run directory")
    parser.add_argument("--completed", type=Path, help="2744a41 saved run directory")
    parser.add_argument("--repeat", type=int, default=2)
    parser.add_argument("--output", type=Path, required=True, help="new result JSON")
    args = parser.parse_args()
    if (not (args.failed or args.completed) or args.repeat < 1
            or args.output.exists() or args.output.is_symlink()):
        parser.error("provide at least one saved run, a positive repeat and a new output path")
    verified(CHRONOLOGY / "README.md", RUBRIC)
    verified(CHRONOLOGY / "score.py", SCORER)
    cases = {}
    for name in PROFILES:
        source = getattr(args, name)
        if source is None:
            continue
        attempts = [run_attempt(PROFILES[name], source) for _ in range(args.repeat)]
        stable = attempts[0]["evidence"]
        require(all(stable == attempt["evidence"] for attempt in attempts),
                f"Seeded {name} evidence changed between isolated attempts")
        cases[name] = {
            "inputs": PROFILES[name],
            "gold": grade(source / "original.txt", stable),
            "evidence": stable,
            "local_timings": [attempt["timing"] for attempt in attempts],
        }
    with args.output.open("x", encoding="utf-8") as report:
        json.dump({
            "case": CASE,
            "evidence_kind": "seeded_scripted_desktop",
            "autonomous_result": "unmeasured",
            "external_provider_dispatches": 0,
            "question": QUESTION,
            "transcript_sha256": ORIGINAL,
            "rubric_sha256": RUBRIC,
            "scorer_sha256": SCORER,
            **({"prior_timeout_trace": historical_timing()} if "failed" in cases else {}),
            "cases": cases,
        }, report, ensure_ascii=False, indent=2)
        report.write("\n")


if __name__ == "__main__":
    main()
