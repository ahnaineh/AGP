import importlib.util
import unittest

from score_icsi_speaker_pilot import audit


@unittest.skipUnless(importlib.util.find_spec('scipy'), 'Requires the local speaker/scorer runtime')
class SpeakerAuditTest(unittest.TestCase):
    reference = {'isolated_utterances': [
        dict(start=0, end=2, speaker='A'), dict(start=2, end=4, speaker='B')]}

    def row(self, start, end, label):
        return dict(start_ms=start*1000, end_ms=end*1000, speaker=label)

    def test_anonymous_label_permutation_does_not_reduce_agreement(self):
        result = audit(self.reference, [self.row(0, 2, 'Speaker 2'), self.row(2, 4, 'Speaker 1')], 0, 4)
        self.assertEqual(result['agreement_including_unassigned_time'], 1)
        self.assertEqual(result['optimal_label_mapping'], {'Speaker 2': 'A', 'Speaker 1': 'B'})

    def test_duplicate_spans_cannot_create_more_reference_time(self):
        result = audit(self.reference, [self.row(0, 4, 'Speaker 1')]*2, 0, 4)
        self.assertEqual(result['singly_attributed_seconds'], 4)
        self.assertEqual(result['agreement_including_unassigned_time'], 0.5)

    def test_fractional_absolute_times_cannot_exceed_perfect_agreement(self):
        gold = [dict(start=round(100+i*4.1, 3),
                     end=round(100+i*4.1+.173, 3), speaker=str(i % 3))
                for i in range(8)]
        sources = [dict(start_ms=round(u['start']*1000),
                        end_ms=round(u['end']*1000), speaker=f'Speaker {i % 3+1}')
                   for i, u in enumerate(gold)]
        result = audit({'isolated_utterances': gold}, sources, 100, 140)
        self.assertLessEqual(result['best_mapped_correct_seconds'],
                             result['singly_attributed_seconds'])
        self.assertEqual(result['agreement_on_singly_attributed_time'], 1)
        self.assertEqual(result['agreement_including_unassigned_time'], 1)

    def test_unknown_and_ambiguous_time_receive_no_correct_credit(self):
        result = audit(self.reference, [self.row(0, 1, None), self.row(1, 3, 'Speaker 1'),
                                       self.row(2, 4, 'Speaker 2')], 0, 4)
        self.assertEqual(result['unknown_seconds'], 1)
        self.assertEqual(result['ambiguous_seconds'], 1)
        self.assertEqual(result['singly_attributed_coverage'], 0.5)
        self.assertEqual(result['agreement_including_unassigned_time'], 0.5)

    def test_out_of_excerpt_source_is_rejected(self):
        with self.assertRaises(ValueError):
            audit(self.reference, [self.row(0, 5, 'Speaker 1')], 0, 4)

    def test_missing_unlabeled_and_reported_overlap_are_disjoint(self):
        result = audit(self.reference, [self.row(1, 2, None),
                                       self.row(2, 3, 'Overlapping speakers'),
                                       self.row(3, 4, 'Speaker 1')], 0, 4)
        self.assertEqual(result['unknown_seconds'], 3)
        self.assertEqual(result['unassigned_reasons'], {
            'no_archived_source_seconds': 1,
            'unlabeled_or_unrecognized_seconds': 1,
            'reported_overlap_seconds': 1})

    def test_unknown_source_masks_known_label_without_double_counting(self):
        result = audit(self.reference, [self.row(0, 4, 'Speaker 1'),
                                       self.row(0, 2, 'Overlapping speakers'),
                                       self.row(0, 1, None),
                                       self.row(0, 1, None)], 0, 4)
        self.assertEqual(result['unknown_seconds'], 2)
        self.assertEqual(result['singly_attributed_seconds'], 2)
        self.assertEqual(result['unassigned_reasons'], {
            'no_archived_source_seconds': 0,
            'unlabeled_or_unrecognized_seconds': 1,
            'reported_overlap_seconds': 1})


if __name__ == '__main__':
    unittest.main()
