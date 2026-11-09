# Runtime, consistency, and operations

Status: **detailed memory-subsystem proposal, not approved contracts/tests or implemented behavior**. See the [decision register](../../decisions.md) and [subsystem index](README.md).

## Commit model

Use one authoritative domain writer with short transactions; model inference runs outside database transactions. Each proposal carries expected page revisions and all primary source eligibility/revision dependencies used. The commit service checks them, validates the complete change set, writes page/link/dependency revisions, writes the operation receipt, and enqueues outbox work in one atomic transaction.

At initial scale serialize edits to a page. Optimistic checks remain required because background and foreground work can be based on different snapshots. Multi-page split/merge operations commit together. A lease alone is insufficient: a worker whose lease expired must not commit; validate a fencing token or equivalent generation.

## Ingestion and consistency

Persist source events idempotently. Exact current-source lookup must work after source commit. Text-index visibility is either transactionally updated or has an explicit authoritative fallback. Vector indexing and synthesis may lag; expose that lag. Do not block all querying behind a background completion flag.

The store assigns a monotonic commit sequence for local visibility. Each derived object also stores its actual source dependency map. A global sequence is useful for a read fence, but not sufficient to prove a page incorporated every relevant source. Late ingestion preserves event time and may invalidate chronological conclusions.

## Job lifecycle

`pending -> leased -> running -> succeeded` with alternate states `retryable_failed`, `blocked_policy`, `cancelled`, `superseded`, and `permanent_failed`. A committed update with a failed index job remains committed; the index is stale. UI and tool receipts must represent these separately.

Job keys include kind, scope, and target frontier. Coalesce newer triggers; do not lose a correction while a job is running. Checkpoints identify completed source ranges and durable subresults. At-least-once execution is expected. Writes and expensive operation receipts use idempotency; exactly-once provider billing is not promised.

## Shared budgets and termination

The root user request owns a ledger for deadline, model calls, internal tool calls, input/output tokens, and cost if measurable. Child Memory-agent runs receive allocations from remaining budget, not independent unlimited quotas. Main-assistant retries cannot reset the ledger. Background jobs use a separate maintenance ledger.

Reserve budget before dispatch, reconcile actual usage after response, and retain unknown usage after timeouts. Local inference cost may have no dollar amount but still consumes time and token budgets. Invalid structured output/repair attempts count. Cancellation propagates to providers/tools where supported and always prevents additional dispatch.

Stop reasons include sufficient evidence, no new evidence, budget, deadline, cancellation, policy block, conflict, and provider/storage error. Return partial results when useful. Maximum nesting: main assistant -> Memory agent -> tools; no recursive memory delegation baseline.

## Retry policy

Retry only errors classified transient, with bounded backoff and the same operation identity. A version conflict requires fresh reads and a new proposal under the original logical operation, not a blind database retry. Invalid evidence is a planning error; repeating the same payload will not fix it. A provider request timeout may have incurred cost; record uncertainty rather than claiming no charge.

## Read/release race handling

Capture read generations, but revalidate referenced sources and policy before returning content and immediately before committing edits. If a deletion or exclusion occurred mid-run, remove affected findings or fail closed for that portion. Model outputs based on deleted data must not be committed. In-flight responses already transmitted to an external provider cannot be retroactively unsent; policy documentation must distinguish future suppression from provider retention.

## Startup and recovery

Recover abandoned leases, replay outbox jobs idempotently, reconcile operations with unknown receipts, inspect integrity/version metadata, and expose degraded indexes. Never require reprocessing all audio merely to recover notebook state. Snapshot/backup restore verifies sources, page links, dependency integrity, and active deletion manifests before making data searchable.

## Index rebuild and migrations

Create new generations alongside old ones; populate using eligible current sources; apply intervening change log; verify coverage and representative retrieval; atomically activate; retire old generation under retention policy. A model/dimension/preprocessing change cannot silently reuse old vectors. Queries carry generation identity in traces.

Schema migrations require versioned forward migration and backup/restore strategy. Downgrade support is a separate explicit decision. Export includes portable source/page IDs, revisions, links, and provenance; vectors are optional rebuildable artifacts. Credentials are never exported with notebook data.

Embedding-model migration follows the shared [embedding-index lifecycle](../../platform/embedding-index.md): keep queries bound to one active model/index generation, reconcile source changes during rebuild, and switch only when ready. The explicit in-place mode may suspend semantic search; exact/text lookup remains independent.

## Operational measurements

Source-to-query visibility; source-to-synthesis visibility; vector lag; job queue age; conflict/retry rate; invalidation lag; memory page/token growth; model/tool call count; repeated-query rate; foreground/background usage; unknown provider charge count; p50/p95 request latency; cancellation latency; retrieval evidence quality from evaluation. Default logs contain metadata, not full private transcripts.

## Storage deployment constraint

The authoritative runtime store belongs in a reliable application data location selected for the target OS, not automatically in the source checkout or a synchronized/network folder. With Drift/SQLite selected, evaluate its documented locking/WAL constraints and backups with the actual filesystem; do not infer runtime suitability from this repository's location. See [technology options](../../technology.md).
