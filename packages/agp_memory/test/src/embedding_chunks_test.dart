import 'dart:convert';
import 'dart:io';
import 'package:agp_memory/agp_memory.dart';
import 'package:drift/drift.dart'
    show
        ApplyInterceptor,
        OpeningDetails,
        QueryExecutor,
        QueryExecutorUser,
        QueryInterceptor,
        driftRuntimeOptions;
import 'package:drift/native.dart';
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

  test(
    'chunks over the real token limit embed as sub-spans and never block other sources',
    () async {
      final encoder = SyntheticChunkEncoder(
        tokenCounter: SyntheticChunkEncoder.strictTokens,
      );
      final contents = {
        'a-digits': List.filled(2400, '7').join(),
        'b-ligatures': '${'ﷺ' * 300}!${'ﷺ' * 300}',
        'c-plain': 'plain words about the launch',
      };
      for (final MapEntry(:key, :value) in contents.entries) {
        await store.ingest(source(key, content: value));
      }
      var overflowing = 0;
      for (final id in contents.keys) {
        for (final c in await store.sourceChunks(id)) {
          expect(estimateE5Tokens(c.text), lessThanOrEqualTo(e5MaxTokens));
          if (SyntheticChunkEncoder.strictTokens(c.text) > e5MaxTokens) {
            overflowing++;
          }
        }
      }
      expect(overflowing, greaterThanOrEqualTo(2));
      var coverage = await buildEmbeddingBatch(store, 'g', encoder);
      for (var i = 0; i < 20 && !coverage.complete; i++) {
        coverage = await buildEmbeddingBatch(store, 'g', encoder);
      }
      expect(coverage.complete, isTrue);
      await store.activateEmbeddingGeneration('g');
      var split = 0;
      for (final MapEntry(:key, :value) in contents.entries) {
        final chunks = await store.sourceChunks(key);
        final spans = await store.embeddingChunks('g', key);
        for (final chunk in chunks) {
          final parts = spans.where((s) => s.ordinal == chunk.index).toList();
          expect(parts, isNotEmpty);
          if (parts.length > 1) split++;
          expect(parts.first.start, chunk.startChar);
          expect(parts.last.end, chunk.endChar);
          for (var p = 0; p < parts.length; p++) {
            expect(parts[p].part, p);
            expect(parts[p].tokenCount, lessThanOrEqualTo(e5MaxTokens));
            expect(
              SyntheticChunkEncoder.strictTokens(
                value.substring(parts[p].start, parts[p].end),
              ),
              lessThanOrEqualTo(e5MaxTokens),
            );
            if (p > 0) {
              expect(parts[p].start, greaterThanOrEqualTo(parts[p - 1].end));
            }
          }
        }
      }
      expect(split, overflowing);
      // A chunk scores as its best sub-span: only one sub-span holds '!'.
      final scores = (await store.semanticChunkScores(
        await encoder.encodeQuery('launch'),
      ))!;
      for (final id in contents.keys) {
        for (final c in await store.sourceChunks(id)) {
          expect(
            scores[(id, 1, c.index)],
            closeTo(c.text.contains('!') ? 1.0 : 0.0, 1e-9),
          );
        }
      }
      expect(scores.values.where((v) => v == 1.0), hasLength(1));
    },
  );

  test(
    'sourceChunks hides excluded sources and withdrawn revisions in both query forms',
    () async {
      await store.ingest(source('doc', content: 'revision one secret'));
      await store.ingest(
        source('doc', revision: 2, content: 'revision two secret'),
      );
      expect(await store.sourceChunks('doc'), isNotEmpty);
      expect(await store.sourceChunks('doc', revision: 1), isNotEmpty);

      await store.excludeSource('doc', operationId: 'exclude-doc');
      expect(await store.readSource('doc'), isNull);
      expect(await store.sourceChunks('doc'), isEmpty);
      expect(await store.sourceChunks('doc', revision: 1), isEmpty);
      expect(await store.sourceChunks('doc', revision: 2), isEmpty);

      // Even if stale source_chunks rows remain on disk (for an excluded head
      // or a withdrawn revision missing from source_versions), sourceChunks
      // must never return them.
      final dir = await Directory.systemTemp.createTemp('agp-exclude-chunks');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/db.sqlite');
      var disk = MemoryStore.open(file);
      await disk.ingest(source('hidden', content: 'excluded body'));
      await disk.ingest(source('active', content: 'rev1 body'));
      await disk.ingest(source('active', revision: 2, content: 'rev2 body'));
      await disk.excludeSource('hidden', operationId: 'hide');
      await disk.close();

      final raw = sqlite3.open(file.path);
      raw.execute(
        "INSERT INTO source_chunks VALUES ('hidden',1,0,0,13,NULL,NULL,0,'','excluded body')",
      );
      raw.execute(
        "DELETE FROM source_versions WHERE source_id='active' AND revision=1",
      );
      raw.close();

      disk = MemoryStore.open(file);
      try {
        expect(await disk.sourceChunks('hidden'), isEmpty);
        expect(await disk.sourceChunks('hidden', revision: 1), isEmpty);
        expect(await disk.sourceChunks('active', revision: 1), isEmpty);
        expect(await disk.sourceChunks('active'), hasLength(1));
      } finally {
        await disk.close();
      }
    },
  );

  test(
    'multipart plan rejects skipped non-whitespace words and non-splitter gaps',
    () async {
      final encoder = SyntheticChunkEncoder();
      const body = 'alpha beta gamma';
      await store.ingest(source('gap', content: body));
      await store.createEmbeddingGeneration('g', encoder.profile);
      final snap = (await store.readSource('gap'))!;
      final policy = await store.policyVersion;

      Future<EmbeddingChunk> makePart(int part, int start, int end) async {
        final slice = body.substring(start, end);
        final prepared = await encoder.prepareDocument(slice);
        return EmbeddingChunk(
          ordinal: 0,
          part: part,
          start: start,
          end: end,
          textHash: EmbeddingIndexStore.inputHash(slice),
          preparedHash: prepared.hash,
          tokenCount: prepared.tokenCount,
        );
      }

      // Skipping "beta" between [0,5) and [11,16) must fail validation.
      final skippedWord = [await makePart(0, 0, 5), await makePart(1, 11, 16)];
      await expectLater(
        store.planEmbeddingSource(
          'g',
          snap,
          skippedWord,
          expectedPolicy: policy,
        ),
        fails('invalid_chunk_plan'),
      );
      final coverage = await store.embeddingCoverage('g');
      expect(coverage.indexed, 0);
      expect(coverage.complete, isFalse);
      await expectLater(
        store.activateEmbeddingGeneration('g'),
        fails('index_incomplete'),
      );

      // Overlapping sub-spans must fail.
      final overlap = [await makePart(0, 0, 10), await makePart(1, 6, 16)];
      await expectLater(
        store.planEmbeddingSource('g', snap, overlap, expectedPolicy: policy),
        fails('invalid_chunk_plan'),
      );

      // Non-splitter whitespace (NBSP U+00A0) in a gap must fail.
      const nbspBody = 'alpha\u00A0beta';
      await store.ingest(source('nbsp', content: nbspBody));
      final nbspSnap = (await store.readSource('nbsp'))!;
      final nbspParts = [
        EmbeddingChunk(
          ordinal: 0,
          part: 0,
          start: 0,
          end: 5,
          textHash: EmbeddingIndexStore.inputHash('alpha'),
          preparedHash: (await encoder.prepareDocument('alpha')).hash,
          tokenCount: (await encoder.prepareDocument('alpha')).tokenCount,
        ),
        EmbeddingChunk(
          ordinal: 0,
          part: 1,
          start: 6,
          end: 10,
          textHash: EmbeddingIndexStore.inputHash('beta'),
          preparedHash: (await encoder.prepareDocument('beta')).hash,
          tokenCount: (await encoder.prepareDocument('beta')).tokenCount,
        ),
      ];
      await expectLater(
        store.planEmbeddingSource(
          'g',
          nbspSnap,
          nbspParts,
          expectedPolicy: policy,
        ),
        fails('invalid_chunk_plan'),
      );

      // Pure splitter-whitespace gap is accepted.
      const spaced = 'alpha   \n\t beta';
      await store.ingest(source('spaced', content: spaced));
      final spacedSnap = (await store.readSource('spaced'))!;
      final spacedParts = [
        EmbeddingChunk(
          ordinal: 0,
          part: 0,
          start: 0,
          end: 5,
          textHash: EmbeddingIndexStore.inputHash('alpha'),
          preparedHash: (await encoder.prepareDocument('alpha')).hash,
          tokenCount: (await encoder.prepareDocument('alpha')).tokenCount,
        ),
        EmbeddingChunk(
          ordinal: 0,
          part: 1,
          start: 11,
          end: 15,
          textHash: EmbeddingIndexStore.inputHash('beta'),
          preparedHash: (await encoder.prepareDocument('beta')).hash,
          tokenCount: (await encoder.prepareDocument('beta')).tokenCount,
        ),
      ];
      await store.planEmbeddingSource(
        'g',
        spacedSnap,
        spacedParts,
        expectedPolicy: policy,
      );
      expect(await store.embeddingChunks('g', 'spaced'), hasLength(2));
    },
  );

  group('derived indexes on open', () {
    late Directory dir;
    late File file;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('agp-derived');
      file = File('${dir.path}/db.sqlite');
    });
    tearDown(() => dir.delete(recursive: true));

    // An archive written by the previous chunker: schema version 1, one
    // 1,600-char chunk per revision, an embedding chunk table without
    // sub-spans and an active generation whose profile names an algorithm this
    // build no longer reads.
    void makeLegacy(Database raw) {
      raw.execute('PRAGMA user_version = 1');
      raw.execute('DROP TABLE derived_indexes');
      raw.execute('DELETE FROM chunk_fts');
      raw.execute('DELETE FROM source_chunks');
      final rows = raw.select(
        'SELECT v.source_id,v.revision,v.content,h.state,h.revision AS head FROM source_versions v JOIN source_heads h ON h.id=v.source_id',
      );
      for (final row in rows) {
        final content = row['content'] as String;
        final body = content.substring(0, content.length.clamp(0, 1600));
        raw.execute(
          "INSERT INTO source_chunks VALUES (?,?,0,0,?,NULL,NULL,0,'',?)",
          [row['source_id'], row['revision'], body.length, body],
        );
        if (row['state'] == 'active' && row['revision'] == row['head']) {
          raw.execute(
            "INSERT INTO chunk_fts(body,speakers,source_id,revision,chunk_index) VALUES (?,'',?,?,0)",
            [body, row['source_id'], row['revision']],
          );
        }
      }
      raw.execute('DELETE FROM embedding_chunks');
      raw.execute('DELETE FROM embedding_manifests');
      raw.execute('DROP TABLE embedding_chunks');
      raw.execute('''CREATE TABLE embedding_chunks (
        generation_id TEXT NOT NULL, source_id TEXT NOT NULL,
        ordinal INTEGER NOT NULL, start_utf16 INTEGER NOT NULL,
        end_utf16 INTEGER NOT NULL, text_hash TEXT NOT NULL,
        prepared_hash TEXT NOT NULL, token_count INTEGER NOT NULL,
        vector TEXT, PRIMARY KEY(generation_id,source_id,ordinal))''');
      for (final row in raw.select(
        'SELECT id,payload FROM embedding_profiles',
      )) {
        final payload = jsonDecode(row['payload'] as String) as Map;
        payload['chunking'] = {
          ...payload['chunking'] as Map,
          'algorithm': 'scalar-pack-v1',
          'max_utf16_units': 2048,
        };
        final legacy = jsonEncode(payload);
        final id = EmbeddingIndexStore.inputHash(legacy);
        raw.execute('INSERT INTO embedding_profiles VALUES (?,?)', [
          id,
          legacy,
        ]);
        raw.execute(
          'UPDATE embedding_generations SET profile_id=? WHERE profile_id=?',
          [id, row['id']],
        );
      }
    }

    Future<void> seed(MemoryStore disk, SyntheticChunkEncoder encoder) async {
      await disk.ingest(source('active', content: _threeChunkTranscript()));
      await disk.ingest(source('fixed', content: 'first draft'));
      await disk.ingest(
        source('fixed', revision: 2, content: _threeChunkTranscript()),
      );
      await disk.ingest(source('hidden', content: 'hidden launch notes'));
      await disk.excludeSource('hidden', operationId: 'hide');
      await buildEmbeddingBatch(disk, 'g', encoder);
      await disk.activateEmbeddingGeneration('g');
    }

    test(
      'an archive from an older chunker is rebuilt and its stale index retired',
      () async {
        final encoder = SyntheticChunkEncoder();
        var disk = MemoryStore.open(file);
        await seed(disk, encoder);
        final seqBefore = await disk.sequence;
        await disk.close();
        final raw = sqlite3.open(file.path);
        makeLegacy(raw);
        raw.close();

        disk = MemoryStore.open(file);
        try {
          // Cancelling the legacy active generation advances the sequence once.
          expect(await disk.sequence, seqBefore + 1);
          // Coverage, search and profile reads report, never throw.
          expect(await disk.activeEmbeddingCoverage(), isNull);
          final stale = await disk.embeddingCoverage('g');
          expect(stale.state, 'cancelled');
          expect(stale.indexed, 0);
          await expectLater(
            disk.embeddingProfileForGeneration('g'),
            fails('index_unavailable'),
          );
          expect(
            await disk.semanticChunkScores(await encoder.encodeQuery('launch')),
            isNull,
          );
          // Every retained active revision is re-chunked; excluded sources
          // remain unreadable and unsearchable.
          for (final (id, revision, content) in [
            ('active', 1, _threeChunkTranscript()),
            ('fixed', 1, 'first draft'),
            ('fixed', 2, _threeChunkTranscript()),
          ]) {
            final stored = await disk.sourceChunks(id, revision: revision);
            final expected = chunkSource(content);
            expect(
              stored.map((c) => (c.startChar, c.endChar, c.text)).toList(),
              expected.map((c) => (c.startChar, c.endChar, c.text)).toList(),
            );
          }
          expect(await disk.sourceChunks('hidden'), isEmpty);
          expect(await disk.sourceChunks('hidden', revision: 1), isEmpty);
          expect(chunkSource(_threeChunkTranscript()), hasLength(3));
          final hits = await disk.searchChunks(
            ChunkSearchRequest(query: 'milestone', limit: 20),
          );
          expect(hits.passages.map((p) => p.ref.sourceId).toSet(), {
            'active',
            'fixed',
          });
          expect(hits.passages, hasLength(6));
          // Maintenance builds a fresh generation on the new chunks.
          var coverage = await buildEmbeddingBatch(disk, 'g2', encoder);
          while (!coverage.complete) {
            coverage = await buildEmbeddingBatch(disk, 'g2', encoder);
          }
          await disk.activateEmbeddingGeneration('g2');
          expect((await disk.activeEmbeddingCoverage())!.generationId, 'g2');
        } finally {
          await disk.close();
        }
        // The rebuild is recorded once; a later open keeps the new index.
        disk = MemoryStore.open(file);
        try {
          final active = (await disk.activeEmbeddingCoverage())!;
          expect(active.generationId, 'g2');
          expect(active.complete, isTrue);
        } finally {
          await disk.close();
        }
      },
    );

    test(
      'a recognized older format rebuilds, keeps a current-profile generation, and advances sequence once',
      () async {
        final encoder = SyntheticChunkEncoder();
        var disk = MemoryStore.open(file);
        await seed(disk, encoder);
        final before = await disk.sourceChunks('active');
        final seqBefore = await disk.sequence;
        await disk.close();
        final raw = sqlite3.open(file.path);
        raw.execute(
          "UPDATE derived_indexes SET version='1' WHERE name='format'",
        );
        raw.execute(
          "UPDATE source_chunks SET body='stale' WHERE source_id='active'",
        );
        raw.close();

        disk = MemoryStore.open(file);
        try {
          final after = await disk.sourceChunks('active');
          expect(after.map((c) => c.text), before.map((c) => c.text));
          // Dropping serving coverage advanced the store sequence once.
          expect(await disk.sequence, seqBefore + 1);
          var coverage = (await disk.activeEmbeddingCoverage())!;
          expect(coverage.generationId, 'g');
          expect(coverage.plannedChunks, 0);
          expect(coverage.complete, isFalse);
          coverage = await buildEmbeddingBatch(disk, 'g', encoder);
          expect(coverage.complete, isTrue);
          expect(coverage.indexedChunks, 6);
        } finally {
          await disk.close();
        }
      },
    );

    test(
      'newer archive formats fail closed without modifying markers or embeddings',
      () async {
        final encoder = SyntheticChunkEncoder();
        var disk = MemoryStore.open(file);
        await seed(disk, encoder);
        await disk.close();

        Future<void> expectRejectedPreservingData(
          void Function(Database raw) mutate,
          int expectedUserVersion,
        ) async {
          final raw = sqlite3.open(file.path);
          mutate(raw);
          final markersBefore = raw.select(
            'SELECT name,version FROM derived_indexes ORDER BY name',
          );
          final gensBefore = raw.select(
            'SELECT id,state FROM embedding_generations ORDER BY id',
          );
          final chunksBefore = raw
              .select('SELECT count(*) AS n FROM embedding_chunks')
              .single['n'];
          raw.close();

          final opened = MemoryStore.open(file);
          try {
            await expectLater(
              opened.sequence,
              throwsA(
                predicate(
                  (e) => '$e'.contains('unsupported_archive_format'),
                  'throws unsupported_archive_format',
                ),
              ),
            );
          } finally {
            await opened.close();
          }

          final direct = MemoryStore.withExecutor(NativeDatabase(file));
          try {
            await expectLater(
              direct.sequence,
              fails('unsupported_archive_format'),
            );
          } finally {
            await direct.close();
          }

          final check = sqlite3.open(file.path);
          try {
            expect(
              check.select('PRAGMA user_version').single['user_version'],
              expectedUserVersion,
            );
            expect(
              check.select(
                'SELECT name,version FROM derived_indexes ORDER BY name',
              ),
              markersBefore,
            );
            expect(
              check.select(
                'SELECT id,state FROM embedding_generations ORDER BY id',
              ),
              gensBefore,
            );
            expect(
              check
                  .select('SELECT count(*) AS n FROM embedding_chunks')
                  .single['n'],
              chunksBefore,
            );
          } finally {
            check.close();
          }
        }

        // Case 1: newer PRAGMA user_version (e.g. v5 archive opened by v2 code).
        await expectRejectedPreservingData(
          (raw) =>
              raw.execute('PRAGMA user_version = ${archiveFormatVersion + 3}'),
          archiveFormatVersion + 3,
        );

        // Reset user_version; Case 2: newer format marker in derived_indexes.
        await expectRejectedPreservingData((raw) {
          raw.execute('PRAGMA user_version = $archiveFormatVersion');
          raw.execute(
            "UPDATE derived_indexes SET version='${archiveFormatVersion + 3}' WHERE name='format'",
          );
        }, archiveFormatVersion);

        // Case 3: unknown retrieval version string at current format.
        await expectRejectedPreservingData((raw) {
          raw.execute(
            "UPDATE derived_indexes SET version='$archiveFormatVersion' WHERE name='format'",
          );
          raw.execute(
            "UPDATE derived_indexes SET version='unified-turn-v5;embedding-parts-v1' WHERE name='retrieval'",
          );
        }, archiveFormatVersion);
      },
    );

    test(
      'rebuild handles extra JSON fields, legacy timestamps, and isolates corrupt revisions',
      () async {
        var disk = MemoryStore.open(file);
        await disk.ingest(source('extra', content: 'extra field historical'));
        await disk.ingest(
          source(
            'extra',
            revision: 2,
            content: 'extra field corrected milestone',
          ),
        );
        await disk.ingest(source('y10k', content: 'old year ten thousand'));
        await disk.ingest(
          source('y10k', revision: 2, content: 'corrected year milestone'),
        );
        await disk.ingest(source('corrupt', content: 'broken historical body'));
        await disk.ingest(
          source('corrupt', revision: 2, content: 'healthy revision two'),
        );
        await disk.ingest(source('healthy', content: 'plain healthy source'));
        await disk.close();

        final raw = sqlite3.open(file.path);
        // Add an extra unknown JSON key to 'extra' rev 1.
        final extraPayload =
            jsonDecode(
                  raw
                          .select(
                            "SELECT payload FROM source_versions WHERE source_id='extra' AND revision=1",
                          )
                          .single['payload']
                      as String,
                )
                as Map<String, dynamic>;
        extraPayload['legacy_extra_field'] = 'ignored-by-chunker';
        raw.execute(
          "UPDATE source_versions SET payload=? WHERE source_id='extra' AND revision=1",
          [jsonEncode(extraPayload)],
        );
        // Put a year-10000 timestamp on 'y10k' rev 1.
        final y10kPayload =
            jsonDecode(
                  raw
                          .select(
                            "SELECT payload FROM source_versions WHERE source_id='y10k' AND revision=1",
                          )
                          .single['payload']
                      as String,
                )
                as Map<String, dynamic>;
        y10kPayload['recorded_at'] = '+010000-01-01T00:00:00.000Z';
        raw.execute(
          "UPDATE source_versions SET payload=? WHERE source_id='y10k' AND revision=1",
          [jsonEncode(y10kPayload)],
        );
        // Corrupt 'corrupt' rev 1 payload so JSON decoding fails.
        raw.execute(
          "UPDATE source_versions SET payload='{not-valid-json' "
          "WHERE source_id='corrupt' AND revision=1",
        );
        raw.execute(
          "UPDATE derived_indexes SET version='1' WHERE name='format'",
        );
        raw.close();

        disk = MemoryStore.open(file);
        try {
          // Extra-field and year-10000 revisions rebuild cleanly from content.
          expect(
            (await disk.sourceChunks('extra', revision: 1)).single.text,
            'extra field historical',
          );
          expect(
            (await disk.sourceChunks('extra')).single.text,
            'extra field corrected milestone',
          );
          expect(
            (await disk.sourceChunks('y10k', revision: 1)).single.text,
            'old year ten thousand',
          );
          expect(
            (await disk.sourceChunks('y10k')).single.text,
            'corrected year milestone',
          );
          // Corrupt rev 1 was skipped and recorded; rev 2 and healthy sources stay readable.
          expect(await disk.sourceChunks('corrupt', revision: 1), isEmpty);
          expect(
            (await disk.sourceChunks('corrupt')).single.text,
            'healthy revision two',
          );
          expect(
            (await disk.sourceChunks('healthy')).single.text,
            'plain healthy source',
          );
          final skipped = await disk.skippedDerivedIndexRevisions();
          expect(skipped, hasLength(1));
          expect(skipped.single['source_id'], 'corrupt');
          expect(skipped.single['revision'], 1);

          final hits = await disk.searchChunks(
            ChunkSearchRequest(query: 'milestone', limit: 10),
          );
          expect(hits.passages.map((p) => p.ref.sourceId).toSet(), {
            'extra',
            'y10k',
          });
        } finally {
          await disk.close();
        }
      },
    );

    test(
      'opening an up-to-date archive takes no write lock and works read-only',
      () async {
        final encoder = SyntheticChunkEncoder();
        var disk = MemoryStore.open(file);
        await seed(disk, encoder);
        await disk.close();

        // Hold BEGIN IMMEDIATE on another connection: up-to-date open & reads
        // must succeed immediately without SQLITE_BUSY.
        final writer = sqlite3.open(file.path);
        writer.execute('BEGIN IMMEDIATE');
        final watch = Stopwatch()..start();
        final reader = MemoryStore.open(file);
        try {
          expect(await reader.sequence, greaterThan(0));
          final chunks = await reader.sourceChunks('active');
          expect(chunks, hasLength(3));
          final cited = await reader.readCitedPassage(
            SourceRef(
              sourceId: 'active',
              revision: 1,
              startUtf16: chunks.first.startChar,
              endUtf16: chunks.first.endChar,
            ),
          );
          expect(cited?.text, chunks.first.text);
          expect(await reader.listMeetings(), isEmpty);
          watch.stop();
          expect(watch.elapsedMilliseconds, lessThan(2000));
        } finally {
          await reader.close();
          writer.execute('ROLLBACK');
          writer.close();
        }

        // Open through a SQLite read-only connection: must succeed.
        final roDb = sqlite3.open(file.path, mode: OpenMode.readOnly);
        final roStore = MemoryStore.withExecutor(NativeDatabase.opened(roDb));
        try {
          expect(await roStore.sequence, greaterThan(0));
          final chunks = await roStore.sourceChunks('active');
          expect(chunks, hasLength(3));
          final cited = await roStore.readCitedPassage(
            SourceRef(
              sourceId: 'active',
              revision: 1,
              startUtf16: chunks.first.startChar,
              endUtf16: chunks.first.endChar,
            ),
          );
          expect(cited?.text, chunks.first.text);
        } finally {
          await roStore.close();
        }
      },
    );

    test(
      'corrupt profile row under encoder id is repaired on fresh generation retry',
      () async {
        final encoder = SyntheticChunkEncoder();
        var disk = MemoryStore.open(file);
        await seed(disk, encoder);
        await disk.close();

        final raw = sqlite3.open(file.path);
        raw.execute('UPDATE embedding_profiles SET payload=? WHERE id=?', [
          '{corrupt-profile-json',
          encoder.profile.id,
        ]);
        raw.close();

        disk = MemoryStore.open(file);
        try {
          expect(await disk.activeEmbeddingCoverage(), isNull);
          expect((await disk.embeddingCoverage('g')).state, 'cancelled');
          // Retrying with a fresh generation repairs the profile row under
          // encoder.profile.id instead of keeping the corrupt payload.
          var coverage = await buildEmbeddingBatch(disk, 'g-repair', encoder);
          while (!coverage.complete) {
            coverage = await buildEmbeddingBatch(disk, 'g-repair', encoder);
          }
          await disk.activateEmbeddingGeneration('g-repair');
          final active = (await disk.activeEmbeddingCoverage())!;
          expect(active.generationId, 'g-repair');
          expect(active.complete, isTrue);
          expect(
            (await disk.embeddingProfileForGeneration('g-repair')).id,
            encoder.profile.id,
          );
        } finally {
          await disk.close();
        }
      },
    );

    test(
      'rebuild pages in bounded batches outside the write lock and re-validates heads at publish',
      () async {
        var disk = MemoryStore.open(file);
        for (var i = 0; i < 8; i++) {
          await disk.ingest(source('s-$i', content: 'milestone alpha $i'));
        }
        await disk.close();

        final raw = sqlite3.open(file.path);
        raw.execute(
          "UPDATE derived_indexes SET version='1' WHERE name='format'",
        );
        raw.close();

        final tracedSql = <String>[];
        var hookRan = false;
        final executor = NativeDatabase(
          file,
        ).interceptWith(_SqlRecorder(tracedSql));
        final storeUnderTest = MemoryStore.withExecutor(
          executor,
          rebuildBatchSize: 3,
          beforeRebuildPublish: () async {
            hookRan = true;
            // All batch reads ran with LIMIT 3 before any main-DB write lock.
            final batchQueries = tracedSql
                .where(
                  (s) =>
                      s.contains('FROM source_versions v') &&
                      s.contains('LIMIT ?'),
                )
                .toList();
            expect(batchQueries.length, 3);
            expect(
              tracedSql.where((s) => s.contains('UPDATE store_meta')),
              isEmpty,
            );
            // Concurrent writer arrives between read batches and publish:
            // exclude s-0 and commit a new active source 'late-arrival'.
            final concurrent = sqlite3.open(file.path);
            try {
              concurrent.execute(
                "UPDATE source_heads SET state='excluded', generation=generation+1 WHERE id='s-0'",
              );
              final lateInput = source(
                'late-arrival',
                content: 'milestone late arrival',
              );
              concurrent.execute(
                "INSERT INTO source_heads VALUES ('late-arrival','transcript',NULL,1,1,'active')",
              );
              concurrent.execute(
                'INSERT INTO source_versions VALUES (?,?,?,?,?,?,?,?)',
                [
                  'late-arrival',
                  1,
                  jsonEncode(lateInput.toJson()),
                  EmbeddingIndexStore.inputHash(lateInput.content),
                  lateInput.content,
                  lateInput.recordedAt.microsecondsSinceEpoch,
                  lateInput.ingestedAt.microsecondsSinceEpoch,
                  99,
                ],
              );
            } finally {
              concurrent.close();
            }
          },
        );
        try {
          final hits = await storeUnderTest.searchChunks(
            ChunkSearchRequest(query: 'milestone', limit: 20),
          );
          expect(hookRan, isTrue);
          final ids = hits.passages.map((p) => p.ref.sourceId).toSet();
          // s-0 was excluded before publish; s-1..s-7 and late-arrival are indexed.
          expect(ids, contains('late-arrival'));
          expect(ids, isNot(contains('s-0')));
          expect(ids, hasLength(8));
          expect(await storeUnderTest.sourceChunks('s-0'), isEmpty);
          expect(
            (await storeUnderTest.sourceChunks('late-arrival')).single.text,
            'milestone late arrival',
          );
        } finally {
          await storeUnderTest.close();
        }
      },
    );

    test('semantic scores ignore vectors outside their chunk span', () async {
      final encoder = SyntheticChunkEncoder();
      var disk = MemoryStore.open(file);
      await seed(disk, encoder);
      final chunks = await disk.sourceChunks('active');
      await disk.close();
      final raw = sqlite3.open(file.path);
      // Ordinal 0's vector now claims the span of chunk 1.
      raw.execute(
        "UPDATE embedding_chunks SET start_utf16=?,end_utf16=? WHERE source_id='active' AND ordinal=0",
        [chunks[1].startChar, chunks[1].endChar],
      );
      raw.close();
      disk = MemoryStore.open(file);
      try {
        final scores = (await disk.semanticChunkScores(
          await encoder.encodeQuery('launch'),
        ))!;
        expect(scores.containsKey(('active', 1, 0)), isFalse);
        expect(scores.containsKey(('active', 1, 1)), isTrue);
      } finally {
        await disk.close();
      }
    });
  });
}

final class _SqlRecorder extends QueryInterceptor {
  _SqlRecorder(this.statements);
  final List<String> statements;

  @override
  Future<bool> ensureOpen(QueryExecutor executor, QueryExecutorUser user) =>
      super.ensureOpen(executor, _InterceptedUser(user, this));

  @override
  Future<void> runCustom(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    statements.add(statement);
    return super.runCustom(executor, statement, args);
  }

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    statements.add(statement);
    return super.runSelect(executor, statement, args);
  }
}

final class _InterceptedUser implements QueryExecutorUser {
  _InterceptedUser(this._inner, this._interceptor);
  final QueryExecutorUser _inner;
  final QueryInterceptor _interceptor;

  @override
  int get schemaVersion => _inner.schemaVersion;

  @override
  Future<void> beforeOpen(QueryExecutor executor, OpeningDetails details) =>
      _inner.beforeOpen(executor.interceptWith(_interceptor), details);
}
