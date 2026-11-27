"""Measure the local ASR admission/timing contract, separately from diarization.

Requires an already installed Faster Whisper runtime and local multilingual
CTranslate2 weights. No model downloads or reference prompts are performed.
Reports omit transcript prose. Optional private words are written only locally.
"""
import argparse
import hashlib
import importlib.metadata
import importlib.util
import json
from pathlib import Path
import re
import time
import traceback
import unicodedata


def tokens(text):
    text = re.sub('[\u0640\u064b-\u0652\u0670]', '', unicodedata.normalize('NFC', text).lower())
    words, current = [], []
    for character in text:
        if unicodedata.category(character)[0] in 'LMN':
            current.append(character)
        elif current:
            words.append(''.join(current)); current = []
    return words + ([''.join(current)] if current else [])


def distance(reference, actual):
    if len(reference) * len(actual) > 8_000_000:
        raise ValueError('Split long references for scoring')
    previous = list(range(len(actual) + 1))
    for i, expected in enumerate(reference, 1):
        current = [i]
        for j, found in enumerate(actual, 1):
            current.append(min(previous[j] + 1, current[-1] + 1,
                               previous[j - 1] + (expected != found)))
        previous = current
    return previous[-1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--model', type=Path, required=True)
    parser.add_argument('--manifest', type=Path, required=True)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--private-words-directory', type=Path)
    args = parser.parse_args()
    if args.output.exists():
        raise ValueError('Use a new report path')
    if not args.model.is_absolute() or not args.model.is_dir():
        raise ValueError('Select an existing absolute local model directory')
    manifest = json.loads(args.manifest.read_text(encoding='utf-8'))
    cases = manifest['cases']
    if not cases or len({c['id'] for c in cases}) != len(cases):
        raise ValueError('Unique cases are required')
    for case in cases:
        if case['language'] not in ('auto', 'en', 'ar'):
            raise ValueError('Invalid language')
        if 'reference' in case and case.get('reference_kind') not in ('synthetic-script', 'human-reviewed'):
            raise ValueError('Automatic transcript text is not accepted as reference gold')
        if not re.fullmatch(r'[A-Za-z0-9_-]+', case['id']):
            raise ValueError('Use a non-personal, file-safe case ID')
    source = Path(__file__).resolve().parents[2] / 'apps/agp/assets/transcribe_local.py'
    runner_sha256 = hashlib.sha256(source.read_bytes()).hexdigest()
    spec = importlib.util.spec_from_file_location('agp_local', source)
    runner = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(runner)
    if args.private_words_directory:
        args.private_words_directory.mkdir(parents=True, exist_ok=False)
    model, rows = None, []
    for case in cases:
        started = time.perf_counter()
        row = {'id': case['id'], 'cohort': case['cohort'], 'model_called': False}
        try:
            pcm, _, duration = runner.read_pcm(case['wav'])
            digital_zero = not any(pcm)
            row.update(duration_seconds=duration, digital_zero=digital_zero)
            if digital_zero:
                words = []
            else:
                if model is None:
                    runner.check_decoder()
                    from faster_whisper import WhisperModel
                    model = WhisperModel(str(args.model), device='cpu', compute_type='int8',
                                         cpu_threads=4, local_files_only=True)
                    if not model.model.is_multilingual:
                        raise ValueError('Multilingual weights are required')
                row['model_called'] = True
                segments, _ = model.transcribe(case['wav'], word_timestamps=True, vad_filter=True,
                                               language=None if case['language'] == 'auto' else case['language'])
                words = runner.collect_words(segments, [], duration)
            row.update(status='accepted', timed_units=len(words),
                       lexical_word_count=len(tokens(' '.join(w['text'] for w in words))),
                       maximum_word_end=max((w['end'] for w in words), default=0))
            if 'reference' in case:
                reference = tokens(case['reference'])
                actual = tokens(' '.join(w['text'] for w in words))
                probe_expected = any(reference[i:i+2] == ['do', 'not'] for i in range(len(reference)-1))
                row.update(reference_kind=case['reference_kind'], reference_words=len(reference),
                           word_errors=distance(reference, actual),
                           english_do_not_probe_found=(any(actual[i:i+2] == ['do', 'not'] for i in range(len(actual)-1))
                                                       if probe_expected else None))
            if args.private_words_directory:
                runner.write_result(args.private_words_directory / (case['id'] + '.json'), words)
        except runner.InvalidSpeechResult as error:
            row.update(status='rejected-invalid-timing-or-unlocated-speech', diagnostic=str(error))
        except Exception as error:
            row.update(status='failed', error_type=type(error).__name__)
            if args.private_words_directory:
                (args.private_words_directory / (case['id'] + '.error.txt')).write_text(traceback.format_exc(), encoding='utf-8')
        row['wall_seconds'] = time.perf_counter() - started
        rows.append(row)
        report = {'scope': 'real ASR plus local admission contract; diarization and full Flutter pipeline unmeasured',
                  'status': 'complete' if len(rows) == len(cases) else 'running',
                  'python_runner_sha256': runner_sha256,
                  'faster_whisper_version': importlib.metadata.version('faster-whisper'),
                  'compute_type': 'int8', 'cpu_threads': 4, 'vad_filter': True,
                  'word_timestamps': True, 'translation': False,
                  'reference_text_supplied_to_model': False,
                  'human_reviewed_real_recording_accuracy': None,
                  'speaker_accuracy': None, 'cases': rows}
        runner.write_result(args.output, report)
        print(json.dumps(row), flush=True)
    return 0 if all(row['status'] == 'accepted' for row in rows) else 1


if __name__ == '__main__':
    raise SystemExit(main())
