import 'dart:convert';
import 'dart:io';
import 'package:agp_memory/agp_memory.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';
import '../../example/synthetic_chunk_encoder.dart';
import 'embedding_index_test.dart' show source, profile, put, fails;

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late MemoryStore store;
  setUp(() => store = MemoryStore.inMemory());
  tearDown(() => store.close());

  test(
    'v1 serialization/hash is frozen; v2 identity includes every chunk setting',
    () {
      final p = profile();
      expect(
        p.id,
        EmbeddingIndexStore.inputHash(
          jsonEncode({
            'version': 1,
            'model_artifact': 'test',
            'model_revision': '1',
            'runtime': 'dart',
            'quantization': 'none',
            'dimensions': 2,
            'normalization': 'none',
            'metric': 'cosine',
            'preprocessing': 'v1',
            'query_instruction': '',
            'document_instruction': '',
            'chunking': 'whole-source-v1',
          }),
        ),
      );
      final chunked = SyntheticChunkEncoder().profile;
      expect(EmbeddingProfile.fromJson(chunked.toJson()).id, chunked.id);
      expect(SyntheticChunkEncoder(maxTokens: 7).profile.id, isNot(chunked.id));
      expect(
        SyntheticChunkEncoder(format: 'changed').profile.id,
        isNot(chunked.id),
      );
      final changed = chunked.toJson();
      changed['chunking'] = {
        ...chunked.chunking!.toJson(),
        'tokenizer': 'changed',
      };
      expect(EmbeddingProfile.fromJson(changed).id, isNot(chunked.id));
      changed['chunking'] = {
        ...chunked.chunking!.toJson(),
        'max_utf16_units': 64,
      };
      expect(EmbeddingProfile.fromJson(changed).id, isNot(chunked.id));
    },
  );

  test(
    'full UTF16 coverage handles emoji, combining marks, Arabic and empty text',
    () async {
      final encoder = SyntheticChunkEncoder(maxTokens: 4);
      for (final text in ['', 'a😀b👩‍💻e\u0301 مرحبا\n尾', 'abcd', '😀😀😀']) {
        final first = await planEmbeddingChunks(text, encoder);
        final second = await planEmbeddingChunks(text, encoder);
        expect(
          jsonEncode(first.map((c) => c.toJson()).toList()),
          jsonEncode(second.map((c) => c.toJson()).toList()),
        );
        var end = 0;
        final pieces = <String>[];
        for (final c in first) {
          expect(c.start, end);
          expect(c.tokenCount, lessThanOrEqualTo(4));
          final piece = text.substring(c.start, c.end);
          expect(utf8.decode(utf8.encode(piece)), piece);
          pieces.add(piece);
          end = c.end;
        }
        expect(end, text.length);
        expect(pieces.join(), text);
      }
      await expectLater(
        planEmbeddingChunks('a', SyntheticChunkEncoder(maxTokens: 2)),
        fails('input_too_large'),
      );
    },
  );

  test(
    'budgets expose partial/unplanned sources; activation needs all chunks',
    () async {
      final encoder = SyntheticChunkEncoder();
      await store.ingest(source('a', content: 'abcdefgh!'));
      await store.ingest(source('b', content: 'abc'));
      var coverage = await buildEmbeddingBatch(
        store,
        'g',
        encoder,
        limit: 1,
        chunkLimit: 1,
        tokenLimit: 6,
      );
      expect(coverage.indexed, 0);
      expect(coverage.plannedChunks, 3);
      expect(coverage.indexedChunks, 1);
      expect(coverage.partialSources, 1);
      expect(coverage.unplannedSources, 1);
      expect(encoder.dispatchedTokens, 6);
      await expectLater(
        store.activateEmbeddingGeneration('g'),
        fails('index_incomplete'),
      );
      coverage = await buildEmbeddingBatch(store, 'g', encoder, tokenLimit: 5);
      expect(coverage.indexedChunks, 1); // next chunk costs six
      expect(encoder.calls, 1);
      coverage = await buildEmbeddingBatch(store, 'g', encoder, tokenLimit: 9);
      expect(coverage.indexed, 1);
      expect(encoder.dispatchedTokens, 15);
      coverage = await buildEmbeddingBatch(store, 'g', encoder);
      expect(coverage.complete, isTrue);
      await store.activateEmbeddingGeneration('g');
      await expectLater(
        put(store, 'g', source('b', content: 'abc'), encoder.profile),
        fails('profile_mismatch'),
      );
    },
  );

  test(
    'max chunk cosine aggregates before candidate limiting and preserves full-source provenance',
    () async {
      final encoder = SyntheticChunkEncoder();
      await store.ingest(
        source('a', content: '!!!!!!!!!!!!!!!!!!!!'),
      ); // 5 matching chunks
      await store.ingest(source('b', content: 'abcd!'));
      await buildEmbeddingBatch(store, 'g', encoder);
      await store.activateEmbeddingGeneration('g');
      final run = await MemoryRun.start(store, runId: 'chunks');
      final result = await run.retrieve(
        'unused',
        mode: RetrievalMode.vector,
        queryVector: await encoder.encodeQuery('unused'),
        limit: 2,
      );
      expect(result.hits.map((h) => h.source.input.sourceId), ['a', 'b']);
      expect(result.hits.first.source.input.content, '!!!!!!!!!!!!!!!!!!!!');
      expect(result.hits.first.matchingChunks.length, 3);
      expect(result.hits.first.score, 1);
      expect(result.hits.last.matchingChunks.first.start, 4);
      expect(run.hasReadSource(SourceRef(sourceId: 'b', revision: 1)), isTrue);
      await run.finish();
      final fused = await store.retrieve(
        'unused',
        queryVector: await encoder.encodeQuery('unused'),
        limit: 2,
        candidateLimit: 2,
      );
      expect(fused.hits.map((h) => h.source.input.sourceId), ['a', 'b']);
      expect(fused.hits.first.score, closeTo(1 / 61, 1e-12));
      expect(fused.hits.last.score, closeTo(1 / 62, 1e-12));
      // Newly corrected source remains lexical while partly rebuilt.
      await store.ingest(source('b', revision: 2, content: 'fresh abcdefgh!'));
      await buildEmbeddingBatch(store, 'g', encoder, chunkLimit: 1);
      final semantic = await store.retrieve(
        'fresh',
        mode: RetrievalMode.vector,
        queryVector: await encoder.encodeQuery('fresh'),
      );
      expect(semantic.hits.map((h) => h.source.input.sourceId), ['a']);
      expect(
        (await store.retrieve(
          'fresh',
          mode: RetrievalMode.lexical,
        )).hits.single.source.input.sourceId,
        'b',
      );
      final hybrid = await store.retrieve(
        'fresh',
        queryVector: await encoder.encodeQuery('fresh'),
        limit: 2,
        candidateLimit: 2,
      );
      expect(hybrid.hits.map((h) => h.source.input.sourceId), ['a', 'b']);
    },
  );

  test('truncation is rejected in preparation and after inference', () async {
    final encoder = SyntheticChunkEncoder()..truncatePreparation = true;
    await store.ingest(source('s'));
    await expectLater(
      buildEmbeddingBatch(store, 'g', encoder),
      fails('input_truncated'),
    );
    expect(encoder.calls, 0);
    encoder.truncatePreparation = false;
    encoder.truncateEncoding = true;
    await expectLater(
      buildEmbeddingBatch(store, 'g', encoder),
      fails('input_truncated'),
    );
    expect((await store.embeddingCoverage('g')).indexedChunks, 0);
    encoder.truncateEncoding = false;
    expect((await buildEmbeddingBatch(store, 'g', encoder)).complete, isTrue);
  });

  for (final phase in ['prepare', 'encode']) {
    for (final mutation in [
      'correct',
      'exclude',
      'delete',
      'policy',
      'cancel',
    ]) {
      test(
        '$mutation during $phase is fenced and lexical survives when eligible',
        () async {
          await store.ingest(source('s', content: 'abcdefgh'));
          final encoder = SyntheticChunkEncoder();
          var changed = false;
          Future<void> mutate() async {
            if (changed) return;
            changed = true;
            switch (mutation) {
              case 'correct':
                await store.ingest(source('s', revision: 2, content: 'new'));
              case 'exclude':
                await store.excludeSource('s', operationId: 'exclude');
              case 'delete':
                await store.deleteSource('s', operationId: 'delete');
              case 'policy':
                await store.setPolicyVersion(1, 2);
              case 'cancel':
                await store.cancelEmbeddingGeneration('g');
            }
          }

          if (phase == 'prepare') encoder.beforePrepare = (_) => mutate();
          if (phase == 'encode') encoder.beforeEncode = (_) => mutate();
          await expectLater(
            buildEmbeddingBatch(store, 'g', encoder),
            fails(
              mutation == 'policy'
                  ? 'policy_denied'
                  : mutation == 'cancel'
                  ? 'index_unavailable'
                  : 'source_unavailable',
            ),
          );
          expect(encoder.calls, phase == 'prepare' ? 0 : 1);
          expect((await store.embeddingCoverage('g')).indexedChunks, 0);
        },
      );
    }
  }

  test(
    'invalid gap/surrogate/token plans and changed prepared identity are rejected',
    () async {
      final encoder = SyntheticChunkEncoder();
      await store.ingest(source('s', content: 'a😀bcdef'));
      await store.createEmbeddingGeneration('g', encoder.profile);
      final snapshot = (await store.readSource('s'))!;
      final plan = await planEmbeddingChunks(snapshot.input.content, encoder);
      final c = plan.first;
      for (final end in [2, 999]) {
        await expectLater(
          store.planEmbeddingSource('g', snapshot, [
            EmbeddingChunk(
              ordinal: 0,
              start: 0,
              end: end,
              textHash: c.textHash,
              preparedHash: c.preparedHash,
              tokenCount: c.tokenCount,
            ),
          ], expectedPolicy: 1),
          fails('invalid_chunk_plan'),
        );
      }
      await store.planEmbeddingSource('g', snapshot, plan, expectedPolicy: 1);
      final vector = ProfileVector(
        profileId: encoder.profile.id,
        values: [1, 0],
      );
      await expectLater(
        store.putEmbeddingChunk(
          'g',
          snapshot,
          c,
          vector,
          preparedHash: 'changed',
          tokenCount: c.tokenCount,
          truncated: false,
          expectedPolicy: 1,
        ),
        fails('profile_mismatch'),
      );
      await store.putEmbeddingChunk(
        'g',
        snapshot,
        c,
        vector,
        preparedHash: c.preparedHash,
        tokenCount: c.tokenCount,
        truncated: false,
        expectedPolicy: 1,
      );
      await expectLater(
        store.putEmbeddingChunk(
          'g',
          snapshot,
          c,
          ProfileVector(profileId: encoder.profile.id, values: [0, 1]),
          preparedHash: c.preparedHash,
          tokenCount: c.tokenCount,
          truncated: false,
          expectedPolicy: 1,
        ),
        fails('version_conflict'),
      );
    },
  );

  test(
    'preparation yielding after a completed chunk cannot dispatch stale text',
    () async {
      final encoder = SyntheticChunkEncoder();
      await store.ingest(source('s', content: 'abcdefgh'));
      encoder.beforeEncode = (_) async {
        encoder.beforePrepare = (_) async {
          await store.ingest(source('s', revision: 2, content: 'corrected'));
        };
      };
      await expectLater(
        buildEmbeddingBatch(store, 'g', encoder),
        fails('source_unavailable'),
      );
      expect(encoder.calls, 1);
      expect((await store.embeddingCoverage('g')).plannedChunks, 0);
    },
  );

  test(
    'restart resumes chunks and purges manifests/vectors in all generations',
    () async {
      final dir = await Directory.systemTemp.createTemp('agp-chunks');
      final file = File('${dir.path}/db.sqlite');
      var disk = MemoryStore.open(file);
      final encoder = SyntheticChunkEncoder();
      try {
        await disk.ingest(source('s', content: 'abcdefghi'));
        await buildEmbeddingBatch(disk, 'g', encoder, chunkLimit: 1);
        await disk.close();
        disk = MemoryStore.open(file);
        expect((await disk.embeddingCoverage('g')).indexedChunks, 1);
        await buildEmbeddingBatch(disk, 'g', encoder);
        expect(encoder.calls, 3);
        await disk.activateEmbeddingGeneration('g');
        await buildEmbeddingBatch(disk, 'stage', encoder, chunkLimit: 1);
        await disk.ingest(source('s', revision: 2, content: 'changed'));
        expect((await disk.embeddingCoverage('g')).plannedChunks, 0);
        expect((await disk.embeddingCoverage('stage')).plannedChunks, 0);
        await buildEmbeddingBatch(disk, 'g', encoder);
        await buildEmbeddingBatch(disk, 'stage', encoder);
        await disk.excludeSource('s', operationId: 'exclude');
        await disk.deleteSource('s', operationId: 'delete');
        await disk.close();
        disk = MemoryStore.open(file);
        expect((await disk.embeddingCoverage('g')).eligible, 0);
        final raw = sqlite3.open(file.path);
        try {
          expect(raw.select('SELECT * FROM embedding_chunks'), isEmpty);
          expect(raw.select('SELECT * FROM embedding_manifests'), isEmpty);
        } finally {
          raw.close();
        }
      } finally {
        await disk.close();
        await dir.delete(recursive: true);
      }
    },
  );

  test(
    'v2 migrates active legacy vectors unchanged; coverage honestly says rows',
    () async {
      final dir = await Directory.systemTemp.createTemp('agp-v2');
      final file = File('${dir.path}/db.sqlite');
      final raw = sqlite3.open(file.path);
      final schema =
          jsonDecode(
                File(
                  'drift_schemas/memory/drift_schema_v2.json',
                ).readAsStringSync(),
              )
              as Map<String, dynamic>;
      for (final entity in schema['fixed_sql'] as List) {
        for (final sql in entity['sql'] as List) {
          if (sql['dialect'] == 'sqlite') raw.execute(sql['sql'] as String);
        }
      }
      final p = profile(), s = source('old');
      raw.execute('INSERT INTO store_meta(id,sequence) VALUES(1,1)');
      raw.execute(
        "INSERT INTO source_heads VALUES('old','user_message',NULL,1,1,'active')",
      );
      raw.execute(
        "INSERT INTO source_versions VALUES('old',1,?,'hash',?,0,0,1)",
        [jsonEncode(s.toJson()), s.content],
      );
      raw.execute('INSERT INTO embedding_profiles VALUES(?,?)', [
        p.id,
        jsonEncode(p.toJson()),
      ]);
      raw.execute(
        "INSERT INTO embedding_generations VALUES('g',?,0,'active')",
        [p.id],
      );
      raw.execute(
        "INSERT INTO embedding_vectors VALUES('g','old',1,?,'[1.0,0.0]')",
        [EmbeddingIndexStore.inputHash(s.content)],
      );
      raw.execute("INSERT INTO embedding_active VALUES(1,'g')");
      raw.execute('PRAGMA user_version=2');
      raw.close();
      final disk = MemoryStore.open(file);
      try {
        final coverage = (await disk.activeEmbeddingCoverage())!;
        expect(coverage.complete, isTrue);
        expect(coverage.toJson()['coverage_basis'], 'legacy_rows');
        expect(
          (await disk.retrieve(
            'launch',
            queryVector: ProfileVector(profileId: p.id, values: [1, 0]),
          )).hits.single.source.input.sourceId,
          'old',
        );
        await buildEmbeddingBatch(disk, 'chunked', SyntheticChunkEncoder());
        expect((await disk.embeddingCoverage('chunked')).complete, isTrue);
      } finally {
        await disk.close();
        await dir.delete(recursive: true);
      }
    },
  );
}
