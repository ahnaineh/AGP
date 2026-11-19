"""Build a single adapter input from one synthetic snapshot. This module has no gold access."""

import argparse
import hashlib
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent
ARMS = ("current", "revised", "revised-briefings")
ROLES = ("assistant", "investigator")
BUDGET = {"requests": 12, "peak_context_bytes": 12000, "total_context_bytes": 48000}


def canonical(value):
    return json.dumps(value, ensure_ascii=False, sort_keys=True, separators=(",", ":"))


def fingerprint(value):
    return hashlib.sha256(canonical(value).encode()).hexdigest()


def load_input(name):
    return json.loads((ROOT / "inputs" / f"{name}.json").read_text())


def scenarios():
    result = {}
    for history in load_input("histories")["histories"]:
        for scenario in history["scenarios"]:
            case = scenario["id"]
            if case in result:
                raise ValueError(f"Duplicate scenario {case}")
            result[case] = (history["events"], scenario["turns"])
    return result


def snapshot(events, cutoff):
    visible = {}
    for event in events:
        if event["at"] > cutoff:
            break
        if event.get("deleted"):
            visible.pop(event["id"], None)
        else:
            visible[event["id"]] = event
    return sorted(visible.values(), key=lambda event: (event["at"], event["id"]))


def terms(text):
    return set(re.findall(r"[\w-]+", text.casefold()))


def reference_briefings(sources, question, prior_questions):
    """Synthesize role-specific discovery hints from current metadata only."""
    scope = terms(question)
    project_names = {source["project"].casefold() for source in sources}
    projects = scope & project_names
    if not projects:
        for earlier in reversed(prior_questions):
            projects = terms(earlier) & project_names
            if projects:
                break
    selected = [
        source for source in sources if not projects or source["project"].casefold() in projects
    ]
    selected.sort(
        key=lambda source: (
            len(scope & terms(source["meeting"] + " " + " ".join(source["topics"]))),
            source["at"],
        ),
        reverse=True,
    )
    selected = selected[:3]
    if not selected:
        return {}
    projects = sorted({source["project"] for source in selected})
    locations = "; ".join(
        f'{source["meeting"]} ({", ".join(source["topics"])})' for source in selected
    )
    origins = [[source["id"], source["revision"]] for source in selected]
    return {
        "assistant": {
            "text": f"Archive scope: {', '.join(projects)}. Ask for originals from the relevant meetings.",
            "origins": origins,
        },
        "investigator": {
            "text": f"Discovery leads within {', '.join(projects)}: {locations}. Verify originals.",
            "origins": origins,
        },
    }


def packet(case, index, arm):
    if arm not in ARMS or index < 1:
        raise ValueError("Unknown arm or invalid turn")
    events, turns = scenarios()[case]
    turn = turns[index - 1]
    sources = snapshot(events, turn["at"])
    prior_questions = [earlier["question"] for earlier in turns[: index - 1]]
    guidance = load_input("current-guidance" if arm == "current" else "revised-guidance")
    if not prior_questions:
        del guidance["assistant_followup"]
    briefings = (
        reference_briefings(sources, turn["question"], prior_questions)
        if arm == "revised-briefings"
        else {}
    )
    return {
        "version": 1,
        "case": case,
        "turn": index,
        "arm": arm,
        "mode": turn["mode"],
        "question": turn["question"],
        "prior_questions": prior_questions,
        "snapshot": fingerprint(sources),
        "sources": sources,
        "guidance": guidance,
        "reference_briefings": briefings,
        "budget": BUDGET.copy(),
    }


def main():
    cases = scenarios()
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("case", choices=cases)
    parser.add_argument("turn", type=int, help="One-based turn")
    parser.add_argument("arm", choices=ARMS)
    args = parser.parse_args()
    try:
        print(json.dumps(packet(args.case, args.turn, args.arm), indent=2, ensure_ascii=False))
    except (ValueError, IndexError) as error:
        parser.error(str(error))


if __name__ == "__main__":
    main()
