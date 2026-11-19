#!/usr/bin/env python3
"""Prepare blind inputs, then score production packets and saved wire traces."""
import hashlib
import itertools
import json
import re
import sqlite3
import sys
from collections import Counter
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
from score import Original, live_trace, read_json, utf8_size  # noqa: E402

HEADS = ("29e57f8", "a4eb570")
HARBOR_HASHES = {
    "full": "3809a55dcba986238fd335edd2bc094f5dd9182d59bca8ee8b539f8bf2f40efc",
    "pre-retrospective": "bc0865d7eee6e4dd761d4ea7050213e7f98ed4a4f53d402637b19606def65caf",
}
CUES = {
    "occurrence": ("happened", "completed", "took place", "carried out", "authorized"),
    "change": ("changed", "remains", "backup", "moved", "approved"),
    "original": ("tentative", "moved", "approved"),
}
MONTHS = ("January February March April May June July August September October "
          "November December").split()
DATE = re.compile(
    rf"\b({'|'.join(MONTHS)}) (\d{{1,2}})(?:, (\d{{4}})| (this|last) year)\b"
)
HEADER = re.compile(r"(?m)^Recorded: (\d{4})-\d{2}-\d{2}\n")
FILLER = (
    "The team reviewed access conditions for the room and put spare keys in the desk drawer.",
    "A new inventory label arrived with the stationery and was attached to the shared folder.",
    "The chair asked attendees to keep comments brief and return the handouts after reading.",
    "Two initials on the roster need checking against the paper copy in the cabinet.",
    "Staff moved the portable lamp and kept a clear path around the table and the rear exit.",
    "The outgoing folder contains receipts for printed maps, notebooks and replacement batteries.",
    "The group set aside ten minutes to review the incident contact sheet before leaving.",
    "The coordinator asked for a fresh copy of the floor plan when the printer is available.",
    "The facilitator assigned a volunteer to check chairs, lights, adapters and access cards.",
    "The next agenda will start with routine notices, including a reminder about the lost keys.",
)
SEARCH_BYTES = 5600
HANDOFF_BYTES = 2600
SLOTS = 2
LOOKBACK = 2048


def digest(text):
    return hashlib.sha256(text.encode()).hexdigest()


def dump(path, data):
    with path.open("x") as output:
        json.dump(data, output, ensure_ascii=False, indent=2)
        output.write("\n")


def units(text):
    return len(text.encode("utf-16-le")) // 2


def literal(text, start, end):
    return text.encode("utf-16-le")[2 * start:2 * end].decode("utf-16-le")


def visible_original(store):
    uri = store.resolve().as_uri() + "?mode=ro&immutable=1"
    with sqlite3.connect(uri, uri=True) as db:
        [(text,)] = db.execute(
            "SELECT content FROM source_versions WHERE source_id=? AND revision=1",
            ("harborpulse-full-original",),
        )
    return text


def prepare(reference):
    fixture = read_json(HERE / "histories.json")
    rows = []
    for case, history, count, question, surface, intent in fixture["cases"]:
        records = fixture["histories"][history][:count]
        text = ""
        notes = []
        for index, (date, heading, primary) in enumerate(records, 1):
            if history == "vault" and index == 4:
                # Move the closeout and its cited original beyond the production byte cap.
                text += (FILLER[0] + "\n") * 3000
            text += f"Recorded: {date}\nTopic: {heading}\n"
            text += "\n".join(FILLER) + "\n"
            start = units(text)
            text += primary
            notes.append({
                "id": f"r{index:02}", "heading": heading, "text": primary,
                "start": start, "end": units(text),
            })
            text += "\n" + "\n".join(FILLER[:3]) + "\n\n"
        rows.append({
            "case": case, "question": question, "intent": intent, "text": text,
            "archive_date": records[0][0], "source_sha256": digest(text), "notes": notes,
            "queries": {"surface": surface, "intent": surface + " " + " ".join(CUES[intent])},
        })
    for case, snapshot, intent in [
        ("hp-first", "full", "occurrence"),
        ("hp-followup", "full", "original"),
        ("hp-prefix", "pre-retrospective", "occurrence"),
    ]:
        store = reference / "live" / snapshot / "memory.sqlite"
        assert digest(visible_original(store)) == HARBOR_HASHES[snapshot]
        query = "HarborPulse demonstration"
        if intent == "original":
            query = "original target " + query
        rows.append({
            "case": case, "intent": intent, "store_path": str(store),
            "source_sha256": HARBOR_HASHES[snapshot],
            "queries": {"surface": query, "intent": query + " " + " ".join(CUES[intent])},
        })
    return rows


def pack(hit):
    return {key: hit[key] for key in ("source", "text")}


def cue_score(hit, intent):
    text = hit["text"].lower()
    matches = [i for i, cue in enumerate(CUES[intent]) if re.search(rf"\b{cue}\b", text)]
    if intent == "occurrence":
        return 2 if any(i < 4 for i in matches) else int(bool(matches))
    return len(matches)


def select(hits, intent, use_cues):
    ordered = sorted(hits, key=lambda hit: -cue_score(hit, intent)) if use_cues else hits
    selected = []
    for hit in ordered:
        if len(selected) < SLOTS and utf8_size([*map(pack, selected), pack(hit)]) <= HANDOFF_BYTES:
            selected.append(hit)
    return selected


def covers(hit, start, end):
    return hit["start_utf16"] <= start < end <= hit["end_utf16"]


def nearest_header(text, end, lower_bound):
    # Synthetic schema only. Match an unambiguous section header wholly inside
    # the bounded prefix before the event line. The ASCII fixtures make byte
    # and UTF-16 character indexing equivalent in this section of the test.
    start = max(lower_bound, end - LOOKBACK, 0)
    headers = list(HEADER.finditer(text, start, end))
    if headers:
        header = headers[-1]
        return {"start": header.start(), "end": header.end(), "text": header[0]}
    return None


def year_supported(line, target, header):
    for month, day, explicit, relative in DATE.findall(line):
        if int(day) != int(target[-2:]) or MONTHS.index(month) + 1 != int(target[5:7]):
            continue
        year = int(explicit) if explicit else None
        if relative and header is not None:
            year = int(HEADER.fullmatch(header["text"])[1]) - int(relative == "last")
        if year == int(target[:4]):
            return True
    return False


def synthetic_score(row, gold, hits, packet):
    text = row["text"]
    assert text.isascii()  # The year lookback uses Python character indices.
    notes = row["notes"]
    expected = dict(zip(gold["records"], gold["dates"], strict=True))
    if "absent_record" in gold:
        assert len(notes) < gold["absent_record"]
    full = {}
    for record, date in expected.items():
        note = notes[record - 1]
        matching = [hit for hit in hits if covers(hit, note["start"], note["end"])]
        delivered = [hit for hit in packet if covers(hit, note["start"], note["end"])]
        header = nearest_header(text, note["start"], 0)
        assert year_supported(note["text"], date, header), (row["case"], record, header)
        full[record] = {
            "candidate_ranks": [hit["rank"] for hit in matching],
            "writer_ranks": [hit["rank"] for hit in delivered],
            "year_in_excerpts": any(
                year_supported(note["text"], date, nearest_header(text, note["start"], hit["start_utf16"]))
                for hit in delivered
            ),
        }
    # Fixed context strategy over selected hits, independent of the answer key.
    # A header may anchor only an event line in its own section.
    enriched = []
    for hit in packet:
        anchor = nearest_header(text, hit["start_utf16"], 0)
        enriched.append(pack(hit) | ({"preceding_header": anchor} if anchor else {}))
    assert utf8_size(enriched) <= HANDOFF_BYTES
    writer_years = []
    for record, date in expected.items():
        note = notes[record - 1]
        for hit, extra in zip(packet, enriched, strict=True):
            if not covers(hit, note["start"], note["end"]):
                continue
            header = nearest_header(text, note["start"], hit["start_utf16"])
            header = header or extra.get("preceding_header")
            if year_supported(note["text"], date, header):
                writer_years.append(record)
                break
    # The subset bound uses the key only after selection. It never furnishes evidence.
    feasible = any(
        all(any(rank in ranks for rank in info["candidate_ranks"]) for info in full.values())
        for count in range(1, min(SLOTS, len(hits)) + 1)
        for subset in itertools.combinations(hits, count)
        if utf8_size(list(map(pack, subset))) <= HANDOFF_BYTES
        for ranks in [{hit["rank"] for hit in subset}]
    )
    return {
        "records": full, "all_candidates": all(info["candidate_ranks"] for info in full.values()),
        "all_delivered": all(info["writer_ranks"] for info in full.values()),
        "all_feasible_at_handoff_cap": feasible,
        "all_years_in_excerpts": all(info["year_in_excerpts"] for info in full.values()),
        "all_years_with_preceding_header": len(writer_years) == len(expected),
        "header_packet_bytes": utf8_size(enriched),
    }


def harbor_score(row, hits, packet):
    text = visible_original(Path(row["store_path"]))
    lines = list(itertools.accumulate([0, *map(units, text.splitlines(keepends=True))]))
    groups = {
        "recorded_initial": (5, 5), "original_target": (53, 55),
        "recorded_replacement": (325, 325), "replacement": (349, 351),
        "recorded_authorization": (847, 847), "authorization": (860, 863),
        "alternate_authorization": (875, 877), "recorded_retrospective": (921, 921),
        "occurrence_sentence": (924, 924), "occurrence_detail": (924, 927),
    }
    def coverage(packets):
        return {
            key: [line for line in range(start, min(end + 1, len(lines)))
                  if any(covers(hit, lines[line - 1], lines[line] - 1) for hit in packets)]
            for key, (start, end) in groups.items()
        }
    return {"candidate_lines": coverage(hits), "delivered_lines": coverage(packet)}


def discovery(scratch, key):
    rows = {row["case"]: row for row in read_json(scratch / "inputs.json")}
    summaries = {}
    details = []
    for head in HEADS:
        raw = read_json(scratch / f"{head}.json")
        assert [row["case"] for row in raw] == list(rows)
        for item in raw:
            case = item["case"]
            row = rows[case]
            text = row.get("text") or visible_original(Path(row["store_path"]))
            assert item["source_sha256"] == row["source_sha256"] == digest(text)
            assert list(item["arms"]) == list(row["queries"])
            for arm, result in item["arms"].items():
                assert result["query"] == row["queries"][arm]
                hits = result["hits"]
                assert result["search_calls"] == 1 and result["model_calls"] == 0
                assert result["packet_bytes"] == utf8_size({
                    "hits": hits, "scan_limited": result["scan_limited"],
                }) <= SEARCH_BYTES
                assert len(hits) <= 3
                assert [hit["rank"] for hit in hits] == list(range(1, len(hits) + 1))
                for hit in hits:
                    ref = hit["source"]
                    assert ref["revision"] == 1 and ref["id"] == (case if case in key else "harborpulse-full-original")
                    assert ref["start_utf16"] == hit["start_utf16"] and ref["end_utf16"] == hit["end_utf16"]
                    assert literal(text, hit["start_utf16"], hit["end_utf16"]) == hit["text"]
                for selection in ("rank", "cues"):
                    selected = select(hits, row["intent"], selection == "cues")
                    metrics = synthetic_score(row, key[case], hits, selected) if case in key else harbor_score(row, hits, selected)
                    summary = summaries.setdefault(f"{head}/{arm}/{selection}", Counter())
                    if case in key:
                        summary.update({"cases": 1, "scan_limited": int(result["scan_limited"])})
                        summary.update({name: int(value) for name, value in metrics.items() if type(value) is bool})
                    details.append({
                        "head": head, "case": case, "query_arm": arm, "selection": selection,
                        "query": result["query"], "candidate_packet_bytes": result["packet_bytes"],
                        "scan_limited": result["scan_limited"],
                        "candidates": [{key: value for key, value in hit.items() if key != "text"} for hit in hits],
                        "delivered_ranks": [hit["rank"] for hit in selected],
                        "delivered_packet_bytes": utf8_size(list(map(pack, selected))),
                        **metrics,
                    })
    return {"synthetic_totals": summaries, "cells": details}


def proposals(root, dispatch):
    response = read_json(root / f"wire-{dispatch:02}-output.json")
    return [
        json.loads(part["text"])
        for item in response["output"] if item["type"] == "message"
        for part in item["content"] if part["type"] == "output_text"
    ]


def span(packet):
    return packet["start_utf16"], packet["end_utf16"]


def live_comparison(reference, candidate, scratch):
    original_path = scratch / "frozen-harbor.txt"
    original_path.write_bytes(visible_original(reference / "live/full/memory.sqlite").encode())
    original = Original(original_path)
    rows = []
    for expected_head, run in zip(HEADS, (reference, candidate), strict=True):
        root = run / "live"
        for snapshot, expected in HARBOR_HASHES.items():
            assert digest(visible_original(root / snapshot / "memory.sqlite")) == expected
        trace = live_trace(original, root)
        assert trace["head"].startswith(expected_head)
        for phase, turn in trace["turns"].items():
            final = turn["writer_response_dispatch"]
            [writer] = proposals(root, final)
            saved = turn["saved"]["answer"]
            assert writer["text"] == saved["text"]
            assert [{"type": "source", **ref} for ref in writer["evidence"]] == saved["evidence"]
            assert turn["reopened_saved_matches"]
            assert all(item["eligible"] for item in turn["reopened_citations"])
            [child] = [
                message for request in turn["investigator"]
                for message in proposals(root, request["dispatch"])
            ]
            candidate_spans = {
                span(packet): packet for request in turn["investigator"] for packet in request["packets"]
            }
            handed = turn["writer"][-1]["packets"]
            assert [span(packet) for packet in handed] == [span(ref) for ref in child["evidence"]]
            assert all(candidate_spans[span(packet)] == packet for packet in handed)
            row = {
                "head": trace["head"], "phase": phase,
                "question": turn["saved"]["question"],
                "tool_calls": trace["phases"][phase]["tool_calls"],
                "discovered_utf16": sorted(candidate_spans),
                "selected_and_delivered_utf16": [span(ref) for ref in child["evidence"]],
                "investigator_prose": child["text"],
                "writer_dispatch": final,
                "released_text": writer["text"],
                "reopened_citations": len(turn["reopened_citations"]),
            }
            snapshot = "full" if phase != "control-first-question" else "pre-retrospective"
            row.update(harbor_score(
                {"store_path": root / snapshot / "memory.sqlite"},
                candidate_spans.values(), handed,
            ))
            if snapshot == "pre-retrospective":
                assert all(not row["candidate_lines"][name] for name in (
                    "occurrence_sentence", "occurrence_detail", "recorded_retrospective",
                ))
            rows.append(row)
    return rows


def main():
    mode, *args = sys.argv[1:]
    if mode == "prepare":
        reference, output = map(Path, args)
        dump(output, prepare(reference))
        return
    if mode != "score":
        raise SystemExit(f"Unknown mode {mode}")
    reference, candidate, scratch, output = map(Path, args)
    key = read_json(HERE / "key.json")
    release = {head: read_json(scratch / f"{head}-release.json") for head in HEADS}
    dump(output, {
        "fixture_sha256": {
            name: hashlib.sha256((HERE / name).read_bytes()).hexdigest()
            for name in ("histories.json", "key.json")
        },
        "budgets": {
            "discovery_calls": 1, "discovery_slots": 3, "discovery_packet_bytes": SEARCH_BYTES,
            "handoff_slots": SLOTS, "handoff_packet_bytes": HANDOFF_BYTES,
            "year_lookback_utf16_per_delivered_passage": LOOKBACK,
        },
        **discovery(scratch, key),
        "live_wire": live_comparison(reference, candidate, scratch),
        "scripted_release": release,
    })


if __name__ == "__main__":
    main()
