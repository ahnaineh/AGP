#!/usr/bin/env python3
"""Grade the matched scripted replay outside every provider request."""

import json
from pathlib import Path
import sys


root = Path(sys.argv[1])
freeze = json.loads((Path(__file__).parent / "reviewer/freeze.json").read_text())
sources = {f"s{i}": row[2] for i, row in enumerate(freeze["meetings"])}


def read(arm, mode, case, suite="independent"):
    return json.loads((root / arm / suite / f"{mode}-{case}.json").read_text())


def first_result(data, case):
    # The correction and neighbor cells pre-seed the adjacent conversation.
    # The correction cell also checks the same saved answer after reopening.
    return data["observations"][int(case in (4, 6))]


def complete(case, text, cited):
    text = text.lower()
    expected = {
        0: ("2026-06-05", "cedar", "2026-06-15", "willow"),
        1: ("willow",),
        2: ("east", "basalt"),
        3: ("couldn’t verify",),
        4: ("inez corrected", "willow"),
        5: ("basalt",),
        6: ("nacre harbor", "willow", "june 12"),
        7: ("which project",),
    }[case]
    if not all(word in text for word in expected):
        return False
    if case == 2:
        return (
            cited == {"s2"}
            and "nacre harbor" in text
            and (text.startswith(("no,", "no.")) or "only for" in text)
        )
    expected_citations = {
        0: {"s0", "s1"}, 1: {"s1"}, 3: set(), 4: {"s1"},
        5: {"s2"}, 6: {"s1"}, 7: set(),
    }
    return cited == expected_citations[case]


def verify_wire(request):
    encoded = request["body"].encode("utf-8")
    assert len(encoded) == request["bytes"]
    json.loads(encoded)


for arm in ("baseline", "candidate"):
    for mode in ("false", "true"):
        cases = [read(arm, mode, case) for case in range(8)]
        passed = []
        calls = {}
        for case, data in enumerate(cases):
            for request in data["audit"]:
                verify_wire(request)
                count = calls.setdefault(request["stage"], [0, 0])
                count[0] += 1
                count[1] += request["bytes"]
            answer = first_result(data, case)
            cited = set()
            for item in answer["refs"]:
                ref = item["ref"]
                source = ref["id"]
                expected = sources[source]
                assert item["reopened"] == expected[ref["start_utf16"]:ref["end_utf16"]]
                cited.add(source)
            if complete(case, answer["text"], cited):
                passed.append(case)
        print(arm, mode, "complete", passed, "calls/bytes", calls)

        for case in range(4):
            for request in cases[case]["audit"]:
                if arm == "candidate" and request["stage"] != "meeting":
                    assert "VELVET-71" not in request["body"]

    personal = read(arm, "true", 8)["audit"]
    new_project = "For Tern Loom Bay, I now prefer aquamarine labels."
    wires = [request for request in personal if request.get("prompt") == new_project]
    assert [request["stage"] for request in wires] == ["answer", "learning"]
    for request in wires:
        verify_wire(request)
        assert ("pewter" in request["body"]) == (arm == "baseline")


def first_hit(data, question):
    for request in data["audit"]:
        if request.get("prompt") != question:
            continue
        for item in json.loads(request["body"]).get("input", []):
            if item.get("type") != "function_call_output":
                continue
            result = json.loads(item["output"])
            hits = result.get("hits", [])
            if hits and hits[0].get("text"):
                return hits[0]["text"], {hits[0]["source"]["id"]}
    return "Which project do you mean?", set()


for mode in ("false", "true"):
    passed = []
    for case in range(8):
        data = read("baseline", mode, case)
        text, cited = first_hit(data, freeze["cases"][case][0])
        if complete(case, text, cited):
            passed.append(case)
    print("top lexical hit", mode, "complete", passed)
