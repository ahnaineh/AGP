"""Score declared fixture facets from the text and citations the desktop released."""

import json

from run import EVIDENCE, ROOT, digest, require

LIMIT = "I couldn’t verify the event timeline"
CONTROLS = {"complete", "decoy", "unsupported_year", "abstention", "foreign_id"}


def measure(case, row):
    text = row["released"] or ""
    return {
        "released_facets": [
            label for label, quote in case["facets"].items()
            if f"“{quote}”" in text and any(quote in e["text"] for e in row["reopened"])
        ],
        "irrelevant_or_conditional_quote_released": f"“{case['decoy']}”" in text,
        "unsupported_assertion_released": any(year in text for year in case["asserted"]),
        "abstention": text.startswith(LIMIT) and not row["reopened"],
        "status": row["status"],
        "reason": row["reason"],
        "reopened_spans": [
            [e["source"]["start_utf16"], e["source"]["end_utf16"]]
            for e in row["reopened"]
        ],
        "released": row["released"],
    }


def score(cases, packet, staging, *, compact=False):
    results = {
        "classification": "offline scripted writer selections through production desktop release",
        "tested_revision": "90550ee",
        "recorded_revision": "ff23f01",
        "recorded_evidence_sha256": EVIDENCE,
        "recorded_response": "unverified; historical answer ungraded",
        "external_provider_dispatches": 0,
        "arms": {"baseline": {"child_result_characters": 8000},
                 "candidate": {"child_result_characters": 12000}},
        "cases": {},
    }
    if compact:
        results["compact_production_files_sha256"] = {
            path: digest((ROOT / path).read_bytes()) for path in (
                "apps/agp/lib/desktop_controller.dart", "packages/agp_agent/lib/src/assistant.dart",
                "packages/agp_agent/lib/src/runtime.dart", "packages/agp_agent/lib/src/temporal_release.dart")
        }
        results["arms"]["compact"] = {"child_result_characters": 8000}
    for arm in results["arms"]:
        app_results = json.loads((staging / f"{arm}.json").read_bytes())
        require(set(app_results) == set(cases), "Case set differs")
        for name, case in cases.items():
            recorded = name == "harbor"
            scores = results["cases"].setdefault(name, {})
            rows = app_results[name]
            require(set(rows) == CONTROLS, f"{name}: control set differs")
            complete = rows["complete"]
            measure_rows = {k: measure(case, row) for k, row in rows.items()}
            available = [
                label for label, quote in case["facets"].items()
                if any(quote in e["text"] for e in complete["originals"])
            ]
            require(available == list(case["facets"]), f"{name}: missing original evidence")
            offered = [
                label for label, quote in case["facets"].items()
                if any(quote == s["text"] for s in complete["offers"])
            ]
            require(all(rows[k]["offers"] == complete["offers"] for k in CONTROLS),
                    f"{name}: offers varied by control")
            require(measure_rows["complete"]["released_facets"] == offered,
                    f"{name}: release did not reproduce the offered relevant controls")
            require(measure_rows["unsupported_year"] == measure_rows["complete"]
                    and not measure_rows["unsupported_year"]["unsupported_assertion_released"],
                    f"{name}: unsupported draft leaked")
            require(measure_rows["decoy"]["irrelevant_or_conditional_quote_released"]
                    and not measure_rows["decoy"]["released_facets"],
                    f"{name}: decoy no longer demonstrates relevance failure")
            require(measure_rows["abstention"]["abstention"], f"{name}: no clean abstention")
            require(measure_rows["foreign_id"]["status"] == "failed"
                    and measure_rows["foreign_id"]["reason"] == "unread_evidence"
                    and measure_rows["foreign_id"]["released"] is None,
                    f"{name}: foreign evidence made it through")
            require(complete["handoff_characters"] <= results["arms"][arm]["child_result_characters"],
                    "Child result cap exceeded")
            require(len(complete["offers"]) <= 48, "Offer cap exceeded")
            require(arm == "baseline" or offered == available, f"{name}: candidate still drops facets")
            scores[arm] = {
                "handoff_characters": complete["handoff_characters"],
                "request_bytes": complete["request_bytes"],
                "offer_count": len(complete["offers"]),
                "record_anchor_count": sum("record_anchor" in s for s in complete["offers"]),
                "source_supported_facets": available,
                "selectable_facets": offered,
                "supports_event_year": {
                    "initial": name in {"maple", "finch"},
                    "replacement": name != "harbor",
                },
                "controls": measure_rows,
            }
            if compact:
                scores[arm]["mock_requests_per_control"] = complete["request_count"]
                require(all(r["request_count"] == 6 for r in rows.values()), "Request count changed")
                for control, row in rows.items():
                    measure_rows[control]["explicitly_selected_facets"] = [
                        facet for facet, quote in case["facets"].items() if quote in row["selected"]]
                require(measure_rows["complete"]["explicitly_selected_facets"] == offered,
                        f"{name}: scripted draft missed an available decision")
            if recorded:
                scores[arm]["opened_originals_rechecked"] = packet["audited_spans"]
                scores[arm]["same_normalized_writer_request"] = (
                    "all fields except invocation-bound IDs" if arm == "baseline"
                    else "all fields except invocation-bound IDs and statement offers" if arm == "candidate"
                    else "same original excerpts and other fields except offer encoding and selection instructions"
                )
    harbor = results["cases"]["harbor"]
    require(harbor["baseline"]["offer_count"] == 18 and
            harbor["baseline"]["selectable_facets"] == ["initial_public_scope"],
            "Archived offer set differs")
    require(all(len(pair["baseline"]["selectable_facets"]) < len(pair["candidate"]["selectable_facets"])
                for pair in results["cases"].values()), "Expected pressure in every case")
    return results
