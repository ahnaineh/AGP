# Evaluation acceptance checkpoint v2

This checkpoint is stacked on [PR8](https://github.com/ahnaineh/AGP/pull/8), head `0880dc64da4b4495a513b5bad7f23f39307e660b`. It changes the replay scorer, evaluation tests, development fixtures and documentation. Storage, chunk planning and agent behavior are outside this change.

## Development corpus

[Three separate synthetic histories](../eval/fixtures/development/) contain 15 questions. They are handcrafted development examples, not held-out data or representative quality evidence. Each history runs in its own empty store. Splits must remain whole histories when future validation/sealed data is added; do not randomly split these questions or relabel them as held-out after tuning.

- Harbor: proposal versus agreement, two conditions, partial fulfillment, later confirmation, late arrival of an earlier recording, and an unsupported signatory premise.
- Clinic: an audio transcription correction preserves original intent; a subsequent courier schedule change is a real change. An alternative sufficient summary supports the final-state question without requiring every original.
- Museum: similar identifiers belong to different entities; a rare physical detail has a rationale. Exclusion removes a private note; deletion removes the sole spacer rationale while an independent handover receipt remains eligible.

Fixture v0.2 declares `history_id`, `split: development`, explicit `answerability`, required propositions/qualifications, forbidden claims, and alternative sufficient evidence sets. Negative/uncertain cases require a bounded `negative_reason` and no positive sufficient set. Earlier v0.1 fixtures still run, with absent answerability reported as `unspecified_legacy`. They cannot silently receive acceptance.

## Scoring contract

`ReplayAnswer.retrieved` is an ordered list, independent of `citations`. The built-in retrieval baselines generate no answer, so they return ranked evidence and zero answer citations. Each result records original one-based ranks and validity. Invalid or duplicate entries occupy their original slots; removing them cannot promote a later hit into a smaller cutoff.

A valid reference must be current at this checkpoint, eligible, nonhistorical, actually read through the gateway, and within the question's meeting and recorded-time scope. `recorded_from` is inclusive and `recorded_before` exclusive. Gold references obey the same scope/frontier rules during fixture validation. Ingestion time determines replay availability; it never substitutes for recorded time. Retrieved passage relevance and claim entailment remain semantic judgments.

`sufficient_evidence_at[k]` is true when the first k retrieval slots contain every member of at least one alternative sufficient set. It is false for incomplete positive support and null for no positive set. Defaults are cutoffs `[1, 5, 20]`; callers may declare other distinct positive cutoffs. Citation validity and legacy `best_evidence_group_recall`/`sufficient_evidence` are **answer citation** measurements and never substitute for ranked retrieval scores.

Report v0.2 and scorer `deterministic-evidence-v2` include versioned acceptance policy `evidence-acceptance-v2`:

- `execution` passes only when all steps and questions complete. Unsupported synthesis/update steps prevent an execution pass even if the legacy CLI exits zero with declared limitations.
- `evidence_validity` fails for any invalid returned retrieval reference or answer citation.
- Every cutoff reports `sufficient_count`, `question_denominator`, and `rate_all_questions`. The denominator includes every fixture question, including negatives, failures and aborted questions.
- `minimum_sufficient_rate` defaults to 1.0 and applies at every declared cutoff. Unresolved negative/legacy questions never add successes. If even their maximum possible contribution cannot meet the threshold, retrieval fails; otherwise their unresolved status keeps acceptance pending. An empty question set stays pending.
- `semantic` is always `ungraded`. Overall acceptance fails on known execution/evidence/retrieval failures; otherwise it remains `pending_semantic_grading`. A successful process or perfect positive retrieval never means semantic acceptance.

Gold, future declarations and rubric fields are not passed to adapters or encoders. Adapters receive only query, scope and the current read-only gateway; encoders receive eligible source text/current query. Trusted custom code can still access its own filesystem/network, so this interface is not a sandbox.

## Reproduce without inference

Use the existing installed Dart dependencies; these commands require no model, credentials or downloads. From `packages/agp_memory`:

```sh
dart format --output=none --set-exit-if-changed lib/src/evaluation.dart test/src/evaluation_acceptance_test.dart
dart analyze --fatal-infos
dart test --reporter expanded
AGP_ENGINE_REVISION=YOUR_COMMIT_SHA AGP_EVAL_OUTPUT=/tmp/agp-eval-UNIQUE dart test test/src/evaluation_acceptance_test.dart --reporter expanded
```

Choose a fresh report directory. The last command exports nine immutable raw reports (three histories × lexical/vector/hybrid), each with cutoffs `[1, 5]`. Every mode uses the existing public six-dimensional synthetic dictionary encoder where needed. It is deliberately weak, untrained and visible in development; it demonstrates indexing, ranking, scope and scoring mechanics only. Generic report provider accounting remains encoder-managed/unknown; the inspected dictionary implementation and test adapters perform no provider calls or downloads.

`ReplayResult` snapshots JSON defensively. Export refuses existing nonempty files and symlinks; a caller-owned empty reservation is allowed for compatibility with the CLI's exclusive preflight. An incomplete export must be retained as incomplete, never accepted as a finished raw report. Output directories should have one writer. Source/query/answer/gold prose and exception messages are omitted. IDs, ranks, frontiers, receipts, configuration, fixture hash, engine revision and scorer version remain. Treat IDs as opaque; this does not audit physical erasure, backups or arbitrary adapter side effects.

The old hybrid demo's `summary.json` was written for v1 citation-based scoring. Its `sufficient_evidence_at_1` and citation totals no longer describe ranked retrieval after this separation. Use v2 per-question `sufficient_evidence_at` and `acceptance.retrieval_at`; earlier published numbers remain historical v1 observations.

## Semantic acceptance still required

There is no string-match grader or human-grade importer in this milestone. Built-in baselines produce evidence without answer prose, so importing a grade against these metadata-only reports would lack an answer to inspect. Every report carries a required qualifier: execution/evidence metrics do not establish answer correctness, abstention, conditions or chronology.

A future separately authorized answer-generation run must retain inspectable answers privately under an explicit content-retention policy before human grades can be accepted. Design a separate immutable adjudication artifact bound to raw-report hash, fixture hash, question ID and rubric version, with grader identity, per-proposition/qualification/support/abstention verdicts, disagreement and missing/failed grades. Never modify raw reports or treat missing grades as passes. Calibration and whole-history validation data must precede quality claims. Real local-model selection, inference, representative multilingual/long-history quality, semantic acceptance and synthesis remain pending.
