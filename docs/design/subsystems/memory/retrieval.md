# Chunk retrieval

The store splits original text into windows of consecutive speaker turns. It recognizes speaker labels and timestamps through character scanning. Chunks retain offsets into the canonical revision. When a source already identifies one speaker, that source can supply the speaker label directly.

`ChunkSearchRequest` supports a text query, exact phrase matching, meeting/speaker/source filters, and recorded or meeting-relative time bounds. FTS5 BM25 ranks lexical candidates. Optional semantic scores are keyed by source ID and chunk index. Reciprocal rank fusion combines the two rankings. The desktop uses its [local E5 index](../../platform/embedding-index.md) for those semantic scores.

The assistant can broaden or narrow its query and open surrounding original text via `AnswerRun.readSource`. Search hits include meeting metadata and exact original spans. A stored summary can orient a search. The original is the evidence to inspect for qualifications, changes, and dates.

Use [retrieval evaluation](../../../evaluation/retrieval.md) to measure how often ranked chunks cover the expected evidence.
