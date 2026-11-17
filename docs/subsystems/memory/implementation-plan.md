# Implementation milestones and acceptance

Status: **detailed memory-subsystem roadmap; individual implementation status is recorded separately, and unreviewed contracts/tests remain proposals**. See the [decision register](../../decisions.md) and [subsystem index](README.md).

This document specifies the broader milestones. The [durable foundation checkpoint](durable-foundation.md) now implements part of M1 and a source-only import utility; it does not complete M1–M7. The [hybrid retrieval checkpoint](../../demos/hybrid-retrieval.md) implements the source-only exact-vector/lexical M2 reference with durable generation lifecycle and isolated synthetic replay. Documentation validation and runtime tests remain separate. This checkpoint makes no model calls; earlier bounded provider compatibility results are recorded in [live providers](../../platform/live-providers.md).

## M0 — design baseline and selection

Deliver the indexed docs, contract schemas/examples, synthetic replay scenario, experiment profile, decision register, and source references. Validate schema/examples and internal references. Review open decisions before coding. Dart/Flutter and Drift are agreed. Genkit Dart core is selected following the [technology review](../../technology.md). Review its integration gaps and validate the selected provider adapters; record exact tested versions at implementation time. Review the [chat/context draft](../chat/context-and-compaction.md) before committing to session and compaction APIs. The detailed contracts and acceptance cases below remain proposals for review.

## M1 — deterministic memory core

Implement source ingestion/revisions, notebook pages/blocks/links, atomic change sets, idempotent receipts, dependency invalidation, exact/text lookup, and job state using fake providers. Required acceptance: duplicate ingestion; correction versus supersession; stable links after move/split; conflict rejection; read-your-writes; deletion fencing; restart recovery. No UI or audio needed.

## M2 — isolated harness and baseline retrieval

Implement the replay runner, fixed clock, fixture assertions, trace export, and scoring protocol. Run lexical and hybrid retrieval baselines over transcripts. Add exact-vector reference before approximate optimization. Required acceptance: source/timestamp lookups, scoped negative answers, late ingestion ordering, rare-detail retrieval, and incomplete coverage reporting. Real model comparisons require explicit configured budgets.

## M3 — two semantic tools and agent behavior

Implement `memory.search` and `memory.update` envelopes with structured findings and durable receipts. Add internal read/search/propose/commit capabilities, shared budgets, cancellation, and provider adapters. Required acceptance: multi-call Memory-agent investigation; explicit user correction; evidence discovery; unsupported hypothesis handling; malformed result; timeout with unknown commit outcome; main-assistant multiple calls under one budget.

## M4 — narrative synthesis

Implement meeting accounts, linked topic pages, current/historical sections, rich context preservation, entity associations, and background updates. Run full replay at each checkpoint. Required acceptance: conditional agreement preserved; proposal not promoted; real change versus correction distinguished; original-source fallback for omitted detail; no drift after repeated no-new-data synthesis; no overwriting foreground corrections.

## M5 — maintenance and growth

Add evidence-audited consolidation, deduplication, page split/merge/redirect, orientation promotion/demotion, index rebuild, and prioritized jobs. Compare against no-maintenance and flat-summary baselines. Required acceptance: measurable benefit or documented reason to defer each optimization; deletion through derived history; no circular provenance; long-history query quality and resource reporting.

## M6 — live working state contract

Replay streaming transcript checkpoints and suggestions with fake integrations. Required acceptance: update one suggestion across Friday/Monday/withdrawal; missing fields remain missing; historical context note grounded in both sources; stale approval rejected; execution never inferred from memory. Capture/transcription/UI integration can begin only after their own research decisions.

## M7 — representative validation and application integration

With permission and appropriate processing policy, evaluate representative real transcripts and selected local/API models. Establish hardware, latency, cost, retention, and encryption defaults. Freeze public contract 0.1 or revise it explicitly. Then integrate with the wider app using the host adapter; retain the standalone harness as a regression suite.

## Requirements traceability

| Requirements | Primary design | Verification milestone |
| --- | --- | --- |
| MEM-01, MEM-02 | [Retrieval](retrieval.md), [synthesis](synthesis.md) | M2, M4; rare-detail and rationale fixtures. |
| MEM-03 | [Data model](data-model.md), [contracts](contracts.md) | M1, M4; temporal replay. |
| MEM-04, MEM-05 | [Data model](data-model.md), [synthesis](synthesis.md) | M1, M5; organization/growth tests. |
| MEM-06 | [Contracts](contracts.md), [instructions](agent-instructions.md) | M3; source-provenance tests. |
| MEM-07 | [Runtime](runtime.md), [instructions](agent-instructions.md) | M3; nested budget/cancellation tests. |
| MEM-08, MEM-09, MEM-14 | [Runtime](runtime.md), [policy](../../platform/data-policy.md) | M1, M5; lag, conflict, deletion/recovery. |
| MEM-10 | [Technology](../../technology.md), [policy](../../platform/data-policy.md) | M3, M7; provider/policy conformance. |
| MEM-11, MEM-15 | [Live insights](../insights/live-insights.md), [policy](../../platform/data-policy.md) | M6; injection and action-state tests. |
| MEM-12, MEM-13 | [Evaluation](evaluation.md) | M2 onward; isolated runner and reports. |

## Integration prerequisites not solved here

Meeting capture/identity; microphone/system-audio separation; ASR/diarization model selection and speaker-name mapping; local-model hardware/distribution; desktop process lifecycle; permissions and recording notice UX; calendar/reminder semantics; production data encryption and backup policy; synchronization; packaging/release. Treat each as a research/implementation workstream with acceptance criteria rather than assuming the memory design completes the application.
