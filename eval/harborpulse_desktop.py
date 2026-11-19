#!/usr/bin/env python3
"""Prepare and score a provider-free replay of the real AGP desktop route."""

import argparse
from collections import Counter
from dataclasses import dataclass
import json
from pathlib import Path
import re
import sys

from harborpulse import (
    InvalidFixture, SPEECH, STOP, artifact_json, coverage, load_gold,
    parse_transcript, project_queries, sha256, summarize, write_new,
)

PACKET_SCHEMA = "harborpulse-desktop-packet-v1"
TRACE_SCHEMA = "harborpulse-desktop-trace-v1"
STAGED_TRACE_SCHEMA = "harborpulse-desktop-trace-v2"
ROUTE = "desktop-bounded-passages"
WORD = re.compile(r"\b[A-Za-z]+\b")
IDENTIFIER = re.compile(
    r"(?<![\w-])([A-Z]+[-_])([0-9]+)((?:[-_][A-Z0-9]+)*)(?![\w-])"
)
TEMPORAL = re.compile(
    r"\b(?:when|before|after|by|during|eventually|initially|original(?:ly)?|"
    r"as of|on time|final|later|first|replacement)\b", re.IGNORECASE,
)
CALENDAR = frozenset(
    "january february march april may june july august september october november december "
    "monday tuesday wednesday thursday friday saturday sunday".split()
)
CUTOFFS = (1, 3, 5)
TEMPORAL_FALLBACKS = {
    "I couldn’t verify the event timeline from the original passages available for this answer.": "timeline",
    "I couldn’t verify that the event happened from the original passages available for this answer.": "occurrence",
}


def utf16(text):
    return text.encode("utf-16-le")


@dataclass(frozen=True)
class Source:
    id: str
    recorded_at: str
    text: str
    first_line: int

    def wire(self):
        return {"id": self.id, "recorded_at": self.recorded_at, "text": self.text}


@dataclass(frozen=True)
class Case:
    id: str
    query: str
    question_id: str | None = None
    typo: tuple[str, str] | None = None
    expected_literal: bool | None = None

    def wire(self):
        return {"id": self.id, "query": self.query}


@dataclass(frozen=True)
class Locator:
    meeting_id: str
    speakers: frozenset[str]


def source_originals(transcript, passages):
    lines = transcript.splitlines(keepends=True)
    spans = {}
    for passage in passages:
        if passage.meeting_id in spans:
            spans[passage.meeting_id][2] = passage.last_line
        else:
            spans[passage.meeting_id] = [
                passage.recorded_at, passage.first_line, passage.last_line,
            ]
    return {
        source_id: Source(
            source_id, when, "".join(lines[first - 1:last]).rstrip("\r\n"), first,
        )
        for source_id, (when, first, last) in spans.items()
    }


def typo_for(query, vocabulary):
    # Pick the longest eligible word, breaking ties by question order. Prefer a
    # word present in the archive, so losing it can affect a real match.
    matches = [
        m for m in WORD.finditer(query)
        if len(m[0]) >= 5 and m[0].islower()
        and m[0].lower() not in STOP | CALENDAR
        and (m.start() == 0 or query[m.start() - 1] not in "-_")
        and (m.end() == len(query) or query[m.end()] not in "-_")
    ]
    matches.sort(key=lambda m: (m[0].lower() not in vocabulary, -len(m[0])))
    for match in matches:
        word = match[0]
        for i in range(len(word) // 2 - 1, -1, -1):
            candidate = word[:i] + word[i + 1] + word[i] + word[i + 2:]
            if candidate != word and candidate.lower() not in vocabulary:
                return (
                    query[:match.start()] + candidate + query[match.end():],
                    (word, candidate),
                )
    raise InvalidFixture("no eligible one-transposition typo")


def cases_for(queries, sources):
    corpus = "\n".join(source.text for source in sources.values())
    vocabulary = {m[0].lower() for m in WORD.finditer(corpus)}
    cases = []
    for question in queries:
        typo_query, mutation = typo_for(question.text, vocabulary)
        cases.extend((
            Case(f"{question.question_id}:original", question.text, question.question_id),
            Case(f"{question.question_id}:typo", typo_query, question.question_id, mutation),
        ))
    return [*cases, *identifier_cases(corpus)]


def identifier_cases(corpus):
    ids = {match[0]: match.groups() for match in IDENTIFIER.finditer(corpus)}
    absent_ids = set()
    for identifier, (prefix, number, suffix) in sorted(ids.items()):
        # A same-prefix, same-width number that is absent from the archive.
        # Keep the full suffix so HP-102 and HP-102-R remain distinct probes.
        for delta in range(1, 10 ** len(number)):
            different = (int(number) + delta) % 10 ** len(number)
            if number[0] != "0" and different < 10 ** (len(number) - 1):
                continue
            control = f"{prefix}{different:0{len(number)}d}{suffix}"
            if control not in ids and control not in absent_ids:
                absent_ids.add(control)
                break
        else:
            raise InvalidFixture(f"no absent identifier control for {identifier}")
        yield Case(f"id:{identifier}:exact", identifier, expected_literal=True)
        yield Case(f"id:{identifier}:absent", control, expected_literal=False)


def make_packet(transcript, key):
    passages = parse_transcript(transcript)
    sources = source_originals(transcript, passages)
    cases = cases_for(project_queries(key), sources)
    return passages, sources, cases, {
        "schema": PACKET_SCHEMA,
        "sources": [source.wire() for source in sources.values()],
        "cases": [case.wire() for case in cases],
    }


def read_locator(window, sources):
    ref = window["source"]
    source = sources.get(ref.get("id"))
    start, end = (window[k] for k in ("start_utf16", "end_utf16"))
    revision_ref = {"type": "source", "id": ref.get("id"), "revision": 1}
    span_ref = {**revision_ref, "start_utf16": start, "end_utf16": end}
    if (source is None or window["meeting_id"] != source.id
            or ref not in (revision_ref, span_ref)
            or window["recorded_at"] != source.recorded_at):
        raise InvalidFixture("window source, meeting, date or revision mismatch")
    raw = utf16(source.text)
    if (type(start) is not int or type(end) is not int
            or not 0 <= start < end <= len(raw) // 2
            or raw[start * 2:end * 2] != utf16(window["text"])):
        raise InvalidFixture("window offsets do not match the imported original")

    # Speaker credit requires a complete dialogue line. Identifiers can occur
    # on clipped lines, but are checked with boundaries from the original.
    speakers = set()
    cursor = 0
    for line in source.text.splitlines(keepends=True):
        body = line.rstrip("\r\n")
        body_end = cursor + len(utf16(body)) // 2
        if start <= cursor and body_end <= end and (speech := SPEECH.fullmatch(body)):
            speakers.add(speech[1])
        cursor += len(utf16(line)) // 2
    literals = {
        m[0] for m in IDENTIFIER.finditer(source.text)
        if start <= len(utf16(source.text[:m.start()])) // 2
        and len(utf16(source.text[:m.end()])) // 2 <= end
    }
    detail = {
        "source_id": source.id,
        "revision": ref["revision"],
        "recorded_at": source.recorded_at,
        "start_utf16": start,
        "end_utf16": end,
        "first_line": source.first_line + raw[:start * 2].decode("utf-16-le").count("\n"),
        "last_line": source.first_line + raw[:end * 2].decode("utf-16-le").rstrip("\n").count("\n"),
        "speakers_of_complete_lines": sorted(speakers),
        "exact_identifiers": sorted(literals),
        "fuzzy_match": window.get("fuzzy_match", False),
    }
    return Locator(source.id, frozenset(speakers)), detail


def score_case(case, observed, sources, gold, *, staged=False):
    if (observed.get("id"), observed.get("query")) != (case.id, case.query):
        raise InvalidFixture("trace order, case ID or query mismatch")
    search = observed["search"]
    hit_windows = search["hits"] if search is not None else []
    if len(hit_windows) > max(CUTOFFS):
        raise InvalidFixture("desktop hit limit exceeded")
    scored = [read_locator(hit, sources) for hit in hit_windows]
    locators = [locator for locator, _ in scored]
    hits = [detail for _, detail in scored]
    expansion = observed["expansion"]
    expanded_locator, expanded_detail = None, None
    if expansion is not None:
        expanded_locator, expanded_detail = read_locator(expansion, sources)
        if not hits or expanded_locator.meeting_id != locators[0].meeting_id:
            raise InvalidFixture("the expansion does not belong to the first anchor")
        if not (expanded_detail["start_utf16"] <= hits[0]["start_utf16"]
                and hits[0]["end_utf16"] <= expanded_detail["end_utf16"]):
            raise InvalidFixture("around expansion does not contain its anchor")

    expected_evidence = [hit_windows[0]["source"]] if hits else []
    answer = observed["saved_answer"]
    saved_script_receipt = answer is not None and (
        answer["text"] == ("Offline retrieval probe." if hits else "")
        and observed["child_evidence"] == answer["evidence"] == expected_evidence
    )
    fallback = (
        TEMPORAL_FALLBACKS.get(answer["text"])
        if staged and answer and hits and not answer["evidence"]
        and "start_utf16" in expected_evidence[0]
        and observed["child_evidence"] == expected_evidence
        else None
    )
    request_count = len(observed["requests"])
    if observed["status"] == "succeeded" and (
        search is None
        or observed["failure"] is not None
        or bool(hits) != (expansion is not None)
        or not (saved_script_receipt or fallback)
        or request_count != (5 if hits else 4)
        or answer["modelCalls"] != request_count
        or answer["toolCalls"] != (3 if hits else 2)
    ):
        raise InvalidFixture(f"incomplete successful desktop route for {case.id}")

    result = {
        **case.wire(),
        "desktop_status": observed["status"],
        "failure": observed["failure"],
        "requests": request_count,
        "search_observed": search is not None,
        "scan_limited": search["scan_limited"] if search is not None else None,
        "hits": hits,
        "expansion": expanded_detail,
        "scripted_receipt_verified": saved_script_receipt,
        "answer_quality": "ungraded_offline_script",
    }
    if staged:
        initial = observed["initial_search"]
        initial_hits = initial["hits"] if initial is not None else []
        if len(initial_hits) > 3:
            raise InvalidFixture("first-request hit limit exceeded")
        result["initial_search_observed"] = initial is not None
        result["initial_hits"] = [read_locator(hit, sources)[1] for hit in initial_hits]
        request_bytes = observed["request_bytes"]
        if (len(request_bytes) != request_count
                or any(type(size) is not int or size <= 0 for size in request_bytes)):
            raise InvalidFixture("invalid request byte counts")
        result["request_bytes"] = request_bytes
        result["search_text_bytes"] = sum(len(hit["text"].encode()) for hit in hit_windows)
        result["expansion_text_bytes"] = len(expansion["text"].encode()) if expansion else 0
        result["internal_operations"] = answer.get("internalOperations") if answer else None
        result["temporal_fallback"] = fallback
        result.update(check_delivery(observed, expected_evidence, hit_windows, answer))
    if case.question_id is None:
        ranks = [rank for rank, hit in enumerate(hits, 1) if case.query in hit["exact_identifiers"]]
        result["identifier"] = {
            "literal_expected": case.expected_literal,
            "literal_ranks": ranks,
            "literal_in_expansion": (
                expanded_detail is not None and case.query in expanded_detail["exact_identifiers"]
            ),
            "nonliteral_hit_count": len(hits) - len(ranks),
        }
        if staged:
            stages = {
                "initial": initial_hits,
                "search": hit_windows,
                "expansion": [expansion] if expansion else [],
                "writer": observed["writer_excerpts"] or [],
                "reopened": observed["reopened_citations"],
            }
            result["identifier"]["visible_literal_stages"] = [
                stage for stage, windows in stages.items()
                if any(match[0] == case.query for window in windows
                       for match in IDENTIFIER.finditer(window.get("text", "")))
            ]
        return result

    expected = gold[case.question_id]
    result.update({
        "question_id": case.question_id,
        "variant": "original" if case.typo is None else "typo",
        "typo": case.typo,
        "category": expected.category,
        "locator_at": {
            str(k): coverage(locators[:k], expected) for k in CUTOFFS
        },
        "locator_at_5_plus_expansion": coverage(
            [*locators, expanded_locator] if expanded_locator else locators, expected,
        ),
        "saved_citation_meeting_ids": [ref["id"] for ref in answer["evidence"]] if answer else [],
    })
    return result


def check_delivery(observed, expected_refs, hit_windows, answer):
    reopened = observed["reopened_citations"]
    excerpts = observed["writer_excerpts"]
    refs = answer["evidence"] if answer else []
    if [row["source"] for row in reopened] != refs:
        raise InvalidFixture("reopened citation differs from saved receipt")
    exact = bool(refs) and "start_utf16" in refs[0]
    expects_excerpt = bool(expected_refs) and "start_utf16" in expected_refs[0]
    exact_handoff = expects_excerpt and bool(excerpts)
    if expects_excerpt and (answer is not None or exact_handoff):
        expected = {"source": expected_refs[0], "text": hit_windows[0]["text"]}
        if excerpts != [expected] or (exact and reopened != [expected]):
            raise InvalidFixture("first-hit exact text differs at handoff or reopen")
    elif excerpts or any("text" in row for row in reopened):
        raise InvalidFixture("unexpected exact excerpt on source-only receipt")
    return {
        "reopened_source_citations": len(reopened),
        "reopened_exact_first_hit": exact,
        "writer_exact_first_hit": exact_handoff,
    }


def paired_summary(rows):
    by_case = {}
    for row in rows:
        if "question_id" in row:
            by_case.setdefault(row["question_id"], {})[row["variant"]] = row
    full_key = "all_meeting_speakers"
    transitions = Counter()
    changed_questions = []
    for question, pair in by_case.items():
        original = pair["original"]["locator_at"]["5"]
        typo = pair["typo"]["locator_at"]["5"]
        if original is None:
            continue
        label = {
            (True, True): "retained", (True, False): "lost",
            (False, True): "gained", (False, False): "neither",
        }[original[full_key], typo[full_key]]
        transitions[label] += 1
        if label in {"lost", "gained"}:
            changed_questions.append({"question_id": question, "outcome": label})
    return {"complete_meeting_speaker_at_5": dict(transitions), "changes": changed_questions}


def group_summary(rows):
    return {
        "cases": len(rows),
        "completed": sum(row["desktop_status"] == "succeeded" for row in rows),
        "failures": dict(Counter(row["failure"] for row in rows if row["failure"])),
        "empty_searches": sum(row["search_observed"] and not row["hits"] for row in rows),
        "scan_limited": sum(row["scan_limited"] is True for row in rows),
        "cases_with_fuzzy_hits": sum(
            any(hit["fuzzy_match"] for hit in row["hits"]) for row in rows
        ),
        "locator_at": {
            str(k): summarize([row["locator_at"][str(k)] for row in rows]) for k in CUTOFFS
        },
        "locator_at_5_plus_expansion": summarize(
            [row["locator_at_5_plus_expansion"] for row in rows]
        ),
        "semantic_answers_graded": 0,
    }


def report_for(transcript_bytes, key_bytes, trace_bytes):
    transcript, key = fixture_texts(transcript_bytes, key_bytes)
    passages, sources, cases, packet = make_packet(transcript, key)
    packet_sha256 = sha256(artifact_json(packet).encode("utf-8"))
    trace = json.loads(trace_bytes)
    staged = trace.get("schema") == STAGED_TRACE_SCHEMA
    if (trace.get("schema") not in (TRACE_SCHEMA, STAGED_TRACE_SCHEMA) or trace.get("route") != ROUTE
            or trace.get("packet_sha256") != packet_sha256
            or len(trace.get("cases", [])) != len(cases)):
        raise InvalidFixture("expected a complete desktop replay trace")
    gold = load_gold(key, passages)
    rows = [
        score_case(case, observed, sources, gold, staged=staged)
        for case, observed in zip(cases, trace["cases"])
    ]
    if staged and trace["priming_disabled"] and any(row["initial_search_observed"] for row in rows):
        raise InvalidFixture("disabled priming produced a first-request search")
    probes = [row for row in rows if "identifier" in row]
    exact = [row for row in probes if row["identifier"]["literal_expected"]]
    absent = [row for row in probes if not row["identifier"]["literal_expected"]]
    temporal_ids = {
        case.question_id for case in cases
        if case.question_id is not None and case.typo is None and TEMPORAL.search(case.query)
    }
    groups = {}
    for variant in ("original", "typo"):
        matched = [row for row in rows if row.get("variant") == variant]
        groups[variant] = {
            "all": group_summary(matched),
            "chronology_wording": group_summary([
                row for row in matched if row["question_id"] in temporal_ids
            ]),
            "negative_key_category": group_summary([
                row for row in matched if row["category"] == "negative"
            ]),
            "unanswerable_key_category": group_summary([
                row for row in matched if row["category"] == "unanswerable"
            ]),
        }
    return {
        "schema": f"harborpulse-desktop-report-v{2 if staged else 1}",
        **({"priming_disabled": trace["priming_disabled"]} if staged else {}),
        "route": ROUTE,
        "transcript_sha256": sha256(transcript_bytes),
        "key_sha256": sha256(key_bytes),
        "packet_sha256": packet_sha256,
        "trace_sha256": sha256(trace_bytes),
        "source_sequence": trace["source_sequence"],
        "source_count": len(sources),
        "case_count": len(rows),
        "desktop_completed": sum(row["desktop_status"] == "succeeded" for row in rows),
        "mock_requests": sum(row["requests"] for row in rows),
        "live_provider_requests": 0,
        "locator_basis": "meeting_and_speakers_of_complete_lines",
        "semantic_answers_graded": 0,
        "questions": groups,
        "paired": paired_summary(rows),
        "identifiers": {
            "exact_probes": len(exact),
            "absent_probes": len(absent),
            "exact_literal_at_1": sum(1 in row["identifier"]["literal_ranks"] for row in exact),
            "exact_literal_at_5": sum(bool(row["identifier"]["literal_ranks"]) for row in exact),
            "absent_with_any_hits": sum(bool(row["hits"]) for row in absent),
            "absent_with_exact_literal": sum(bool(row["identifier"]["literal_ranks"]) for row in absent),
        },
        "cases": rows,
    }


def fixture_texts(transcript_bytes, key_bytes):
    return (
        transcript_bytes.decode("utf-8-sig"),
        key_bytes.decode("utf-8-sig").replace("\r\n", "\n"),
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=("prepare", "score"))
    parser.add_argument("--transcript", type=Path, required=True)
    parser.add_argument("--key", type=Path, required=True)
    parser.add_argument("--trace", type=Path)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    if (args.command == "score") != (args.trace is not None):
        parser.error("--trace is required for score and unavailable for prepare")
    try:
        transcript, key = args.transcript.read_bytes(), args.key.read_bytes()
        if args.command == "prepare":
            _, _, _, result = make_packet(*fixture_texts(transcript, key))
        else:
            result = report_for(transcript, key, args.trace.read_bytes())
        write_new(args.output, result)
    except (InvalidFixture, OSError, UnicodeError, KeyError, TypeError, ValueError) as error:
        print(f"HarborPulse desktop evaluation: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
