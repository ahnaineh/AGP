import 'dart:io';

import 'package:agp_memory/agp_memory.dart';
import 'package:drift/native.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

final _recordedAt = DateTime.utc(2026, 10, 5);

SourceInput _source(String id, String text, {String? speaker}) => SourceInput(
  eventId: 'ingest-$id',
  sourceId: id,
  revision: 1,
  kind: SourceKind.transcript,
  content: text,
  recordedAt: _recordedAt,
  ingestedAt: _recordedAt,
  finalized: true,
  speakerLabel: speaker,
);

void main() {
  test('folds alefs, alef maqsura, taa marbuta, marks, and digits', () {
    expect(
      foldArabicForSearch('آ أ إ ٱ إِلَـى المَدرَسَةُ ٠١٢٣٤٥٦٧٨٩ ۰۱۲۳۴۵۶۷۸۹'),
      'ا ا ا ا الي المدرسه 0123456789 0123456789',
    );
    expect(foldArabicForSearch('الاجتماعات'), 'الاجتماعات');
    expect(ftsQuery('ـًّ'), isNull);
    expect(ftsQuery('ـًّ', exact: true), isNull);
  });

  test('keeps hamza seated on waw and yeh', () {
    expect(foldArabicForSearch('ؤ ئ و\u0654 ي\u0654'), 'ؤ ئ ؤ ئ');
  });

  test('keeps non-Arabic FTS fields and queries unchanged', () async {
    const body = '  The Quick—Brown café!\nBudget: 3,000.  ';
    const speaker = 'Alex Smith';
    final raw = sqlite3.openInMemory();
    final store = MemoryStore.withExecutor(
      NativeDatabase.opened(raw, enableMigrations: false),
    );
    addTearDown(store.close);
    await store.ingest(_source('english', body, speaker: speaker));

    expect(foldArabicForSearch(body), body);
    final indexed = raw.select('SELECT body, speakers FROM retrieval_fts');
    expect(indexed.single['body'], chunkSource(body).single.text);
    expect(indexed.single['speakers'], speaker);
    expect(ftsQuery('The Quick—Brown café!'), '"quick" OR "brown" OR "café"');
    expect(
      ftsQuery('The Quick—Brown café!', exact: true),
      '"the quick brown café"',
    );
  });

  group('Arabic keyword retrieval', () {
    late MemoryStore store;

    setUp(() => store = MemoryStore.inMemory());
    tearDown(() => store.close());

    Future<List<String>> search(String query, {bool exact = false}) async {
      final results = await store.searchChunks(
        ChunkSearchRequest(query: query, exact: exact),
      );
      return results.passages.map((p) => p.ref.sourceId).toList();
    }

    for (final (first, second) in [
      ('أحمد', 'احمد'),
      ('المدرسة', 'المدرسه'),
      ('٣٠٠٠', '3000'),
      ('الميزانيّة', 'الميزانية'),
    ]) {
      test('matches $first and $second in both directions', () async {
        await store.ingest(_source('first', first));
        await store.ingest(_source('second', second));
        for (final query in [first, second]) {
          expect(await search(query), unorderedEquals(['first', 'second']));
          expect(
            await search(query, exact: true),
            unorderedEquals(['first', 'second']),
          );
        }
      });
    }

    test('finds a speaker whose name is absent from the body', () async {
      await store.ingest(_source('named', 'تأجل الموعد', speaker: 'أحمد'));
      await store.ingest(_source('other', 'تأجل الموعد', speaker: 'ميرا'));
      expect(await search('أحمد'), ['named']);
      expect(await search('احمد', exact: true), ['named']);
    });

    test('exact search keeps whole tokens, word order, and articles', () async {
      await store.ingest(_source('substring', 'وردة المدرسة'));
      await store.ingest(_source('phrase', 'رد المدرسة'));
      await store.ingest(_source('reversed', 'المدرسة رد'));
      expect(
        await search('رد', exact: true),
        unorderedEquals(['phrase', 'reversed']),
      );
      expect(await search('رد المدرسه', exact: true), ['phrase']);
      expect(await search('مدرسه', exact: true), isEmpty);
    });
  });

  test('rebuild folds existing FTS rows and keeps original citations', () async {
    const body = 'الميزانيّة ٣٠٠٠';
    const speaker = 'أحمد';
    final dir = await Directory.systemTemp.createTemp('agp-arabic-rebuild-');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/archive.sqlite');
    final initial = MemoryStore.open(file);
    final int sequence;
    try {
      await initial.ingest(_source('arabic', body, speaker: speaker));
      sequence = await initial.sequence;
    } finally {
      await initial.close();
    }

    // Format 3 used the same tables but stored the original strings in FTS.
    final raw = sqlite3.open(file.path);
    try {
      raw.execute('PRAGMA user_version = 3');
      raw.execute("UPDATE derived_indexes SET version='3' WHERE name='format'");
      raw.execute(
        "UPDATE derived_indexes SET version='unified-turn-v4;embedding-parts-v1' "
        "WHERE name='retrieval'",
      );
      raw.execute('UPDATE retrieval_fts SET body=?, speakers=?', [
        body,
        speaker,
      ]);
    } finally {
      raw.close();
    }

    final rebuilt = MemoryStore.open(file);
    try {
      expect(await rebuilt.sequence, sequence + 1);
      for (final query in ['الميزانية 3000', 'احمد']) {
        final results = await rebuilt.searchChunks(
          ChunkSearchRequest(query: query, exact: true),
        );
        final passage = results.passages.single;
        expect(passage.text, body);
        expect(passage.speakers, [speaker]);
        expect(passage.ref.startUtf16, 0);
        expect(passage.ref.endUtf16, body.length);
        expect((await rebuilt.readCitedPassage(passage.ref))!.text, body);
      }
    } finally {
      await rebuilt.close();
    }

    final reopened = MemoryStore.open(file);
    addTearDown(reopened.close);
    expect(await reopened.sequence, sequence + 1);
  });
}
