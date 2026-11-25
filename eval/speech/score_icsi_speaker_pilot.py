"""Audit anonymous labels over isolated human MRT utterance intervals.

This deliberately is not DER: MRT utterance bounds can include pauses, and the
application passages are coarser than speaker turns. No reference reaches a model.
"""
import argparse
import hashlib
import json
import math
from pathlib import Path
import re


def audit(reference, sources, start, end):
    def interval(a, b):
        return all(isinstance(x, (int, float)) and not isinstance(x, bool) and math.isfinite(x)
                   for x in (a, b)) and 0 <= a < b
    if not interval(start, end):
        raise ValueError('Invalid excerpt bounds')
    candidates = reference['isolated_utterances']
    if any(not interval(u['start'], u['end']) or not isinstance(u['speaker'], str)
           or not u['speaker'] for u in candidates):
        raise ValueError('Invalid reference interval')
    gold = [u for u in candidates
            if start <= u['start'] < u['end'] <= end]
    if not gold:
        raise ValueError('No complete isolated reference utterances in excerpt')
    gold.sort(key=lambda u: u['start'])
    if any(a['end'] > b['start'] for a, b in zip(gold, gold[1:])):
        raise ValueError('Reference intervals are not isolated')
    checked = []
    for row in sources:
        if not interval(row['start_ms'], row['end_ms']):
            raise ValueError('Invalid source interval')
        a, b = row['start_ms'] / 1000, row['end_ms'] / 1000
        if not interval(a, b) or not start <= a < b <= end:
            raise ValueError('Source interval is outside the excerpt')
        label = row.get('speaker')
        if label is not None and not isinstance(label, str):
            raise ValueError('Invalid speaker label')
        known = label if label and re.fullmatch(r'Speaker [1-9][0-9]*', label) else None
        reason = ('reported_overlap_seconds' if label == 'Overlapping speakers'
                  else 'unlabeled_or_unrecognized_seconds') if known is None else None
        checked.append((a, b, known, reason))
    weights, unknown, ambiguous = {}, 0.0, 0.0
    total = math.fsum(u['end'] - u['start'] for u in gold)
    unassigned_reasons = dict(no_archived_source_seconds=0.0,
                              unlabeled_or_unrecognized_seconds=0.0,
                              reported_overlap_seconds=0.0)
    for u in gold:
        a, b = u['start'], u['end']
        active = [(x, y, label, reason) for x, y, label, reason in checked if x < b and y > a]
        edges = sorted({a, b} | {max(a, x) for x, _, _, _ in active} | {min(b, y) for _, y, _, _ in active})
        for x, y in zip(edges, edges[1:]):
            covering = [(label, reason) for first, after, label, reason in active if first < y and after > x]
            labels = {label for label, _ in covering}
            if not labels or None in labels:
                unknown += y - x
                # Disjoint descriptive categories, not inferred acoustic causes.
                # An unlabeled source takes precedence over a reported overlap;
                # either takes precedence over a simultaneous known label.
                reasons = {reason for _, reason in covering}
                reason = ('no_archived_source_seconds' if not covering else
                          'unlabeled_or_unrecognized_seconds' if 'unlabeled_or_unrecognized_seconds' in reasons else
                          'reported_overlap_seconds')
                unassigned_reasons[reason] += y - x
            elif len(labels) > 1:
                ambiguous += y - x
            else:
                predicted = next(iter(labels))
                key = (u['speaker'], predicted)
                weights[key] = weights.get(key, 0.0) + (y - x)
    # Sum the same nonnegative weights for the denominator and mapped subset.
    # Subtracting absolute timestamps after adding an old weight loses precision
    # and can otherwise make a perfect mapping appear to exceed 100% agreement.
    attributed = math.fsum(weights.values())
    mapping, correct = {}, 0.0
    if weights:
        import numpy as np
        from scipy.optimize import linear_sum_assignment
        speakers = sorted({u['speaker'] for u in gold})
        labels = sorted({label for _, label in weights})
        matrix = np.array([[weights.get((speaker, label), 0.0) for label in labels] for speaker in speakers])
        rows, columns = linear_sum_assignment(matrix, maximize=True)
        correct = math.fsum(float(matrix[i, j]) for i, j in zip(rows, columns))
        mapping = {labels[j]: speakers[i] for i, j in zip(rows, columns) if matrix[i, j] > 0}
    return dict(scope='Isolated MRT utterance-interval label audit; not DER or identity recognition',
                reference_utterances=len(gold), reference_speakers=len({u['speaker'] for u in gold}),
                reference_seconds=total, singly_attributed_seconds=attributed,
                unknown_seconds=unknown, ambiguous_seconds=ambiguous,
                unassigned_reasons=unassigned_reasons,
                best_mapped_correct_seconds=correct,
                singly_attributed_coverage=attributed / total,
                agreement_on_singly_attributed_time=correct / attributed if attributed else None,
                agreement_including_unassigned_time=correct / total, optimal_label_mapping=mapping)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--reference', type=Path, required=True)
    parser.add_argument('--app-report', type=Path, required=True)
    parser.add_argument('--start', type=float, required=True)
    parser.add_argument('--end', type=float, required=True)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    app = json.loads(args.app_report.read_text())
    if app['status'] != 'passed':
        raise ValueError('The real-audio application test did not pass')
    result = audit(json.loads(args.reference.read_text()), app['sources'], args.start, args.end)
    result.update(reference_sha256=hashlib.sha256(args.reference.read_bytes()).hexdigest(),
                  app_report_sha256=hashlib.sha256(args.app_report.read_bytes()).hexdigest(),
                  excerpt_start_seconds=args.start, excerpt_end_seconds=args.end)
    args.output.write_text(json.dumps(result, indent=2)+'\n', encoding='utf-8', newline='\n')
    print(json.dumps(result))


if __name__ == '__main__':
    main()
