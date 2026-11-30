"""Summarize matched native sends and provider bodies from the replay audit."""

import argparse
from collections import Counter
from decimal import Decimal
import json
from pathlib import Path
from statistics import median


MATCHED = {*(f"matched-{i}" for i in range(7)), "follow"}


def read(path):
    return json.loads(path.read_text())


def summarize(directory, arm):
    wire = {
        str(Path(key)): value
        for key, value in read(directory / "wire-audit.json").items()
        if Path(key).parts[0].startswith(arm + "-")
    }
    turns = {
        key.removeprefix(arm + "-"): value
        for key, value in read(directory / "turns.json").items()
        if key.startswith(arm + "-")
    }
    matched = [
        value for key, value in wire.items()
        if Path(key).parts[0].removeprefix(arm + "-") in MATCHED
    ]
    assert MATCHED <= turns.keys()
    assert all(value["pinned"] for value in wire.values())
    assert all(value["upstream"] == "OpenAI" for value in wire.values())
    receipts = [
        read(directory / key.replace("-reserve.json", "-receipt.json"))
        for key in wire
    ]
    return {
        "terminal_sends": len(turns),
        "expected_status_count": sum(turn["status"] == "succeeded" for turn in turns.values()),
        "requests": len(wire),
        "stages": dict(Counter(item["stage"] for item in wire.values())),
        "out_of_scope_bodies": sum(bool(item["outOfScope"]) for item in wire.values()),
        "history_marker_bodies": (
            sum(bool(item["historyMarkers"]) for item in wire.values())
            if all("historyMarkers" in item for item in wire.values()) else None
        ),
        "input_tokens": sum(item["usage"]["prompt_tokens"] for item in receipts),
        "output_tokens": sum(item["usage"]["completion_tokens"] for item in receipts),
        "payload_bytes": sum(read(directory / key)["bytes"] for key in wire),
        "cost": str(sum(Decimal(item["cost"]) for item in wire.values())),
        "matched_sends": len(MATCHED),
        "matched_requests": len(matched),
        "matched_cost": str(sum(Decimal(item["cost"]) for item in matched)),
        "matched_median_seconds": median(turns[key]["seconds"] for key in MATCHED),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("baseline", type=Path)
    parser.add_argument("candidate", type=Path)
    args = parser.parse_args()
    print(json.dumps({
        "baseline": summarize(args.baseline, "exact"),
        "candidate": summarize(args.candidate, "candidate"),
    }, indent=2))


if __name__ == "__main__":
    main()
