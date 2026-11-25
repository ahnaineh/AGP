"""Corpus conversion and scoring controls; no audio model calls."""
import unittest

from icsi_reference import alignment, prepare_reference, score_raw_words


def mrt(body, identity='fixture'):
    return f'<Meeting Session="{identity}"><Transcript>{body}</Transcript></Meeting>'


def segment(start, end, text, attributes='Participant="a"'):
    return f'<Segment StartTime="{start}" EndTime="{end}" {attributes}>{text}</Segment>'


def raw(start, end, word):
    return dict(start=start, end=end, word=word)


def hypothesis(words, text='speech'):
    return [dict(words=words, text=text)]


class ICSIReferenceTests(unittest.TestCase):
    def test_comments_and_events_are_not_spoken_reference_words(self):
        xml = mrt(segment(0, 1, 'hello<Comment Description="not spoken">annotation</Comment> '
                          '<VocalSound Description="laugh"/><Pause/>world<NonVocalSound/>'))
        ref = prepare_reference(xml, 'fixture', 2)
        self.assertEqual(ref['utterances'][0]['text'], 'hello world')

    def test_nested_spoken_markup_and_tails_survive(self):
        xml = mrt(segment(0, 1, 'say <Emphasis>do <Pronounce>not</Pronounce></Emphasis> '
                          '<Uncertain>send</Uncertain> <Foreign Language="es">hola</Foreign> now'))
        ref = prepare_reference(xml, 'fixture', 2)
        self.assertEqual(ref['utterances'][0]['text'], 'say do not send hola now')
        self.assertEqual(ref['statistics']['uncertain_spans'], 1)

    def test_unknown_speech_excludes_the_entire_overlap_component(self):
        xml = mrt(segment(1, 3, 'known words') + segment(2, 2.5, '<Uncertain>@@</Uncertain>', 'Participant="b"')
                  + segment(3, 4, 'safe'))
        ref = prepare_reference(xml, 'fixture', 5)
        self.assertEqual(ref['excluded_regions'], [[1, 3]])
        self.assertEqual([r['text'] for r in ref['utterances']], ['safe'])

    def test_transitive_overlap_with_unknown_speech_is_also_excluded(self):
        xml = mrt(segment(0, 2, 'first')+segment(1, 4, 'middle')+
                  segment(3, 5, '<Uncertain>@@</Uncertain>'))
        ref = prepare_reference(xml, 'fixture', 6)
        self.assertEqual(ref['excluded_regions'], [[0, 5]])
        self.assertEqual(ref['statistics']['retained_reference_words'], 0)

    def test_explicit_pre_meeting_mask_does_not_cut_an_utterance(self):
        xml = mrt(segment(97, 99, 'crosses boundary') + segment(99, 100, 'keep'))
        ref = prepare_reference(xml, 'fixture', 101, [[0, 98]])
        self.assertEqual(ref['excluded_regions'], [[0, 99]])
        self.assertEqual(ref['utterances'][0]['text'], 'keep')

    def test_read_digit_task_and_overlapping_reference_are_excluded(self):
        xml = mrt(segment(0, 1, 'meeting') + segment(2, 4, 'one two', 'Participant="a" DigitTask="true"')
                  + segment(3, 5, 'nearby', 'Participant="b"'))
        ref = prepare_reference(xml, 'fixture', 6)
        self.assertEqual(ref['excluded_regions'], [[2, 5]])
        self.assertEqual(ref['statistics']['retained_reference_words'], 1)

    def test_annotation_rounding_is_preserved_with_a_half_millisecond_limit(self):
        ref = prepare_reference(mrt(segment(0, 1, 'end')), 'fixture', .9997)
        self.assertEqual(ref['utterances'][0]['end'], 1)
        with self.assertRaises(ValueError):
            prepare_reference(mrt(segment(0, 1.001, 'past end')), 'fixture', 1)

    def test_wrong_meeting_or_absent_lexical_reference_is_rejected(self):
        for xml in [mrt(segment(0, 1, 'word'), 'different'), mrt(segment(0, 1, '<Pause/>'))]:
            with self.subTest(xml=xml), self.assertRaises(ValueError):
                prepare_reference(xml, 'fixture', 2)

    def test_invalid_reference_intervals_are_not_clamped(self):
        for start, end in [(-1, 1), (1, 1), (2, 1), ('nan', 1), (0, 'inf')]:
            with self.subTest(start=start, end=end), self.assertRaises(ValueError):
                prepare_reference(mrt(segment(start, end, 'word')), 'fixture', 3)

    def test_unsupported_annotation_markup_fails_instead_of_losing_text(self):
        with self.assertRaises(ValueError):
            prepare_reference(mrt(segment(0, 1, '<NewTag>word</NewTag>')), 'fixture', 2)

    def test_missing_speaker_excludes_ambiguous_reference(self):
        ref = prepare_reference(mrt(segment(0, 1, 'unknown', '') + segment(2, 3, 'known')), 'fixture', 4)
        self.assertEqual([r['text'] for r in ref['utterances']], ['known'])

    def test_alignment_reports_insertions_deletions_and_substitutions(self):
        inserted = alignment(['one', 'two'], ['one', 'extra', 'two'])
        self.assertEqual((inserted['insertions'], inserted['errors'], inserted['wer']), (1, 1, .5))
        changed = alignment(['one', 'two', 'three'], ['one', 'four'])
        self.assertEqual((changed['deletions'], changed['substitutions'], changed['errors']), (1, 1, 2))

    def test_empty_gold_has_no_fake_zero_wer(self):
        result = alignment([], ['invented', 'speech'])
        self.assertIsNone(result['wer'])
        self.assertEqual(result['inserted_words_on_empty_reference'], 2)

    def test_long_meeting_alignment_has_no_short_clip_matrix_cap(self):
        reference = [f'word{i}' for i in range(4000)]
        result = alignment(reference, reference+['extra'])
        self.assertEqual((result['errors'], result['reference_words']), (1, 4000))

    def test_mask_filters_both_reference_and_hypothesis_without_dropping_silence_insertions(self):
        ref = prepare_reference(mrt(segment(0, 1, 'before')+segment(2, 3, 'keep')), 'fixture', 5, [[0, 1]])
        result = score_raw_words(ref, hypothesis([raw(.2, .4, 'excluded'), raw(2, 2.5, 'keep'), raw(4, 4.5, 'invented')]))
        self.assertEqual(result['raw_ordered_transcript_diagnostic']['insertions'], 1)
        self.assertEqual(result['isolated_utterance_diagnostic']['errors'], 0)

    def test_zero_duration_points_are_diagnostic_and_do_not_invent_intervals(self):
        ref = prepare_reference(mrt(segment(0, 1, 'word')), 'fixture', 2)
        words = [raw(.5, .5, 'word')]
        result = score_raw_words(ref, hypothesis(words))
        self.assertEqual(result['zero_duration_alignment_points'], 1)
        self.assertEqual(words[0]['start'], words[0]['end'])
        self.assertEqual(result['raw_ordered_transcript_diagnostic']['errors'], 0)

    def test_invalid_hypothesis_bounds_cannot_be_dropped_to_improve_a_score(self):
        ref = prepare_reference(mrt(segment(0, 1, 'word')), 'fixture', 2)
        for bad in [raw(1, 3, 'word'), raw(float('nan'), 1, 'word'), raw(True, 1, 'word')]:
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                score_raw_words(ref, hypothesis([bad]))

    def test_unlocated_hypothesis_text_does_not_receive_a_score(self):
        ref = prepare_reference(mrt(segment(0, 1, 'word')), 'fixture', 2)
        with self.assertRaises(ValueError):
            score_raw_words(ref, hypothesis([], 'word'))

    def test_overlapping_utterances_do_not_claim_isolated_coverage(self):
        xml = mrt(segment(0, 2, 'first', 'Participant="a"')+segment(1, 3, 'second', 'Participant="b"')
                  +segment(4, 5, 'isolated'))
        ref = prepare_reference(xml, 'fixture', 6)
        self.assertEqual([r['text'] for r in ref['isolated_utterances']], ['isolated'])
        self.assertEqual(ref['statistics']['reference_speakers'], 2)


if __name__ == '__main__':
    unittest.main()
