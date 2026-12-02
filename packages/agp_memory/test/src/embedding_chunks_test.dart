import 'dart:convert';
import 'dart:io';
import 'package:agp_memory/agp_memory.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';
import '../../example/synthetic_chunk_encoder.dart';
import 'embedding_index_test.dart' show source, profile, put, fails;

String _threeChunkTranscript({bool markLast = false}) {
  final paragraphs = [
    for (var i = 0; i < 3; i++)
      'Paragraph $i: ${List.filled(18, 'delivery planning milestone check.').join(' ')}'
          '${markLast && i == 2 ? '!' : ''}',
  ];
  return paragraphs.join('\n\n');
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late MemoryStore store;
  setUp(() => store = MemoryStore.inMemory());
  tearDown(() => store.close());

  test(
    'v1 serialization/hash is frozen; v2 identity uses unified chunking version and rejects scalar-pack-v1',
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
      expect(chunked.chunking!.toJson()['algorithm'], chunkingVersion);
      expect(EmbeddingProfile.fromJson(chunked.toJson()).id, chunked.id);
      expect(
        SyntheticChunkEncoder(maxTokens: 256).profile.id,
        isNot(chunked.id),
      );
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
      // Stale scalar-pack-v1 chunk profiles are rejected with no backward compat.
      final legacy = chunked.toJson();
      legacy['chunking'] = {
        ...chunked.chunking!.toJson(),
        'algorithm': 'scalar-pack-v1',
        'max_utf16_units': 2048,
      };
      expect(() => EmbeddingProfile.fromJson(legacy), throwsFormatException);
    },
  );

  test(
    'planEmbeddingChunks mirrors unified retrieval chunks on emoji, combining marks and Arabic',
    () async {
      final encoder = SyntheticChunkEncoder();
      for (final text in [
        'a😀b👩‍💻e\u0301 مرحبا\n尾',
        'abcd',
        '😀😀😀',
        _threeChunkTranscript(),
      ]) {
        final retrieval = chunkSource(text);
        final first = await planEmbeddingChunks(text, retrieval, encoder);
        final second = await planEmbeddingChunks(text, retrieval, encoder);
        expect(
          jsonEncode(first.map((c) => c.toJson()).toList()),
          jsonEncode(second.map((c) => c.toJson()).toList()),
        );
        expect(first.length, retrieval.length);
        for (var i = 0; i < retrieval.length; i++) {
          expect(first[i].ordinal, retrieval[i].index);
          expect(first[i].start, retrieval[i].startChar);
          expect(first[i].end, retrieval[i].endChar);
          expect(first[i].tokenCount, lessThanOrEqualTo(e5MaxTokens));
          final piece = text.substring(first[i].start, first[i].end);
          expect(piece, retrieval[i].text);
          expect(utf8.decode(utf8.encode(piece)), piece);
        }
      }
      await expectLater(
        planEmbeddingChunks(
          'a',
          chunkSource('a'),
          SyntheticChunkEncoder(maxTokens: 2, tokenCounter: (_) => 3),
        ),
        fails('input_too_large'),
      );
      await expectLater(
        planEmbeddingChunks('', const [], encoder),
        fails('invalid_chunk_plan'),
      );
    },
  );

  test(
    'budgets expose partial/unplanned sources; activation needs all chunks',
    () async {
      final multi = _threeChunkTranscript(markLast: true);
      expect(chunkSource(multi), hasLength(3));
      final encoder = SyntheticChunkEncoder(
        maxTokens: 6,
        tokenCounter: (_) => 6,
      );
      await store.ingest(source('a', content: multi));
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
      coverage = await buildEmbeddingBatch(store, 'g', encoder, tokenLimit: 12);
      expect(coverage.indexed, 1);
      expect(encoder.dispatchedTokens, 18);
      coverage = await buildEmbeddingBatch(store, 'g', encoder);
      expect(coverage.complete, isTrue);
      await store.activateEmbeddingGeneration('g');
      await expectLater(
        put(store, 'g', source('b', content: 'abc'), encoder.profile),
        fails('profile_mismatch'),
      );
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
    'invalid span/id plans and changed prepared identity are rejected',
    () async {
      final encoder = SyntheticChunkEncoder();
      await store.ingest(source('s', content: 'a😀bcdef'));
      await store.createEmbeddingGeneration('g', encoder.profile);
      final snapshot = (await store.readSource('s'))!;
      final retrieval = await store.sourceChunks('s');
      final plan = await planEmbeddingChunks(
        snapshot.input.content,
        retrieval,
        encoder,
      );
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
      await store.ingest(source('s', content: _threeChunkTranscript()));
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
        await disk.ingest(source('s', content: _threeChunkTranscript()));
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
}
