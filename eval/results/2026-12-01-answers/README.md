# Live answer eval, 2026-12-01

Live OpenRouter runs of `AssistantAgent` (`packages/agp_agent/tool/eval_answers.dart`)
on every question in both splits (34 per benchmark). The judge is
`anthropic/claude-sonnet-5.5`. It sees the question, the labels, the answer and
the cited passages. Failed runs count as incorrect. "Grounded" means the cited
span itself (not the whole meeting) contains a gold evidence group.

There are two sets, run under the same conditions:

- `keyword-only/` used BM25 search only. These runs were first published as
  "+e5", but the evaluator did not allow the on-machine encoder, so E5 never
  ran. That bug was found in review and fixed in `9cd0b88`.
- `e5/` used BM25 fused with the bundled E5 model. These runs made 112–180 E5
  query encodings each (`encoding_calls` in each report).

| Benchmark, model | Keyword-only: mean score (cost) | BM25 + E5: mean score (cost) | E5 encodings |
|---|---|---|---|
| qamar-pilot, Haiku 5.5 | 1.000 ($0.26) | 0.985 ($0.28) | 112 |
| qamar-pilot, Terra 6.1 #1 | 0.985 ($0.45) | 1.000 ($0.57) | 144 |
| qamar-pilot, Terra 6.1 #2 | 0.985 ($0.44) | 0.985 ($0.59) | 149 |
| qamar-pilot-long, Haiku 5.5 | 1.000 ($0.31) | 1.000 ($0.30) | 133 |
| qamar-pilot-long, Terra 6.1 #1 | 0.985 ($0.52) | 1.000 ($0.66) | 180 |
| qamar-pilot-long, Terra 6.1 #2 | 0.985 ($0.48) | 0.971 ($0.65) | 169 |
| qamar-pilot-long, Terra 6.1 #3 | 0.985 ($0.50) | 0.985 ($0.61) | 163 |

Grounded citations were 94–100% in both sets.

**Reading this.** Both configurations are at or near the top of these two
benchmarks. The differences between them (one answer either way) are within
run-to-run variation, so these benchmarks cannot show whether E5 helps. With E5,
Terra runs cost about 25% more, because semantic matches bring in more passages.
Measuring E5's value needs a harder benchmark with paraphrased questions that
share few words with the transcript.

Misses with E5:
- t06 (Terra, 2 runs): gives the $3,800 setup fee but leaves out the 1.8%
  per-transaction fee.
- t03 (Haiku): lists the three earlier raises but does not say Tarek raised the
  fee again at the go/no-go meeting.
- t22 (Terra, 1 run): marked incorrect for giving "October 20–22". That is
  "next week" worked out from the meeting date, so arguably the judge's call is
  too strict. The score was not changed.

Before these runs, two benchmark labels were fixed:
- The meetings were dated 2026, but the transcripts follow 2025's calendar
  ("Monday November seventeenth"). `started_at` now uses 2025.
- t03 ("how many times before it was changed") now accepts three or four,
  since Tarek raises the fee again at the meeting where it changes.

The assistant prompt gained two general rules before these runs. Put the direct
answer first (yes or no before the qualification). For "how many times"
questions, list each occurrence before counting.
