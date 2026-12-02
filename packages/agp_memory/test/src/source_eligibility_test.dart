import 'dart:convert';

import 'package:agp_memory/agp_memory.dart';
import 'package:drift/drift.dart'
    show ApplyInterceptor, QueryExecutor, QueryInterceptor, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import '../../example/synthetic_chunk_encoder.dart';
import 'embedding_index_test.dart' show source, fails;

/// A store over [raw], so a test can change stored rows without a rebuild.
MemoryStore _storeOver(Database raw) => MemoryStore.withExecutor(
  NativeDatabase.opened(raw, enableMigrations: false),
);

void _setPayload(Database raw, String id, int revision, String payload) =>
    raw.execute(
      'UPDATE source_versions SET payload=? WHERE source_id=? AND revision=?',
      [payload, id, revision],
    );

String _payload(Database raw, String id, int revision) =>
    raw.select(
          'SELECT payload FROM source_versions '
          'WHERE source_id=? AND revision=?',
          [id, revision],
        ).single['payload']
        as String;

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('a stored revision that does not read back as its row', () {
    // Each payload replaces the current revision's payload; the canonical
    // `content` column still holds "alpha launch window".
    final corruptions = <String, String Function(String payload)>{
      'unparseable JSON': (_) => '{"content": "alpha launch window" broken',
      'parseable, other text': (payload) {
        final json = jsonDecode(payload) as Map<String, dynamic>;
        return jsonEncode({...json, 'content': 'beta secret plan'});
      },
      'parseable, other source': (payload) {
        final json = jsonDecode(payload) as Map<String, dynamic>;
        return jsonEncode({...json, 'source_id': 'b'});
      },
    };
    for (final MapEntry(key: name, value: corrupt) in corruptions.entries) {
      test('($name) is unavailable to reads, reopening and release', () async {
        final raw = sqlite3.openInMemory();
        final store = _storeOver(raw);
        try {
          await store.ingest(source('a', content: 'alpha launch window'));
          final chunk = (await store.sourceChunks('a')).single;
          final ref = SourceRef(
            sourceId: 'a',
            revision: 1,
            startUtf16: chunk.startChar,
            endUtf16: chunk.endChar,
          );
          _setPayload(raw, 'a', 1, corrupt(_payload(raw, 'a', 1)));

          expect(await store.readSource('a'), isNull);
          expect(await store.readSource('a', revision: 1), isNull);
          expect(await store.readSourceWindow('a'), isNull);
          expect(await store.readCitedPassage(ref), isNull);
          expect(await store.readCitedPassage(ref, withContext: true), isNull);
          final report = await store.checkCitations([ref]);
          expect(report.current, isEmpty);
          expect(report.unavailable.single.sourceId, 'a');
          var published = false;
          await expectLater(
            store.publishWithCitations(
              [ref],
              (_) async => published = true,
              delivered: [ref],
              expectedPolicy: await store.policyVersion,
            ),
            fails('evidence_unavailable'),
          );
          expect(published, isFalse);
        } finally {
          await store.close();
        }
      });
    }
  });

  test(
    'text with a leading byte order mark reads, reopens and releases as stored',
    () async {
      final store = MemoryStore.inMemory();
      try {
        const text = '\ufeffMira: Cafe\u0301 launch window \u{1F600}';
        await store.ingest(source('bom', content: text));
        expect((await store.readSource('bom'))!.input.content, text);
        final chunk = (await store.sourceChunks('bom')).single;
        final ref = SourceRef(
          sourceId: 'bom',
          revision: 1,
          startUtf16: chunk.startChar,
          endUtf16: chunk.endChar,
        );
        expect(
          (await store.readCitedPassage(ref))!.text,
          text.substring(chunk.startChar, chunk.endChar),
        );
        expect((await store.checkCitations([ref])).current, hasLength(1));
      } finally {
        await store.close();
      }
    },
  );

  test(
    'an exclusion between the head check and the text read cannot leak the text',
    () async {
      final hook = _BeforeSelect('source_versions');
      final store = MemoryStore.withExecutor(
        NativeDatabase.memory().interceptWith(hook),
      );
      try {
        await store.ingest(source('a', content: 'alpha launch window'));
        final chunk = (await store.sourceChunks('a')).single;
        final ref = SourceRef(
          sourceId: 'a',
          revision: 1,
          startUtf16: chunk.startChar,
          endUtf16: chunk.endChar,
        );
        // The source is excluded right before the first statement that
        // reads source text; source_versions keeps the excluded original.
        hook.before = () => store.excludeSource('a', operationId: 'hide');
        expect(await store.readCitedPassage(ref), isNull);
        expect(hook.before, isNull, reason: 'the exclusion ran');
        expect((await store.checkCitations([ref])).withdrawn, hasLength(1));
      } finally {
        await store.close();
      }
    },
  );

  test(
    'an unreadable current revision is paged past and withheld instead of starving the batch',
    () async {
      final raw = sqlite3.openInMemory();
      final store = _storeOver(raw);
      try {
        await store.ingest(source('a', content: 'alpha launch window'));
        await store.ingest(source('b', content: 'beta delivery plan'));
        // No rebuild: the lexically first source stops reading back while
        // its retrieval chunks are still indexed.
        _setPayload(raw, 'a', 1, '{broken');
        final seq = await store.sequence;
        final encoder = SyntheticChunkEncoder();

        final coverage = await buildEmbeddingBatch(
          store,
          'g',
          encoder,
          limit: 1,
        );
        expect(coverage.indexed, 1);
        expect(coverage.eligible, 1);
        expect(coverage.skipped, 1);
        expect(coverage.complete, isTrue);
        await store.activateEmbeddingGeneration('g');
        expect((await store.activeEmbeddingCoverage())!.complete, isTrue);
        expect(await store.skippedDerivedIndexRevisions(), [
          {'source_id': 'a', 'revision': 1, 'code': 'unreadable_source'},
        ]);
        // Withholding changed what search returns, so the sequence moved.
        expect(await store.sequence, greaterThan(seq));
        expect(
          (await store.searchChunks(
            ChunkSearchRequest(query: 'alpha', limit: 5),
          )).passages,
          isEmpty,
        );
        expect(
          (await store.searchChunks(
            ChunkSearchRequest(query: 'beta', limit: 5),
          )).passages.single.ref.sourceId,
          'b',
        );
      } finally {
        await store.close();
      }
    },
  );

  test(
    'a transcript starting with a byte order mark is embedded, one source per batch',
    () async {
      final store = MemoryStore.inMemory();
      try {
        await store.ingest(
          source('a', content: '\ufeffalpha launch window review'),
        );
        await store.ingest(source('b', content: 'beta delivery plan review'));
        final encoder = _CountingEncoder(SyntheticChunkEncoder());
        var coverage = await buildEmbeddingBatch(store, 'g', encoder, limit: 1);
        expect(coverage.indexed, 1);
        expect(encoder.encoded, 1);
        coverage = await buildEmbeddingBatch(store, 'g', encoder, limit: 1);
        expect(coverage.indexed, 2);
        expect(coverage.complete, isTrue);
        expect(encoder.encoded, 2);
      } finally {
        await store.close();
      }
    },
  );

  test(
    'a source that becomes unavailable mid-batch does not stop later sources',
    () async {
      final store = MemoryStore.inMemory();
      try {
        await store.ingest(source('a', content: 'alpha launch window review'));
        await store.ingest(source('b', content: 'beta delivery plan review'));
        final encoder = _CountingEncoder(SyntheticChunkEncoder());
        // Excluded while its first chunk is being prepared for the model.
        encoder.onPrepare = (text) async {
          if (text.startsWith('alpha')) {
            encoder.onPrepare = null;
            await store.excludeSource('a', operationId: 'hide');
          }
        };
        final coverage = await buildEmbeddingBatch(store, 'g', encoder);
        expect(encoder.encoded, 1, reason: 'only b reached the model');
        expect(coverage.indexed, 1);
        expect(coverage.eligible, 1);
        expect(coverage.complete, isTrue);
      } finally {
        await store.close();
      }
    },
  );
}

/// Runs [before] once, right before the first select whose SQL contains
/// [pattern].
final class _BeforeSelect extends QueryInterceptor {
  _BeforeSelect(this.pattern);
  final String pattern;
  Future<void> Function()? before;

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    final hook = before;
    if (hook != null && statement.contains(pattern)) {
      before = null;
      await hook();
    }
    return super.runSelect(executor, statement, args);
  }
}

/// Counts model calls and can run [onPrepare] while a chunk is prepared.
final class _CountingEncoder implements ChunkEmbeddingEncoder {
  _CountingEncoder(this._inner);
  final SyntheticChunkEncoder _inner;
  int encoded = 0;
  Future<void> Function(String text)? onPrepare;

  @override
  EmbeddingProfile get profile => _inner.profile;

  @override
  Future<ProfileVector> encodeDocument(String text) =>
      _inner.encodeDocument(text);

  @override
  Future<ProfileVector> encodeQuery(String text) => _inner.encodeQuery(text);

  @override
  Future<PreparedEmbeddingInput> prepareDocument(String originalChunk) async {
    await onPrepare?.call(originalChunk);
    return _inner.prepareDocument(originalChunk);
  }

  @override
  Future<ChunkEncoding> encodePreparedDocument(PreparedEmbeddingInput input) {
    encoded++;
    return _inner.encodePreparedDocument(input);
  }
}
