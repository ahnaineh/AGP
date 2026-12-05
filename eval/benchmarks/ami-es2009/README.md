# ami-es2009 (sealed)

A sealed answer benchmark built from real recorded meetings. Questions drafted with AI assistance and checked against the transcripts by Aseel Mousa. Four consecutive AMI scenario meetings (ES2009a–d) in which a different team of four designs a TV remote control: kickoff, functional design, conceptual design and detailed design. None of these meetings or questions were seen by the developers before the final comparison.

## Sealed use

All questions are in the `test` split. The questions were written without showing them to the developers, and the benchmark is run **exactly once**, on the final `main`, for the final comparison between the agent and single retrieval. Do not tune prompts, retrieval or chunking on these questions or their failures. Inspect failures only to find label errors, and record every label correction with its reason in `review/label_review.md`.

## Source and licence

Transcripts come from the AMI Meeting Corpus manual annotations v1.6.2 (`ami_public_manual_1.6.2.zip`, https://groups.inf.ed.ac.uk/ami/download), released under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Credit: Carletta et al., *The AMI Meeting Corpus*, 2005; AMI Consortium. The transcripts are a format conversion made with [`convert_ami.py`](convert_ami.py): each speaker's word-level annotation is grouped into its transcriber segments, segments are sorted by start time, and speakers are labelled by role. No words were edited. Run on ES2008a–d, the same script reproduces the committed [`ami-es2008`](../ami-es2008/README.md) transcripts byte for byte. `started_at` is each meeting's date and start time from the AMI metadata (14 February 2005).

| Meeting | Topic | Turns | Words |
| --- | --- | ---: | ---: |
| ES2009a | Kickoff | 356 | ~5,300 |
| ES2009b | Functional design | 254 | ~4,900 |
| ES2009c | Conceptual design | 379 | ~7,000 |
| ES2009d | Detailed design | 564 | ~8,200 |

To rebuild the transcripts, unzip `words/`, `segments/` and `corpusResources/` from the AMI zip into one folder and run `python convert_ami.py ES2009a > meetings/ES2009a.txt` there (likewise for b–d).

## Questions

25 questions:

| Category | Count | What it tests |
| --- | ---: | --- |
| `paraphrase_fact` | 13 | Single facts, numbers and rationales |
| `attribution` | 4 | Who proposed or argued for something |
| `needle` | 2 | A detail stated once |
| `latest_state` | 2 | Decisions that changed between meetings (touch screen, power source) |
| `abstain_absent` | 2 | The meetings do not contain the answer |
| `aggregation` | 1 | Several requirements listed together |
| `history` | 1 | How a decision changed over the four meetings |

Questions use the shared category vocabulary from [eval/benchmarks/larkspur/SPEC.md](../larkspur/SPEC.md). None include `meeting_ids` hints, so the system must find the right meeting itself. Every evidence phrase appears verbatim in the transcripts, which `Benchmark.load` enforces.

## Check before committing

```sh
# Quick check (Python): fields, categories, abstain questions, every phrase found.
cd eval/benchmarks/ami-es2009
python check_questions.py

# Offline benchmark lint (Dart):
cd packages/agp_memory
dart run tool/lint_benchmark.dart ../../eval/benchmarks/ami-es2009
```

## Limitations

- The questions were drafted with an AI model and then checked by hand against the transcripts. A model may favour wordings that other models answer well, which could make the set slightly easier for an LLM-based assistant than questions written entirely by a person.
- One AMI team and one scenario (designing a TV remote control), like `ami-es2008`. The results show how the designs compare on fresh real meetings, not across meeting types.
