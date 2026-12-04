# Memory data model

`MemoryStore` uses Drift/SQLite archive format 4 (`PRAGMA user_version`, mirrored in `derived_indexes`). The store writes the header itself, inside the transaction that creates the archive or rebuilds its indexes. If a derived-index marker is missing or the format marker is stale, the store drops the derived tables (`retrieval_chunks`, `retrieval_fts`, `embedding_plans`, `embedding_spans`, `derived_indexes`, `derived_index_skips`) and rebuilds them from `source_versions`.

| Type | Role |
| --- | --- |
| `Meeting` | Stable identity, title, start time, and timezone. |
| `SourceInput`, `SourceSnapshot` | A typed original at an exact revision, with recorded time, text and lifecycle state. |
| `SourceRef` | Source ID and revision with optional half-open UTF-16 offsets into the original text. |
| `ChunkPassage`, `SourceWindow` | Search hit or original text excerpt with a source reference. |
| `PageDraft`, `PageSnapshot` | Generated notebook content with blocks and supporting evidence. |
| `JobLease`, `CommitReceipt` | Synthesis ownership and durable write outcome. |

Current active revisions are searchable. Corrections create new revisions. Superseded retained originals can still support historical citations. Excluding or deleting a source makes it unavailable to answering and affects dependent pages and indexes.

User meeting notes, personal memory, and the chat journal are desktop-owned stores. A saved answer is a record of what the assistant returned. Its citations point back to the primary evidence.

See [retrieval](retrieval.md), [synthesis](synthesis.md), and [storage layout](../../platform/storage-and-lifecycle.md).
