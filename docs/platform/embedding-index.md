# Embedding model and index lifecycle

Status: **source-level retrieval with durable chunk indexing, profile/generation lifecycle and exact hybrid retrieval implemented; actual local model/runtime selection and production migration UX remain open**.

## Implemented checkpoint

`packages/agp_memory` persists immutable SHA-256 profiles, staged generations and one active generation. Schema v3 adds chunk manifests and vectors; upgrades from v1 and v2 preserve original records, receipts, profiles and legacy vectors. A profile without `chunking` retains exactly the v1 `whole-source-v1` JSON/hash and behavior. Its coverage is explicitly `legacy_rows`: a row is **not proof that a legacy encoder avoided truncation**. No legacy vectors are silently converted into chunks.

A profile with `ChunkingProfile` serializes as profile v2. The identity adds `scalar-pack-v1`, tokenizer identity, prepared-input format identity, maximum prepared tokens and maximum UTF-16 units, alongside the existing model/runtime/configuration, instructions, dimensions and normalization. Changing any encoding-affecting behavior requires a new profile/generation. `ChunkEmbeddingEncoder` injects preparation/token counting and prepared encoding; no model, tokenizer, runtime, download or provider is selected implicitly.

`planEmbeddingChunks` deterministically packs Unicode scalars into non-overlapping, half-open UTF-16 spans covering the entire source. It extends a chunk until the first candidate exceeds the prepared-token or UTF-16 bound; it does not assume token counts are monotonic or promise maximal packing. Empty sources have one formatted chunk. A scalar plus formatting that cannot fit is an explicit `input_too_large` error. Surrogate pairs remain intact; combining/grapheme clusters and sentence boundaries may be split. Store validation rejects gaps, overlap, invalid offsets, pair splits, inconsistent substring hashes and token bounds.

A full source plan is persisted atomically before inference. Its immutable manifest hash binds profile, source revision/content hash, ordered spans, substring hashes, prepared-input hashes and token counts. Prepared hashes include the exact formatted input string, count, tokenizer and format identity. Preparation must include document instructions, prefixes and special-token overhead; hosts must not add unreported formatting later. Encoding explicitly acknowledges consumed input hash/count and truncation status. Preparation or encoding reporting truncation is rejected, even with a valid vector. The store cannot independently prove an injected tokenizer/encoder is truthful, validate model capacity, or infer hidden token IDs. Query encoding retains the existing host-owned `encodeQuery`/`ProfileVector` contract; there is no new prepared-query or query-truncation proof.

`buildEmbeddingBatch` retains `limit` as a source budget (default 32, maximum 100), chunk dispatch (default 128, maximum 10,000) and prepared-token dispatch (default 32,768, maximum 10,000,000) budgets for v2 chunk profiles. V1 follows its existing source-only path. Chunk planning now has explicit admission and batch-wide work bounds:

- `maxSourceBytes`: 65,536 UTF-8 content bytes per source by default, maximum 1,048,576. SQLite checks content byte length before the source payload is decoded. An oversized pending candidate fails the batch with `input_admission_exceeded`; it is never silently skipped or reported indexed. Split the original upstream or explicitly raise admission.
- `planningPreparationLimit`: at most 32,768 planner preparation calls per batch by default, maximum 2,000,000. Dispatch preparation calls are separate and bounded by `chunkLimit`.
- `planningChunkLimit`: at most 8,192 planned chunks per batch by default, maximum 262,144. Planning budgets are shared across all selected sources, rather than reset for each source.

`planEmbeddingChunks` exposes equivalent standalone bounds (`preparationLimit` and `chunkLimit`). Exhaustion raises `planning_budget_exceeded` without inserting a partial manifest. Earlier completed sources/chunks remain durable. Retrying with unchanged insufficient budgets repeats the bounded failed plan; hosts must split the original or deliberately raise budgets. These are operation/input bounds, not a wall-clock deadline: injected preparation can take arbitrary time, and prefix packing still tests scalars up to `maxUtf16Units`.

The source plan is inserted atomically once. Resumes, including after process restart, reuse its persisted immutable spans and prepare only missing dispatched chunks, checking exact prepared hash/count before inference. The pending chunk fetch is limited by the remaining dispatch count. Completed chunks are never dispatched again by a serial resumed builder. Only the source count and admitted content bytes bound source snapshot loading; this is not streaming source decoding. Set a batch token budget at least as large as the next chunk to make progress; the builder stops rather than skipping that chunk. Concurrent builders can duplicate inference, but cannot overwrite different completed vectors.

The builder verifies immutable revision content once per source snapshot, then rechecks head eligibility/revision/generation, policy and writable generation using lightweight indexed metadata queries before preparation, immediately before dispatch (preparation can yield), and transactionally before persistence. Correction, exclusion and deletion remove legacy vectors, manifests and chunk vectors from **all** generations in the same source mutation transaction. Cancellation deletes staging artifacts. Races fail with explicit errors; no stale chunk becomes current. This is logical derived-artifact deletion, not physical SQLite/WAL/backup erasure. Old profile/generation metadata remains for audit; automatic retirement/model-file cleanup remains open.

Coverage counts fully indexed **sources**, with separate planned sources, unplanned sources, partial sources, planned chunks and indexed chunks. Unknown chunk counts for unplanned sources are not estimated. Only a manifest with exactly the expected chunks and every vector present counts as indexed. Activation checks complete current coverage under the SQLite writer lock before switching the active pointer. The old active generation serves while replacement staging builds; retired generations cannot reactivate. Active coverage can become partial after new writes, with lexical retrieval still available. Hosts schedule catch-up explicitly.

Semantic retrieval groups chunk count/vector completeness once per eligible manifest and then joins its chunk vectors, avoiding per-chunk correlated completeness scans. It scans only fully indexed current sources, computes **maximum chunk cosine per source before candidate limiting and RRF**, and returns one `RetrievalHit` per source. Ties use stable source IDs. Each hit retains the full `SourceSnapshot` and source-level citations/provenance, with an additive immutable `matchingChunks` list of at most three best span/score records (ties by ordinal). Metadata contains no chunk text. Lexical token overlap remains independent and can retrieve partially indexed/unplanned sources. Meeting/time filters apply before ranking. Exact cosine and lexical scans remain reference implementations, not ANN/FTS5 performance claims.

Serving vector additions and activation advance the store sequence; `MemoryRun.retrieve` retains its observation fence, full-source provenance ledger, shared budget/cancellation and required `finish()` release. The new metadata does not authorize narrowed or historical source reads. `agp_agent` is unchanged by this implementation. The parallel [bounded agent hybrid capability](../../packages/agp_agent/README.md#opt-in-hybrid-source-retrieval) has now landed on main and can consume the same source-level hits; exposing the additive chunk metadata through its tool is separate integration work. Literal `agp_find_sources` remains unchanged. Hosts should recover the active profile after restart, inject the compatible query encoder, preserve source-level gateway reads, and treat matching spans as orientation only.

See the [chunk demo and verification](../demos/chunk-indexing.md) and [legacy hybrid demo](../demos/hybrid-retrieval.md). All vectors and token counting here are synthetic. Real-model quality/capacity, held-out retrieval acceptance, disk-full injection, physical purge, bounded host-call latency, managed artifact validation, model licensing, automatic scheduling, in-place rebuild UX, page embeddings, overlap/expansion, reranking and language-specific segmentation remain open.

## Product decision

Use one active, tested local embedding model per memory library, independent of the model used for chat or synthesis. Inference runs on the user's own machine through the application-managed model platform. A large provider/model picker is not needed for the first release. Keep a replaceable embedding interface so models can be evaluated or upgraded and an API option can be added later if explicitly selected.

Changing Claude/Gemini/OpenAI/local chat models does not rebuild embeddings. Changing the embedding model or incompatible encoding configuration generally does. The old vectors remain valid with the old encoder; they are not intrinsically corrupted. They must not be searched using an incompatible new query encoder, even if vector dimensions match. The query/document encoding modes must follow the selected model's documented compatible scheme. [Migration guidance](https://www.mongodb.com/docs/voyageai/tutorials/migrate-embedding-model/).

Embeddings are derived search artifacts, not the memory itself. Original transcripts, notebook revisions and chat events remain application-owned records. Rebuilding vectors does not rerun ASR or rewrite narrative memory. Exact/text lookup stays available independently of vector search.

## Agreed user experience

Before a model change, explain the consequence in plain language:

> Changing the embedding model requires rebuilding the semantic search index. Your recordings, transcripts and memory remain intact. Rebuilding uses local compute and may take some time.

Keep the old model and index serving search while building a replacement. Switch after the new index is ready. If disk space prevents retaining both, offer an explicit rebuild-in-place choice that explains semantic search will be unavailable until completion; exact/text search can continue. Do not silently take that destructive-index shortcut. Wording and progress UI are drafts, while the warning and continuity principle are agreed.

## Encoding identity requirements

Track an immutable generation/profile identity alongside model artifact/revision, runtime/quantization configuration where relevant, dimensions, normalization and distance metric, tokenizer/preprocessing version, query/document instructions and chunking version. Also track source/page revisions, eligibility, input text hashes and coverage. A model display name or dimension count alone does not identify a compatible vector space.

Changing the serving provider for the exact same model does not automatically prove incompatibility or compatibility; verify encoding equivalence. Default to a new generation if compatibility is not established. Do not silently reuse vectors after a changed model artifact, prefix, normalization or dimension setting.

## Target production rebuild protocol

1. Validate the target artifact, model capabilities, free space and processing policy. Record the user's requested migration mode. The active profile remains unchanged.
2. Create a separate target generation and record a source frontier. Build vectors in bounded, resumable batches from eligible original chunk text and referenced revisions.
3. Record ingestion, corrections and deletions that arrive during the build. Catch up the target generation from that change log; never reactivate deleted/stale text. The old generation remains eligible only for current, permitted source revisions.
4. Validate dimensions/configuration, coverage, source eligibility and retrieval behavior. Synthetic/held-out retrieval checks should detect a model that builds successfully but retrieves poorly. Thresholds remain open.
5. Use a transaction/version fence to activate a consistent target profile and generation. Queries bind to that pair for their duration; never change the query encoder halfway through a search. New writes target the new generation after activation, with defined eventual-indexing behavior.
6. Retire the old generation/model only when no queries need them and the recovery policy allows removal. A retained generation is not a guaranteed fresh rollback target: reconcile new writes and deletions before using it again.

Failures, cancellation or restart must not publish a partially built index as complete. Preserve progress and report coverage truthfully. Rebuild-in-place explicitly loses vector-search availability and needs its own recovery state. Keep resource scheduling independent from the foreground chat model so an embedding upgrade cannot monopolize the machine unnoticed.

## Evaluation and selection

Select the default through retrieval quality on representative meeting examples and target-machine resource measurements. Include paraphrases, exact names/identifiers, temporal qualifiers, rare details, mixed-language/code-switched text where relevant, and source/page distinctions. Compare against lexical search and test both indexing throughput and interactive query latency. RAM/CPU/GPU requirements, model download size and license/distribution suitability also matter.

The deterministic tests now cover cross-profile rejection, interrupted/resumed batches, source changes and deletion during rebuild, atomic activation, policy changes and v1 migration. Chat model identity is absent from the index profile by construction. Real-model compatibility, insufficient disk and explicit in-place downtime still need validation. [Memory evaluation](../subsystems/memory/evaluation.md) retains the isolated retrieval protocol.

No embedding model or vector extension has yet been selected. Drift/SQLite is selected; the exact-vector reference is implemented, while FTS5 remains a potential lexical optimization, with approximate/vector-extension optimization determined by measurement.
