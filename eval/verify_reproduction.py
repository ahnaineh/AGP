"""Compare published evaluation rows with the rebuilt reports."""

import argparse
import json
import sys
from pathlib import Path
from reprlib import repr as short_repr


def read_report(path):
    return json.loads(path.read_text(encoding="utf-8"))


def questions_by_id(path, report):
    questions = {}
    for row in report["questions"]:
        question_id = row["id"]
        if question_id in questions:
            raise ValueError(f"{path}: duplicate question ID {question_id!r}")
        questions[question_id] = row
    return questions


def fields(row):
    judgement = row["judgement"]
    return {
        "split": row["split"],
        "status": row["status"],
        "answer_status": row["answer_status"],
        "verdict": None if judgement is None else judgement["verdict"],
        "score": row["score"],
        "judge_error": row.get("judge_error"),
        "citations": row["citations"],
        "answer": row["answer"],
    }


def compare_reports(rebuilt_path, published_path, legacy_replay_count=None):
    rebuilt_report = read_report(rebuilt_path)
    if legacy_replay_count is not None:
        # The recorded compaction revision checked request hashes and exchange
        # counts. Its cassette format predates the strict result fingerprints.
        replay = rebuilt_report["replay"]
        if (replay["questions"], replay["diverged"]) != (legacy_replay_count, 0):
            raise ValueError(
                f"{rebuilt_path}: expected {legacy_replay_count} replayed questions "
                f"with zero divergences, got {short_repr(replay)}"
            )
    rebuilt = questions_by_id(rebuilt_path, rebuilt_report)
    published = questions_by_id(published_path, read_report(published_path))
    mismatches = []
    for question_id in sorted(rebuilt.keys() | published.keys()):
        if question_id not in rebuilt:
            mismatches.append(f"{question_id}: missing from rebuilt report")
        elif question_id not in published:
            mismatches.append(f"{question_id}: missing from published report")
        else:
            actual = fields(rebuilt[question_id])
            for field, expected in fields(published[question_id]).items():
                value = actual[field]
                if json.dumps(value, sort_keys=True) != json.dumps(expected, sort_keys=True):
                    mismatches.append(
                        f"{question_id} {field}: published {short_repr(expected)}, "
                        f"rebuilt {short_repr(value)}"
                    )
    if mismatches:
        details = "\n".join(mismatches[:10])
        raise ValueError(
            f"{published_path} vs {rebuilt_path}: {len(mismatches)} mismatches\n{details}"
        )


def check_compaction(published, rebuilt):
    # eval/results/2026-12-02-compaction/README.md records 37 dev questions
    # in each run and a single zero (d025). The exact d017 scores come from
    # dev-1.json, dev-2.json and dev-3.json in that same directory.
    scores = (1.0, 0.5, 1.0)
    zero_scores = []
    for run, expected in enumerate(scores, start=1):
        path = published / f"dev-{run}.json"
        rows = questions_by_id(path, read_report(path))
        if len(rows) != 37 or any(row["split"] != "dev" for row in rows.values()):
            raise ValueError(f"{path}: expected 37 dev questions")
        score = rows.get("d017", {}).get("score")
        if type(score) not in (int, float) or score != expected:
            raise ValueError(f"{path}: d017 score expected {expected}, got {score!r}")
        zero_scores.extend(row["id"] for row in rows.values() if row["score"] == 0)
        compare_reports(rebuilt / path.name, path, legacy_replay_count=37)
    if zero_scores != ["d025"]:
        raise ValueError(f"{published}: expected one zero score (d025), got {zero_scores}")
    print(", ".join(map(str, scores)))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_subparsers(dest="mode", required=True)
    compare = modes.add_parser("compare")
    compare.add_argument("rebuilt", type=Path)
    compare.add_argument("published", type=Path)
    compaction = modes.add_parser("compaction")
    compaction.add_argument("published", type=Path)
    compaction.add_argument("rebuilt", type=Path)
    args = parser.parse_args()
    try:
        if args.mode == "compare":
            compare_reports(args.rebuilt, args.published)
        else:
            check_compaction(args.published, args.rebuilt)
    except (KeyError, OSError, TypeError, ValueError) as error:
        sys.exit(str(error))


if __name__ == "__main__":
    main()
