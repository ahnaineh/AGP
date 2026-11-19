"""Prepare unlabeled packets and grade exact original spans in a separate step."""

import argparse
import json
import random
import re
from pathlib import Path

HERE = Path(__file__).resolve().parent
FILLER = ("The team reviewed the inventory and filed the routine access checklist.\n" * 12)


def inputs():
    histories = dict(zip(*[iter(re.split(
        r"^@@ (\d+)\n", (HERE / "histories.txt").read_text(), flags=re.M
    )[1:])] * 2, strict=True))
    for row in (HERE / "cases.tsv").read_text().splitlines():
        case, topic, *prefix = row.split("\t")
        text = histories[prefix[0] if prefix else case]
        if prefix:
            text = text[:text.index(prefix[1])].rstrip() + "\n"
        records = text.rstrip().split("\n\n")
        # Keep meetings far enough apart that one window cannot cover two.
        source = "\n\n".join(record + "\n" + FILLER.rstrip() for record in records) + "\n"
        yield case, topic, records, source


def prepare(path):
    order = list(inputs())
    random.Random(2744).shuffle(order)
    packets = [{"id": str(i), "topic": topic, "query": f"original target {topic}", "text": source}
               for i, (_, topic, _, source) in enumerate(order)]
    path.write_text(json.dumps(packets))
    return {str(i): case for i, (case, *_rest) in enumerate(order)}


def score(raw, output):
    order = list(inputs())
    random.Random(2744).shuffle(order)
    cases = {str(i): row for i, row in enumerate(order)}
    key = json.loads((HERE / "key.json").read_text())
    assert set(key) == {case for case, *_rest in order}
    table = {}
    for row in json.loads(raw.read_text()):
        case, _, records, source = cases[row["id"]]
        gold = key[case]
        table[case] = {}
        for name, packet in row["arms"].items():
            hits = packet["hits"]
            for hit in hits:
                assert hit["text"] == source[hit["start_utf16"]:hit["end_utf16"]]
            assert all(nope not in hit["text"] for nope in gold.get("ineligible", []) for hit in hits)

            def covers(location, selected):
                record, *lines = location
                text = records[record].splitlines(keepends=True)
                record_start = source.index(records[record])
                start = record_start + sum(map(len, text[:lines[0]]))
                end = record_start + sum(map(len, text[:lines[-1] + 1]))
                # A relative anchor must arrive in the same citation as its statement.
                return any(hit["start_utf16"] <= start and hit["end_utf16"] >= end
                           for hit in selected)

            def measure(selected):
                result = {}
                for role in ("initial", "replacement"):
                    if role in gold:
                        record, date_line, scope_line = gold[role]
                        result[role + "_date"] = covers([record, date_line], selected)
                        result[role + "_scope"] = covers([record, scope_line], selected)
                for field in ("anchors", "controls", "decoys"):
                    if field in gold:
                        result[field] = sum(covers(location, selected) for location in gold[field])
                if "occurrence" in gold:
                    result["occurrence"] = covers(gold["occurrence"], selected)
                return result

            table[case][name] = {
                "search": measure(hits),
                "handoff": measure(hits[:2]),
                "search_bytes": packet["bytes"],
                "handoff_bytes": packet["handoff_bytes"],
                "decision_slots": packet["decision_slots"],
                "scan_limited": packet["scan_limited"],
            }
        if case in ("07", "08"):
            assert not table[case]["decision"]["decision_slots"]
    output.write_text(json.dumps(table, indent=2, sort_keys=True) + "\n")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("command", choices=["prepare", "score"])
    parser.add_argument("input", type=Path)
    parser.add_argument("output", type=Path, nargs="?")
    args = parser.parse_args()
    if args.command == "prepare":
        prepare(args.input)
    else:
        score(args.input, args.output)
