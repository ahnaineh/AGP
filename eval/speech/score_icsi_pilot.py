"""Score completed ICSI pilot decodes and replay the current admission guard.

Raw transcription diagnostics are kept separate from publishable output. This
does not run neural models or measure Community-1, Flutter, capture or retrieval.
"""
import argparse
import hashlib
import importlib.util
import json
from pathlib import Path
from types import SimpleNamespace

from check_local_asr import tokens
from icsi_reference import score_raw_words
from prepare_icsi_pilot import sha256


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--data-dir', type=Path, required=True)
    parser.add_argument('--runs-dir', type=Path, required=True)
    parser.add_argument('--model-provision', type=Path, required=True)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    if args.output.exists():
        raise ValueError('Use a fresh report path')
    manifest_path = Path(__file__).with_name('icsi_pilot.json')
    manifest = json.loads(manifest_path.read_text(encoding='utf-8'))
    prepared = json.loads((args.data_dir/'preparation.json').read_text(encoding='utf-8'))
    if prepared['manifest_sha256'] != sha256(manifest_path):
        raise ValueError('Reference preparation uses a different pilot manifest')
    source = Path(__file__).resolve().parents[2]/'apps/agp/assets/transcribe_local.py'
    spec = importlib.util.spec_from_file_location('current_local_runner', source)
    runner = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(runner)
    report = dict(scope='Three fixed complete public ICSI audio inputs; ASR and admission replay only',
                  corpus=manifest['scope'], audio_condition='official mono headset interaction mix',
                  license=manifest['license'], attribution=manifest['attribution'],
                  source=manifest['source'], manifest_sha256=sha256(manifest_path),
                  model=json.loads(args.model_provision.read_text(encoding='utf-8')),
                  candidate_guard_sha256=hashlib.sha256(source.read_bytes()).hexdigest(),
                  candidate_replay_neural_calls=0, speaker_accuracy=None,
                  flutter_pipeline_tested=False, linux_model_validation_tested=False,
                  metrics_note='Custom speech-v1 normalized diagnostic SISO WER, with explicit reference masks and a separate isolated-utterance subset; not official ICSI/DER/cpWER scores',
                  cases=[])
    for meeting in manifest['meetings']:
        identity = meeting['id']
        run_path = args.runs_dir/identity/'run.json'
        row = dict(id=identity, audio_sha256=meeting['sha256'])
        report['cases'].append(row)
        if not run_path.exists():
            row['status'] = 'not-run'
            continue
        run = json.loads(run_path.read_text(encoding='utf-8'))
        row.update(run=run)
        if run['status'] != 'decoder-complete':
            row['status'] = 'incomplete-no-score'
            continue
        reference = json.loads((args.data_dir/'references'/f'{identity}.json').read_text(encoding='utf-8'))
        if abs(reference['duration_seconds'] - run['duration_seconds']) > 1e-9:
            raise ValueError('Input and reference durations differ')
        row.update(status='decoder-complete', reference=reference['statistics'],
                   source_mrt_sha256=reference['source_mrt_sha256'],
                   excluded_regions=reference['excluded_regions'])
        segments = [json.loads(line) for line in
                    (args.runs_dir/identity/'raw-segments.jsonl').read_text(encoding='utf-8').splitlines()]
        row['raw_segments_sha256'] = sha256(args.runs_dir/identity/'raw-segments.jsonl')
        if len(segments) != run['decoded_segments']:
            raise ValueError('Incomplete raw decoder artifact')
        restored = [SimpleNamespace(**{**s, 'words': [SimpleNamespace(**w) for w in s['words'] or []]})
                    for s in segments]
        try:
            units = runner.collect_words(restored, [], run['duration_seconds'])
            expected = tokens(' '.join(w['word'] for s in segments for w in s['words'] or []))
            actual = tokens(' '.join(u['text'] for u in units))
            if expected != actual:
                raise AssertionError('Admission replay changed decoder text')
            row['candidate_admission'] = dict(status='accepted', timed_units=len(units),
                                              coarse_segment_units=sum(u['timing']=='segment' for u in units),
                                              all_decoder_lexical_tokens_preserved=True)
        except runner.InvalidSpeechResult as error:
            row['candidate_admission'] = dict(status='rejected', diagnostic=str(error))
        try:
            row['raw_diagnostics'] = score_raw_words(reference, segments)
        except ValueError as error:
            row['raw_diagnostics'] = dict(status='unscorable', reason=str(error))
    report['completed_cases'] = sum(r['status']=='decoder-complete' for r in report['cases'])
    report['candidate_accepted_cases'] = sum(r.get('candidate_admission',{}).get('status')=='accepted' for r in report['cases'])
    report['status'] = 'complete' if report['completed_cases'] == len(manifest['meetings']) else 'incomplete'
    args.output.parent.mkdir(parents=True, exist_ok=True)
    runner.write_result(args.output, report)
    print(json.dumps(dict(completed=report['completed_cases'], candidate_accepted=report['candidate_accepted_cases']), indent=2))
    return 0 if report['status'] == 'complete' and report['candidate_accepted_cases'] == len(manifest['meetings']) else 1


if __name__ == '__main__':
    raise SystemExit(main())
