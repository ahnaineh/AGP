# Embedding model and index lifecycle

Status: **source-only durable profile/generation lifecycle and exact hybrid retrieval implemented; actual local model/runtime selection and production migration UX remain open**.

## Implemented checkpoint

`packages/agp_memory` now persists immutable SHA-256 profile identities, staged generations, per-current-source vectors and one active generation. Schema v2 upgrades v1 without replacing authoritative records. The profile explicitly includes artifact/revision, runtime configuration identity, quantization, dimensions, normalization, cosine metric, preprocessing/tokenizer version and query/document instructions. The only implemented chunking mode is `whole-source-v1`: each existing source record is one embedding unit. A host must include all encoding-affecting runtime/tokenizer settings in those identities; the store cannot prove that an injected encoder obeys its declared profile.

`EmbeddingEncoder` is a host capability with separate query/document methods. Nothing selects, downloads, launches or calls a model implicitly. `buildEmbeddingBatch` processes at most 32 missing current originals by default (maximum 100), performs inference outside transactions and persists each finished item independently. `createEmbeddingGeneration` resumes an identical ID/profile without discarding progress. Input revision, text hash, profile, dimensions, finite/nonzero vector values, declared unit normalization and the builder's captured policy version are checked before persistence. Duplicate completed items must have identical vector values.

The build frontier is recorded for audit; catch-up uses authoritative current heads rather than a separate index change-log consumer. Ingestion/correction, exclusion and deletion remove that source's vectors from **all** generations in the same transaction as the source mutation. Pending work therefore includes new/current revisions and can never publish an old inference result after a correction or deletion. Excluded/deleted sources are filtered before scoring. This is logical derived-artifact deletion, not a physical SQLite/WAL/backup erasure guarantee.

`activateEmbeddingGeneration` holds the SQLite writer lock while checking complete current coverage and switching the pointer. Staging cannot serve vector queries; the old active generation continues serving eligible vectors during a build. Active coverage can become partial after new writes; retrieval reports eligible/indexed counts, build frontier and observed sequence. Hosts schedule bounded catch-up batches explicitly. `activeEmbeddingCoverage` and `embeddingProfileForGeneration` recover serving identity/configuration after restart. A missing index permits lexical hybrid fallback with null semantic coverage; a present index requires an explicitly matching query vector. Wrong-profile vectors fail even when dimensions match. Exact lookup remains independent.

Activation and serving-vector additions advance the store sequence. `MemoryRun.retrieve` executes inside its existing observation fence, records returned source revisions in the provenance ledger, shares its call/cancellation budget and requires `finish()` before release. A model switch or catch-up during a run invalidates that run rather than changing its encoder mid-investigation. Retired generations cannot be reactivated; start a new generation and rebuild against current sources. Cancelling staging removes its vectors. Old profile/generation metadata remains for audit; automatic retirement cleanup and model-file lifetime management are not implemented.

The retrieval reference scans eligible current sources, filters meeting IDs and inclusive-from/exclusive-before event timestamps before ranking, ranks lexical token-set overlap and exact cosine separately, then applies configurable reciprocal-rank fusion (default weights 1/1, rank constant 60, 100 candidates per branch). Stable source IDs break ties; one current revision per source deduplicates the branches. Unicode letter/number tokenization preserves hyphenated identifiers, but aliases, language-specific segmentation and relevance tuning are unvalidated. This is a reproducible reference, not an FTS5/ANN performance claim. Page indexing/ranking, chunk expansion, temporal interpretation, reranking and semantic completeness remain outside this checkpoint. Existing agent `agp_find_sources` remains literal; hosts can opt into `MemoryRun.retrieve` directly or inject the [bounded agent hybrid capability](../../packages/agp_agent/README.md#opt-in-hybrid-source-retrieval), which adds a separate tool without changing literal lookup.

See the [demo and observed results](../demos/hybrid-retrieval.md). Synthetic vectors prove storage, fences and fusion mechanics only. Activation checks structural coverage, not retrieval quality; a future real-model acceptance gate must use representative held-out retrieval/resource measurements before choosing the default. Disk-full injection, managed artifact validation, scheduler limits, model licensing, in-place rebuild/downtime UX and physical purge audit remain unimplemented.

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
