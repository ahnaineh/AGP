# ami-es2008

A fresh-case answer benchmark built from real recorded meetings, authored by
Aseel Mousa. Four consecutive AMI scenario meetings (ES2008a–d) in which the
same four people design a TV remote control: kickoff, functional design,
conceptual design and detailed design. 22 questions, all in the `test` split.
Nothing in this folder has been used in development.

## Source and licence

Transcripts come from the AMI Meeting Corpus manual annotations v1.6.2
(`ami_public_manual_1.6.2.zip`, https://groups.inf.ed.ac.uk/ami/download),
released under CC BY 4.0. Credit: Carletta et al., *The AMI Meeting Corpus*,
2005; AMI Consortium. The transcripts here are a format conversion: each
speaker's word-level annotation is grouped into its transcriber segments,
segments are sorted by start time, and speakers are labelled by role
(Project Manager, Industrial Designer, Interface Designer, Marketing Expert).
`started_at` is each meeting's recorded date and start time (4 February 2005).
No words were edited.

| Meeting | Topic | Turns | Words |
| --- | --- | ---: | ---: |
| ES2008a | Kickoff | 168 | ~3,000 |
| ES2008b | Functional design | 439 | ~7,300 |
| ES2008c | Conceptual design | 396 | ~7,200 |
| ES2008d | Detailed design | 757 | ~10,100 |

## Questions

Questions were written before any system was run on these meetings. Answers
were checked against the transcripts and the corpus's human-written meeting
summaries. Every evidence phrase was checked to appear verbatim.

| Category | Count | What it tests |
| --- | ---: | --- |
| fact | 9 | Numbers and details stated once |
| rationale | 3 | Why something was decided |
| decision_latest / correction | 3 | A decision that changed between meetings (lost-remote finder, case material, case shape) |
| decision / decision_history / cross_meeting | 3 | Decisions that build across meetings |
| paraphrase | 1 | A finding described in different words |
| who_said | 1 | Speaker attribution |
| rare_detail | 1 | A passing remark |
| abstain | 2 | The meetings do not contain the answer |

## Run

From the repository root:

```sh
# Retrieval only (offline, no key): BM25 recall@k for each question's evidence.
cd packages/agp_memory
dart run agp_memory eval-retrieval --benchmark ../../eval/benchmarks/ami-es2008 --split test --k 10
cd ../..

# Answers (needs OPENROUTER_API_KEY; always set a spend cap).
dart run packages/agp_agent/tool/eval_answers.dart --benchmark eval/benchmarks/ami-es2008 \
  --split test --spend-cap 1 --output eval/results/RUN/ami-agent-1.json
```

## Retrieval baseline

BM25 keyword search (`bm25-chunks`, k = 10) on the 20 answerable questions, run
in CI (Memory foundation run #426, commit `35d01fa`, chunking before #68):

| Recall@1 | Recall@3 | Recall@5 | Recall@10 | MRR |
| ---: | ---: | ---: | ---: | ---: |
| 0.30 (6/20) | 0.55 (11/20) | 0.60 (12/20) | 0.65 (13/20) | 0.43 |

For comparison, the synthetic Qamar Pilot test split reaches 0.91 recall@5.
On real meetings, one keyword search misses 7 of 20 questions in the top 10.
The misses are mostly decisions whose wording differs from the question:
a04 (TV only), a09 (lost-remote finder dropped), a10 (rubber case), a12
(kinetic battery), a15 (potato prototype), a16 (six buttons) and a18 (cost
check). Facts stated once are found well (6 of 8 at rank 1 to 3). This is the
case the agent loop is meant for: searching again with other words and
reading around a passage. Rerun after #68 changes chunking.

## Limits

- One meeting series, four speakers, English, headset recordings.
- The meetings are role-play: participants follow a design scenario.
- Speakers are labelled by role; the participants' own names are used in the speech.
- 22 questions is a small sample; report counts alongside percentages.
