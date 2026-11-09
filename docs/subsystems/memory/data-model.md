# Data and narrative-memory model

Status: **detailed memory-subsystem proposal, not approved contracts/tests or implemented behavior**. See the [decision register](../../decisions.md) and [subsystem index](README.md).

## Storage principle

Narrative pages carry rich understanding. Typed metadata makes them addressable, versioned, searchable, and safe to update. Structured action/decision records are projections for precision and execution; they are not a mandatory taxonomy that filters all knowledge entering memory.

Drift over SQLite is selected; table definitions and migrations are not. The following is a logical model, not a ready-to-run migration. Foreign keys, uniqueness, source eligibility, expected versions, and revision retention must be enforced by the chosen store and domain service.

## Source entities

| Entity | Required fields and invariants |
| --- | --- |
| Meeting | Stable ID; title; UTC start/end; IANA display timezone; optional provider session identity; lifecycle state. A reused title does not identify a meeting. |
| Source | ID; kind (`transcript`, `user_message`, `imported_document`); meeting ID if applicable; origin; ingestion time; eligibility generation; retention state. |
| SourceRevision | Source ID + positive revision; content; content hash; recorded-at time; ingestion sequence; created-at; correction/replacement reason; provisional/final flag. Previous content is retained only under policy. |
| Transcript timing | Recording ID; relative start/end milliseconds; absolute captured time when known. Pauses, gaps, and resumed media require an explicit media timeline mapping, not blindly adding offset to meeting start. |
| SpeakerTrack | Meeting-local diarization label; nullable person ID; mapping revision; identification state (`unknown`, `suggested`, `user_confirmed`, `provider_attributed`). Attribution is not inferred from label alone. |
| MediaAsset | ID; application-managed location; hash; format; length; timeline mapping; retention state. Do not store provider URLs as permanent evidence identifiers. |
| SourceReplacement | Old revision/segment to one or more new revisions/segments, supporting splits, merges, and corrected alignment. |

User messages are sources. Main-assistant answers are stored, if desired, as derived conversation artifacts and cannot become independent evidence for their own claims. If the user explicitly confirms a derived assertion, the confirming user message is new evidence with that scope.

## Notebook entities

| Entity | Required fields and invariants |
| --- | --- |
| Page | Stable ID; title; optional parent ID; page kind (`orientation`, `topic`, `meeting_account`, `history`); lifecycle; current revision. Parent cannot be self or descendant. |
| PageRevision | Page ID + revision; ordered blocks; authored-by run; creation time; predecessor; change reason; source frontier; dependency set. |
| Block | Stable ID within page; heading/body; block kind; source support links; interpretation/uncertainty annotations. Blocks need not be atomic facts. |
| BlockRevision | Page revision + block ID identifies exact text; retains citations and revision-pinned dependencies. |
| Link | Origin page/block; target page/block; link kind (`navigation`, `evidence`, `related`, `historical`); optional target revision. Evidence links MUST be pinned; navigation links may follow current versions. |
| Redirect | Old page/block address to new address after move/split/merge; no cycles; tombstone takes precedence over redirects. |
| Entity | Stable ID; kind; display name; aliases; provisional/confirmed identity; evidence. Names are not globally unique. |
| PageEntity | Many-to-many association with relevance and origin. A meeting or topic may concern several projects. |
| Interpretation | Optional structured assertion associated with a narrative block; subject; text; source provenance; event/effective dates; discussion status; historical applicability; evidence health. |
| Relationship | Supports, qualifies, contradicts, supersedes, or corrects another interpretation, with its own supporting evidence. |

Keep three status axes separate: discussion (`proposed`, `agreed`, `rejected`, `unresolved`); applicability (`current`, `historical`, `superseded`); evidence health (`supported`, `unverified`, `stale`, `source_removed`). An agreed historical deadline is not the same as an erroneous transcription.

Do not require every prose sentence to become a claim row. Attach support at the smallest practical block/span granularity. Multi-claim paragraphs should have sufficiently specific citations to show which evidence supports which part. Unattributed synthesis is labelled inference rather than disguised as a quotation.

## Revision and temporal semantics

Track at least: when words were recorded; when the system learned them; when a described state applies; and the source revision used. Relative dates resolve against the source's timestamp/timezone, preserving the original expression and ambiguity. Missing year/timezone must not be silently guessed for consequential actions.

A real-world change creates a new state and supersession relation. A correction marks an earlier interpretation erroneous and updates its downstream views. An unresolved disagreement preserves multiple assertions. A stale source causes invalidation, not automatic promotion of a competing claim. Newer text is not inherently more authoritative.

## Search artifacts

`RetrievalChunk`: ID, source kind, exact ordered source/block revision refs, body, language, time range, meeting/project/person metadata, normalization version, eligibility generation. Keep normalized text separate from original quotations.

`Embedding`: chunk ID, model identity/version, dimensions, distance metric, preprocessing version, vector, index generation. Never compare vectors from unrelated embedding spaces. Page chunks and transcript chunks remain distinguishable. Changes to chunking or embeddings create a rebuildable index generation.

`Dependency`: derived object ID/revision -> source or derived input ID/revision, with relationship type. Resolve derived dependencies transitively to eligible primary sources. No circular provenance. Navigation links may be cyclic; dependency links must be acyclic.

See the shared [embedding-index lifecycle](../../platform/embedding-index.md) for the local default, compatible query encoding, model-change warning and concurrent rebuild/switchover proposal. Embedding changes do not replace source or notebook records.

## Operational entities

`ChangeSet`: operation ID, instruction/source category, read set, expected page versions, proposed operations, supporting refs, policy version, run ID, status, commit revision.

`OperationReceipt`: idempotency key, request hash, committed/no-op/blocked status, changed revisions, visibility, queued work. A reused key with a different request hash is a conflict.

`Job`: type, scope, target source frontier, dependencies, priority, state, lease/fencing token, attempt history, budget, policy version, checkpoint.

`RunTrace`: parent/root run IDs, prompt/model/config versions, tool calls and result identities, policy decisions, timing, measured usage, termination reason. Persist compact operational evidence, not hidden chain-of-thought. Content-rich debugging is opt-in and inherits retention rules.

`Suggestion` and `ActionExecution` are described in [live insights](../insights/live-insights.md). They remain separate from narrative state and from each other.

## Editing operations

Supported internal change operations: create page; replace/insert/retire block; move page; rename page; add/remove link; redirect old address; attach evidence; add temporal relation; invalidate derived artifact. A split or merge is one atomic change set including new pages and redirects. Deletion is a privileged lifecycle operation, not an agent-issued free-form page rewrite.

One organizational parent per page is a proposed baseline. Cross-links allow a page to appear in many contexts without copies. Stable addresses survive heading/title changes. A redirect does not rewrite a pinned historical citation; historical reads return the original version if retained, otherwise an explicit unavailable marker.

## Growth management

Bound orientation and per-call context, not the total historical archive through destructive summary compression. Maintain current context on active pages, move detailed chronology to linked history, deduplicate genuinely equivalent descriptions, and split oversized topics. Preserve rare details in source history. Page count/token limits are measured configuration, not fixed facts about optimal memory.

No source or important condition may disappear simply because it falls outside an extraction schema. No project assignment is better than a confidently wrong assignment. Entity merges require evidence, preserve aliases and merge history, and must be reversible.
