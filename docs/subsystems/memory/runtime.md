# Memory runtime and consistency

The store uses SQLite transactions for archive writes. Adding or correcting source material updates the current searchable revision. Exclusion or deletion changes eligibility and invalidates dependent content.

A foreground `AnswerRun` can continue through unrelated archive writes. It checks processing policy and cancellation. On release it checks cited revisions, and the desktop checks them again while holding the memory write lock before saving to chat.

A background `MemoryRun` runs against a guarded source and policy snapshot and, when used by the worker, a job lease. It validates the read set and proposal on commit. Intervening evidence changes or lease loss can invalidate the write. See the [worker contract](bounded-synthesis-worker.md).

The database uses schema version 1. Embedding generation changes are separate from database schema changes. See the [embedding lifecycle](../../platform/embedding-index.md).
