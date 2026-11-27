"""Prepare ICSI MRT references without confusing annotations with spoken words.

These are pilot scoring conventions, not the official ICSI/SCTK recipe.
Annotation times are utterance bounds, not human-verified word boundaries.
"""
import math
import xml.etree.ElementTree as ET

from check_local_asr import tokens


TEXT_TAGS = {'Segment', 'Emphasis', 'Pronounce', 'Uncertain', 'Foreign'}
EVENT_TAGS = {'Comment', 'VocalSound', 'NonVocalSound', 'Pause'}


def spoken_text(element):
    if element.tag in EVENT_TAGS:
        return ''
    if element.tag not in TEXT_TAGS:
        raise ValueError(f'Unsupported MRT text tag: {element.tag}')
    parts = [element.text or '']
    for child in element:
        parts.append(spoken_text(child))
        parts.append(child.tail or '')
    return ''.join(parts)


def merge_regions(regions):
    merged = []
    for start, end in sorted(regions):
        if not math.isfinite(start) or not math.isfinite(end) or start < 0 or end <= start:
            raise ValueError('Invalid evaluation region')
        if merged and start <= merged[-1][1]:
            merged[-1][1] = max(end, merged[-1][1])
        else:
            merged.append([start, end])
    return merged


def intersects(start, end, regions):
    return any(start < right and end > left for left, right in regions)


def contains(point, regions):
    return any(left <= point < right for left, right in regions)


def prepare_reference(xml, meeting, duration, extra_exclusions=()):
    root = ET.fromstring(xml)
    if root.tag != 'Meeting' or root.get('Session') != meeting:
        raise ValueError('MRT meeting identity mismatch')
    if not math.isfinite(duration) or duration <= 0:
        raise ValueError('Invalid source duration')
    utterances, candidates, uncertain = [], [], 0
    for index, segment in enumerate(root.findall('./Transcript/Segment')):
        start, end = float(segment.attrib['StartTime']), float(segment.attrib['EndTime'])
        # MRT times have three decimals. Preserve them; allow only half a
        # millisecond of annotation rounding beyond the exact decoded duration.
        if not (math.isfinite(start) and math.isfinite(end) and 0 <= start < end <= duration + .0005):
            raise ValueError('MRT interval is outside the decoded source')
        text = ' '.join(tokens(spoken_text(segment)))
        uncertain += len(segment.findall('.//Uncertain'))
        unknown = any('@@' in ''.join(node.itertext()) for node in segment.findall('.//Uncertain'))
        premeeting = any('pre-meeting utterance' in node.get('Description', '').lower()
                         for node in segment.findall('.//VocalSound'))
        digit_task = segment.get('DigitTask') == 'true'
        speaker = segment.get('Participant')
        unsafe = unknown or premeeting or digit_task or bool(text and not speaker)
        row = dict(start=start, end=end, speaker=speaker, text=text, source_index=index,
                   unsafe=unsafe)
        if text:
            utterances.append(row)
        if text or unsafe:
            candidates.append(row)
    if not utterances:
        raise ValueError('MRT contains no lexical reference')
    # Treat overlapping utterances as one connected component. If a component
    # contains untranscribed speech, exclude it as a whole rather than pretending
    # a fraction of an utterance has word-level reference timing.
    components = []
    for row in sorted(candidates, key=lambda x: (x['start'], x['source_index'])):
        if components and row['start'] < components[-1]['end']:
            component = components[-1]
            component['end'] = max(component['end'], row['end'])
            component['rows'].append(row)
        else:
            components.append(dict(start=row['start'], end=row['end'], rows=[row]))
    excluded = list(extra_exclusions)
    eligible, isolated = [], []
    for component in components:
        if (any(row['unsafe'] for row in component['rows'])
                or intersects(component['start'], component['end'], extra_exclusions)):
            excluded.append([component['start'], component['end']])
            continue
        lexical = [row for row in component['rows'] if row['text']]
        eligible.extend(lexical)
        if len(lexical) == 1:
            isolated.append(lexical[0])
    excluded = merge_regions(excluded)
    eligible.sort(key=lambda x: (x['start'], x['source_index']))
    isolated.sort(key=lambda x: (x['start'], x['source_index']))
    return dict(meeting=meeting, duration_seconds=duration,
                normalization='speech-v1: NFC, lowercase, Unicode letter/mark/number tokens; punctuation and underscores separate tokens',
                reference_kind='ICSI human MRT transcription; utterance-level bounds',
                annotation_rounding_tolerance_seconds=.0005,
                exclusion_policy='whole overlap components with unknown speech, read digits or explicit pre-meeting exclusions',
                excluded_regions=excluded, utterances=eligible, isolated_utterances=isolated,
                statistics=dict(source_lexical_utterances=len(utterances),
                                retained_utterances=len(eligible), isolated_utterances=len(isolated),
                                retained_reference_words=sum(len(r['text'].split()) for r in eligible),
                                isolated_reference_words=sum(len(r['text'].split()) for r in isolated),
                                reference_speakers=len({r['speaker'] for r in eligible}),
                                uncertain_spans=uncertain,
                                excluded_seconds=sum(min(duration, b)-a for a,b in excluded)))


def alignment(reference, hypothesis):
    from rapidfuzz.distance import Levenshtein
    edits = Levenshtein.editops(reference, hypothesis)
    counts = {name: 0 for name in ('insert', 'delete', 'replace')}
    for edit in edits:
        counts[edit.tag] += 1
    return dict(reference_words=len(reference), hypothesis_words=len(hypothesis),
                errors=len(edits), insertions=counts['insert'], deletions=counts['delete'],
                substitutions=counts['replace'], wer=len(edits)/len(reference) if reference else None,
                inserted_words_on_empty_reference=len(hypothesis) if not reference else None)


def score_raw_words(reference, segments):
    words, zero_points = [], 0
    duration = reference['duration_seconds']
    for segment in segments:
        timed = segment.get('words') or []
        if not timed and tokens(segment.get('text', '')):
            raise ValueError('Cannot time-filter untimed hypothesis speech')
        for word in timed:
            start, end = word['start'], word['end']
            if (not isinstance(start, (int, float)) or isinstance(start, bool)
                    or not isinstance(end, (int, float)) or isinstance(end, bool)
                    or not math.isfinite(start) or not math.isfinite(end)
                    or not 0 <= start <= end <= duration):
                raise ValueError('Cannot time-filter invalid hypothesis bounds')
            point = (start+end)/2
            zero_points += start == end
            if not contains(point, reference['excluded_regions']):
                words.append((point, tokens(word['word'])))
    expected = [w for row in reference['utterances'] for w in row['text'].split()]
    actual = [w for _, text in words for w in text]
    isolated_regions = [[r['start'], r['end']] for r in reference['isolated_utterances']]
    isolated_expected = [w for row in reference['isolated_utterances'] for w in row['text'].split()]
    isolated_actual = [w for point, text in words if contains(point, isolated_regions) for w in text]
    return dict(raw_ordered_transcript_diagnostic=alignment(expected, actual),
                isolated_utterance_diagnostic=alignment(isolated_expected, isolated_actual),
                zero_duration_alignment_points=zero_points,
                warning='Diagnostic custom-normalized SISO scores; overlapping utterance order and model word timing affect results. Not an official ICSI/DER/cpWER score.')
