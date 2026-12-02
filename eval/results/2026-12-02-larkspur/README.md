# Larkspur live baseline, 2026-12-02

First live runs of `AssistantAgent` (`packages/agp_agent/tool/eval_answers.dart`)
on the Larkspur benchmark: 110 questions (37 dev, 73 test) over 22 meetings.
Model `anthropic/claude-haiku-5.5`, judge `anthropic/claude-sonnet-5.5`, one run
per configuration, both on commit `118633b` (main with #63, plus the final labels).

| Configuration | Mean score, all (110) | dev (37) | test (73) | Correct / partial / incorrect | Failed runs | Cost |
|---|---|---|---|---|---|---|
| Keyword only (BM25) | 0.900 | 0.932 | 0.884 | 90 / 18 / 2 | 0 | $1.96 |
| BM25 + E5 (820 query encodings) | 0.900 | 0.878 | 0.911 | 91 / 16 / 3 | 0 | $1.94 |

Score is 1 for correct, 0.5 for partial, 0 for incorrect or failed.

**Reading this.** Larkspur is no longer saturated: both configurations land at
0.90, against 0.97–1.00 on the older pilots. The two configurations tie overall.
22 of 110 questions scored differently between the runs, in both directions
(dev: keyword better on 5, E5 on 1; test: E5 better on 10, keyword on 6). With
one run each, that spread is run-to-run variation as much as anything, so these
runs do not show whether E5 helps. Repeat runs are needed before deciding.

**Where both lose points (by category, both runs).** `history` (0.64–0.83) and
`multi_meeting` (0.70–0.89) are the weakest categories. Almost all misses are
partial answers that leave out one required step or reason, not wrong facts:
only 2–3 answers per run were judged incorrect. `needle`, `temporal`,
`paraphrase_fact` and `abstain_absent` were at or near 1.0 in both runs.

Dev misses, as examples (test failures are not inspected, per the hold-out rule):
- d016: lists the battery suppliers in order but leaves out that Helion passed
  incoming QC at Kestrel with zero rejects (both runs).
- d020: gives the gasket and 142 Hz notch fix but not Nadia's port-lip
  turbulence diagnosis (both runs).
- d021: gives the right owners and tariff code but not that the ruling was still
  pending, and dates the handover 29 Oct instead of 1 Nov (both runs).
- d029, d030 (E5 run): an aggregation answer drops one of three items.

**Grounding.** Over the 100 answered questions that have evidence labels:

| Configuration | Cited span contains a labelled quote | Cited a meeting that contains one |
|---|---|---|
| Keyword only | 60/100 | 95/100 |
| BM25 + E5 | 64/100 | 97/100 |

The strict span number understates support. Labels list only some of the
places a fact is said, so a citation of a different line stating the same fact
fails the strict check. For example, in d001 the answer cited "CasaSom's PO is
clean and firm at one forty-two per unit", which states the labelled €142 price
in different words. The judge separately checks every answer against the
passages it cites.

Files: `keyword-haiku-1.json` and `e5-haiku-1.json` hold each question's answer,
citations, judgement and score.
