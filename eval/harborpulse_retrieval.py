#!/usr/bin/env python3
"""Prepare a key-free AGP retrieval packet and score its offline native trace."""

import argparse
from dataclasses import dataclass
import json
import math
from pathlib import Path
import re

from harborpulse import (
    InvalidFixture, artifact_json, coverage, load_gold, parse_transcript,
    project_queries, sha256, summarize, write_new,
)
from harborpulse_desktop import (
    Case, IDENTIFIER, TEMPORAL, fixture_texts, identifier_cases, source_originals, utf16,
)

PACKET_SCHEMA = "harborpulse-local-retrieval-packet-v1"
TRACE_SCHEMA = "harborpulse-local-retrieval-trace-v1"
REPORT_SCHEMA = "harborpulse-local-retrieval-report-v1"
MODES = ("lexical", "vector", "hybrid")
UNITS = ("passage", "meeting")
CUTOFFS = (1, 3, 5, 10, 20)
RANKING = {
    "limit": 20, "candidate_limit": 100, "rank_constant": 60,
    "lexical_weight": 1.0, "vector_weight": 1.0,
}
EVIDENCE = Path(__file__).with_name("fixtures") / "harborpulse-retrieval-evidence.json"


@dataclass(frozen=True)
class Document:
    id: str
    meeting_id: str
    recorded_at: str
    text: str
    first_line: int
    last_line: int
    speakers: frozenset[str]

    def wire(self):
        return {
            "id": self.id, "meeting_id": self.meeting_id,
            "recorded_at": self.recorded_at, "text": self.text,
        }


def prepare(transcript, key, unit):
    passages = parse_transcript(transcript)
    originals = source_originals(transcript, passages)
    if unit == "passage":
        documents = [
            Document(p.passage_id, p.meeting_id, p.recorded_at, p.text,
                     p.first_line, p.last_line, p.speakers)
            for p in passages
        ]
    elif unit == "meeting":
        documents = [
            Document(source.id, source.id, source.recorded_at, source.text,
                     source.first_line,
                     source.first_line + len(source.text.splitlines()) - 1,
                     frozenset(speaker for p in passages if p.meeting_id == source.id
                               for speaker in p.speakers))
            for source in originals.values()
        ]
    else:
        raise InvalidFixture("unknown retrieval unit")
    questions = project_queries(key)
    cases = [Case(q.question_id, q.text, question_id=q.question_id) for q in questions]
    cases.extend(identifier_cases("\n".join(source.text for source in originals.values())))
    packet = {
        "schema": PACKET_SCHEMA,
        "unit": unit,
        "sources": [document.wire() for document in documents],
        "cases": [case.wire() for case in cases],
    }
    return packet, documents, cases, passages


def load_line_evidence(data, transcript_sha, key_sha, gold, passages):
    fixture = json.loads(data)
    if (fixture["schema"], fixture["transcript_sha256"], fixture["key_sha256"]) != (
        "harborpulse-line-evidence-v1", transcript_sha, key_sha,
    ):
        raise InvalidFixture("line evidence labels are for different fixtures")
    labels = fixture["questions"]
    if not labels:
        raise InvalidFixture("empty line evidence labels")
    for question, facts in labels.items():
        if gold[question].category == "unanswerable" or not facts:
            raise InvalidFixture(f"invalid positive line evidence for {question}")
        for alternatives in facts.values():
            if not alternatives or any(not alternative for alternative in alternatives):
                raise InvalidFixture(f"missing supporting spans for {question}")
            for alternative in alternatives:
                for start, end in alternative:
                    if not any(p.first_line <= start <= end <= p.last_line for p in passages):
                        raise InvalidFixture(f"line evidence outside a passage for {question}")
    return labels


def evidence_coverage(documents, facts):
    """Each fact requires every span of at least one annotated alternative."""
    matched = [
        fact for fact, options in facts.items()
        if any(all(any(d.first_line <= start <= end <= d.last_line for d in documents)
                   for start, end in spans) for spans in options)
    ]
    return {
        "all_facts_supported": len(matched) == len(facts),
        "fact_recall": len(matched) / len(facts),
        "supported_facts": matched,
    }


def check_trace(packet, documents, cases, trace):
    packet_sha = sha256(artifact_json(packet).encode("utf-8"))
    if (trace["schema"] != TRACE_SCHEMA or trace["packet_sha256"] != packet_sha
            or trace["ranking"] != RANKING
            or not re.fullmatch(r"[0-9a-f]{40}", trace["revision"])
            or not re.fullmatch(r"[0-9a-f]{64}", trace["bundle_manifest_id"])
            or [row["id"] for row in trace["cases"]] != [case.id for case in cases]):
        raise InvalidFixture("trace packet, revision, ranking or cases mismatch")
    index = trace["coverage"]
    profile = trace["embedding_profile"]
    profile_id = sha256(json.dumps(
        profile, ensure_ascii=False, separators=(",", ":"),
    ).encode("utf-8"))
    if (index["state"] != "active" or index["complete"] is not True
            or index["generation_id"] != "harborpulse-local-e5-v1"
            or index["coverage_basis"] != "complete_chunk_manifests"
            or index["eligible"] != len(documents) or index["indexed"] != len(documents)
            or index["planned_sources"] != len(documents)
            or index["indexed_chunks"] != index["planned_chunks"]
            or index["indexed_chunks"] < len(documents)
            or index["profile_id"] != profile_id
            or f"bundle={trace['bundle_manifest_id']}" not in profile["runtime"]
            or profile["dimensions"] != 384 or profile["metric"] != "cosine"):
        raise InvalidFixture("trace did not use a complete active E5 index")
    return packet_sha


def check_hits(hits, mode, documents, originals, span_limit):
    available = min(RANKING["limit"], len(documents))
    if len(hits) > available or (mode != "lexical" and len(hits) != available):
        raise InvalidFixture("invalid number of retrieval hits")
    ids = []
    for hit in hits:
        ident, score, chunks = hit["source_id"], hit["score"], hit["matching_chunks"]
        if (ident not in documents or hit["source_revision"] != 1
                or not math.isfinite(score) or len(chunks) > 3
                or bool(chunks) != (mode != "lexical")):
            raise InvalidFixture("invalid retrieval hit")
        ids.append(ident)
        if len({chunk["ordinal"] for chunk in chunks}) != len(chunks):
            raise InvalidFixture("duplicate matching chunk")
        original = originals[ident]
        chunk_order = []
        for chunk in chunks:
            start, end = chunk["start_utf16"], chunk["end_utf16"]
            score = chunk["score"]
            if (type(start) is not int or type(end) is not int
                    or not 0 <= start < end <= len(original) // 2
                    or end - start > span_limit
                    or type(chunk["ordinal"]) is not int or chunk["ordinal"] < 0
                    or not math.isfinite(score)):
                raise InvalidFixture("invalid matching chunk span or score")
            original[start * 2:end * 2].decode("utf-16-le")
            chunk_order.append((-score, chunk["ordinal"]))
        if chunk_order != sorted(chunk_order):
            raise InvalidFixture("invalid matching chunk order")
    if len(set(ids)) != len(ids):
        raise InvalidFixture("duplicate source in ranking")
    order = [(-hit["score"], hit["source_id"]) for hit in hits]
    if order != sorted(order):
        raise InvalidFixture("invalid source ranking order")
    return [documents[ident] for ident in ids]


def count_pairs(rows, candidate, baseline, cutoff, field, metric):
    changes = {"wins": [], "regressions": [], "both_pass": 0, "both_fail": 0}
    for row in rows:
        picked = row["modes"][candidate][field][str(cutoff)]
        control = row["modes"][baseline][field][str(cutoff)]
        if picked is None or control is None:
            continue
        if picked[metric] == control[metric]:
            changes["both_pass" if picked[metric] else "both_fail"] += 1
        else:
            changes["wins" if picked[metric] else "regressions"].append(row["id"])
    return changes


def summarize_mode(questions, probes, mode):
    answers = [row["modes"][mode] for row in questions]
    exact = [row["modes"][mode] for row in probes if row["literal_expected"]]
    absent = [row["modes"][mode] for row in probes if not row["literal_expected"]]
    groups = {}
    for label, members in {
        "all": questions,
        "chronology_wording": [r for r in questions if r["chronology_wording"]],
        "identifier_wording": [r for r in questions if r["literal_identifiers"]],
        "negative_key_category": [r for r in questions if r["category"] == "negative"],
        "unanswerable_key_category": [r for r in questions if r["category"] == "unanswerable"],
    }.items():
        values = [r["modes"][mode] for r in members]
        groups[label] = {
            "questions": len(members),
            "with_any_hits": sum(bool(r["hits"]) for r in values),
            "locator_at": {
                str(k): summarize([r["locator_at"][str(k)] for r in values])
                for k in CUTOFFS
            },
        }
    evidence = {}
    for k in CUTOFFS:
        graded = [row["evidence_at"][str(k)] for row in answers
                  if row["evidence_at"][str(k)] is not None]
        evidence[str(k)] = {
            "labelled_questions": len(graded),
            "all_facts_supported": sum(row["all_facts_supported"] for row in graded),
            "mean_fact_recall": sum(row["fact_recall"] for row in graded) / len(graded),
        }
    return {
        "groups": groups,
        "evidence_at": evidence,
        "identifiers": {
            "exact_probes": len(exact),
            "absent_probes": len(absent),
            "exact_literal_at": {
                str(k): sum(any(rank <= k for rank in row["literal_ranks"]) for row in exact)
                for k in CUTOFFS
            },
            "absent_with_hits": sum(bool(row["hits"]) for row in absent),
            "absent_with_literal": sum(bool(row["literal_ranks"]) for row in absent),
        },
    }


def score(packet, documents, cases, passages, transcript_bytes, key_bytes,
          trace_bytes, annotations):
    trace = json.loads(trace_bytes)
    packet_sha = check_trace(packet, documents, cases, trace)
    transcript_sha, key_sha = sha256(transcript_bytes), sha256(key_bytes)
    gold = load_gold(fixture_texts(transcript_bytes, key_bytes)[1], passages)
    labels = load_line_evidence(annotations, transcript_sha, key_sha, gold, passages)
    by_id = {doc.id: doc for doc in documents}
    originals = {doc.id: utf16(doc.text) for doc in documents}
    identifiers = {doc.id: {match[0] for match in IDENTIFIER.finditer(doc.text)}
                   for doc in documents}
    span_limit = trace["embedding_profile"]["chunking"]["max_utf16_units"]
    questions, probes = [], []
    for case, observed in zip(cases, trace["cases"]):
        row = {**case.wire(), "modes": {}}
        if case.question_id is None:
            row["literal_expected"] = case.expected_literal
        else:
            expected = gold[case.question_id]
            facts = labels.get(case.question_id)
            row.update({
                "category": expected.category,
                "chronology_wording": bool(TEMPORAL.search(case.query)),
                "literal_identifiers": sorted({m[0] for m in IDENTIFIER.finditer(case.query)}),
            })
        for mode in MODES:
            hits = observed[mode]
            ranked = check_hits(hits, mode, by_id, originals, span_limit)
            result = {
                "hits": [
                    {**hit, "meeting_id": doc.meeting_id, "recorded_at": doc.recorded_at,
                     "first_line": doc.first_line, "last_line": doc.last_line}
                    for hit, doc in zip(hits, ranked)
                ],
            }
            if case.question_id is None:
                result["literal_ranks"] = [
                    rank for rank, doc in enumerate(ranked, 1)
                    if case.query in identifiers[doc.id]
                ]
            else:
                result["locator_at"] = {
                    str(k): coverage(ranked[:k], expected) for k in CUTOFFS
                }
                result["evidence_at"] = {
                    str(k): evidence_coverage(ranked[:k], facts) if facts is not None else None
                    for k in CUTOFFS
                }
            row["modes"][mode] = result
        (probes if case.question_id is None else questions).append(row)
    return {
        "schema": REPORT_SCHEMA,
        "unit": packet["unit"],
        "revision": trace["revision"],
        "transcript_sha256": transcript_sha,
        "key_sha256": key_sha,
        "line_evidence_sha256": sha256(annotations),
        "packet_sha256": packet_sha,
        "trace_sha256": sha256(trace_bytes),
        "embedding_profile": trace["embedding_profile"],
        "bundle_manifest_id": trace["bundle_manifest_id"],
        "index_coverage": trace["coverage"],
        "ranking": trace["ranking"],
        "source_count": len(documents),
        "question_count": len(questions),
        "identifier_probe_count": len(probes),
        "answer_quality": "ungraded_no_answers_generated",
        "modes": {mode: summarize_mode(questions, probes, mode) for mode in MODES},
        "paired": {
            f"{candidate}_vs_{baseline}": {
                metric: {
                    str(k): count_pairs(questions, candidate, baseline, k, field, metric)
                    for k in CUTOFFS
                }
                for field, metric in (
                    ("locator_at", "all_meeting_speakers"),
                    ("evidence_at", "all_facts_supported"),
                )
            }
            for candidate, baseline in (
                ("vector", "lexical"), ("hybrid", "lexical"), ("hybrid", "vector"),
            )
        },
        "questions": questions,
        "identifier_probes": probes,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    for action in ("prepare", "score"):
        child = commands.add_parser(action)
        child.add_argument("--transcript", type=Path, required=True)
        child.add_argument("--key", type=Path, required=True)
        child.add_argument("--unit", choices=UNITS, required=True)
        child.add_argument("--output", type=Path, required=True)
        if action == "score":
            child.add_argument("--trace", type=Path, required=True)
    args = parser.parse_args()
    try:
        transcript_bytes = args.transcript.read_bytes()
        key_bytes = args.key.read_bytes()
        packet, documents, cases, passages = prepare(
            *fixture_texts(transcript_bytes, key_bytes), args.unit,
        )
        if args.command == "prepare":
            result = packet
        else:
            result = score(
                packet, documents, cases, passages, transcript_bytes, key_bytes,
                args.trace.read_bytes(), EVIDENCE.read_bytes(),
            )
        write_new(args.output, result)
    except (InvalidFixture, UnicodeError, json.JSONDecodeError, KeyError, TypeError) as exc:
        parser.exit(2, f"Invalid input: {exc}\n")


if __name__ == "__main__":
    main()
