# Retrieval and context assembly

Status: **source-level lexical/chunk-vector/fusion reference implemented; broader context assembly and semantic behavior below remain proposals**. See the [decision register](../../decisions.md) and [subsystem index](README.md).

The [embedding checkpoint](../../platform/embedding-index.md#implemented-checkpoint) documents the implemented API, eligibility/coverage fences and limits. The [demo](../../demos/hybrid-retrieval.md) reports synthetic retrieval mechanics, with no real embedding model selected.

## Relationship between the mechanisms

The Memory agent plans investigation. Exact/text search finds strings and terms. Embedding search finds related meaning. Metadata narrows eligible material. Link traversal follows notebook organization and evidence. RAG is the overall process of retrieving context and using it to produce a grounded answer; it is not synonymous with vector search.

Both source chunks and synthesized page blocks are searchable. Pages provide accumulated understanding; sources preserve details and verify interpretation. Rank and label them separately so repeated synthesized statements do not overwhelm their primary evidence.

## Query process

1. Resolve explicit scope and trusted policy. Interpret relative dates against request timezone/time; distinguish that from relative dates inside source speech.
2. Classify the evidence needed: literal lookup, semantic explanation, current state, chronology, first/last/count, comparison, or uncertain premise.
3. Start with direct lookup when possible. Otherwise use scoped lexical and vector candidate retrieval plus orientation/page links as useful entry points.
4. Merge and deduplicate candidates by source identity/span, not just similar text. Rank by relevance, source type, requested temporal meaning, and evidence health.
5. Read full relevant blocks and surrounding transcript turns. Expand across a topic boundary if qualifications or replies require it.
6. Seek disconfirming or newer evidence when asserting current state or a resolution.
7. Return findings with evidence, uncertainty, scope, freshness, coverage limitations, and investigation trace summary.

The agent may reformulate searches and follow links within the allocated budget. It must not repeat an equivalent query without a stated new purpose. On exhaustion, return useful partial findings and unresolved gaps instead of fabricating completeness.

## Candidate retrieval

Exact identifiers, quotations, timestamps, and named references should remain eligible even when embeddings rank them poorly. A lexical branch can use normalized terms, phrase matching, aliases, and optional typo handling. Preserve original text for citation. Multilingual normalization and Arabic/Latin name aliases require evaluation rather than assuming an English tokenizer is sufficient.

Vector retrieval operates only within the selected embedding generation using its compatible query encoder. The default is one same-machine embedding model independent of chat-model selection; see [embedding lifecycle](../../platform/embedding-index.md). The current source-only reference uses exact cosine for evaluation. An approximate index is an optimization that must demonstrate acceptable recall with filtering. Retrieval parameters and rank fusion weights are configuration. Reciprocal-rank fusion is a candidate baseline, not a selected universal optimum.

Apply eligibility/processing-policy constraints before content is sent to a reranker or model. Recheck results at release time to handle deletion/revocation during a run. A shared index must not let unrelated private sources influence returned snippets or model context.

## Temporal and exhaustive questions

For “latest agreed deadline,” inspect agreement, conditions, and later relevant sources. Merely sorting mentions newest-first is insufficient. For historical questions, respect the requested as-of time and distinguish source event time from ingestion time.

For “first literal mention,” enumerate eligible literal matches within the declared corpus, order by absolute event timestamp (with uncertainty/ties recorded), and inspect earliest context. Sorting by meeting start alone can be wrong for overlapping meetings; use the segment's actual timestamp.

For “first discussion of a concept,” there is no reliable completeness proof from a top-k semantic result. State “earliest found” unless a defined exhaustive adjudication procedure covers the specified corpus. “No evidence found” is not equivalent to “never happened.”

For counts, specify the unit: literal occurrences, turns, meetings, or adjudicated discussions. Deduplicate overlapping chunks. A retrieval result count is not the count of real-world events. Return corpus gaps and ingestion lag separately from semantic uncertainty.

## Freshness and read-your-writes

Each response includes source, notebook, and index visibility information. A client may pass `min_commit_revision` from an update receipt. The service must satisfy it through authoritative reads/text fallback or return explicit lag; it must not quietly answer from older pages.

Watermarks report processed revisions, not guarantees that the agent found all relevant concepts. One scalar sequence is meaningful only for a specified store/stream; per-source dependency maps remain authoritative for whether a derived assertion is current.

## Evidence package

Return concise findings, each with evidence IDs and qualification. Evidence includes source kind, stable source ID, revision, optional block/span, exact quote when provided, recorded time, and speaker attribution state where relevant. Page evidence should expose a path to primary support for consequential factual assertions. Evidence references are validated by code; their interpretation is evaluated separately.

Return a short `searched` description, unresolved gaps, coverage class (`partial`, `scoped_exact`, `not_established`), and termination reason. Do not return private hidden reasoning. The main assistant can use the gaps to make a purposeful second call.

## Main-assistant context assembly

Use a small relevant orientation plus current conversation and selected evidence. Do not inject the entire notebook. Allocate context to evidence before optional verbose summaries. If truncation occurs, preserve provenance and explicit limitations; never truncate a negation/condition away from its assertion.

Multiple memory calls share a root budget, deadline, and deduplication cache. Cached results are keyed by scope, source/notebook revisions, policy version, embedding generation, and query configuration; deletion/updates invalidate them. The host must revalidate evidence if the user acts on an older response.

## Search/update separation

`memory.search` is read-only with respect to semantic memory. Operational counters and traces are permitted; rewriting pages is not. It may produce maintenance suggestions for the scheduler. `memory.update` may search internally but only commits explicit source-grounded changes through the write path. Search outputs do not automatically become new facts.
