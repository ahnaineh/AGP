# Synthesis and maintenance

Status: **detailed memory-subsystem proposal, not approved contracts/tests or implemented behavior**. See the [decision register](../../decisions.md) and [subsystem index](README.md).

**Implemented subset:** the [bounded worker](bounded-synthesis-worker.md) powers [opt-in desktop meeting synthesis](desktop-synthesis.md) for short, finalized meetings. Offline checks cover storage and protocol behavior. This broader semantic design remains proposed.

## Objective

Maintain a useful, accurate, temporally aware understanding of conversations. Preserve rationale, conditions, rejected alternatives, unresolved disagreement, recurring concerns, relationships, and incidental context that may matter later. The task is narrative integration and organization, not just a six-field fact extractor.

Synthesis is lossy and fallible. Original retained sources are independently searchable. Missing information in a page never proves it was not discussed. The system must be able to rediscover and promote previously omitted context when a later question makes it relevant.

## Entry points

- **On-demand update:** a semantic instruction with available source references or an explicit user statement. Prioritize the user's current correction or change.
- **Post-meeting synthesis:** integrate a complete meeting, accounting for later turns that reject earlier proposals.
- **Live checkpoints:** maintain provisional understanding without treating unfinished discussion as final agreement.
- **Maintenance:** resolve duplication, repair links, reorganize large topics, review stale interpretations, and connect related meetings.
- **Time transition:** re-evaluate time-dependent phrasing; never infer completion solely from elapsed time.

All paths share retrieval, proposal validation, commit logic, and policy enforcement. Background jobs do not have a more privileged write path.

## Processing algorithm

### 1. Establish input coverage

Read the target source frontier, transcription state, prior processed frontier, and current processing policy. Enumerate actual changed source revisions. A durable job checkpoint states what was examined; source counts alone do not prove comprehension.

For short meetings, read the full relevant transcript within the configured budget. For long meetings, partition by coherent discussion windows with overlap and retain segment mappings. Each section pass preserves references to qualifications and follow-ups. A meeting-wide reconciliation pass reads the section accounts and can reopen original windows. It must check later discussion before presenting an early proposal as final.

### 2. Locate related understanding

Read orientation and page metadata; search pages and source history by entities, names, dates, and meaning. Do not restrict candidate discovery to a fixed top-level folder. Resolve aliases conservatively; multiple plausible entities remain candidates. New subjects may warrant a page or may remain in a meeting account until useful.

### 3. Develop a proposed revision

Integrate new context into narrative sections. Explain what changed and why when evidence supports it. Preserve disagreement and uncertainty. Current plan sections can be rewritten while history records earlier states. Corrections repair an error; supersession records an actual change in the world. Repetition can strengthen relevance but does not independently establish truth.

The agent may propose new pages, richer detail in existing pages, links between previously separate subjects, historical sections, and structured action projections. It may not invent quotations, derive participant consent from silence, or equate a suggested deadline with an agreement.

### 4. Check source support and organization

Read cited source spans around significant conclusions. Verify IDs/revisions, link targets, and uncertainty labels. Detect duplicated conclusions that only cite one another. Mechanical validation can check reference integrity; it cannot prove semantic entailment. Evidence-sensitive changes need a grounded review step, and their actual quality is measured in evaluation.

### 5. Commit safely

Submit a bounded change set with read-set revisions, source generations, expected page revisions, and reason. The commit service applies it atomically if valid. If sources/pages changed, re-read and regenerate or stop with conflict. Do not blindly replay a stale text patch.

### 6. Refresh derived views

Queue index updates and affected orientation/project views in the same commit transaction. Expose committed page revisions immediately through direct reads and exact/text paths. Do not report a semantic index as fresh until it has applied the relevant revisions.

## Reorganization policy

The synthesis agent can merge duplicate pages, split oversized topics, move detailed past events into history pages, and promote important current context into orientation. Preserve stable IDs and redirects; make these changes reversible through page history.

Do not impose deep folders before the corpus warrants them. Do not create one page per sentence. A parent provides navigation; links express multiple relationships. Archived topics remain discoverable through search and links. Demotion from orientation is not deletion.

Use source-aware deduplication: two records agreeing on wording are not duplicates if they represent separate commitments, different people, or different effective dates. Consolidating descriptions must preserve distinct supporting events and chronology.

## Preventing cumulative summary drift

- Synthesis inputs include primary source refs, not only previous summaries.
- Significant changed assertions trigger primary-source verification.
- Periodic sampled audits compare memory blocks against the underlying archive.
- A new user question can trigger retrieval beyond the current notebook; omitted information may be integrated through a separate authorized update.
- Search does not silently rewrite memory. It may return a `maintenance_hint`; the scheduler can later investigate it.
- Keep generated outputs distinguishable from user speech; do not recursively treat generated summaries as new independent evidence.
- Derived claims that cannot survive source correction are invalidated instead of carried forward as trusted prose.

## Provisional state and promotion

Live interpretations are marked provisional and anchored to a source frontier. Finalization requires reviewing subsequent relevant discussion, not just waiting for a timer. Meeting end is a useful checkpoint, not proof that every issue was resolved. Background synthesis promotes only supported understanding; unresolved conditions remain visible.

## Scheduling and cost

Coalesce repeated triggers for the same scope. Prioritize foreground corrections, new completed meetings, and invalidated active pages. Broader maintenance has a separate budget and can be paused without making the source store inaccessible. Select maintenance based on change, fragmentation, stale dependencies, and demonstrated retrieval gaps rather than rereading the entire archive every night.

Initial size thresholds, per-job token budgets, and review cadence are experiment parameters. Test whether maintenance improves held-out question quality and navigation enough to justify added compute. A larger notebook is not inherently a better notebook.

## Required synthesis outputs

Every run records covered source frontier; changed page/block revisions; new or changed relationships; unresolved ambiguity; invalidations; queued follow-up work; provider/prompt/config identities; cost/usage; and termination reason. The user-facing receipt summarizes the effect without exposing hidden reasoning or implying external actions occurred.
