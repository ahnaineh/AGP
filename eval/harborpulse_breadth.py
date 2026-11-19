#!/usr/bin/env python3
"""Export a corpus-free per-case comparison from private, scored desktop replays."""

import argparse
import csv
import json
from pathlib import Path
import re


def locator_fields(row):
    scores = [row["locator_at"][key] for key in ("1", "3", "5")]
    scores.append(row["locator_at_5_plus_expansion"])
    if scores[0] is None:
        return ("", "", "")
    return (
        "".join("Y" if score["all_meeting_speakers"] else "N" for score in scores),
        "".join("Y" if score["all_meetings"] else "N" for score in scores),
        f'{scores[-1]["meeting_speaker_recall"]:.3f}',
    )


def compare(baseline, candidate, unprimed):
    reports = (baseline, candidate, unprimed)
    for field in ("transcript_sha256", "key_sha256", "packet_sha256", "source_count",
                  "source_sequence", "case_count", "mock_requests"):
        if len({report[field] for report in reports}) != 1:
            raise ValueError(f"Replay mismatch in {field}")
    for report in reports:
        if (report["schema"] != "harborpulse-desktop-report-v2"
                or report["desktop_completed"] != report["case_count"]
                or report["live_provider_requests"] != 0):
            raise ValueError("Expected complete offline staged reports")
    if (baseline["priming_disabled"] or candidate["priming_disabled"]
            or not unprimed["priming_disabled"]):
        raise ValueError("Replay priming mode mismatch")
    if candidate["cases"] != unprimed["cases"]:
        raise ValueError("Priming affected this packet. Inspect the private control before publishing.")

    probe = {"exact": 0, "absent": 0}
    for before, after in zip(baseline["cases"], candidate["cases"], strict=True):
        if (before["id"], before["query"]) != (after["id"], after["query"]):
            raise ValueError("Case order or query changed")
        if (before["requests"] != after["requests"] or before["initial_search_observed"]
                or after["initial_search_observed"]):
            raise ValueError("Scripted evidence budgets differ")
        if "identifier" in before:
            x, y = before["identifier"], after["identifier"]
            if x["literal_expected"] != y["literal_expected"]:
                raise ValueError("Probe expectation changed")
            kind = "exact" if x["literal_expected"] else "absent"
            probe[kind] += 1
            yield (
                f'{kind}-{probe[kind]:02d}', "identifier",
                *("" for _ in range(6)),
                release(before), release(after),
                range_stages(x), range_stages(y),
            )
        else:
            case = before["id"]
            category = before["category"]
            if (not re.fullmatch(r"Q\d{3}:(original|typo)", case)
                    or not re.fullmatch(r"[a-z][a-z-]{0,25}", category)
                    or category != after["category"]):
                raise ValueError("Unexpected question label or category")
            yield (
                case, category, *locator_fields(before), *locator_fields(after),
                release(before), release(after), "", "",
            )


def release(row):
    if row["temporal_fallback"]:
        return "fallback_" + row["temporal_fallback"]
    if row["reopened_exact_first_hit"]:
        return "exact_span"
    if row["reopened_source_citations"]:
        return "source_revision"
    return "empty"


def range_stages(probe):
    return "+".join(probe["visible_literal_stages"]) or "none"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("baseline", type=Path)
    parser.add_argument("candidate", type=Path)
    parser.add_argument("unprimed", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    reports = [json.loads(path.read_bytes()) for path in (
        args.baseline, args.candidate, args.unprimed,
    )]
    rows = list(compare(*reports))
    with args.output.open("x", newline="", encoding="utf-8") as file:
        writer = csv.writer(file, lineterminator="\n")
        writer.writerow([
            "case", "category", "baseline_complete_speakers_135E", "baseline_complete_meetings_135E",
            "baseline_expanded_speaker_recall", "current_complete_speakers_135E",
            "current_complete_meetings_135E", "current_expanded_speaker_recall",
            "baseline_release", "current_release", "baseline_visible_identifier",
            "current_visible_identifier",
        ])
        writer.writerows(rows)


if __name__ == "__main__":
    main()
