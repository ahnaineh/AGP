#!/usr/bin/env python3
"""Reproduce the ff23f01 final-writer boundary without network or credentials."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile
import tarfile
from io import BytesIO

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
TRACE = HERE.parent / "seeded_followup/run-ff23f01"
EVIDENCE = "c642d3af306afec35b59937eeaf78433eaac9b99d01810cfcd22bb6c45701f72"
REPORT = "68ca0d6dd24d3fc650de6556791535a285d7f4e53d66635731854ea3a8378764"
REVISION = "90550ee73daf07bc4c2f2616de125ebf47917110"
ARCHIVE = "7134542ca0866760e6b5efc5a6ba7e1dcac130c0528484e7883411926f022d45"


def digest(data):
    return hashlib.sha256(data).hexdigest()


def require(condition, description):
    if not condition:
        raise ValueError(description)


def verified(path, expected):
    data = path.read_bytes()
    require(digest(data) == expected, f"Digest mismatch: {path.name}")
    return data


def original_slice(original, start, end):
    return original[2 * start:2 * end].decode("utf-16-le")


def prepare(source, staging):
    evidence = json.loads(verified(TRACE / "evidence.json", EVIDENCE))
    verified(TRACE / "report.md", REPORT)
    verified(HERE.parent / "README.md", evidence["frozen_rubric_sha256"])
    verified(HERE.parent / "score.py", evidence["frozen_scorer_sha256"])
    verified(HERE.parent / "decision_retrieval/histories.txt",
             "d6111304b5f54ace05acfcfc355aba57b8fc86ddbcbf573c6ee4ad8dafd119df")
    require((TRACE / "SHA256SUMS").read_text() ==
            f"{REPORT}  report.md\n{EVIDENCE}  evidence.json\n", "Manifest differs")
    evidence_dir = source / "live"
    dispatch = evidence["dispatches"][5]
    require(dispatch["role"] == "writer" and dispatch["dispatch"] == 6
            and dispatch["response_sha256"] is None and not dispatch["provider_reply"]
            and evidence["transport"]["request_6_guard_outcome"] == "response_unverified"
            and evidence["chat_reopen"]["answer"] is None
            and evidence["accounting"]["guard_events"][-1]["event"] == "response_unverified",
            "Expected an admitted final writer request with no verified response")
    wire_bytes = verified(evidence_dir / "wire-06-input.json", dispatch["request_sha256"])
    require(len(wire_bytes) == dispatch["request_utf8_bytes"], "Request size mismatch")
    wire = json.loads(wire_bytes)
    handoff = json.loads(next(i["output"] for i in wire["input"]
                              if i.get("type") == "function_call_output"))
    original_bytes = verified(evidence_dir / "original.txt", evidence["archive"]["original_sha256"])
    original = original_bytes.decode("utf-8").encode("utf-16-le")
    audited = {tuple(row["utf16"]): row["text_sha256"] for row in evidence["opened_originals"]}
    for span, sha in audited.items():
        require(digest(original_slice(original, *span).encode()) == sha, f"Bad original at {span}")
    spans = [[x["source"]["start_utf16"], x["source"]["end_utf16"]] for x in handoff["excerpts"]]
    require(spans == evidence["writer_handoff"] == evidence["child_selected_originals"]
            == dispatch["originals_in_request"], "Handoff spans differ")
    require(handoff["evidence"] == [e["source"] for e in handoff["excerpts"]], "Citation mismatch")
    for e, span in zip(handoff["excerpts"], spans, strict=True):
        require(e["source"]["revision"] == 1 and e["text"] == original_slice(original, *span),
                "Excerpt does not match the original")
    offers = evidence["writer_statement_offers"]
    require(len(handoff["statements"]) == offers["count"] and
            sum("record_anchor" in s for s in handoff["statements"]) == offers["record_anchor_count"],
            "Statement inventory differs")
    for s, a in zip(handoff["statements"], offers["ordinals_and_source_excerpts"], strict=True):
        require(int(s["id"].rsplit("_", 1)[1]) == a["ordinal"]
                and s["excerpt_index"] == a["excerpt_index"]
                and digest(s["text"].encode()) == a["text_sha256"]
                and s["text"] in handoff["excerpts"][s["excerpt_index"]]["text"],
                f"Statement {a['ordinal']} mismatch")
    replies = [
        json.loads(verified(evidence_dir / f"wire-{d['dispatch']:02}-output.json",
                            d["response_sha256"]))
        for d in evidence["dispatches"][:5]
    ]
    archive_bytes = verified(evidence_dir / "desktop/memory.sqlite", ARCHIVE)
    (staging / "memory.sqlite").write_bytes(archive_bytes)
    (staging / "original.txt").write_bytes(original_bytes)
    return {
        "wire": wire,
        "replies": replies,
        "expansions": [d["arguments"]["utf16"] for d in evidence["tool_calls"][2:]],
        "audited_spans": [list(span) for span in audited],
        "prior": evidence["seeded_prior"]["question"],
        "question": evidence["question"],
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("saved_run", type=Path, help="directory containing the original live/ artifacts")
    parser.add_argument("output", type=Path, help="new report path")
    parser.add_argument("--writer-reply", type=Path,
                        help="offline release of a final reply JSON from the isolated request")
    parser.add_argument("--compare-compact", action="store_true",
                        help="also exercise the production compact desktop in the working checkout")
    args = parser.parse_args()
    require(not (args.compare_compact and args.writer_reply), "Reply replay uses its original protocol")
    require(not args.output.exists() and not args.output.is_symlink(), "Output already exists")
    with tempfile.TemporaryDirectory(prefix="agp-final-writer-") as tmp:
        staging = Path(tmp)
        packet = prepare(args.saved_run, staging)
        # The worker gets exact wire fixtures and scripted replies. The scorer is
        # imported only after both model-free arms have exited.
        if args.writer_reply:
            reply = json.loads(args.writer_reply.read_bytes())
            items = reply.get("output", [])
            require(reply["status"] == "completed" and len(items) == 1
                    and items[0]["type"] == "message" and items[0]["role"] == "assistant",
                    "No completed final writer reply; no follow-on model dispatch is permitted")
            inputs = {"recorded_reply": {**packet, "writer_reply": reply}}
        else:
            from cases import make_cases, replay_inputs
            cases = make_cases()
            inputs = replay_inputs(packet, cases)
        (staging / "input.json").write_text(json.dumps(inputs))
        env = {k: os.environ[k] for k in ("PATH", "HOME", "PUB_CACHE", "FLUTTER_ROOT", "LANG", "LC_ALL")
               if k in os.environ}
        env.update(AGP_WRITER_BOUNDARY=tmp, FLUTTER_SUPPRESS_ANALYTICS="true",
                   DART_SUPPRESS_ANALYTICS="true", CI="true")
        arms = ["baseline"] if args.writer_reply else ["baseline", "candidate"]
        if args.compare_compact:
            arms.append("compact")
        for arm in arms:
            app = ROOT / "apps/agp" if arm == "compact" else staged_checkout(staging / arm, arm)
            subprocess.run(["flutter", "pub", "get", "--offline", "--enforce-lockfile"],
                           cwd=app, env=env, check=True, timeout=120)
            subprocess.run(
                ["flutter", "test", "--no-pub", "--reporter", "expanded",
                 str(HERE / "replay_test.dart")],
                cwd=app, env=env | {"AGP_WRITER_ARM": arm}, check=True, timeout=180,
            )
        if args.writer_reply:
            result = json.loads((staging / "baseline.json").read_bytes())
            result["external_provider_dispatches_in_this_replay"] = 0
        else:
            from score_controls import score
            result = score(cases, packet, staging, compact=args.compare_compact)
        with args.output.open("x", encoding="utf-8") as out:
            print(json.dumps(result, indent=2, ensure_ascii=False), file=out)


def staged_checkout(target, arm):
    source = subprocess.check_output(
        ["git", "archive", REVISION, "apps/agp", "packages"], cwd=ROOT)
    target.mkdir()
    with tarfile.open(fileobj=BytesIO(source)) as archive:
        archive.extractall(target, filter="data")
    app = target / "apps/agp"
    if arm == "candidate":
        path = app / "lib/desktop_controller.dart"
        code = path.read_text()
        marker = "            retainInterruptedEvidence: true,"
        require(code.count(marker) == 1, "Cannot locate exact cap experiment site")
        path.write_text(code.replace(marker, marker + "\n            maxChildResultCharacters: 12000,"))
    return app


if __name__ == "__main__":
    main()
