# Bounded synthesis worker

Status: **implemented execution checkpoint; semantic quality ungraded**. The broader [synthesis design](synthesis.md) remains proposed. `SynthesisWorker` in `agp_memory` also powers the [opt-in desktop model path](desktop-synthesis.md). They share the same lease and publication contract.

## Implemented contract

`runOne()` claims at most one source synthesis or meeting-account repair job. The store filters supported kinds before claiming. Each attempt starts a fresh lease-bound `MemoryRun`. Claim, renewal, retry delay, coverage receipts and job completion do not advance the semantic sequence. Source ingestion/correction, deletion/exclusion, processing policy changes and foreground notebook commits retain the existing global semantic fence.

The host follows the trigger source to a meeting and enumerates **all eligible current source heads** in recorded-time/ID order. The immutable manifest records meeting ID, snapshot sequence, policy version and every source ID/revision/generation. It is not a ranked retrieval result. Corrected revisions replace earlier heads in coverage; a later source remains a separate event. Historical originals remain addressable under the existing retention rules. This is evidence enumeration, not proof of comprehension, agreement or meeting finality.

The default scope is one short meeting account, with finalized retained sources. Defaults are 100 sources, 64,000 UTF-8 bytes of serialized executor input including the existing account, 32,000 output bytes, a 15-second executor deadline, a one-minute renewable lease, three dispatched attempts and a 30-second retry delay. The host checks source count and payload size before materializing a large meeting and checks total context before dispatch. Unfinished, oversized and non-meeting scopes stay pending with an inspectable blocked reason and no successful coverage. A source revision can enqueue new work. The [windowed desktop action](desktop-synthesis.md#long-meeting-windows) can also resume jobs blocked by the short-path size limit.

The injected executor receives `SynthesisInput` and returns a `PageDraft`. It receives no store, `MemoryRun`, lease, operation ID, arbitrary tools or coverage selector. The host fixes the meeting account ID, validates the target, rejects parents/links outside this first scope, and supplies all optimistic versions and provenance. As elsewhere in this package, injected Dart code is trusted host code, not an isolation sandbox. The desktop adapter uses this proposal boundary and the existing provider budget and journal.

The worker renews its lease and checks the run immediately before dispatch and publication. Async timeout or cancellation stops this invocation and rejects late output; it cannot stop synchronous trusted Dart code or remote compute. Source changes, policy changes, foreground corrections and takeover invalidate stale results. Retryable failures defer the job; attempt exhaustion blocks it. Repeated process crashes also count as attempts and cannot dispatch beyond the configured bound. A claimed attempt beyond that bound only records exhaustion.

## One publication transaction

Publication uses the existing `MemoryRun.commit` and `MemoryStore.commit` validator. It revalidates the exact current manifest and source reads, the global snapshot/policy, page versions, citations and lease. Notebook revisions, inherited dependencies, reindex jobs, operation receipt, coverage metadata and job completion commit together. An expiration or cancellation during publication rolls back the transaction.

A meeting account can be repaired using current eligible originals. If its manifest has no remaining eligible sources, the worker can retire the account locally.

If the proposed supported account is identical apart from its change reason, the worker records a guarded no-change receipt and coverage, completes the job and creates no page revision, reindex job or semantic sequence change. It still checks the full source manifest, lease, policy and observed account. Manual jobs can finish without notebook churn. The desktop background mode selects the newest meeting trigger, durably records short-pass admission for the exact evidence, and retires redundant jobs in the same transaction as publication.

After publication, final result release still checks the new semantic snapshot. If finalization fails, `recover(jobId)` returns the durable committed receipt, never a new publication. A recovered receipt describes a historical committed effect; it does not assert that its page remains current. Real process exits before and after commit are covered by reopen tests.

`inspectSynthesis(jobId)` reports execution state and committed coverage. Synthesis metadata lives in the memory schema, version 1.

## Proposed boundaries still open

The worker accepts a scripted executor in tests. The desktop offers a configured model and explicit actions for a short pass or one step of a windowed pass. Offline checks cover protocol, revision handling, interrupted window execution and persistence. Model entailment, temporal interpretation, semantic equivalence, prompt-injection resistance and quality improvement remain ungraded. Cross-meeting reconciliation and repair remain proposed.
