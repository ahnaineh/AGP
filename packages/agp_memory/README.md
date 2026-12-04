# agp_memory

Stores meeting sources and generated notebook pages in the Drift/SQLite memory archive. `MemoryStore` owns revisions and active, excluded, and deleted source state. The archive supports format 4 and rebuilds derived indexes on open when their markers are missing or the format marker is stale.

`ChunkSearchRequest` searches speaker-turn chunks with FTS5 BM25. When semantic chunk scores are supplied, reciprocal rank fusion combines the rankings. `AnswerRun` records the source revisions shown during one read-only run. `publishWithCitations` rechecks cited sources under the write lock before saving an external answer. `MemoryRun` and `SynthesisWorker` handle fenced notebook writes.

```dart
import 'package:agp_memory/agp_memory.dart';

Future<void> printEvidence(MemoryStore store, String runId, String query) async {
  final run = await AnswerRun.start(store, runId: runId);
  final results = await run.search(ChunkSearchRequest(query: query));
  final release = await run.release(results.passages.map((hit) => hit.ref).toList());
  for (final ref in release.current) {
    print('Evidence from ${ref.sourceId} revision ${ref.revision}');
  }
}
```

Pass an open store that already contains sources. From this directory, run `dart pub get --enforce-lockfile` and `dart test`. Use `dart run agp_memory eval-retrieval --benchmark /path/to/benchmark` for a retrieval benchmark. See the [benchmark guide](../../docs/subsystems/memory/evaluation.md).
