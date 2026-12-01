# Live answer eval, 2026-12-01

Live OpenRouter runs of `AssistantAgent` with the bundled E5 model fused into search
(`packages/agp_agent/tool/eval_answers.dart --e5`). Every question in both splits
(34 per benchmark). Judge: `anthropic/claude-sonnet-5.5`, which sees the question,
the labels, the answer and the cited passages. Failed runs count as incorrect.

| Run | Mean score | Correct / partial / incorrect | Grounded citations | Cost (USD) |
|---|---|---|---|---|
| qamar-pilot, Haiku 5.5 | 1.000 | 34 / 0 / 0 | 100% | 0.26 |
| qamar-pilot, Terra 6.1 #1 | 0.985 | 33 / 1 / 0 | 97% | 0.45 |
| qamar-pilot, Terra 6.1 #2 | 0.985 | 33 / 1 / 0 | 100% | 0.44 |
| qamar-pilot-long, Haiku 5.5 | 1.000 | 34 / 0 / 0 | 97% | 0.31 |
| qamar-pilot-long, Terra 6.1 #1 | 0.985 | 33 / 1 / 0 | 97% | 0.52 |
| qamar-pilot-long, Terra 6.1 #2 | 0.985 | 33 / 1 / 0 | 100% | 0.48 |
| qamar-pilot-long, Terra 6.1 #3 | 0.985 | 33 / 1 / 0 | 97% | 0.50 |

The only miss is t06 in every Terra run: the answer gives the $3,800 setup fee
but leaves out the 1.8% per-transaction fee the label requires.

"Grounded citations" means the cited span itself (not the whole meeting)
contains a gold evidence group.

Before these runs, two benchmark labels were fixed:
- The meetings were dated 2026, but the transcripts follow 2025's calendar
  ("Monday November seventeenth"). `started_at` now uses 2025.
- t03 ("how many times before it was changed") now accepts three or four,
  since Tarek raises the fee again at the meeting where it changes.

The assistant prompt gained two general rules before these runs. Put the direct
answer first (yes or no before the qualification). For "how many times"
questions, list each occurrence before counting.
