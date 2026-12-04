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
          final batch = buildEmbeddingBatch(store, 'g', encoder);
          if (mutation == 'policy' || mutation == 'cancel') {
            await expectLater(
              batch,
              fails(
                mutation == 'policy' ? 'policy_denied' : 'index_unavailable',
              ),
            );
          } else {
            // The changed source is skipped; it never fails the batch.
            await batch;
          }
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
      // The corrected source is skipped without failing the batch.
      await buildEmbeddingBatch(store, 'g', encoder);
      expect(encoder.calls, 1);
      expect((await store.embeddingCoverage('g')).plannedChunks, 0);
    },
  );

  test('activation deletes the retired generation\'s vectors', () async {
    final dir = await Directory.systemTemp.createTemp('agp-retire');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/db.sqlite');
    final disk = MemoryStore.open(file);
    final encoder = SyntheticChunkEncoder();
    await disk.ingest(source('s', content: _threeChunkTranscript()));
    for (final id in ['old', 'new']) {
      await buildEmbeddingBatch(disk, id, encoder);
      await disk.activateEmbeddingGeneration(id);
    }
    expect((await disk.embeddingCoverage('old')).state, 'retired');
    expect((await disk.embeddingCoverage('new')).complete, isTrue);
    await disk.close();
    final raw = sqlite3.open(file.path);
    try {
      int rows(String table, String id) =>
          raw.select('SELECT count(*) AS n FROM $table WHERE generation_id=?', [
                id,
              ]).single['n']
              as int;
      for (final table in ['embedding_spans', 'embedding_plans']) {
        expect(rows(table, 'old'), 0, reason: table);
        expect(rows(table, 'new'), greaterThan(0), reason: table);
      }
    } finally {
      raw.close();
    }
  });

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
        await disk.close();
        final raw = sqlite3.open(file.path);
        try {
          expect(raw.select('SELECT * FROM embedding_spans'), isEmpty);
          expect(raw.select('SELECT * FROM embedding_plans'), isEmpty);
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

      // Even if stale retrieval_chunks rows remain on disk (for an excluded head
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
        "INSERT INTO retrieval_chunks VALUES ('hidden',1,0,0,13,NULL,NULL,0,'','excluded body',NULL)",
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
      for (final table in [
        'derived_indexes',
        'derived_index_skips',
        'retrieval_fts',
        'retrieval_chunks',
        'embedding_spans',
        'embedding_plans',
        'chunk_fts',
        'source_chunks',
        'embedding_chunks',
        'embedding_manifests',
      ]) {
        raw.execute('DROP TABLE IF EXISTS $table');
      }
      // The format 1 physical layout (main before unification).
      raw.execute('''CREATE TABLE embedding_manifests (
        generation_id TEXT NOT NULL REFERENCES embedding_generations(id),
        source_id TEXT NOT NULL REFERENCES source_heads(id),
        source_revision INTEGER NOT NULL, content_hash TEXT NOT NULL,
        manifest_hash TEXT NOT NULL,
        chunk_count INTEGER NOT NULL CHECK(chunk_count > 0),
        PRIMARY KEY(generation_id,source_id))''');
      raw.execute(
        'CREATE INDEX embedding_manifests_by_source '
        'ON embedding_manifests(source_id)',
      );
      raw.execute('''CREATE TABLE embedding_chunks (
        generation_id TEXT NOT NULL, source_id TEXT NOT NULL,
        ordinal INTEGER NOT NULL, start_utf16 INTEGER NOT NULL,
        end_utf16 INTEGER NOT NULL, text_hash TEXT NOT NULL,
        prepared_hash TEXT NOT NULL, token_count INTEGER NOT NULL,
        vector TEXT, PRIMARY KEY(generation_id,source_id,ordinal),
        FOREIGN KEY(generation_id,source_id) REFERENCES
          embedding_manifests(generation_id,source_id) ON DELETE CASCADE)''');
      raw.execute('''CREATE TABLE source_chunks (
        source_id TEXT NOT NULL, revision INTEGER NOT NULL,
        chunk_index INTEGER NOT NULL CHECK (chunk_index >= 0),
        start_char INTEGER NOT NULL, end_char INTEGER NOT NULL,
        offset_start_ms INTEGER, offset_end_ms INTEGER,
        open_end INTEGER NOT NULL DEFAULT 0 CHECK (open_end IN (0, 1)),
        speakers TEXT NOT NULL, body TEXT NOT NULL,
        PRIMARY KEY (source_id, revision, chunk_index))''');
      raw.execute('''CREATE VIRTUAL TABLE chunk_fts USING fts5(
        body, speakers, source_id UNINDEXED, revision UNINDEXED,
        chunk_index UNINDEXED,
        tokenize = 'porter unicode61 remove_diacritics 2')''');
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
          "UPDATE retrieval_chunks SET body='stale' WHERE source_id='active'",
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
              .select('SELECT count(*) AS n FROM embedding_spans')
              .single['n'];
          raw.close();

          final opened = MemoryStore.open(file);
          try {
            // The structured code survives drift's background isolate.
            await expectLater(
              opened.sequence,
              fails('unsupported_archive_format'),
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
                  .select('SELECT count(*) AS n FROM embedding_spans')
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
      'rebuild skips only unreadable revisions, recording codes without text',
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
          // A revision this build cannot read back (unknown key, a timestamp
          // it cannot parse, broken JSON) is skipped as a whole: it is not
          // searchable, citable or readable. Every other revision rebuilds.
          for (final id in ['extra', 'y10k', 'corrupt']) {
            expect(await disk.sourceChunks(id, revision: 1), isEmpty);
            expect(await disk.readSource(id, revision: 1), isNull);
          }
          expect(
            (await disk.sourceChunks('extra')).single.text,
            'extra field corrected milestone',
          );
          expect(
            (await disk.sourceChunks('y10k')).single.text,
            'corrected year milestone',
          );
          expect(
            (await disk.sourceChunks('corrupt')).single.text,
            'healthy revision two',
          );
          expect(
            (await disk.sourceChunks('healthy')).single.text,
            'plain healthy source',
          );
          expect(await disk.skippedDerivedIndexRevisions(), [
            {
              'source_id': 'corrupt',
              'revision': 1,
              'code': 'unreadable_source',
            },
            {'source_id': 'extra', 'revision': 1, 'code': 'unreadable_source'},
            {'source_id': 'y10k', 'revision': 1, 'code': 'unreadable_source'},
          ]);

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
      'one writer holds the archive; other openers fail fast with archive_in_use',
      () async {
        final encoder = SyntheticChunkEncoder();
        final writer = MemoryStore.open(file);
        await seed(writer, encoder);
        final seq = await writer.sequence;
        try {
          final watch = Stopwatch()..start();
          final second = MemoryStore.open(file);
          await expectLater(second.sequence, fails('archive_in_use'));
          // The failure is sticky and keeps its code on later calls.
          await expectLater(
            second.sourceChunks('active'),
            fails('archive_in_use'),
          );
          await second.close();
          final direct = MemoryStore.withExecutor(NativeDatabase(file));
          await expectLater(direct.sequence, fails('archive_in_use'));
          await direct.close();
          final reader = MemoryStore.withExecutor(
            NativeDatabase.opened(
              sqlite3.open(file.path, mode: OpenMode.readOnly),
            ),
            readOnly: true,
          );
          await expectLater(reader.sequence, fails('archive_in_use'));
          await reader.close();
          watch.stop();
          expect(watch.elapsedMilliseconds, lessThan(5000));
          // A raw connection (any other process or build) cannot write.
          final raw = sqlite3.open(file.path);
          try {
            expect(
              () => raw.execute('UPDATE store_meta SET sequence=sequence+1'),
              throwsA(isA<SqliteException>()),
            );
          } finally {
            raw.close();
          }
          // The writer was never disturbed.
          expect(await writer.sequence, seq);
          expect(await writer.sourceChunks('active'), hasLength(3));
        } finally {
          await writer.close();
        }
      },
    );

    test(
      'a read-only opener takes no lock, never writes, and refuses maintenance',
      () async {
        final encoder = SyntheticChunkEncoder();
        var disk = MemoryStore.open(file);
        await seed(disk, encoder);
        await disk.close();

        // Another connection holds a write transaction: a writer cannot get
        // the lock, but a read-only opener of an up-to-date archive is not
        // blocked by it.
        final other = sqlite3.open(file.path);
        other.execute('BEGIN IMMEDIATE');
        try {
          final writer = MemoryStore.open(file);
          await expectLater(writer.sequence, fails('archive_in_use'));
          await writer.close();
          final watch = Stopwatch()..start();
          final roStore = MemoryStore.withExecutor(
            NativeDatabase.opened(
              sqlite3.open(file.path, mode: OpenMode.readOnly),
            ),
            readOnly: true,
          );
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
            watch.stop();
            expect(watch.elapsedMilliseconds, lessThan(2000));
          } finally {
            await roStore.close();
          }
        } finally {
          other.execute('ROLLBACK');
          other.close();
        }

        // An archive that needs a rebuild is refused, not rebuilt.
        final raw = sqlite3.open(file.path);
        raw.execute(
          "UPDATE derived_indexes SET version='1' WHERE name='format'",
        );
        raw.close();
        final roStore = MemoryStore.withExecutor(
          NativeDatabase.opened(
            sqlite3.open(file.path, mode: OpenMode.readOnly),
          ),
          readOnly: true,
        );
        await expectLater(roStore.sequence, fails('archive_read_only'));
        await roStore.close();
        final check = sqlite3.open(file.path);
        try {
          expect(
            check
                .select(
                  "SELECT version FROM derived_indexes WHERE name='format'",
                )
                .single['version'],
            '1',
          );
        } finally {
          check.close();
        }
      },
    );

    test(
      'an old-layout writer left open across the migration cannot write into it, even after the new writer closes',
      () async {
        final encoder = SyntheticChunkEncoder();
        var disk = MemoryStore.open(file);
        await seed(disk, encoder);
        await disk.close();
        var raw = sqlite3.open(file.path);
        makeLegacy(raw);
        raw.close();

        // A format 1 writer (old build) has the archive open, idle between
        // transactions, while the new build opens and migrates it. It is
        // never closed before its writes are tried.
        final oldWriter = sqlite3.open(file.path);
        expect(
          oldWriter.select('PRAGMA user_version').single['user_version'],
          1,
        );
        // The writes the old layout makes when it ingests or embeds: an
        // old-chunker chunk far over the current cap, its full-text row,
        // and an embedding plan with an unpartitioned span.
        final oldChunk = 'stale ${List.filled(1433, 'x').join()}';
        final oldWrites = [
          () => oldWriter.execute(
            'INSERT OR REPLACE INTO source_chunks VALUES '
            "('active',1,0,0,?,NULL,NULL,0,'',?)",
            [oldChunk.length, oldChunk],
          ),
          () => oldWriter.execute(
            'INSERT INTO chunk_fts(body,speakers,source_id,revision,chunk_index) '
            "VALUES (?,'','active',1,0)",
            [oldChunk],
          ),
          () {
            oldWriter.execute('BEGIN');
            try {
              oldWriter.execute(
                'INSERT INTO embedding_manifests VALUES '
                "('g','active',1,'c','m',1)",
              );
              oldWriter.execute(
                'INSERT INTO embedding_chunks VALUES '
                "('g','active',0,0,5,'h','p',1,NULL)",
              );
              oldWriter.execute('COMMIT');
            } on Object {
              oldWriter.execute('ROLLBACK');
              rethrow;
            }
          },
        ];
        try {
          disk = MemoryStore.open(file);
          try {
            expect(
              (await disk.sourceChunks('active')).map((c) => c.text),
              chunkSource(_threeChunkTranscript()).map((c) => c.text),
            );
            for (final write in oldWrites) {
              expect(write, throwsA(isA<SqliteException>()));
            }
          } finally {
            await disk.close();
          }
          // The new writer is gone and the lock is free, but the migrated
          // archive has no table in the old layout left to write into.
          for (final write in oldWrites) {
            expect(write, throwsA(isA<SqliteException>()));
          }
        } finally {
          oldWriter.close();
        }
        disk = MemoryStore.open(file);
        try {
          expect(
            (await disk.sourceChunks('active')).map((c) => c.text),
            chunkSource(_threeChunkTranscript()).map((c) => c.text),
          );
          final hits = await disk.searchChunks(
            ChunkSearchRequest(query: 'stale', limit: 5),
          );
          expect(hits.passages, isEmpty);
        } finally {
          await disk.close();
        }
        raw = sqlite3.open(file.path);
        try {
          expect(
            raw.select('PRAGMA user_version').single['user_version'],
            archiveFormatVersion,
          );
          expect(
            raw
                .select(
                  "SELECT count(*) AS n FROM retrieval_chunks WHERE body LIKE 'stale%'",
                )
                .single['n'],
            0,
          );
          expect(
            raw.select(
              "SELECT name FROM sqlite_master WHERE name IN "
              "('source_chunks','chunk_fts','embedding_chunks','embedding_manifests')",
            ),
            isEmpty,
          );
        } finally {
          raw.close();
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

    // Forces the next open to rebuild every derived index from source text.
    void requireRebuild(Database raw) => raw.execute(
      "UPDATE derived_indexes SET version='1' WHERE name='format'",
    );

    String formatMarker(Database raw) =>
        raw
                .select(
                  "SELECT version FROM derived_indexes WHERE name='format'",
                )
                .single['version']
            as String;

    int userVersion(Database raw) =>
        raw.select('PRAGMA user_version').single['user_version'] as int;

    test(
      'rebuild reads revisions by keyset in bounded batches and advances once',
      () async {
        var disk = MemoryStore.open(file);
        for (var i = 0; i < 8; i++) {
          await disk.ingest(source('s-$i', content: 'milestone alpha $i'));
        }
        final seq = await disk.sequence;
        await disk.close();
        final raw = sqlite3.open(file.path);
        requireRebuild(raw);
        raw.close();

        final traced = <String>[];
        final rebuilt = MemoryStore.withExecutor(
          NativeDatabase(file).interceptWith(_SqlRecorder(traced)),
          rebuildBatchSize: 3,
        );
        try {
          final hits = await rebuilt.searchChunks(
            ChunkSearchRequest(query: 'milestone', limit: 20),
          );
          expect(hits.passages, hasLength(8));
          final pages = traced
              .where((s) => s.contains('FROM source_versions v'))
              .toList();
          expect(pages, hasLength(3));
          for (final page in pages) {
            expect(page, contains('(v.source_id, v.revision) > (?, ?)'));
            expect(page, isNot(contains('OFFSET')));
          }
          expect(await rebuilt.sequence, seq + 1);
        } finally {
          await rebuilt.close();
        }
      },
    );

    test('creating a fresh archive is atomic with its header', () async {
      final failing = MemoryStore.withExecutor(
        NativeDatabase(
          file,
        ).interceptWith(_FailingRecorder('INSERT INTO archive_identity')),
      );
      await expectLater(failing.sequence, throwsA(anything));
      await failing.close();
      final raw = sqlite3.open(file.path);
      try {
        expect(userVersion(raw), 0);
        expect(raw.select("SELECT name FROM sqlite_master"), isEmpty);
      } finally {
        raw.close();
      }
      final disk = MemoryStore.open(file);
      try {
        await disk.ingest(source('s', content: 'milestone alpha'));
        expect((await disk.sourceChunks('s')).single.text, 'milestone alpha');
      } finally {
        await disk.close();
      }
    });

    test(
      'the header and both markers publish together or not at all',
      () async {
        var disk = MemoryStore.open(file);
        await disk.ingest(source('s', content: 'milestone alpha'));
        await disk.close();
        var raw = sqlite3.open(file.path);
        raw.execute('PRAGMA user_version = 1');
        requireRebuild(raw);
        raw.execute("UPDATE retrieval_chunks SET body='stale'");
        raw.close();

        // The publish transaction fails on its last statement.
        final failing = MemoryStore.withExecutor(
          NativeDatabase(file).interceptWith(
            _FailingRecorder('PRAGMA user_version = $archiveFormatVersion'),
          ),
        );
        await expectLater(failing.sequence, fails('archive_rebuild_failed'));
        await failing.close();
        raw = sqlite3.open(file.path);
        try {
          expect(userVersion(raw), 1);
          expect(formatMarker(raw), '1');
          expect(
            raw.select('SELECT body FROM retrieval_chunks').single['body'],
            'stale',
          );
        } finally {
          raw.close();
        }

        // A header that disagrees with current markers is also rebuilt.
        raw = sqlite3.open(file.path);
        raw.execute(
          "UPDATE derived_indexes SET version='$archiveFormatVersion' "
          "WHERE name='format'",
        );
        raw.close();
        disk = MemoryStore.open(file);
        try {
          expect((await disk.sourceChunks('s')).single.text, 'milestone alpha');
        } finally {
          await disk.close();
        }
        raw = sqlite3.open(file.path);
        try {
          expect(userVersion(raw), archiveFormatVersion);
          expect(formatMarker(raw), '$archiveFormatVersion');
        } finally {
          raw.close();
        }
      },
    );

    // Table names holding a text value that contains [needle].
    List<String> tablesQuoting(String needle) {
      final raw = sqlite3.open(file.path);
      try {
        return [
          for (final table in raw.select(
            "SELECT name FROM sqlite_master WHERE type='table'",
          ))
            if (raw
                .select('SELECT * FROM "${table['name']}"')
                .any(
                  (row) =>
                      row.values.any((v) => v is String && v.contains(needle)),
                ))
              table['name'] as String,
        ];
      } finally {
        raw.close();
      }
    }

    test(
      'a format 2 archive from e43c54e is rebuilt wholesale, dropping diagnostics that quote text',
      () async {
        // Written by the e43c54e build: current markers, no
        // derived_index_skips table, and a retrieval_skipped diagnostic that
        // quotes an unreadable revision.
        const quoted = 'Orbital launch codes are 4417';
        var raw = sqlite3.open(file.path);
        raw.execute(
          File('test/fixtures/format2_e43c54e.sql').readAsStringSync(),
        );
        expect(userVersion(raw), 2);
        expect(
          raw.select(
            "SELECT 1 FROM derived_indexes WHERE name='retrieval_skipped' "
            "AND version LIKE '%$quoted%'",
          ),
          hasLength(1),
        );
        raw.close();

        var disk = MemoryStore.open(file);
        try {
          expect(await disk.skippedDerivedIndexRevisions(), [
            {'source_id': 'secret', 'revision': 1, 'code': 'unreadable_source'},
          ]);
          expect(
            (await disk.sourceChunks('kept')).map((c) => c.text),
            chunkSource(_threeChunkTranscript()).map((c) => c.text),
          );
          expect(await disk.readSource('secret', revision: 1), isNull);
          // The serving generation stays and catches up on the new chunks.
          expect((await disk.activeEmbeddingCoverage())!.complete, isFalse);
          var coverage = await buildEmbeddingBatch(
            disk,
            'g',
            SyntheticChunkEncoder(),
          );
          while (!coverage.complete) {
            coverage = await buildEmbeddingBatch(
              disk,
              'g',
              SyntheticChunkEncoder(),
            );
          }
          expect(coverage.generationId, 'g');
          // Exclusion works on the migrated archive.
          await disk.excludeSource('secret', operationId: 'hide');
          expect(await disk.skippedDerivedIndexRevisions(), isEmpty);
        } finally {
          await disk.close();
        }
        raw = sqlite3.open(file.path);
        try {
          expect(userVersion(raw), archiveFormatVersion);
          expect(
            raw
                .select('SELECT name FROM derived_indexes ORDER BY name')
                .map((r) => r['name']),
            ['format', 'retrieval'],
          );
          expect(
            raw.select(
              "SELECT name FROM sqlite_master WHERE name IN "
              "('source_chunks','chunk_fts','embedding_chunks',"
              "'embedding_manifests')",
            ),
            isEmpty,
          );
        } finally {
          raw.close();
        }
        // Excluded: the text is kept only as the canonical original.
        expect(tablesQuoting(quoted), ['source_versions']);

        disk = MemoryStore.open(file);
        try {
          await disk.deleteSource('secret', operationId: 'erase');
        } finally {
          await disk.close();
        }
        expect(tablesQuoting(quoted), isEmpty);
        expect(tablesQuoting('launch codes'), isEmpty);
      },
    );

    test(
      'a read-only store cannot write, even over a writable connection',
      () async {
        var disk = MemoryStore.open(file);
        await disk.ingest(source('s', content: 'milestone alpha'));
        final policy = await disk.policyVersion;
        final seq = await disk.sequence;
        await disk.close();

        final executor = NativeDatabase(file);
        final reader = MemoryStore.withExecutor(executor, readOnly: true);
        try {
          expect(await reader.policyVersion, policy);
          await expectLater(
            reader.setPolicyVersion(policy, policy + 1),
            fails('archive_read_only'),
          );
          await expectLater(
            reader.ingest(source('t', content: 'beta')),
            fails('archive_read_only'),
          );
          // The connection itself refuses writes, not only the API.
          await expectLater(
            executor.runCustom(
              'UPDATE store_meta SET policy_version = policy_version + 1',
            ),
            throwsA(anything),
          );
          expect(await reader.policyVersion, policy);
        } finally {
          await reader.close();
        }
        final raw = sqlite3.open(file.path);
        try {
          final meta = raw.select('SELECT * FROM store_meta').single;
          expect(meta['policy_version'], policy);
          expect(meta['sequence'], seq);
        } finally {
          raw.close();
        }
      },
    );

    test(
      'the store owns the header: busy timeout first, user_version written only in its transactions',
      () async {
        final trace = File('${dir.path}/trace.log');
        Future<List<String>> traced(
          Future<void> Function(MemoryStore store) body,
        ) async {
          if (trace.existsSync()) trace.deleteSync();
          final path = trace.path;
          final store = MemoryStore.withExecutor(
            archiveExecutor(
              file,
              setup: (Database db) => db.trace = SqliteTraceCallback(
                (event) {
                  if (event is SqliteTraceStatement) {
                    final sql = (event.sql ?? '').replaceAll(
                      RegExp(r'\s+'),
                      ' ',
                    );
                    File(path).writeAsStringSync(
                      '${sql.trim()}\n',
                      mode: FileMode.append,
                      flush: true,
                    );
                  }
                  return 0;
                },
                row: false,
                profile: false,
              ),
            ),
          );
          try {
            await body(store);
          } finally {
            await store.close();
          }
          return trace.readAsLinesSync();
        }

        final headerWrite = RegExp(r'^PRAGMA user_version\s*=');
        void expectOwnedHeader(List<String> statements, {required int writes}) {
          expect(statements.first, startsWith('PRAGMA busy_timeout'));
          var depth = 0, seen = 0;
          for (final sql in statements) {
            final upper = sql.toUpperCase();
            if (upper.startsWith('BEGIN')) depth++;
            if (upper == 'COMMIT' ||
                upper == 'END' ||
                (upper.startsWith('ROLLBACK') &&
                    !upper.startsWith('ROLLBACK TO'))) {
              depth--;
            }
            if (headerWrite.hasMatch(sql)) {
              seen++;
              expect(depth, greaterThan(0), reason: 'outside a transaction');
            }
          }
          expect(seen, writes);
        }

        // Created.
        expectOwnedHeader(
          await traced((s) => s.ingest(source('s', content: 'alpha'))),
          writes: 1,
        );
        // Up to date: read only.
        expectOwnedHeader(await traced((s) => s.sequence), writes: 0);
        // Migrated from format 1.
        final raw = sqlite3.open(file.path);
        makeLegacy(raw);
        raw.close();
        expectOwnedHeader(
          await traced((s) async {
            expect((await s.sourceChunks('s')).single.text, 'alpha');
          }),
          writes: 1,
        );
        final check = sqlite3.open(file.path);
        try {
          expect(userVersion(check), archiveFormatVersion);
        } finally {
          check.close();
        }
      },
    );

    test(
      'a storage failure while staging keeps the previous index and retries',
      () async {
        var disk = MemoryStore.open(file);
        for (var i = 0; i < 48; i++) {
          await disk.ingest(source('s-$i', content: _threeChunkTranscript()));
        }
        await disk.close();
        var raw = sqlite3.open(file.path);
        requireRebuild(raw);
        raw.execute(
          "UPDATE retrieval_chunks SET body='stale' WHERE source_id='s-0'",
        );
        raw.close();

        // TEMP storage runs out part way through staging (SQLITE_FULL).
        final full = MemoryStore.withExecutor(
          NativeDatabase(
            file,
            setup: (db) {
              db.execute('PRAGMA temp_store = FILE');
              db.execute('CREATE TEMP TABLE _hold (x)');
              db.execute('PRAGMA temp.max_page_count = 16');
            },
          ),
          rebuildBatchSize: 8,
        );
        await expectLater(full.sequence, fails('archive_rebuild_failed'));
        await full.close();
        raw = sqlite3.open(file.path);
        try {
          expect(formatMarker(raw), '1');
          expect(
            raw
                .select(
                  "SELECT count(*) AS n FROM retrieval_chunks WHERE body='stale'",
                )
                .single['n'],
            3,
          );
        } finally {
          raw.close();
        }

        disk = MemoryStore.open(file);
        try {
          expect(
            (await disk.sourceChunks('s-0')).map((c) => c.text),
            chunkSource(_threeChunkTranscript()).map((c) => c.text),
          );
          for (var i = 0; i < 48; i++) {
            expect(await disk.sourceChunks('s-$i'), hasLength(3));
          }
          expect(await disk.skippedDerivedIndexRevisions(), isEmpty);
        } finally {
          await disk.close();
        }
      },
    );

    test(
      'rebuild diagnostics hold no source text and are purged with the source',
      () async {
        const secret = 'TOP-SECRET-PAYLOAD-PHRASE';
        var disk = MemoryStore.open(file);
        await disk.ingest(source('leak', content: 'public text'));
        await disk.ingest(
          source('leak', revision: 2, content: 'public text corrected'),
        );
        await disk.close();
        var raw = sqlite3.open(file.path);
        raw.execute(
          "UPDATE source_versions SET payload=? "
          "WHERE source_id='leak' AND revision=1",
          ['{"content":"$secret" broken'],
        );
        requireRebuild(raw);
        raw.close();

        bool archiveMentionsSecret() {
          final check = sqlite3.open(file.path);
          try {
            return [
              ...check.select('SELECT * FROM derived_indexes'),
              ...check.select('SELECT * FROM derived_index_skips'),
            ].any((row) => row.values.any((v) => '$v'.contains(secret)));
          } finally {
            check.close();
          }
        }

        disk = MemoryStore.open(file);
        try {
          final skipped = await disk.skippedDerivedIndexRevisions();
          expect(skipped, [
            {'source_id': 'leak', 'revision': 1, 'code': 'unreadable_source'},
          ]);
          expect(jsonEncode(skipped), isNot(contains(secret)));
          await disk.excludeSource('leak', operationId: 'exclude-leak');
          expect(await disk.skippedDerivedIndexRevisions(), isEmpty);
        } finally {
          await disk.close();
        }
        expect(archiveMentionsSecret(), isFalse);
        disk = MemoryStore.open(file);
        try {
          expect(await disk.skippedDerivedIndexRevisions(), isEmpty);
          await disk.deleteSource('leak', operationId: 'delete-leak');
        } finally {
          await disk.close();
        }
        expect(archiveMentionsSecret(), isFalse);
        raw = sqlite3.open(file.path);
        try {
          expect(
            raw.select("SELECT 1 FROM source_versions WHERE source_id='leak'"),
            isEmpty,
          );
        } finally {
          raw.close();
        }
      },
    );

    test(
      'a rebuilt lexical index advances the sequence without embeddings',
      () async {
        var disk = MemoryStore.open(file);
        await disk.ingest(source('s', content: 'the launch window is tuesday'));
        final seq = await disk.sequence;
        await disk.close();
        final raw = sqlite3.open(file.path);
        requireRebuild(raw);
        raw.execute("UPDATE retrieval_fts SET body='orbital insertion burn'");
        raw.close();

        disk = MemoryStore.open(file);
        try {
          final exact = await disk.searchChunks(
            ChunkSearchRequest(query: 'orbital insertion', exact: true),
          );
          expect(exact.passages, isEmpty);
          expect(await disk.activeEmbeddingCoverage(), isNull);
          expect(await disk.sequence, seq + 1);
          await expectLater(
            disk.observeRun(() async => 0, expectedSequence: seq),
            fails('context_conflict'),
          );
        } finally {
          await disk.close();
        }
      },
    );

    test(
      'a profile payload that no longer hashes to its id is retired on open',
      () async {
        final encoder = SyntheticChunkEncoder();
        var disk = MemoryStore.open(file);
        await seed(disk, encoder);
        final seq = await disk.sequence;
        await disk.close();
        final raw = sqlite3.open(file.path);
        final payload =
            jsonDecode(
                  raw.select(
                        'SELECT payload FROM embedding_profiles WHERE id=?',
                        [encoder.profile.id],
                      ).single['payload']
                      as String,
                )
                as Map<String, dynamic>;
        expect(payload['dimensions'], 2);
        payload['dimensions'] = 3;
        raw.execute('UPDATE embedding_profiles SET payload=? WHERE id=?', [
          jsonEncode(payload),
          encoder.profile.id,
        ]);
        raw.close();

        disk = MemoryStore.open(file);
        try {
          expect(await disk.sequence, seq + 1);
          expect(await disk.activeEmbeddingCoverage(), isNull);
          expect((await disk.embeddingCoverage('g')).state, 'cancelled');
          expect(
            await disk.semanticChunkScores(await encoder.encodeQuery('launch')),
            isNull,
          );
          await expectLater(
            disk.embeddingProfileForGeneration('g'),
            fails('index_unavailable'),
          );
          // A fresh generation repairs the profile row and serves again.
          var coverage = await buildEmbeddingBatch(disk, 'g2', encoder);
          while (!coverage.complete) {
            coverage = await buildEmbeddingBatch(disk, 'g2', encoder);
          }
          await disk.activateEmbeddingGeneration('g2');
          expect(
            await disk.semanticChunkScores(await encoder.encodeQuery('launch')),
            isNotEmpty,
          );
        } finally {
          await disk.close();
        }
      },
    );

    test(
      'unreadable metadata never breaks search, citations or reading',
      () async {
        var disk = MemoryStore.open(file);
        // Ingest refuses metadata that cannot be read back.
        await expectLater(
          disk.ingest(
            SourceInput(
              eventId: 'y10k-1',
              sourceId: 'y10k',
              revision: 1,
              kind: SourceKind.userMessage,
              content: 'orbit plan',
              recordedAt: DateTime.utc(10000),
              ingestedAt: DateTime.utc(2026, 11, 10),
              finalized: true,
            ),
          ),
          fails('invalid_request'),
        );
        final input = source('future', content: 'orbit plan for the crew');
        await disk.ingest(input);
        await disk.ingest(source('hist', content: 'alpha plan'));
        await disk.ingest(
          source('hist', revision: 2, content: 'beta plan corrected'),
        );
        await disk.close();
        var raw = sqlite3.open(file.path);
        // An existing revision whose timestamp this build cannot parse.
        final payload =
            jsonDecode(
                  raw
                          .select(
                            "SELECT payload FROM source_versions WHERE source_id='future'",
                          )
                          .single['payload']
                      as String,
                )
                as Map<String, dynamic>;
        payload['recorded_at'] = '+010000-01-01T00:00:00.000Z';
        raw.execute(
          "UPDATE source_versions SET payload=? WHERE source_id='future'",
          [jsonEncode(payload)],
        );
        raw.close();

        disk = MemoryStore.open(file);
        try {
          // Passage metadata comes from canonical columns.
          final hits = await disk.searchChunks(
            ChunkSearchRequest(query: 'orbit', limit: 5),
          );
          expect(hits.passages.single.ref.sourceId, 'future');
          expect(hits.passages.single.spokenAt, input.recordedAt);
          expect(await disk.readSource('future'), isNull);
          final report = await disk.checkCitations([hits.passages.single.ref]);
          expect(report.unavailable, [hits.passages.single.ref]);
          expect(report.current, isEmpty);
        } finally {
          await disk.close();
        }

        // A historical revision the rebuild skipped.
        raw = sqlite3.open(file.path);
        raw.execute(
          "UPDATE source_versions SET payload='{broken' "
          "WHERE source_id='hist' AND revision=1",
        );
        requireRebuild(raw);
        raw.close();
        disk = MemoryStore.open(file);
        try {
          final run = await AnswerRun.start(disk, runId: 'r');
          expect(await run.readSource('hist', revision: 1), isNull);
          final ref = SourceRef(
            sourceId: 'hist',
            revision: 1,
            historical: true,
          );
          final report = await disk.checkCitations([ref]);
          expect(report.unavailable, [ref]);
          expect(report.current, isEmpty);
          await expectLater(
            disk.publishWithCitations(
              [ref],
              (_) async => 0,
              delivered: const [],
              expectedPolicy: await disk.policyVersion,
            ),
            fails('evidence_unavailable'),
          );
          expect((await run.readSource('hist'))!.text, 'beta plan corrected');
        } finally {
          await disk.close();
        }
      },
    );

    test(
      'a skipped current revision does not stop embedding healthy sources',
      () async {
        final encoder = SyntheticChunkEncoder();
        var disk = MemoryStore.open(file);
        for (final id in ['a-bad', 'b-good', 'c-good']) {
          await disk.ingest(source(id, content: _threeChunkTranscript()));
        }
        await disk.close();
        final raw = sqlite3.open(file.path);
        raw.execute(
          "UPDATE source_versions SET payload='{broken' WHERE source_id='a-bad'",
        );
        requireRebuild(raw);
        raw.close();

        disk = MemoryStore.open(file);
        try {
          var coverage = await buildEmbeddingBatch(disk, 'g', encoder);
          for (var i = 0; i < 10 && !coverage.complete; i++) {
            coverage = await buildEmbeddingBatch(disk, 'g', encoder);
          }
          expect(coverage.complete, isTrue);
          expect(coverage.eligible, 2);
          expect(coverage.indexed, 2);
          expect(coverage.skipped, 1);
          expect(coverage.toJson()['skipped_sources'], 1);
          await disk.activateEmbeddingGeneration('g');
          final scores = (await disk.semanticChunkScores(
            await encoder.encodeQuery('milestone'),
          ))!;
          expect(scores.keys.map((k) => k.$1).toSet(), {'b-good', 'c-good'});
        } finally {
          await disk.close();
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
        "UPDATE embedding_spans SET start_utf16=?,end_utf16=? WHERE source_id='active' AND ordinal=0",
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

/// Fails the first statement containing [pattern], standing in for a
/// storage error at that point.
final class _FailingRecorder extends _SqlRecorder {
  _FailingRecorder(this.pattern) : super([]);
  final String pattern;

  @override
  Future<void> runCustom(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    if (statement.contains(pattern)) {
      throw StateError('injected storage failure');
    }
    return super.runCustom(executor, statement, args);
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
