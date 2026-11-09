# Tool and service contracts

Status: **detailed memory-subsystem proposal, not approved contracts/tests or implemented behavior**. See the [decision register](../../decisions.md) and [subsystem index](README.md).

Contract version **0.1**. JSON Schema artifacts in [contracts](../../../contracts/README.md) define structural envelopes. This document supplies semantic invariants that schemas cannot express. A framework may adapt the envelope to model-compatible schemas without changing meaning.

## Trusted execution context

The host supplies owner identity, data policy/version, timezone, current time, root/parent run IDs, cancellation token, source access handles, and a shared budget ledger. These are not model-controlled tool arguments. A model-supplied scope narrows accessible data; it never grants access. Source references resolve only through the caller's authorized store.

## `memory.search`

Input: semantic `query`; optional structured scope (meeting/page/entity IDs, recorded-date range, as-of time); optional minimum commit revision. The host adds the current request ID and evidence context. No SQL, filesystem path, or database credentials are model input.

Output: `status` (`supported`, `partial`, `not_found`, `uncertain`, `cancelled`, `failed`); findings; revision-pinned evidence; scope; freshness; coverage; searched summary; gaps; stop reason; usage. `supported` means returned findings have supporting evidence, not that the search was exhaustive or all premises are true. Empty matches with backend failure return `failed`/`partial`, not ordinary `not_found`.

`not_found` must state the searched scope and limitations. Only a defined exact enumeration can use coverage `scoped_exact`; open-ended semantic searches normally use `partial` or `not_established`.

## `memory.update`

Input: semantic instruction; provenance category (`source_grounded`, `explicit_user_statement`, `explicit_user_correction`, `derived_hypothesis`); optional supplied source refs; optional scope; required idempotency key. The host attaches triggering messages/segments when available. The agent may search to resolve additional evidence.

An explicit-user category must be backed by a host-verified user message or correction, not selected by the main model to upgrade its own inference. Without a usable source, investigate; preserve a hypothesis as labelled unverified if appropriate, or return `needs_context`. Do not fabricate evidence or silently promote an inference to settled fact.

Output: `status` (`committed`, `no_change`, `needs_context`, `conflict`, `queued`, `cancelled`, `failed`); operation ID; commit revision when committed; page changes; summary; evidence; unresolved issues; visibility; queued job IDs; errors; usage. `queued` means accepted for processing, not written. `no_change` means the requested state already holds or the bounded operation required no edit; include why and do not mint a fake commit.

`committed` requires an atomic durable receipt. Reply text from a model is not a receipt. To recover a lost response, replay the same idempotency key and identical request; the host can also inspect the operation through an administrative API, not a third main-assistant memory tool.

## Update semantics

Replacement of current narrative is allowed. Destruction of original source history is not an ordinary update. Record supersession for actual changes, correction for previous errors, contradiction for unresolved disagreements, and qualification for added conditions. Preserve chronological support. Genuine new information can change a page without creating a separate page or structured claim for every sentence.

## Internal Memory-agent capabilities

| Tool | Purpose | Boundary |
| --- | --- | --- |
| `search_candidates` | Lexical/vector/metadata candidates. | Scope and provider policy enforced. |
| `read_sources` | Exact source revisions with surrounding turns. | Tombstones and source eligibility checked. |
| `read_pages` | Current or pinned blocks/pages. | Stale evidence marked or excluded. |
| `follow_links` | Navigation, history, primary support. | Depth/result limits, cycle tracking. |
| `read_history` | Prior revisions and change relations. | Retention governs availability. |
| `inspect_frontier` | Source/index/notebook freshness. | No semantic completeness claim. |
| `propose_changes` | Typed page/block/link edits. | Update/synthesis capability only. |
| `commit_changes` | Validate and atomically apply proposal. | Domain service, never raw model database access. |

Internal tool contracts must include stable IDs, typed errors, pagination/continuations, revision bounds, and truncation indicators. No general shell, arbitrary filesystem, network, or external action tools are required by the Memory agent.

## Change-set contract

Required: operation ID; expected page versions including absence for creates; source read set and eligibility generations; policy version; list of typed operations; evidence map; rationale summary; run metadata. Validate all operations before committing any. A malformed operation rejects the whole set. Enforce unique IDs, existing evidence, acyclic provenance, valid parent tree, valid redirects, and explicit treatment of removed blocks.

A conflict response identifies stale objects without leaking unauthorized content. The agent may replan within budget. A stale page write cannot be accepted solely because a source revision stayed the same.

## Source-ingestion contract

`ingest_source` is an engine/admin entry point, not a tool for the main assistant. Input carries event ID/idempotency key, source ID/revision/kind, full content, recorded/ingested times, optional meeting/speaker/timing metadata, and replacement refs. A correction uses the same source ID with a new revision unless segment boundaries changed. Full snapshot content is used initially to avoid unspecified text-delta semantics.

Same event ID and same payload: return original receipt. Same event ID or source revision with different content: conflict. Late sources preserve their actual recorded time; ingestion order is separately stored. Delete events and source exclusion go through privileged lifecycle APIs, not text ingestion pretending to be a transcript.

## Lifecycle/admin entry points

Engine harness/host needs `ingest_source`, `exclude_source`, `delete_source`, `restore_backup`, `run_background`, `inspect_operation`, `inspect_state`, `cancel_run`, and `export_notebook`. These are not extra semantic tools exposed to the main assistant. They are authenticated host functions with narrow inputs and audit semantics. Import/export cannot bypass source provenance or data policy.

## Errors, cancellation, and limits

Stable codes: `invalid_request`, `source_unavailable`, `policy_denied`, `version_conflict`, `idempotency_conflict`, `budget_exhausted`, `provider_unavailable`, `invalid_model_output`, `storage_unavailable`, `cancelled`, `unknown_commit_outcome`.

Model repair retries, tool retries, and child-agent calls debit the same budget. Cancellation before commit prevents mutation; cancellation after commit returns/recoverably exposes the committed receipt. A timeout during commit is an unknown outcome until reconciled by operation ID; never retry with a new key just to hide uncertainty.

## Limits and compatibility

Default budgets are specified as an experimental profile in the evaluation pack. Production values remain open. Enforce byte/token limits, pagination, run deadlines, and cumulative cost before dispatch. Unsupported model features use explicitly tested adapters or return capability errors. A framework's structured-output mode does not replace domain validation.
