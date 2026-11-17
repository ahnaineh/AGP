import 'dart:io';
import 'package:agp_memory/agp_memory.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';
import '../../example/synthetic_chunk_encoder.dart';
import 'embedding_index_test.dart' show source, fails;

class _Queries extends QueryInterceptor {
  final selects = <String>[];
  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    selects.add(statement);
    return executor.runSelect(statement, args);
  }
}

class _CountingEncoder extends SyntheticChunkEncoder {
  int preparations = 0;
  @override
  Future<PreparedEmbeddingInput> prepareDocument(String text) {
    preparations++;
    return super.prepareDocument(text);
  }
}

void main() {
  test(
    '128000 bytes: admission precedes source decoding and preparation',
    () async {
      final queries = _Queries();
      final store = MemoryStore.withExecutor(
        NativeDatabase.memory().interceptWith(queries),
      );
      final encoder = _CountingEncoder();
      try {
        await store.ingest(source('s', content: 'a' * 128000));
        for (var i = 0; i < 2; i++) {
          queries.selects.clear();
          await expectLater(
            buildEmbeddingBatch(
              store,
              'g',
              encoder,
              limit: 1,
              chunkLimit: 1,
              tokenLimit: 6,
            ),
            fails('input_admission_exceeded'),
          );
          expect(
            queries.selects.where(
              (q) => q.startsWith('SELECT * FROM source_versions'),
            ),
            isEmpty,
          );
          expect(encoder.preparations, 0);
          final coverage = await store.embeddingCoverage('g');
          expect(coverage.unplannedSources, 1);
          expect(coverage.plannedChunks, 0);
          expect(coverage.indexedChunks, 0);
        }
      } finally {
        await store.close();
      }
    },
  );
  test(
    'preparation and chunk planning budgets publish no partial manifest',
    () async {
      for (final chunkBound in [false, true]) {
        final store = MemoryStore.inMemory();
        final encoder = _CountingEncoder();
        try {
          await store.ingest(source('s', content: 'a' * 100));
          await expectLater(
            buildEmbeddingBatch(
              store,
              'g',
              encoder,
              planningPreparationLimit: chunkBound ? 100 : 7,
              planningChunkLimit: chunkBound ? 1 : 100,
            ),
            fails('planning_budget_exceeded'),
          );
          expect(encoder.preparations, chunkBound ? 5 : 7);
          expect(encoder.calls, 0);
          final coverage = await store.embeddingCoverage('g');
          expect(coverage.plannedChunks, 0);
          expect(coverage.complete, isFalse);
        } finally {
          await store.close();
        }
      }
    },
  );
  test('planning budget is shared across batch sources', () async {
    final store = MemoryStore.inMemory();
    final encoder = _CountingEncoder();
    try {
      await store.ingest(source('a', content: 'abcd'));
      await store.ingest(source('b', content: 'abcd'));
      await expectLater(
        buildEmbeddingBatch(store, 'g', encoder, planningPreparationLimit: 6),
        fails('planning_budget_exceeded'),
      );
      expect(encoder.preparations, 7); // Six planner calls plus one dispatch.
      expect(encoder.calls, 1);
      final coverage = await store.embeddingCoverage('g');
      expect(coverage.indexed, 1);
      expect(coverage.unplannedSources, 1);
    } finally {
      await store.close();
    }
  });
  test(
    'resume reuses plan and scalar fences do not decode full source',
    () async {
      final queries = _Queries();
      final store = MemoryStore.withExecutor(
        NativeDatabase.memory().interceptWith(queries),
      );
      final encoder = _CountingEncoder();
      try {
        await store.ingest(source('s', content: 'a' * 400));
        queries.selects.clear();
        final first = await buildEmbeddingBatch(
          store,
          'g',
          encoder,
          chunkLimit: 1,
        );
        expect(first.plannedChunks, 100);
        expect(encoder.preparations, 500);
        expect(
          queries.selects.where(
            (q) => q.startsWith('SELECT * FROM source_versions'),
          ),
          hasLength(1),
        );
        expect(
          queries.selects.where(
            (q) => q.startsWith('SELECT content FROM source_versions'),
          ),
          hasLength(1),
        );
        final before = encoder.preparations;
        queries.selects.clear();
        final second = await buildEmbeddingBatch(
          store,
          'g',
          encoder,
          chunkLimit: 1,
          planningPreparationLimit: 1,
          planningChunkLimit: 1,
        );
        expect(encoder.preparations - before, 1);
        expect(second.plannedChunks, 100);
        expect(second.indexedChunks, 2);
        expect(
          queries.selects.where(
            (q) => q.startsWith('SELECT * FROM source_versions'),
          ),
          hasLength(1),
        );
        expect(
          queries.selects.singleWhere(
            (q) => q.contains('vector IS NULL ORDER BY ordinal'),
          ),
          contains('LIMIT ?'),
        );
      } finally {
        await store.close();
      }
    },
  );
  test(
    'disk restart reuses manifest without planning and preserves input identity',
    () async {
      final dir = await Directory.systemTemp.createTemp('agp-plan-resume-');
      final file = File('${dir.path}/memory.sqlite');
      var disk = MemoryStore.open(file);
      final encoder = _CountingEncoder();
      try {
        await disk.ingest(source('s', content: 'a' * 400));
        await buildEmbeddingBatch(disk, 'g', encoder, chunkLimit: 1);
        await disk.close();
        disk = MemoryStore.open(file);
        final before = encoder.preparations;
        final progress = await buildEmbeddingBatch(
          disk,
          'g',
          encoder,
          chunkLimit: 1,
          planningPreparationLimit: 1,
          planningChunkLimit: 1,
        );
        expect(encoder.preparations - before, 1);
        expect(progress.plannedChunks, 100);
        expect(progress.indexedChunks, 2);
        final current = (await disk.readSource('s'))!;
        final forged = SourceSnapshot(
          input: source('s', content: 'forged'),
          generation: current.generation,
          state: current.state,
          commitSequence: current.commitSequence,
        );
        await expectLater(
          disk.validateEmbeddingSource('g', forged, 1),
          fails('source_unavailable'),
        );
      } finally {
        await disk.close();
        await dir.delete(recursive: true);
      }
    },
  );

  test('8000 chunks: grouped completeness has no correlated query', () async {
    final raw = sqlite3.openInMemory();
    final queries = _Queries();
    final store = MemoryStore.withExecutor(
      NativeDatabase.opened(raw).interceptWith(queries),
    );
    final encoder = SyntheticChunkEncoder();
    try {
      final text = 'a' * 32000;
      await store.ingest(source('s', content: text));
      await store.createEmbeddingGeneration('g', encoder.profile);
      final snapshot = (await store.readSource('s'))!;
      await store.planEmbeddingSource(
        'g',
        snapshot,
        await planEmbeddingChunks(text, encoder, preparationLimit: 40000),
        expectedPolicy: 1,
      );
      raw.execute("UPDATE embedding_chunks SET vector='[0.0,1.0]'");
      await store.activateEmbeddingGeneration('g');
      queries.selects.clear();
      final result = await store.retrieve(
        'x',
        mode: RetrievalMode.vector,
        queryVector: await encoder.encodeQuery('x'),
        limit: 1,
      );
      expect(result.hits.single.source.input.sourceId, 's');
      expect(result.hits.single.matchingChunks, hasLength(3));
      final sql = queries.selects.singleWhere(
        (q) => q.contains('SELECT c.* FROM ('),
      );
      final details = raw
          .select('EXPLAIN QUERY PLAN $sql', ['g'])
          .map((r) => r['detail'] as String)
          .join('\n');
      expect(details.toUpperCase(), isNot(contains('CORRELATED')));
      expect(details, contains('complete'));
      raw.execute('UPDATE embedding_chunks SET vector=NULL WHERE ordinal=7999');
      expect(
        (await store.retrieve(
          'x',
          mode: RetrievalMode.vector,
          queryVector: await encoder.encodeQuery('x'),
          limit: 1,
        )).hits,
        isEmpty,
      );
    } finally {
      await store.close();
    }
  });
}
