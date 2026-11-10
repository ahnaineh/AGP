# Durable memory implementation checkpoint

Implemented on 2026-11-10 in [agp_memory](../../../packages/agp_memory/README.md). This is a reusable pure Dart storage/service layer for the wider application. The scope is the durable boundary that foreground updates and background synthesis will share. It does not implement the complete memory design or approve the existing public JSON contracts.

## Implemented structure

| Component | Responsibility |
| --- | --- |
| `models.dart` | Immutable source, page/block/link, read-set, change-set, receipt and lease values; JSON parsing. |
| `store.drift`, `database.dart` | Versioned SQLite schema, foreign keys, initialization and native executor. |
| `memory_store.dart` | Transactional ingestion, validated notebook commits, source lifecycle and durable jobs. |
| `cli.dart` | Source-only fixture import, reads, internal commits and job inspection. |
| Tests and CI | Real SQLite behavior, concurrency, restart, invalidation, lifecycle fences and CLI boundaries. |

Drift/SQLite is implemented now; Genkit is still the selected model-runtime direction. Model providers, embedding profiles, local inference and Flutter are outside this package's dependencies. Those choices remain independent of stored sources and notebook records.

## Sources and chronology

A source has a stable ID and contiguous revisions. Kind and meeting identity cannot change. Each accepted revision stores its full input, content hash, event time, supplied ingestion time, and separate host acceptance time. Wire timestamps require a valid calendar date and explicit UTC offset, accept microsecond precision, and serialize in UTC. Meeting timezone is retained as supplied metadata; timezone-name validation and relative-date interpretation are later host responsibilities.

The same event ID and request return the original receipt. Reusing an event ID with different input fails. An identical source revision under another event ID creates an alias receipt without advancing state or enqueueing duplicate work. All semantic input metadata participates in the hash, including supplied ingestion time. A new revision requires a reason and invalidates dependent memory. Same-source predecessor replacement is supported; cross-source split/merge replacement is rejected explicitly.

A correction of a transcript is a new revision of the same source. A later meeting changing a deadline is a **new source**. The notebook can retain the earlier account and link a newer page revision with `supersedes`, `corrects`, `contradicts`, `qualifies` or `historical`; storage validates references, while the future Memory agent must decide which interpretation is justified. No timestamp-order heuristic decides truth.

## Notebook and commit boundary

Pages have stable IDs, revisioned narrative blocks, one optional parent and any number of links. Parent nesting is acyclic. Links can target a whole page or a block; navigation/related links may follow the current page, while historical/semantic links pin a page revision. Multiple links can reference the same page. Stable IDs survive a parent move; split/merge redirects are not implemented yet.

A `ChangeSet` carries an operation ID, run ID, expected page revisions, primary-source read versions/generations, proposed complete page snapshots, policy version and optional job lease. Expected revision zero means the page must not exist. Existing context pages, even when not modified, belong in the expected read set.

The store acquires a SQLite write lock before reading optimistic versions, then validates all supplied dependencies and the final parent/link graph. Page snapshots, dependency rows, receipt, new jobs and lease completion commit together. Invalid proposals leave all of them unchanged. Competing writers cannot both publish against the same expected revision. Model/network work must happen outside this transaction.

Source revisions and generation fences must still match. Evidence must exist and be included in the primary read set. Referring to an older source revision requires an explicit historical marker. Blocks without evidence must be marked as inference. These guards establish structural provenance, **not** semantic truth, attribution accuracy or entailment of a generated sentence.

## Provenance, correction and removal

Each new page inherits primary dependencies from all supplied source reads and all supplied page context, as well as its explicit citations. This flattened dependency set propagates through repeated synthesis. It intentionally over-approximates at page granularity: reading several sources while rewriting several pages can make all pages depend on all sources. This is conservative and can cause extra invalidation; measuring and refining provenance granularity is future work.

A source correction marks every dependent historical/current page snapshot stale. If the current page depends on it, invalidation appends a new visible page revision and a repair job, cancelling obsolete work. Old page proposals therefore fail even if their generated replacement removes citations.

Exclusion retains source bytes but withholds its source and dependent page payloads through the service. Deletion removes all source revision rows and nulls every dependent page payload, including history and transitively derived pages. Tombstones/generations, opaque IDs, relation metadata and content-free operation receipts remain to prevent accidental replay resurrection. Meeting metadata is a separate record and is not deleted by a source deletion.

Ordinary commits cannot revive unavailable page content. An explicit host-only `rebuildUnavailable` path requires a replacement page with evidence on every block, no inference blocks, and eligible primary evidence. It starts fresh provenance for that page; unavailable historical snapshots remain unavailable. The host must start that rebuild from eligible context, not reuse an earlier model response. The CLI/model wire API does not expose this switch.

This is logical deletion within the live database. It is not secure disk erasure or a complete application-wide purge of audio, caches, chat, logs, exports or backups. Encryption, restore tombstone reconciliation and retention are not implemented. Old backups must not be restored into normal use until a restore protocol exists.

## Host obligations

The store is an internal application service, not a model-facing SQL tool. The host must record every source/page actually supplied to an agent, including tool results, reused context and compacted context. A model must not be allowed to omit dependencies from its own commit proposal. The next execution gateway should populate these sets automatically.

`pageReadSet` resolves a page's primary dependency fences; `revalidate` checks source fences. They are not a complete response-release or policy authorization layer. A host that reads a page must keep its page revision, inspect its evidence health and recheck source/page/policy state before emitting a result. A stale page is available for investigation and must not be treated as newly verified current knowledge. Pinned historical source reads still require a current source-head read fence when committing.

The service cannot erase content already held in a caller's memory or already streamed. Cancellation, policy-aware model routing and a final release gate remain required before integrating agents. Policy-version changes currently fence commits and old job leases; they do not authorize external processing by themselves.

## Durable work and recovery

Ingestion queues `synthesize_source`; notebook changes queue `reindex_page`; invalidation queues `repair_page`. Jobs contain identifiers and revisions rather than copied source prose. Claims persist expiring leases with monotonically increasing fencing tokens. Expired claims can be reclaimed; cancelled, expired or superseded workers cannot commit. Synthesis commits must include their target source revision; repair commits must update their target page revision. Lease validity is checked again after validation before publishing writes.

`finishJob` is a trusted host primitive for work that does not publish notebook content, such as an index task or an intentional no-change result. Workers that produce pages use the lease-bearing atomic commit. There are no worker loops, retry/backoff policy, renewal, priority scheduler or dead-letter handling yet. Transaction rollback and reopen recovery are tested; process-kill, disk-full and power-loss fault injection are not.

Schema version 1 and generated code are committed with the dependency lockfile. A future schema change requires an explicit migration and preservation test; unknown upgrades fail. This first version is not evidence of already-tested upgrades from earlier application releases.

## Verification and next block

The suite exercises source/event identity, correction invalidation, optimistic concurrency, atomic rejection, provenance propagation, exclusion/deletion through historical pages, evidence-backed rebuilding, policy and lease fences, parent graphs, malformed input, restart and CLI source-only import. No private meetings or paid model calls are involved. These are storage/host tests, separate from the proposed semantic evaluation fixtures and thresholds.

The subsequent [guarded run and replay checkpoint](runs-and-replay.md) implements the first gateway and retrieval evaluation boundary on this service. The broader integration still requires: automatic context/read-set tracking, controlled tool access, per-run traces and checkpoint replay. Connect the selected model runtime there, implement iterative retrieval/update and synthesis using the same validated commit path, and evaluate semantic correctness, recall and synthesis drift independently from these storage guarantees. Embeddings extend retrieval; they do not replace the source/notebook records.
