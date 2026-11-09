# Embedding model and index lifecycle

Status: **one local default, replaceable interface and deliberate model migration agreed; exact model, runtime, schemas and migration implementation proposed**.

## Product decision

Use one active, tested local embedding model per memory library, independent of the model used for chat or synthesis. Inference runs on the user's own machine through the application-managed model platform. A large provider/model picker is not needed for the first release. Keep a replaceable embedding interface so models can be evaluated or upgraded and an API option can be added later if explicitly selected.

Changing Claude/Gemini/OpenAI/local chat models does not rebuild embeddings. Changing the embedding model or incompatible encoding configuration generally does. The old vectors remain valid with the old encoder; they are not intrinsically corrupted. They must not be searched using an incompatible new query encoder, even if vector dimensions match. The query/document encoding modes must follow the selected model's documented compatible scheme. [Migration guidance](https://www.mongodb.com/docs/voyageai/tutorials/migrate-embedding-model/).

Embeddings are derived search artifacts, not the memory itself. Original transcripts, notebook revisions and chat events remain application-owned records. Rebuilding vectors does not rerun ASR or rewrite narrative memory. Exact/text lookup stays available independently of vector search.

## Agreed user experience

Before a model change, explain the consequence in plain language:

> Changing the embedding model requires rebuilding the semantic search index. Your recordings, transcripts and memory remain intact. Rebuilding uses local compute and may take some time.

Keep the old model and index serving search while building a replacement. Switch after the new index is ready. If disk space prevents retaining both, offer an explicit rebuild-in-place choice that explains semantic search will be unavailable until completion; exact/text search can continue. Do not silently take that destructive-index shortcut. Wording and progress UI are drafts, while the warning and continuity principle are agreed.

## Proposed index identity

Track an immutable generation/profile identity alongside model artifact/revision, runtime/quantization configuration where relevant, dimensions, normalization and distance metric, tokenizer/preprocessing version, query/document instructions and chunking version. Also track source/page revisions, eligibility, input text hashes and coverage. A model display name or dimension count alone does not identify a compatible vector space.

Changing the serving provider for the exact same model does not automatically prove incompatibility or compatibility; verify encoding equivalence. Default to a new generation if compatibility is not established. Do not silently reuse vectors after a changed model artifact, prefix, normalization or dimension setting.

## Proposed rebuild protocol

1. Validate the target artifact, model capabilities, free space and processing policy. Record the user's requested migration mode. The active profile remains unchanged.
2. Create a separate target generation and record a source frontier. Build vectors in bounded, resumable batches from eligible original chunk text and referenced revisions.
3. Record ingestion, corrections and deletions that arrive during the build. Catch up the target generation from that change log; never reactivate deleted/stale text. The old generation remains eligible only for current, permitted source revisions.
4. Validate dimensions/configuration, coverage, source eligibility and retrieval behavior. Synthetic/held-out retrieval checks should detect a model that builds successfully but retrieves poorly. Thresholds remain open.
5. Use a transaction/version fence to activate a consistent target profile and generation. Queries bind to that pair for their duration; never change the query encoder halfway through a search. New writes target the new generation after activation, with defined eventual-indexing behavior.
6. Retire the old generation/model only when no queries need them and the recovery policy allows removal. A retained generation is not a guaranteed fresh rollback target: reconcile new writes and deletions before using it again.

Failures, cancellation or restart must not publish a partially built index as complete. Preserve progress and report coverage truthfully. Rebuild-in-place explicitly loses vector-search availability and needs its own recovery state. Keep resource scheduling independent from the foreground chat model so an embedding upgrade cannot monopolize the machine unnoticed.

## Evaluation and selection

Select the default through retrieval quality on representative meeting examples and target-machine resource measurements. Include paraphrases, exact names/identifiers, temporal qualifiers, rare details, mixed-language/code-switched text where relevant, and source/page distinctions. Compare against lexical search and test both indexing throughput and interactive query latency. RAM/CPU/GPU requirements, model download size and license/distribution suitability also matter.

Future evaluation should verify cross-generation query rejection, chat-model changes without re-embedding, interrupted migration, concurrent source changes, deletion during rebuild, insufficient disk, and explicit in-place downtime. These are proposed scenarios, not newly approved or implemented test fixtures. [Memory evaluation](../subsystems/memory/evaluation.md) retains the isolated retrieval protocol.

No embedding model or vector extension has yet been selected. Drift/SQLite is selected; FTS5 and an exact-vector reference remain the initial search recommendations, with approximate/vector-extension optimization determined by measurement.
