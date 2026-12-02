# ami-es2008

A reporting-only answer benchmark built from real recorded meetings, authored by
Aseel Mousa. Four consecutive AMI scenario meetings (ES2008a–d) in which the
same four people design a TV remote control: kickoff, functional design,
conceptual design and detailed design.

## Reporting-only use

All 22 questions are in the `test` split and are **reporting-only**. Do not
tune prompts, retrieval, or chunking on these questions or their failures.
Inspect failures only to find label errors, and record every label correction
with its reason in [review/label_review.md](review/label_review.md).

## Source and licence

Transcripts come from the AMI Meeting Corpus manual annotations v1.6.2
(`ami_public_manual_1.6.2.zip`, https://groups.inf.ed.ac.uk/ami/download),
released under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
Credit: Carletta et al., *The AMI Meeting Corpus*, 2005; AMI Consortium. The
transcripts here are a format conversion: each speaker's word-level annotation
is grouped into its transcriber segments, segments are sorted by start time,
and speakers are labelled by role (Project Manager, Industrial Designer,
Interface Designer, Marketing Expert). `started_at` is each meeting's recorded
date and start time (4 February 2005). No words were edited.

| Meeting | Topic | Turns | Words |
| --- | --- | ---: | ---: |
| ES2008a | Kickoff | 168 | ~3,000 |
| ES2008b | Functional design | 439 | ~7,300 |
| ES2008c | Conceptual design | 396 | ~7,200 |
| ES2008d | Detailed design | 757 | ~10,100 |

## Questions

Questions use the shared category vocabulary from
[eval/benchmarks/larkspur/SPEC.md](../larkspur/SPEC.md). None of the questions
include `meeting_ids` hints, so the system must locate the right meeting
itself. Every evidence phrase appears verbatim in the transcripts, which
`Benchmark.load` enforces. See [review/label_review.md](review/label_review.md)
for source-review corrections.

| Category | Count | What it tests |
| --- | ---: | --- |
| `paraphrase_fact` | 14 | Single-decision facts, numbers, and rationales |
| `latest_state` | 4 | Decisions that changed between meetings (lost-remote finder, case material, case shape, corporate slogan vs logo) |
| `attribution` | 1 | Speaker attribution |
| `needle` | 1 | A passing remark stated once |
| `abstain_absent` | 2 | The meetings do not contain the answer |

## Run

From the repository root:

```sh
# Offline benchmark lint:
cd packages/agp_memory
dart run tool/lint_benchmark.dart ../../eval/benchmarks/ami-es2008

# Retrieval only (offline, no key): BM25 recall@k for each question's evidence.
dart run agp_memory eval-retrieval --benchmark ../../eval/benchmarks/ami-es2008 --split test --k 10
cd ../..

# Answers (needs OPENROUTER_API_KEY; always set a spend cap).
dart run packages/agp_agent/tool/eval_answers.dart --benchmark eval/benchmarks/ami-es2008 \
  --split test --spend-cap 1 --output eval/results/RUN/ami-agent-1.json
```

## Retrieval baseline

Offline BM25 keyword search (`bm25-chunks`, k = 10) on the 20 answerable
questions (no `meeting_ids` hints; run locally against `main` commit `019bb05`
with sentence-aware chunking):

| Slice | Questions | Recall@1 | Recall@3 | Recall@5 | Recall@10 | MRR |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Overall (answerable) | 20 | 0.20 (4/20) | 0.50 (10/20) | 0.55 (11/20) | 0.55 (11/20) | 0.34 |
| `paraphrase_fact` | 14 | 0.21 (3/14) | 0.50 (7/14) | 0.57 (8/14) | 0.57 (8/14) | 0.35 |
| `latest_state` | 4 | 0.00 (0/4) | 0.25 (1/4) | 0.25 (1/4) | 0.25 (1/4) | 0.08 |
| `attribution` | 1 | 1.00 (1/1) | 1.00 (1/1) | 1.00 (1/1) | 1.00 (1/1) | 1.00 |
| `needle` | 1 | 0.00 (0/1) | 1.00 (1/1) | 1.00 (1/1) | 1.00 (1/1) | 0.50 |

For comparison, the synthetic Qamar Pilot test split reaches 0.91 recall@5.
Without meeting hints, a single BM25 pass misses 9 of 20 answerable questions
in the top 10, especially `latest_state` questions where decisions changed
across meetings. An earlier CI run before removing `meeting_ids` hints and
updating chunking scored 0.65 recall@10 and is superseded by the table above.

## Limits

- One meeting series, four speakers, English, headset recordings.
- The meetings are role-play: participants follow a design scenario.
- Speakers are labelled by role; the participants' own names are used in the speech.
- 22 questions is a small sample; report counts alongside percentages.
