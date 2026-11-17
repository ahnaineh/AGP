# Independent evaluation and optimization

Status: **ordered replay and versioned deterministic acceptance reporting implemented; semantic grading remains ungraded**. The [v2 checkpoint](../../evaluation-milestone-v2.md) defines independent development histories, ordered retrieval versus answer citations, recorded-time scope and explicit pending semantic acceptance. Broader scenarios below remain proposals. See the [decision register](../../decisions.md) and [subsystem index](README.md).

The [run/replay checkpoint](runs-and-replay.md) implements ordered source/lifecycle replay, guarded query adapters and deterministic retrieval metrics. The [hybrid checkpoint](../../demos/hybrid-retrieval.md) adds explicit encoder injection and lexical/vector/hybrid evidence-only comparison. Background synthesis, semantic grading and the broader scenarios below remain future work.

## Purpose and boundary

The memory engine is a standalone research target. It must be evaluable without Flutter, capture, ASR, diarization, calendar accounts, Slack, Notion, or a production backend. Inputs are timestamped source events and explicit user messages; outputs are memory-tool results, notebook revisions, job receipts, suggestions, and traces.

Evaluate the memory system independently from the main conversational model first. Then add a thin simulated main assistant to measure multi-call orchestration. End-to-end application quality is a later, separate assessment.

## Harness interfaces to implement

The runner needs `reset_store`, `ingest_event`, `apply_correction`, `exclude_or_delete_source`, `advance_clock`, `run_background_until_idle_or_budget`, `search`, `update`, `inspect_state`, `capture_trace`, `inject_failure`, and `export_run`. These are test/admin adapters, not additions to the two main-assistant tools.

Provide deterministic fake model/provider responses for contract, state-machine, policy, concurrency, and recovery tests. Real model runs test interpretation and retrieval quality. Both modes use the same domain services and data contracts; a fake must not bypass validation that a real run would exercise.

## Artifact formats

The [seed scenario](../../../eval/fixtures/launch-history.json) contains synthetic sources, ordered replay steps, and checkpoint questions with gold requirements and evidence. The [experiment profile](../../../eval/configs/baseline.json) supplies proposed budgets, variants, and reproducibility metadata. The launch fixture is runnable through the isolated replay runner; the experiment profile remains proposed configuration. The separate [hybrid fixture](../../../eval/fixtures/hybrid-retrieval.json) is a runnable synthetic development corpus, not a held-out model-quality benchmark.

Every completed run should export: manifest/config hashes; engine revision; model/provider/prompt/index/chunking versions; hardware/runtime; event stream; per-step receipts; sanitized tool traces; notebook snapshots/diffs; per-question outputs and scores; performance/usage; failures; and a readable report. Store generated runs outside Git by default.

## Test layers

1. **Structural correctness:** schemas, valid references, idempotency, revision invariants, parent/redirect/dependency constraints.
2. **Retrieval:** evidence recall, exact lookup, lexical/vector fusion, context expansion, dates/speakers/aliases, and exclusion filters.
3. **Synthesis:** contextual fidelity, change versus correction, uncertainty, historical continuity, organization, and loss of incidental details.
4. **Agent behavior:** iterative investigation, appropriate stopping, duplicate searches, shared budget enforcement, and main/Memory-agent coordination.
5. **Lifecycle reliability:** crash/retry, stale write, index lag, late ingestion, deletion during a run, policy change, and provider outage.
6. **Longitudinal scale:** long histories, repeated topics, renamed entities, repeated synthesis, growth, stale-current-state rate, and background cost.
7. **Live insights:** proposal revisions, false alarms, unresolved conditions, dismissal, stale approval, and zero unauthorized execution using fake integrations.

## Corpus design

Start with handcrafted histories whose evidence and expected behavior are manually reviewable. The seed fixture intentionally includes Monday/Tuesday changes, a condition, a late-uploaded older meeting, a rare contextual detail, a correction, and deletion. It is a smoke scenario, not a sufficient quality benchmark.

Expand into independent histories across domains, people, languages, and writing/speech styles. Include ordinary meetings, unclear language, corrections, overlapping speech labels, partial transcripts, source gaps, repeated acronyms, unrelated same-name entities, and false premises. Include Arabic/English code-switching if confirmed as a target. Record transcription assumptions rather than attributing upstream ASR errors to memory retrieval.

Use separate development, validation, and sealed held-out histories; split by project/history, not random question, to prevent near-duplicate context leakage. Do not let synthesis or retrieval see gold answers or future events. At each checkpoint, only replayed sources are eligible. Synthetic generation can expand coverage, but gold evidence needs review and synthetic difficulty is not equivalent to real-world quality.

## Gold-answer representation

For each query record: checkpoint, scope, intent, required factual propositions, required qualifications, acceptable evidence groups, forbidden claims, expected uncertainty, and whether exact enumeration is possible. Avoid matching a single preferred wording. Some questions have several acceptable evidence sets; score minimal sufficient support rather than requiring every relevant passage.

For negative questions, specify the bounded corpus and why absence or uncertainty is expected. For deleted sources, test absence of the deleted content in outputs, derivatives, caches, histories, and traces that retain content. A required old-fact question must change expectation after deletion.

## Metrics and definitions

| Metric | Definition / limitation |
| --- | --- |
| Evidence recall@k | Fraction of labelled relevant evidence groups represented among k retrieved results; report by query class. |
| Citation validity | Fraction of cited IDs/revisions/spans that resolve to eligible content; deterministic gate. |
| Citation support precision | Fraction of factual answer claims actually supported by their cited content; human/adjudicated rubric. |
| Contextual fidelity | Retention of rationale, conditions, negation, disagreement, and attribution against gold propositions. |
| Current-state accuracy | Correct present state at each replay checkpoint, including unresolved conditions. |
| Historical accuracy | Correct earlier state and explanation of changes without inventing supersession. |
| Incidental-detail recovery | Questions answerable from sources even when omitted from narrative memory. |
| Uncertainty calibration | Unsupported-premise/absence cases that abstain or qualify appropriately; also count over-abstention. |
| Synthesis drift | Unsupported or altered propositions introduced across repeated maintenance passes with no new source. |
| Correction propagation | Downstream outputs stop using invalid revisions; measure correctness and invalidation delay separately. |
| Deletion compliance | No eligible read/commit/output contains tombstoned content; physical purge audited separately. |
| Investigation efficiency | Model/tool calls, repeated equivalent searches, fetched tokens, and evidence gained per run. |
| Latency | p50/p95 for foreground search/update and source-to-query/source-to-synthesis visibility on declared hardware. |
| Cost | Foreground and background tokens/charges per query, meeting hour, and corpus; unknown charges retained. |
| Growth | Narrative tokens, pages, links, duplicates, and index/storage size versus input hours; no optimum assumed. |
| Live precision/recall | Useful suggestions versus false alerts and missed labelled opportunities; include withdrawal delay. |

LLM judges are optional assistants to grading, not truth authorities. Give them the rubric and gold evidence, blind them to variant names, and manually calibrate a sample. Deterministic source/version/policy checks cannot be delegated to a judge. Report judge disagreement and failed/ungraded cases; do not silently drop them.

## Baselines and ablations

- Direct full-transcript context for tiny histories that fit, as a useful reference, not a scalable solution.
- Transcript lexical retrieval only.
- Transcript hybrid retrieval without synthesized memory.
- Flat rolling summary plus source retrieval.
- Linked narrative pages plus source retrieval, without background reorganization.
- Full proposed system with background synthesis.
- Full system with fixed single-pass retrieval versus iterative Memory agent.
- Controlled main assistant single-call versus multi-call orchestration.

Hold model, input corpus, context/output limits, and evaluation conditions fixed where possible. If compute differs, report both quality and actual compute; do not attribute a gain to representation alone when one variant uses many more model calls. Reuse identical raw model outputs for deterministic rescoring when appropriate, but do not use cached outputs to claim live latency.

## Long-history and degradation tests

Scale by meetings, hours, topics, and cross-links rather than only duplicated filler tokens. Add old-but-still-valid constraints, recent false proposals, dormant projects reactivated later, and details whose importance is revealed many meetings afterward. Query after ingestion, before background work, after synthesis, and after repeated maintenance. Test model/context downgrade and unavailable embeddings without silently routing to another provider.

Stress source exclusion during search, correction during synthesis, concurrent page edits, crash before/after commit, duplicate job delivery, uncertain provider charge, and rebuilding embeddings while new meetings arrive. Verify all failures leave recoverable state and truthful receipts.

## Optimization loop

1. Freeze dataset split, scorer version, baseline configuration, and resource budget.
2. Identify a concrete failure category from traces: missed lexical name, lost condition, bad entity merge, excessive tool loops, stale page, or slow scan.
3. Change one factor: chunking, fusion, expansion, prompt, page organization, consolidation trigger, model allocation, or budget.
4. Run paired evaluations on identical checkpoints; repeat stochastic cases with independent runs. Record seeds where supported without claiming deterministic inference.
5. Report per-category changes and uncertainty (paired/bootstrap intervals where sample size permits); inspect regressions manually.
6. Promote a variant only if correctness gates hold and its quality/cost/latency tradeoff is acceptable. Run the held-out set after tuning, not after every tweak.

Do not optimize only summary length, page count, a single aggregate score, or a judge's stylistic preference. Maintenance must earn its cost through improved retrieval/answers or reduced foreground work.

## Acceptance gates

Deterministic gates are strict on the fixture suite: no invalid source references, unauthorized remote calls, stale overwrite, duplicate committed operation, invented action execution, or access to tombstoned content. Every fixture's explicitly required temporal/qualification assertions must pass for the seed milestone.

Broader quality thresholds, acceptable latency, and monetary budgets remain open until representative data/hardware are selected. Report sample counts and limitations. Passing the seed history is an engineering checkpoint, not proof of general memory reliability. Model-call authorization and spending limits are set separately before any paid run.
