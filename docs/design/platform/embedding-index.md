# Embedding model and index lifecycle

The Linux x64 desktop bundles a pinned multilingual E5 small CPU model. The [local runtime](../../../packages/agp_local_embeddings/README.md) verifies and opens the model and its tokenizer. The [memory encoder](../../../packages/agp_memory_embeddings/README.md) identifies its model, runtime, preprocessing, and token limits and produces query and document vectors.

The desktop looks for the shipped model beside the executable. Settings › Advanced › Embedding model can switch to multilingual E5 base or BGE-M3. Those models download on request from pinned Hugging Face commits and are verified by SHA-256 before use. Vectors from different models are not comparable, so a switch builds a new index generation in staging. The old generation stays until the new one is complete, and keyword search keeps working meanwhile. The selected model is saved in `embeddings.json`. Settings shows index status when it needs attention and offers a retry. Indexing and query encoding happen on the same machine. Changing the chat model does not change the embedding profile.

The memory store builds index generations over eligible source revisions. The desktop reports coverage while a build runs. It can serve the active generation while building a replacement where the active model remains available. Corrections, exclusion, and deletion affect which revisions can be returned. The archive retains its original text separately from the index.

At query time, the desktop obtains local semantic chunk scores. The memory store combines the semantic and FTS5 BM25 ranks with reciprocal rank fusion. Lexical search remains available when there is no semantic score. See [retrieval](../subsystems/memory/retrieval.md).
