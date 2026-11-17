import 'dart:convert';
import 'package:agp_memory/agp_memory.dart';
import 'synthetic_chunk_encoder.dart';

Future<void> main() async {
  final store = MemoryStore.inMemory();
  final encoder = SyntheticChunkEncoder();
  try {
    await store.ingest(
      SourceInput(
        eventId: 'demo-1',
        sourceId: 'demo',
        revision: 1,
        kind: SourceKind.userMessage,
        content: 'abc😀def! tail',
        recordedAt: DateTime.utc(2026, 11, 17),
        ingestedAt: DateTime.utc(2026, 11, 17),
        finalized: true,
      ),
    );
    var coverage = await buildEmbeddingBatch(
      store,
      'chunk-demo',
      encoder,
      limit: 1,
      chunkLimit: 1,
      tokenLimit: 6,
    );
    print(jsonEncode({'partial': coverage.toJson()}));
    while (!coverage.complete) {
      coverage = await buildEmbeddingBatch(
        store,
        'chunk-demo',
        encoder,
        limit: 1,
        chunkLimit: 1,
        tokenLimit: 6,
      );
    }
    await store.activateEmbeddingGeneration('chunk-demo');
    final run = await MemoryRun.start(store, runId: 'chunk-demo');
    final result = await run.retrieve(
      'fixture',
      mode: RetrievalMode.vector,
      queryVector: await encoder.encodeQuery('fixture'),
    );
    print(
      jsonEncode({
        'complete': result.coverage!.toJson(),
        'hits': [
          for (final hit in result.hits)
            {
              'source_id': hit.source.input.sourceId,
              'source_revision': hit.source.input.revision,
              'full_source': hit.source.input.content,
              'score': hit.score,
              'matching_chunks': hit.matchingChunks
                  .map((c) => c.toJson())
                  .toList(),
            },
        ],
      }),
    );
    await run.finish();
  } finally {
    await store.close();
  }
}
