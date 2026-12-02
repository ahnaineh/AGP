# Speech evaluation

For the complete recorded-meeting pilot with existing human references, see
[ICSI.md](ICSI.md). It uses three full audio files and separates ASR diagnostics
from the admission guard; the user does not need to fill a reference worksheet.

## Current desktop local runner

Desktop local transcription uses Faster Whisper and Community-1. The Dart CLI
measurements below cover the Whisper.cpp adapter in `packages/agp_transcription`,
which the desktop app no longer uses.

Run the current Python runner's deterministic controls from the repository root:

```sh
python -B eval/speech/test_local_runner.py -v
```

These tests need only Python's standard library. They do not run speech models.
For an optional ASR-only measurement, provision an isolated environment using
`eval/speech/requirements-local-asr.txt` and an already downloaded multilingual
CTranslate2 model, then run:

```sh
python -B eval/speech/check_local_asr.py \
  --model /absolute/local/model \
  --manifest /absolute/private/cases.json \
  --output /absolute/private/new-report.json
```

The manifest is an object with a `cases` list. Each case has a unique file-safe
`id`, `cohort`, absolute local `wav` path, and `language` (`auto`, `en` or `ar`).
Optional `reference` text requires `reference_kind` of `synthetic-script` or
`human-reviewed`. Automatic Zoom transcripts are drafts, not reference gold.
Reports contain counts and timing diagnostics, not transcript text. Optional
`--private-words-directory` writes words into a new local directory. Keep inputs
and word files private. This command measures ASR plus admission rules; it does
not invoke Community-1, the Flutter app, capture, or memory retrieval.

See the [local runner follow-up](results/local-runner-followup.md) for actual
Windows ASR measurements, unresolved failures and the remaining validation work.

Run from `eval/speech` against cached Dart dependencies.

```sh
dart pub get --offline
dart analyze --fatal-infos
dart test
dart run bin/run.dart --transport
```

## Offline evidence

The runner passes generated silent WAVs through the transcription adapter with injected Whisper JSON. Model inference runs recorded by this command are **zero**. The name substitution in Arabic is deliberate. The English and mixed fixture transcripts have deliberately shifted segment boundaries. Two additional controls compare empty gold against clean silence and injected hallucinated speech.

| Fixture | Word errors | Character errors | Expected terms found | Timestamp matches | Boundary MAE |
| --- | ---: | ---: | ---: | ---: | ---: |
| English | 0/6 | 0/28 | 2/2 | 1/1 | 15 ms |
| Arabic | 1/6 | 4/29 | 1/2 | 0/1 | — |
| Arabic–English | 0/5 | 0/27 | 2/2 | 1/1 | 15 ms |
| Clean silence | 0/0 | 0/0 | 0/0 | 0/0 | — |
| Hallucinated speech on silence | 2/0 | 8/0 | 0/0 | 0/0 | — |

For silence, WER and CER are undefined (`null`). `insertedWordsOnEmptyReference` explicitly reports 0 for clean silence and 2 for the injected hallucination. These controls validate scoring and transport behavior; they do not measure a trained model's hallucination rate.

The adapter suite also launches a substitute executable on Linux to check argument passing, missing-model handling, timeouts, and scratch cleanup. This verifies Dart dispatch and process behavior. Real Whisper inference, acoustic accuracy, and diarization quality remain unmeasured.

## Local model measurements

Use a manifest of labeled synthetic or permitted real spoken WAV files and an existing multilingual Whisper CLI and weights file. Keep English, Arabic and Arabic–English code-switching as distinct cohorts. Include more than one voice, named entities, and both dialectal and formal Arabic when evaluating Arabic coverage. Record speech origin and how reference boundaries were assigned. Synthetic voices characterize performance on that fixture distribution; report real speech separately and use human-reviewed reference text for accuracy claims. The [Windows development check](results/README.md) records actual adapter execution, its startup mitigation and unresolved timing/silence failures without claiming acoustic accuracy.

Each manifest entry has an `id`, `cohort` (`english`, `arabic`, `code-switch` or `silence`), requested `language` (`en`, `ar` or `auto`), `wav` path relative to the manifest or absolute, `reference` list, and `terms` list. Only the `silence` cohort accepts an empty reference, and its terms must also be empty. Other cohorts still require nonempty labeled speech. Reference segments have `text`, `startMs` and `endMs` in WAV-relative milliseconds. See [transport_cases.json](transport_cases.json) for reference formatting. Local inference sends only WAV bytes and the requested language to the configured CLI. Reference text and terms are used after transcription.

```sh
dart run bin/run.dart \
  --manifest /absolute/path/synthetic-speech.json \
  --executable /absolute/path/whisper-cli \
  --weights /absolute/path/multilingual-weights.bin \
  --model YOUR_MODEL_ID --revision YOUR_MODEL_REVISION
```

The local report includes the explicit model selection, executable and weights SHA-256 digests, manifest and WAV hashes, per-clip scores, and adapter wall time. Compare cohorts by summing errors and reference counts within each cohort. Preserve the split between forced language and automatic selection when comparing runs. Diarization accuracy needs separately labeled speaker spans and a diarization-capable adapter.

The `speech-v1` scorer lowercases text, tokenizes Unicode letters, marks and digits, and removes Arabic tatweel and common vowel marks. Base letters and spelling distinctions remain significant. WER uses word edit distance, and CER uses Unicode code-point edit distance without spaces. Term recall requires contiguous normalized words. Timestamp error averages the absolute start and end errors over in-order exact normalized segment matches. Compare it together with the match count since omitted or misrecognized spans have no measured boundary error.
