# Answer runs and citation release

Start one `AnswerRun` per answer. It exposes read-only chunk search, meeting listings, original-source windows, and notebook reads. Searching or opening originals records their revision identities. The trace records operation status without the query or evidence text.

The assistant issues handles for delivered evidence. After the model picks citations, `AnswerRun.release` closes the run and reports current, superseded, and withdrawn source references. The assistant withholds answers citing withdrawn sources and marks superseded references as historical. The desktop checks withdrawn references again in `MemoryStore.publishWithCitations` under the archive write lock. Citation inspection also checks the source's state at reopen time.

A [separate benchmark](../../../evaluation/retrieval.md) loads a fresh archive and scores ranked retrieval. Generated summaries use the [synthesis writer](bounded-synthesis-worker.md).
