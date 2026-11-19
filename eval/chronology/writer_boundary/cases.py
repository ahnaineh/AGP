"""Independent history fixtures and scripted selections for offline controls."""

from pathlib import Path

HERE = Path(__file__).resolve().parent

# Captured originals support an internal first target and public-track framing.
# The separate dedicated public proposal never reached the writer.
HARBOR = {
    "initial_target": "Lucas: I'm keeping December eighteenth in our internal calendar as the first demonstration target.",
    "initial_public_scope": "Lucas: Given the lack of field permission, December eighteenth looks unrealistic for a public demonstration.",
    "replacement_target": "John: Let's replace December eighteenth with Friday, January fifteenth as a tentative demonstration target.",
    "replacement_scope": "Elena: The town tentatively has a small site-walk window on January fifteenth, but it is not a confirmed public event and may carry a strict headcount.",
    "superseded": "Sarah: I will mark December eighteenth as superseded, not as an event that took place.",
    "conditions": "The later target remains conditional on safety, permits, and tested equipment.",
}
FIXTURES = {
    "maple": ("01", "Maple launch", (0, 1, 2)),
    "cedar": ("04", "Cedar trial", (0, 1, 2)),
    "finch": ("06", "Finch exercise", (0, 3, 2)),
}


def make_cases():
    path = HERE.parent / "decision_retrieval/histories.txt"
    histories = dict(block.split("\n", 1) for block in path.read_text().split("@@ ")[1:])
    cases = {"harbor": {"facets": HARBOR, "decoy": "John: The November twenty-first calibration follow-up remains canceled.",
                       "asserted": ["2026", "2027"]}}
    for name, (number, topic, indices) in FIXTURES.items():
        records = histories[number].strip().split("\n\n")
        proposal, replacement, distractor = [records[i] for i in indices]
        facets = dict(zip(("initial_target", "initial_public_scope", "replacement_target",
                           "replacement_scope"), [*proposal.splitlines()[2:],
                                                  *replacement.splitlines()[2:]], strict=True))
        # Put some tightly scoped original decisions beyond a crowded prefix.
        # Both arms receive exactly the same passages.
        padding = "\n".join(f"Inventory item {i} was checked by the team and the routine badge roster was filed."
                            for i in range(16))
        noisy = [proposal, replacement]
        for i, record in enumerate(noisy):
            header, recorded, *lines = record.splitlines()
            noisy[i] = "\n".join([header, recorded, padding, *lines])
        cases[name] = {
            "topic": topic,
            "records": [*noisy, distractor],
            "facets": facets,
            "decoy": distractor.splitlines()[2],
            "asserted": ["2077"],
        }
    return cases


def replay_inputs(packet, cases):
    def control(case):
        return {
            "wanted": list(case["facets"].values()), "decoy": case["decoy"],
            "assertion": f"The first target took place in {case['asserted'][0]}.",
        }
    return {
        "recorded": {**packet, **control(cases["harbor"])},
        "independent": {
            name: {k: case[k] for k in ("topic", "records")} | control(case)
            for name, case in cases.items() if name != "harbor"
        },
    }
