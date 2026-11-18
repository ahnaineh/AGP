#!/usr/bin/env python3
"""Check frozen chronology spans at retrieval and handoff boundaries."""
import argparse
import hashlib
import json
from collections import defaultdict
from pathlib import Path

ORIGINAL_HASH = "3809a55dcba986238fd335edd2bc094f5dd9182d59bca8ee8b539f8bf2f40efc"
ARCHIVE = "harborpulse-full-original"
RANGES = {
    "original_target": (53, 55),
    "replacement": (349, 351),
    "authorization": (860, 863),
    "occurrence": (924, 927),
}
QUESTIONS = {"first-question": "first", "reopened-followup": "followup"}


def read_json(path):
    return json.loads(path.read_bytes())


def utf8_size(value):
    return len(json.dumps(value, ensure_ascii=False, separators=(",", ":")).encode())


class Original:
    def __init__(self, path):
        raw = path.read_bytes()
        if hashlib.sha256(raw).hexdigest() != ORIGINAL_HASH:
            raise ValueError("Transcript differs from frozen original")
        self.text = raw.decode("utf-8")
        self.utf16 = self.text.encode("utf-16-le")
        self.offsets = [0]
        for line in self.text.splitlines(keepends=True):
            self.offsets.append(self.offsets[-1] + len(line.encode("utf-16-le")) // 2)

    def packet(self, start, end, text=None):
        if not 0 <= start < end <= self.offsets[-1]:
            raise ValueError(f"Invalid UTF-16 interval {start}:{end}")
        literal = self.utf16[start * 2 : end * 2].decode("utf-16-le")
        if text is not None and text != literal:
            raise ValueError(f"Non-verbatim original at {start}:{end}")
        return {"start_utf16": start, "end_utf16": end, "text": literal}

    def line_packet(self, name):
        start, end = RANGES[name]
        return self.packet(self.offsets[start - 1], self.offsets[end] - 1)

    def coverage(self, packets):
        # Only credit a line when a single delivered original covers it in full.
        return {
            key: {
                "complete_lines": [
                    line
                    for line in range(start, end + 1)
                    if any(
                        item["start_utf16"] <= self.offsets[line - 1]
                        and self.offsets[line] - 1 <= item["end_utf16"]
                        for item in packets
                    )
                ],
                "complete_required_range": any(
                    item["start_utf16"] <= self.offsets[start - 1]
                    and self.offsets[end] - 1 <= item["end_utf16"]
                    for item in packets
                ),
            }
            for key, (start, end) in RANGES.items()
        }


def load_offline(original, path):
    trace = read_json(path)
    if trace["input_sha256"] != ORIGINAL_HASH:
        raise ValueError("Offline trace has a different original")
    rows = []
    for cell in trace["cells"]:
        for query in cell["questions"]:
            row = {"snapshot": cell["snapshot"], "route": cell["route"]}
            row.update({key: query[key] for key in ("question", "query", "tool_calls")})
            row["delivered_bytes"] = utf8_size(query["delivered"])
            if (
                row["delivered_bytes"] != query["delivered_bytes"]
                or row["delivered_bytes"] > trace["byte_limit"]
                or len(query["delivered"]) > trace["passage_limit"]
            ):
                raise ValueError("Offline delivery exceeds or disagrees with its cap")
            row["delivered_passages"] = len(query["delivered"])
            row["model_calls"] = query["model_calls"]
            for stage in ("candidates", "delivered"):
                packets = [
                    original.packet(
                        hit["archive_start_utf16"], hit["archive_end_utf16"], hit["text"]
                    )
                    for hit in query[stage]
                ]
                if (
                    cell["snapshot"] == "pre-retrospective"
                    and any(hit["end_utf16"] > original.offsets[919] for hit in packets)
                ):
                    raise ValueError("Retrospective input leaked before the cutoff")
                row[stage + "_coverage"] = original.coverage(packets)
            rows.append(row)
    return rows


def messages(value):
    if isinstance(value, dict):
        yield value
        for child in value.values():
            yield from messages(child)
    elif isinstance(value, list):
        for child in value:
            yield from messages(child)


def request_passages(original, outputs):
    packets = []
    for item in messages(outputs):
        if "text" not in item:
            continue
        ref = item.get("source", item.get("reference", item))
        # Retrieval results carry offsets beside text. The writer handoff uses
        # EvidenceExcerpt.toJson(), with offsets inside the source reference.
        span = item if "start_utf16" in item else ref
        if not {"start_utf16", "end_utf16"} <= span.keys():
            continue
        if (ref.get("id"), ref.get("revision")) != (ARCHIVE, 1):
            raise ValueError("Unexpected original in HarborPulse request")
        packets.append(original.packet(span["start_utf16"], span["end_utf16"], item["text"]))
    return packets


def check_control_synthesis(original, request, cutoff):
    payload = next(
        json.loads(message["content"])
        for message in request["input"]
        if message.get("role") == "user"
    )
    if any(
        (source["source_id"], source["revision"]) != (ARCHIVE, 1)
        for source in payload["sources"]
    ):
        raise ValueError("Unexpected source in control synthesis")
    for span in payload["spans"]:
        if span["end_utf16"] > cutoff:
            raise ValueError("Control synthesis span crosses the cutoff")
        original.packet(span["start_utf16"], span["end_utf16"], span["text"])


def live_trace(original, root):
    controller = read_json(root / "controller-result.json")
    journal = [
        json.loads(line) for line in (root / "admission.jsonl").read_text().splitlines()
    ]
    phases = defaultdict(lambda: {"tool_calls": [], "usage": [], "wire_bytes": 0})
    questions = dict(QUESTIONS)
    control = controller.get("control")
    if control is not None:
        if control["cutoff_utf16"] != original.offsets[919]:
            raise ValueError("Control cutoff differs from the frozen meeting boundary")
        prefix = original.utf16[: control["cutoff_utf16"] * 2].decode("utf-16-le")
        if len(prefix.encode()) != control["archive_bytes"]:
            raise ValueError("Control archive size differs from the exact prefix")
        for ref in messages(control.get("page")):
            if ref.get("id") == ARCHIVE and ref.get("end_utf16", 0) > control["cutoff_utf16"]:
                raise ValueError("Control account cites a span past the cutoff")
        questions["control-first-question"] = "first"
    rows = {turn: {"investigator": [], "writer": []} for turn in questions}
    seen_calls = set()
    admitted = {}
    cumulative_units = 0
    previous_requests = set()
    metered = set()
    for entry in journal:
        event = entry["event"]
        call = entry.get("dispatch")
        if event == "received":
            if call not in admitted or call in metered:
                raise ValueError("Usage without a unique dispatch admission")
            metered.add(call)
            admission = admitted[call]
            if (
                entry["input_tokens"] > admission["input_token_bound"]
                or entry["output_tokens"] > admission["output_token_limit"]
            ):
                raise ValueError("Observed usage exceeds its reservation")
            phases[admission["phase"]]["usage"].append(entry)
            continue
        if event != "admission":
            continue
        if call != len(admitted) + 1 or len(admitted) >= controller["max_requests"]:
            raise ValueError("Out-of-sequence or excess dispatch")
        admitted[call] = entry
        phase = entry["phase"]
        reserve = 5 * entry["input_token_bound"] + 20 * entry["output_token_limit"]
        cumulative_units += reserve
        if (
            entry["output_token_limit"] != 2048
            or entry["input_token_bound"] > 84576
            or entry["utf8_bytes"] > 60000
            or round(entry["reserved_usd"] * 1e7) != reserve
            or round(entry["aggregate_reserved_usd"] * 1e7) != cumulative_units
            or cumulative_units > 5000000
        ):
            raise ValueError("Invalid pre-dispatch reserve")
        phases[phase]["wire_bytes"] += entry["utf8_bytes"]
        raw_request = (root / f"wire-{call:02}-input.json").read_bytes()
        if len(raw_request) != entry["utf8_bytes"]:
            raise ValueError("Saved wire size differs from the admission")
        snapshot = entry.get("snapshot", "full")
        if snapshot != ("pre-retrospective" if phase.startswith("control-") else "full"):
            raise ValueError("Admission snapshot differs from its phase")
        request_key = (snapshot, raw_request)
        if request_key in previous_requests:
            raise ValueError("Duplicate wire request in the same snapshot")
        previous_requests.add(request_key)
        if snapshot == "pre-retrospective":
            for line in original.line_packet("occurrence")["text"].splitlines():
                if line.encode() in raw_request:
                    raise ValueError("Retrospective line present in a control request")
        request = json.loads(raw_request)
        if phase.startswith("control-synthesis-"):
            check_control_synthesis(original, request, control["cutoff_utf16"])
        if phase not in questions:
            continue
        role = (
            "writer"
            if any(tool["name"] == "memory_search" for tool in request["tools"])
            else "investigator"
        )
        outputs = [
            json.loads(message["output"])
            for message in request["input"]
            if message.get("type") == "function_call_output"
        ]
        packets = request_passages(original, outputs)
        if snapshot == "pre-retrospective" and any(
            packet["end_utf16"] > control["cutoff_utf16"] for packet in packets
        ):
            raise ValueError("Retrospective excerpt present in a control request")
        rows[phase][role].append(
            {
                "dispatch": call,
                "packets": packets,
                "tool_outputs": outputs if role == "writer" else [],
            }
        )
        response = root / f"wire-{call:02}-output.json"
        if response.exists():
            for item in read_json(response)["output"]:
                if role == "writer" and item["type"] == "message":
                    rows[phase]["writer_response_dispatch"] = call
                if item["type"] == "function_call" and item["call_id"] not in seen_calls:
                    seen_calls.add(item["call_id"])
                    phases[phase]["tool_calls"].append(
                        {"dispatch": call, "tool": item["name"], "args": json.loads(item["arguments"])}
                    )

    if len(admitted) != controller["dispatches"] or cumulative_units != round(
        controller["reserved_usd"] * 1e7
    ):
        raise ValueError("Controller and admission records disagree")
    for phase, row in rows.items():
        snapshot = control if phase == "control-first-question" else controller
        question = questions[phase]
        saved = snapshot.get(question, {})
        reopened = snapshot.get("reopened_" + question)
        row["reopened_saved_matches"] = reopened == saved if reopened is not None else None
        row["saved"] = saved
        refs = (saved.get("answer") or {}).get("evidence", [])
        row["citation_scopes"] = [
            "span" if "start_utf16" in ref else "whole_source" for ref in refs
        ]
        investigator = {
            (packet["start_utf16"], packet["end_utf16"]): packet
            for request in row["investigator"]
            for packet in request["packets"]
        }
        row["investigator_coverage"] = original.coverage(list(investigator.values()))
        writer = row["writer"][-1] if row["writer"] else None
        writer_packets = writer["packets"] if writer else []
        row["last_writer_coverage"] = original.coverage(writer_packets)
        resolutions = snapshot.get("reopened_" + question + "_citations")
        row["reopened_citations"] = resolutions
        if resolutions is not None:
            if [item["ref"] for item in resolutions] != refs:
                raise ValueError("Reopened citations differ from the saved references")
            excerpts = request_passages(
                original, [item["excerpt"] for item in resolutions if "excerpt" in item]
            )
            if any(packet not in writer_packets for packet in excerpts):
                raise ValueError("Saved citation excerpt absent from the final writer input")
            row["resolved_citation_coverage"] = original.coverage(excerpts)
        # Hold upstream evidence fixed. Compare the last live writer handoff with
        # directly passing the investigator's already available verbatim windows.
        direct = []
        for packet in investigator.values():
            if len(direct) < 5 and utf8_size([*direct, packet]) <= 5600:
                direct.append(packet)
        row["handoff_ablation"] = {
            "max_passages": 5,
            "max_packet_bytes": 5600,
            "observed_writer_tool_output_bytes": utf8_size(writer["tool_outputs"] if writer else []),
            "same_upstream_direct_packet_bytes": utf8_size(direct),
            "same_upstream_direct_coverage": original.coverage(direct),
        }
    return {
        "head": controller["head"],
        "dispatches": len(admitted),
        "metered_dispatches": len(metered),
        "reserved_usd": cumulative_units / 1e7,
        "phases": dict(phases),
        "turns": rows,
        "reopened_first_matches": controller.get("first") == controller.get("reopened_first")
        and "first" in controller,
        "reopened_source_matches": controller.get("reopened_source_matches"),
        "reopened_page_matches": controller.get("reopened_page_matches"),
        "guard_stops": [row for row in journal if row["event"] not in ("admission", "received")],
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--transcript", type=Path, required=True)
    parser.add_argument("--offline", type=Path, required=True)
    parser.add_argument("--baseline", type=Path, required=True)
    parser.add_argument("--live", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    original = Original(args.transcript)
    oracle = {
        "first": [original.line_packet("occurrence")],
        "followup": [
            original.line_packet(name)
            for name in ("original_target", "replacement", "occurrence")
        ],
        "pre-retrospective": [original.line_packet("authorization")],
    }
    report = {
        "original_sha256": ORIGINAL_HASH,
        "offline": load_offline(original, args.offline),
        "oracle_writer_packets": {
            query: {
                "bytes": utf8_size(packets),
                "coverage": original.coverage(packets),
                "packets": packets,
            }
            for query, packets in oracle.items()
        },
        "baseline": live_trace(original, args.baseline),
        "live": live_trace(original, args.live),
    }
    with args.output.open("x", encoding="utf-8") as output:
        json.dump(report, output, ensure_ascii=False, indent=2)
        output.write("\n")


if __name__ == "__main__":
    main()
