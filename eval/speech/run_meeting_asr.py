"""Decode a complete local meeting and record raw diagnostics separately from admission.

No reference text or speaker labels are sent to the speech model. This is ASR-only;
the application, physical capture and Community-1 are not invoked here.
"""
import argparse
from dataclasses import asdict
import hashlib
import importlib.metadata
import importlib.util
import json
import os
from pathlib import Path
import time


def main():
    for name, value in {'HF_HUB_OFFLINE': '1', 'TRANSFORMERS_OFFLINE': '1',
                        'HF_HUB_DISABLE_TELEMETRY': '1'}.items():
        os.environ[name] = value
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--wav', type=Path, required=True)
    parser.add_argument('--model', type=Path, required=True)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--language', choices=('auto', 'en', 'ar'), default='auto')
    parser.add_argument('--runner-source', type=Path,
                        help='Optional frozen local admission runner for a controlled baseline')
    args = parser.parse_args()
    if not args.wav.is_absolute() or not args.model.is_absolute():
        raise ValueError('Use absolute local WAV and model paths')
    args.output.mkdir(parents=True, exist_ok=False)
    runner_source = args.runner_source or Path(__file__).resolve().parents[2] / 'apps/agp/assets/transcribe_local.py'
    if not runner_source.is_absolute() or not runner_source.is_file():
        raise ValueError('The admission runner must be an existing absolute local file')
    spec = importlib.util.spec_from_file_location('agp_local', runner_source)
    runner = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(runner)
    pcm, _, duration = runner.read_pcm(args.wav)
    digital_zero = not any(pcm)
    del pcm
    report = dict(scope='ASR-only complete-input diagnostic; no diarization, Flutter, capture or memory',
                  status='initializing', duration_seconds=duration, digital_zero=digital_zero,
                  runner_sha256=hashlib.sha256(runner_source.read_bytes()).hexdigest(),
                  model_directory_name=args.model.name,
                  settings=dict(language=args.language, compute_type='int8', cpu_threads=4,
                                word_timestamps=True, vad_filter=True),
                  reference_supplied_to_model=False, speaker_accuracy=None,
                  versions={name: importlib.metadata.version(name)
                            for name in ('faster-whisper', 'ctranslate2', 'av', 'onnxruntime')})
    report_path = args.output / 'run.json'
    runner.write_result(report_path, report)
    started = time.perf_counter()
    segments = []
    try:
        if not digital_zero:
            runner.check_decoder()
            from faster_whisper import WhisperModel
            model = WhisperModel(str(args.model), device='cpu', compute_type='int8',
                                 cpu_threads=4, local_files_only=True)
            if not model.model.is_multilingual:
                raise ValueError('Multilingual weights required')
            generated, info = model.transcribe(str(args.wav), word_timestamps=True, vad_filter=True,
                                              language=None if args.language == 'auto' else args.language)
            report.update(status='decoding', detected_language=info.language)
            runner.write_result(report_path, report)
            last_progress = started
            with (args.output / 'raw-segments.jsonl').open('x', encoding='utf-8') as stream:
                for segment in generated:
                    segments.append(segment)
                    stream.write(json.dumps(asdict(segment), ensure_ascii=False, allow_nan=False) + '\n')
                    stream.flush()
                    now = time.perf_counter()
                    if now - last_progress >= 30:
                        report.update(decoded_segments=len(segments), latest_segment_end=segment.end,
                                      wall_seconds=now-started)
                        runner.write_result(report_path, report)
                        print(json.dumps({k: report[k] for k in ('status','decoded_segments','latest_segment_end','wall_seconds')}), flush=True)
                        last_progress = now
        report.update(status='decoder-complete', decoded_segments=len(segments),
                      raw_word_count=sum(len(s.words or []) for s in segments))
        try:
            words = runner.collect_words(segments, [], duration)
            runner.write_result(args.output / 'admitted-words.json', words)
            report.update(admission='accepted', admitted_units=len(words))
        except runner.InvalidSpeechResult as error:
            report.update(admission='rejected', admission_diagnostic=str(error), admitted_units=0)
        report['wall_seconds'] = time.perf_counter() - started
        runner.write_result(report_path, report)
        print(json.dumps(report), flush=True)
        return 0
    except Exception as error:
        report.update(status='failed', error_type=type(error).__name__,
                      decoded_segments=len(segments), wall_seconds=time.perf_counter()-started)
        runner.write_result(report_path, report)
        raise


if __name__ == '__main__':
    raise SystemExit(main())
