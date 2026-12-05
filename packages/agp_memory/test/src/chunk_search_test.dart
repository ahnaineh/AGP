import 'dart:io';

import 'package:agp_memory/agp_memory.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import '../../example/synthetic_chunk_encoder.dart';

final _t0 = DateTime.utc(2026, 10, 5, 7);
var _event = 0;

Meeting _meeting(String id, int day, String title) => Meeting(
  id: id,
  title: title,
  startedAt: _t0.add(Duration(days: day)),
  timezone: 'UTC',
);

SourceInput _source(
  String id,
  String content, {
  String? meetingId,
  int day = 0,
  int revision = 1,
  SourceKind kind = SourceKind.transcript,
}) => SourceInput(
  eventId: 'e${_event++}',
  sourceId: id,
  revision: revision,
  kind: kind,
  content: content,
  recordedAt: _t0.add(Duration(days: day)),
  ingestedAt: _t0.add(Duration(days: day)),
  finalized: true,
  meetingId: meetingId,
  reason: revision > 1 ? 'Transcription fix' : null,
);

const _kickoff = '''
[00:00:04] Rania: Okay, let's start. This is the kickoff for the delivery pilot.
[00:00:31] Karim: Is ninety minutes the promise to the customer?
[00:02:00] Karim: I proposed a hundred and fifty thousand lira per delivery.
[00:02:05] Lina: I don't want to price in lira. Two dollars flat.
[00:02:30] Rania: Decision: delivery fee is two dollars flat. Agreed?
[00:02:40] Karim: Yes.
[00:04:01] Tarek: Unrelated, but is the office closed on Friday? There's a strike.
''';

const _goNoGo = '''
[00:00:10] Karim: Load test passed. It held six hundred and fifty concurrent users.
[00:01:24] Tarek: At two dollars flat we lose money on sixty percent of orders.
[00:01:57] Rania: Decision: delivery fee is two dollars fifty flat, free above forty dollars.
''';

void main() {
  test(
    'a malformed payload does not block search of healthy passages',
    () async {
      final dir = Directory.systemTemp.createTempSync('agp-malformed-search-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/memory.sqlite');
      final store = MemoryStore.open(file);
      await store.ingest(_source('damaged', 'Shared budget was discussed.'));
      await store.ingest(_source('healthy', 'Shared budget was approved.'));
      await store.close();

      final raw = sqlite3.open(file.path);
      raw.execute(
        "UPDATE source_versions SET payload='{' WHERE source_id='damaged'",
      );
      raw.close();

      final reopened = MemoryStore.open(file);
      addTearDown(reopened.close);
      final results = await reopened.searchChunks(
        ChunkSearchRequest(query: 'shared budget'),
      );
      final healthy = results.passages.singleWhere(
        (p) => p.ref.sourceId == 'healthy',
      );
      expect(
        (await reopened.readCitedPassage(healthy.ref))?.text,
        contains('approved'),
      );
      expect(await reopened.readSource('damaged'), isNull);
    },
  );

  group('chunker', () {
    test('parses timestamped speaker turns', () {
      final chunks = chunkSource(
        '[00:00:04] Rania: Hello.\n[00:01:10] Karim: Load test passed.\n[01:02:03] Rania: Great.',
      );
      expect(chunks.single.speakers, ['Rania', 'Karim']);
      expect(chunks.single.offsetStartMs, 4000);
      // The last utterance's duration is unknown: open-ended.
      expect(chunks.single.offsetEndMs, 3723000);
      expect(chunks.single.openEnd, isTrue);
      // A known end of the source is kept for the last chunk.
      expect(
        chunkSource(
          '[00:00:04] Rania: Hello.',
          baseEndMs: 60000,
        ).single.offsetEndMs,
        60000,
      );
    });

    test('empty and whitespace-only sources produce no chunks', () {
      expect(chunkSource(''), isEmpty);
      expect(chunkSource('   \n\t\r\n  '), isEmpty);
    });

    test('long turns never split a surrogate pair and keep exact offsets', () {
      final text = '${'a' * 899}😀${'b' * 800}';
      final chunks = chunkSource(text);
      expect(chunks.length, greaterThan(1));
      for (final c in chunks) {
        expect(text.substring(c.startChar, c.endChar), c.text);
        expect(c.text.length, lessThanOrEqualTo(maxChunkChars));
        expect(
          estimateE5Tokens(c.text),
          lessThanOrEqualTo(maxChunkEstimatedTokens),
        );
        for (final edge in [c.startChar, c.endChar]) {
          if (edge == 0 || edge == text.length) continue;
          final before = text.codeUnitAt(edge - 1);
          expect(before >= 0xd800 && before <= 0xdbff, isFalse);
        }
      }
      // Surrogate pair sitting directly on a tight custom cap boundary.
      final tight = 'abcd😀efgh';
      final tightChunks = chunkSource(
        tight,
        maxChars: 5,
        maxEstimatedTokens: 64,
      );
      expect(tightChunks.map((c) => c.text).toList(), ['abcd', '😀efg', 'h']);
      for (final c in tightChunks) {
        expect(tight.substring(c.startChar, c.endChar), c.text);
      }
    });

    test('supports "Name (mm:ss):" and untimed recurring labels', () {
      final timed = chunkSource('Sara (05:12): one\nOmar (05:20): two');
      expect(timed.single.speakers, ['Sara', 'Omar']);
      expect(timed.single.offsetStartMs, 312000);
      final untimed = chunkSource('SARAH: a\nOMAR: b\nSARAH: c\nOMAR: d');
      expect(untimed.single.speakers, ['SARAH', 'OMAR']);
    });

    test('prose labels like "Agreed:" are not speakers', () {
      final chunks = chunkSource(
        'Agreed: Friday is the launch date.\nAction item: send the deck.',
      );
      expect(chunks.single.speakers, isEmpty);
    });

    test('times and URLs inside a line are not labels', () {
      final chunks = chunkSource(
        'Meet at 10:30 tomorrow.\nSee https://example.com for details.',
      );
      expect(chunks.single.speakers, isEmpty);
    });

    test('long transcripts become bounded overlapping windows covering all', () {
      String two(int v) => v.toString().padLeft(2, '0');
      final lines = [
        for (var i = 0; i < 200; i++)
          '[00:${two(i ~/ 60)}:${two(i % 60)}] ${i.isEven ? 'Rania' : 'Karim'}: sentence $i about the pilot.',
      ];
      final content = lines.join('\n');
      final chunks = chunkSource(content);
      expect(chunks.length, greaterThan(5));
      for (final c in chunks) {
        expect(c.text.length, lessThanOrEqualTo(maxChunkChars));
        expect(
          estimateE5Tokens(c.text),
          lessThanOrEqualTo(maxChunkEstimatedTokens),
        );
        expect(content.substring(c.startChar, c.endChar), c.text);
      }
      for (var i = 1; i < chunks.length; i++) {
        expect(chunks[i].startChar, lessThan(chunks[i - 1].endChar));
      }
      for (final line in lines) {
        expect(chunks.any((c) => c.text.contains(line)), isTrue);
      }
    });

    test('turn packing respects token cap on multilingual and emoji text', () {
      final samples = [
        // Dense Arabic text (1 estimated token per UTF-16 unit)
        List.filled(120, 'مرحبا بالجميع في اجتماع الإطلاق').join(' '),
        // Dense CJK text
        List.filled(200, '会议纪要确认发布时间。').join(),
        // Dense emoji text (surrogate pairs)
        List.filled(300, '😀').join(),
        // Timestamp-dense transcript
        [
          for (var i = 0; i < 80; i++)
            '[00:${(i ~/ 60).toString().padLeft(2, '0')}:${(i % 60).toString().padLeft(2, '0')}] Sofia: Ok.',
        ].join('\n'),
      ];
      for (final sample in samples) {
        final chunks = chunkSource(sample);
        expect(chunks.length, greaterThan(1));
        for (final c in chunks) {
          expect(c.text.length, lessThanOrEqualTo(maxChunkChars));
          expect(
            estimateE5Tokens(c.text),
            lessThanOrEqualTo(maxChunkEstimatedTokens),
          );
          expect(estimateE5Tokens(c.text), lessThan(e5MaxTokens));
          expect(sample.substring(c.startChar, c.endChar), c.text);
        }
      }
    });

    test('long single turn splits at sentence boundaries then whitespace', () {
      final sentences = List.filled(
        40,
        'We confirmed the launch checklist and courier schedule.',
      ).join(' ');
      final turn = '[00:05:13] Sofia: $sentences';
      final chunks = chunkSource(turn);
      expect(chunks.length, greaterThan(1));
      for (final c in chunks) {
        expect(c.speakers, ['Sofia']);
        expect(c.offsetStartMs, 313000);
        expect(c.text.length, lessThanOrEqualTo(maxChunkChars));
        expect(
          estimateE5Tokens(c.text),
          lessThanOrEqualTo(maxChunkEstimatedTokens),
        );
        expect(turn.substring(c.startChar, c.endChar), c.text);
        expect(c.text.endsWith('.'), isTrue);
      }

      // Single turn without sentence punctuation splits at whitespace only.
      final wordsOnly =
          '[00:06:00] Sofia: ${List.filled(250, 'delivery').join(' ')}';
      final wordChunks = chunkSource(wordsOnly);
      expect(wordChunks.length, greaterThan(1));
      for (final c in wordChunks) {
        expect(wordsOnly.substring(c.startChar, c.endChar), c.text);
        expect(c.text.length, lessThanOrEqualTo(maxChunkChars));
        expect(
          estimateE5Tokens(c.text),
          lessThanOrEqualTo(maxChunkEstimatedTokens),
        );
        // Never cuts a word in half.
        for (final w in c.text.split(' ').skip(2)) {
          expect(w, 'delivery');
        }
      }
    });

    test(
      'non-transcript prose splits at paragraph then sentence boundaries',
      () {
        final p1 = 'First paragraph about the courier budget and schedule.';
        final p2 = 'Second paragraph covering pharmacy onboarding terms.';
        final p3 = 'Third paragraph summarizing the QA signoff criteria.';
        final doc = '$p1\n\n$p2\n\n$p3';
        // Tight cap forces paragraph boundaries without cutting mid-paragraph.
        final byParagraph = chunkSource(
          doc,
          maxChars: 120,
          maxEstimatedTokens: 200,
        );
        expect(byParagraph.length, greaterThan(1));
        for (final c in byParagraph) {
          expect(c.speakers, isEmpty);
          expect(doc.substring(c.startChar, c.endChar), c.text);
        }
        expect(byParagraph.first.text, '$p1\n\n$p2');
        expect(byParagraph.last.text, p3);

        // Giant single paragraph splits at sentence boundaries.
        final text = List.filled(120, 'One long sentence of prose.').join(' ');
        final chunks = chunkSource(text);
        expect(chunks.length, greaterThan(2));
        for (final c in chunks) {
          expect(c.text.length, lessThanOrEqualTo(maxChunkChars));
          expect(
            estimateE5Tokens(c.text),
            lessThanOrEqualTo(maxChunkEstimatedTokens),
          );
          expect(text.substring(c.startChar, c.endChar), c.text);
          expect(c.text.endsWith('.'), isTrue);
        }
      },
    );

    test('estimateE5Tokens is conservative and monotone across scripts', () {
      const sample =
          '[00:05:13] Sofia: Launch QAMAR-OPS-9 😀 مرحبا 会议纪要!  \nNext.';
      var prev = estimateE5Tokens('');
      expect(prev, e5PrefixTokenOverhead);
      for (var end = 1; end <= sample.length; end++) {
        final next = estimateE5Tokens(sample.substring(0, end));
        expect(next, greaterThanOrEqualTo(prev));
        prev = next;
      }
      expect(chunkingVersion, 'unified-turn-v4');
    });

    test('caps must fit one scalar; tiny caps never read past the text', () {
      for (final text in ['😀', 'a😀', '😀a😀', 'ab\n\ncd']) {
        expect(
          () => chunkSource(text, maxChars: 2, maxEstimatedTokens: 9),
          throwsArgumentError,
        );
        expect(
          () => chunkSource(text, maxChars: 1, maxEstimatedTokens: 99),
          throwsArgumentError,
        );
        final chunks = chunkSource(text, maxChars: 2, maxEstimatedTokens: 10);
        expect(chunks, isNotEmpty);
        var covered = 0;
        for (final c in chunks) {
          expect(c.endChar - c.startChar, lessThanOrEqualTo(2));
          // No lone surrogate: the chunk never splits a scalar.
          expect(c.text.runes.any((r) => r >= 0xd800 && r <= 0xdfff), isFalse);
          covered += c.text.replaceAll(RegExp(r'\s'), '').length;
        }
        expect(covered, text.replaceAll(RegExp(r'\s'), '').length);
      }
    });

    test('a paragraph break right after the cursor does not win a split', () {
      final prose = List.filled(
        110,
        'The rollout plan covers staging and alerts.',
      ).join(' ');
      final text = 'Sofia: Hi.\n\n$prose\nKarim: Thanks.\nSofia: Bye.';
      final chunks = chunkSource(text);
      expect(chunks.first.text, startsWith('Sofia: Hi.\n\nThe rollout'));
      expect(chunks.first.text.length, greaterThan(maxChunkChars ~/ 2));
      expect(chunks.first.text, endsWith('alerts.'));
      // A paragraph cut that keeps at least half of the span still wins.
      final late = '${'word ' * 150}end.\n\n${'more text. ' * 200}';
      expect(chunkSource(late).first.text, endsWith('end.'));
    });

    test('the half-span rule measures retained text, not whitespace', () {
      final rest = List.filled(
        60,
        'The rollout plan covers staging and alerts.',
      ).join(' ');
      final turn = '[00:00:01] Sofia: Hi${' ' * 350}\n\n$rest';
      final chunks = chunkSource(turn);
      expect(chunks.length, greaterThan(1));
      // A paragraph break after a short greeting padded with whitespace keeps
      // only the greeting once trimmed, so it must not win the split.
      expect(chunks.first.text, startsWith('[00:00:01] Sofia: Hi'));
      expect(chunks.first.text, contains('The rollout plan'));
      expect(chunks.first.text.length, greaterThan(400));
      for (final c in chunks) {
        expect(turn.substring(c.startChar, c.endChar), c.text);
      }
    });

    test('a long timed turn splits at its own paragraph break first', () {
      String sentences(String topic, int n) => [
        for (var i = 0; i < n; i++) 'The $topic item $i is settled now.',
      ].join(' ');
      final p1 = sentences('budget', 18);
      final p2 = sentences('pharmacy', 26);
      final turn = '[00:12:01] Sofia: $p1\n\n$p2';
      expect(turn.length, greaterThan(maxChunkChars));
      expect(p1.length, greaterThan(maxChunkChars ~/ 2));
      final chunks = chunkSource(turn);
      // The cut lands exactly on the paragraph break, not on a later
      // sentence end inside the second paragraph.
      expect(chunks.first.text, '[00:12:01] Sofia: $p1');
      expect(chunks[1].text, startsWith('The pharmacy item 0'));
      expect(chunks.first.offsetStartMs, 721000);
    });

    test(
      'early sentence and whitespace cuts keep at least half the span and preserve exact search',
      () async {
        final turn =
            '[00:00:01] Sofia: Ok. so ${List.filled(260, 'word').join(' ')}';
        final chunks = chunkSource(turn);
        expect(chunks.length, greaterThan(1));
        expect(
          chunks.first.text.length,
          greaterThanOrEqualTo(maxChunkChars ~/ 2),
        );
        expect(chunks.first.text, startsWith('[00:00:01] Sofia: Ok. so '));
        for (final c in chunks) {
          expect(turn.substring(c.startChar, c.endChar), c.text);
        }

        final store = MemoryStore.inMemory();
        addTearDown(store.close);
        await store.ingest(_source('ok-so', turn));
        final exactHit = await store.searchChunks(
          ChunkSearchRequest(query: 'Ok so', exact: true),
        );
        expect(exactHit.passages, isNotEmpty);
        expect(exactHit.passages.first.text, contains('Ok. so'));

        // Without any later space either, an early whitespace cut does not win:
        // the split falls back to the max fitting scalar boundary.
        final noSpaces = '[00:00:01] Sofia: Ok. ${'x' * 1200}';
        final hardChunks = chunkSource(noSpaces);
        expect(hardChunks.length, greaterThan(1));
        expect(hardChunks.first.text.length, greaterThan(400));
        expect(hardChunks.first.text, startsWith('[00:00:01] Sofia: Ok. xxx'));
        for (final c in hardChunks) {
          expect(noSpaces.substring(c.startChar, c.endChar), c.text);
        }
      },
    );

    test('splitting a 2 MiB unpunctuated paragraph runs in linear time', () {
      final huge = 'a' * (2 * 1024 * 1024);
      final watch = Stopwatch()..start();
      final chunks = chunkSource(huge);
      watch.stop();
      expect(watch.elapsedMilliseconds, lessThan(1000));
      expect(chunks.length, greaterThan(1500));
      var total = 0;
      for (final c in chunks) {
        expect(c.endChar - c.startChar, lessThanOrEqualTo(maxChunkChars));
        expect(
          estimateE5Tokens(c.text),
          lessThanOrEqualTo(maxChunkEstimatedTokens),
        );
        total += c.text.length;
      }
      expect(total, huge.length);
    });

    test('words splits on punctuation and keeps non-ASCII letters', () {
      expect(words('QAMAR-OPS-9, café; مرحبا!'), [
        'qamar',
        'ops',
        '9',
        'café',
        'مرحبا',
      ]);
    });
  });

  group('search', () {
    late MemoryStore store;
    setUp(() async {
      store = MemoryStore.inMemory();
      await store.ingestMeetingSource(
        _meeting('m1', 0, 'Kickoff'),
        _source('src-m1', _kickoff, meetingId: 'm1'),
      );
      await store.ingestMeetingSource(
        _meeting('m4', 38, 'Go / no-go'),
        _source('src-m4', _goNoGo, meetingId: 'm4', day: 38),
      );
    });
    tearDown(() => store.close());

    Future<List<ChunkPassage>> search(ChunkSearchRequest r) async =>
        (await store.searchChunks(r)).passages;

    test(
      'natural questions find passages; stemming matches agree/agreed',
      () async {
        final hits = await search(
          ChunkSearchRequest(query: 'What did we agree the delivery fees are?'),
        );
        expect(hits.first.text, contains('delivery fee'));
        final stem = await search(ChunkSearchRequest(query: 'did they agree'));
        expect(stem.map((p) => p.text).join(), contains('Agreed'));
      },
    );

    test(
      'passages carry meeting, speaker, time and an exact span citation',
      () async {
        final p = (await search(
          ChunkSearchRequest(query: 'load test concurrent users'),
        )).first;
        expect(p.ref.sourceId, 'src-m4');
        expect(p.meetingTitle, 'Go / no-go');
        expect(p.speakers, contains('Karim'));
        expect(
          _goNoGo.substring(p.ref.startUtf16!, p.ref.endUtf16!).trim(),
          p.text,
        );
        final cited = await store.readCitedPassage(p.ref);
        expect(cited!.text, contains('six hundred and fifty'));
      },
    );

    test('newest/oldest re-order relevant passages by time', () async {
      final newest = await search(
        ChunkSearchRequest(
          query: 'delivery fee decision',
          order: SearchOrder.newest,
        ),
      );
      expect(newest.first.meetingId, 'm4');
      final oldest = await search(
        ChunkSearchRequest(
          query: 'delivery fee decision',
          order: SearchOrder.oldest,
        ),
      );
      expect(oldest.first.meetingId, 'm1');
    });

    test('browsing by time needs no query', () async {
      final latest = await search(
        ChunkSearchRequest(order: SearchOrder.newest, limit: 1),
      );
      expect(latest.single.meetingId, 'm4');
      expect(() => ChunkSearchRequest(), throwsArgumentError);
    });

    test('filters apply before ranking', () async {
      final scoped = await search(
        ChunkSearchRequest(query: 'two dollars', meetingIds: {'m1'}),
      );
      expect(scoped.every((p) => p.meetingId == 'm1'), isTrue);
      final bySpeaker = await search(
        ChunkSearchRequest(query: 'two dollars', speakers: {'tarek'}),
      );
      expect(bySpeaker.every((p) => p.speakers.contains('Tarek')), isTrue);
      // A name that is a prefix of another speaker matches only that name.
      expect(
        await search(
          ChunkSearchRequest(query: 'two dollars', speakers: {'tar'}),
        ),
        isEmpty,
      );
      expect(
        await search(ChunkSearchRequest(query: 'x', meetingIds: {})),
        isEmpty,
      );
      expect(
        await search(
          ChunkSearchRequest(
            query: 'two dollars',
            kinds: {SourceKind.userMessage},
          ),
        ),
        isEmpty,
      );
    });

    test('exact phrase search finds identifiers', () async {
      await store.ingest(
        _source(
          'ops',
          'The binder labeled QAMAR-OPS-9 is in my drawer.',
          day: 5,
          kind: SourceKind.userMessage,
        ),
      );
      final hits = await search(
        ChunkSearchRequest(query: 'QAMAR-OPS-9', exact: true),
      );
      expect(hits.single.text, contains('QAMAR-OPS-9'));
    });

    test(
      'only the current revision is searchable; older stays citable',
      () async {
        await store.ingest(
          _source(
            'note',
            'The setup fee is 4,500 dollars.',
            day: 2,
            kind: SourceKind.userMessage,
          ),
        );
        await store.ingest(
          _source(
            'note',
            'The setup fee is 3,800 dollars.',
            day: 2,
            revision: 2,
            kind: SourceKind.userMessage,
          ),
        );
        final note = (await search(
          ChunkSearchRequest(query: 'setup fee'),
        )).where((p) => p.ref.sourceId == 'note');
        expect(note.single.ref.revision, 2);
        expect(
          await search(ChunkSearchRequest(query: '4,500', exact: true)),
          isEmpty,
        );
        final old = await store.readSourceWindow('note', revision: 1);
        expect(old!.text, contains('4,500'));
      },
    );

    test('excluded and deleted sources disappear from search', () async {
      await store.excludeSource('src-m1', operationId: 'x1');
      expect(await search(ChunkSearchRequest(query: 'lira')), isEmpty);
      await store.deleteSource('src-m4', operationId: 'x2');
      expect(
        await search(ChunkSearchRequest(query: 'concurrent users')),
        isEmpty,
      );
    });

    test('meetings list speakers and duration, newest first', () async {
      final meetings = await store.meetingSummaries();
      expect(meetings.map((m) => m.meeting.id), ['m4', 'm1']);
      expect(
        meetings.last.speakers,
        containsAll(['Rania', 'Karim', 'Lina', 'Tarek']),
      );
      expect(meetings.last.durationMs, greaterThan(0));
      final scoped = await store.meetingSummaries(meetingId: 'm1', limit: 1);
      expect(scoped.single.meeting.id, 'm1');
      expect(scoped.single.speakers, meetings.last.speakers);
    });

    test('a deleted meeting is left out of the meeting list', () async {
      await store.deleteMeeting('m4');
      final meetings = await store.meetingSummaries();
      expect(meetings.map((m) => m.meeting.id), ['m1']);
    });

    test('a truncated window never ends inside a surrogate pair', () async {
      final text = '${'a' * 9}😀 rest of the line';
      await store.ingest(_source('emoji', text));
      final window = await store.readSourceWindow('emoji', maxChars: 10);
      expect(window!.ref.endUtf16, 9);
      expect(await store.readCitedPassage(window.ref), isNotNull);
    });

    test('windows around a chunk or over a time range', () async {
      final range = await store.readSourceWindow(
        'src-m1',
        offsetFromMs: 4 * 60000,
        offsetToMs: 5 * 60000,
      );
      expect(range!.text, contains('strike'));
      expect(range.ref.startUtf16, isNotNull);
      // The last utterance stays reachable from its own timestamp.
      final last = await store.readSourceWindow('src-m4', offsetFromMs: 117000);
      expect(last!.text, contains('two dollars fifty flat'));
      // A segment with a known end before the range is not returned.
      await store.ingest(
        SourceInput(
          eventId: 'seg-1',
          sourceId: 'seg-1',
          revision: 1,
          kind: SourceKind.transcript,
          content: 'Early remark about the delivery fee.',
          recordedAt: DateTime.utc(2026, 11, 1),
          ingestedAt: DateTime.utc(2026, 11, 1),
          finalized: true,
          meetingId: 'm4',
          startMs: 0,
          endMs: 5000,
        ),
      );
      final ranged = await search(
        ChunkSearchRequest(query: 'delivery fee', offsetFromMs: 117000),
      );
      expect(ranged.map((p) => p.ref.sourceId), isNot(contains('seg-1')));
      expect(
        await search(
          ChunkSearchRequest(query: 'delivery fee', offsetFromMs: 117000),
        ),
        isNotEmpty,
      );
    });

    test('segments of one recording get distinct spoken times', () async {
      SourceInput segment(String id, int startMs, String text) => SourceInput(
        eventId: id,
        sourceId: id,
        revision: 1,
        kind: SourceKind.transcript,
        content: text,
        recordedAt: _t0,
        ingestedAt: _t0,
        finalized: true,
        meetingId: 'm1',
        startMs: startMs,
        endMs: startMs + 4000,
      );
      await store.ingest(segment('seg-a', 60000, 'Fee decision: two dollars.'));
      await store.ingest(
        segment('seg-b', 600000, 'Fee decision changed: three dollars.'),
      );
      final newest = await store.searchChunks(
        ChunkSearchRequest(
          query: 'fee decision',
          order: SearchOrder.newest,
          meetingIds: {'m1'},
          kinds: {SourceKind.transcript},
        ),
      );
      final times = {
        for (final p in newest.passages) p.ref.sourceId: p.spokenAt,
      };
      expect(times['seg-a'], _t0.add(const Duration(minutes: 1)));
      expect(times['seg-b'], _t0.add(const Duration(minutes: 10)));
      expect(newest.passages.first.ref.sourceId, 'seg-b');
    });

    test(
      'newest order keeps a late weak match ahead of many strong ones',
      () async {
        for (var i = 0; i < 30; i++) {
          await store.ingest(
            _source(
              'old-$i',
              'Delivery fee. The delivery fee. Fee fee fee.',
              day: 1,
            ),
          );
        }
        await store.ingest(
          _source(
            'latest',
            'After a long discussion about riders, schedules, pharmacies, '
                'banners and the budget, we settled the delivery fee at three.',
            day: 90,
          ),
        );
        final newest = await store.searchChunks(
          ChunkSearchRequest(query: 'delivery fee', order: SearchOrder.newest),
        );
        expect(newest.passages.first.ref.sourceId, 'latest');
      },
    );

    test(
      'semantic scores reach a filtered meeting past 100 better matches',
      () async {
        final crowd = _meeting('crowd', 50, 'Crowd');
        for (var i = 0; i < 110; i++) {
          await store.ingestMeetingSource(
            crowd,
            _source('crowd-$i', 'rider schedule!', meetingId: 'crowd'),
          );
        }
        final encoder = SyntheticChunkEncoder();
        while (!(await buildEmbeddingBatch(store, 'g', encoder)).complete) {}
        await store.activateEmbeddingGeneration('g');
        final scores = await store.semanticChunkScores(
          await encoder.encodeQuery('rider schedule'),
        );
        expect(scores, isNotNull);
        // Every chunk is scored, not only the archive-wide top 100.
        expect(scores!.keys.where((k) => k.$1 == 'src-m4'), isNotEmpty);
        final scoped = await store.searchChunks(
          ChunkSearchRequest(
            query: 'zzzqx',
            meetingIds: {'m4'},
            vectorScores: scores,
          ),
        );
        expect(scoped.passages, isNotEmpty);
        expect(scoped.passages.every((p) => p.meetingId == 'm4'), isTrue);
      },
    );

    test(
      'BM25 and embedding chunks are identical and join strictly by chunk id',
      () async {
        String two(int v) => v.toString().padLeft(2, '0');
        final transcript = [
          for (var i = 0; i < 45; i++)
            '[00:${two(i ~/ 60)}:${two(i % 60)}] ${i.isEven ? 'Sofia' : 'Karim'}: '
                'Turn number $i discusses ${i == 22 ? 'urgent launch!😀' : 'regular planning'} details.',
        ].join('\n');
        await store.ingest(
          _source('long-meeting', transcript, meetingId: 'm1', day: 3),
        );
        final encoder = SyntheticChunkEncoder();
        while (!(await buildEmbeddingBatch(store, 'g', encoder)).complete) {}
        await store.activateEmbeddingGeneration('g');

        final bm25Chunks = await store.sourceChunks('long-meeting');
        final embChunks = await store.embeddingChunks('g', 'long-meeting');
        expect(bm25Chunks.length, greaterThan(2));
        expect(embChunks.length, bm25Chunks.length);
        for (var i = 0; i < bm25Chunks.length; i++) {
          expect(embChunks[i].ordinal, bm25Chunks[i].index);
          expect(embChunks[i].start, bm25Chunks[i].startChar);
          expect(embChunks[i].end, bm25Chunks[i].endChar);
          expect(
            transcript.substring(
              bm25Chunks[i].startChar,
              bm25Chunks[i].endChar,
            ),
            bm25Chunks[i].text,
          );
          expect(
            embChunks[i].textHash,
            EmbeddingIndexStore.inputHash(bm25Chunks[i].text),
          );
          final cited = await store.readCitedPassage(
            SourceRef(
              sourceId: 'long-meeting',
              revision: 1,
              startUtf16: bm25Chunks[i].startChar,
              endUtf16: bm25Chunks[i].endChar,
            ),
          );
          expect(cited?.text, bm25Chunks[i].text);
        }

        // Only chunks containing '!' get score 1.0; adjacent overlapping chunks
        // that do not contain '!' must keep score 0.0 (proving join by chunk id,
        // not span overlap).
        final scores = (await store.semanticChunkScores(
          await encoder.encodeQuery('launch'),
        ))!;
        for (final c in bm25Chunks) {
          final expected = c.text.contains('!') ? 1.0 : 0.0;
          expect(scores[('long-meeting', 1, c.index)], closeTo(expected, 1e-9));
        }
      },
    );

    test('semantic scores fuse with BM25 and respect filters', () async {
      final result = await store.searchChunks(
        ChunkSearchRequest(
          query: 'concurrent users',
          vectorScores: {('src-m4', 1, 0): 0.9, ('src-m1', 1, 0): 0.8},
          meetingIds: {'m4'},
        ),
      );
      expect(result.semantic, isTrue);
      expect(result.passages.every((p) => p.meetingId == 'm4'), isTrue);
      expect(
        result.passages.first.matchedBy,
        containsAll(['lexical', 'semantic']),
      );
    });

    test(
      'semantic scores carry revision and never apply to a newer revision',
      () async {
        await store.ingest(_source('rev-doc', 'launch update!'));
        final encoder = SyntheticChunkEncoder();
        while (!(await buildEmbeddingBatch(
          store,
          'g-rev',
          encoder,
        )).complete) {}
        await store.activateEmbeddingGeneration('g-rev');
        final rev1Scores = (await store.semanticChunkScores(
          await encoder.encodeQuery('launch'),
        ))!;
        expect(rev1Scores.containsKey(('rev-doc', 1, 0)), isTrue);
        expect(rev1Scores[('rev-doc', 1, 0)], closeTo(1.0, 1e-9));

        // Correcting the source to revision 2 invalidates revision 1 scores.
        await store.ingest(
          _source('rev-doc', 'unrelated revised note', revision: 2),
        );
        final staleSearch = await store.searchChunks(
          ChunkSearchRequest(
            query: 'zzzqx',
            vectorScores: {('rev-doc', 1, 0): 1.0},
          ),
        );
        expect(staleSearch.passages, isEmpty);
        expect(staleSearch.semantic, isFalse);

        // A score tagged with revision 2 matches revision 2.
        final freshSearch = await store.searchChunks(
          ChunkSearchRequest(
            query: 'zzzqx',
            vectorScores: {('rev-doc', 2, 0): 1.0},
          ),
        );
        expect(freshSearch.semantic, isTrue);
        expect(freshSearch.passages.single.ref.sourceId, 'rev-doc');
        expect(freshSearch.passages.single.ref.revision, 2);
      },
    );

    group('query variants', () {
      setUp(() async {
        final m = _meeting('mx', 60, 'Mixed');
        for (var i = 0; i < 4; i++) {
          await store.ingestMeetingSource(
            m,
            _source('en-$i', 'courier invoice batch $i', meetingId: 'mx'),
          );
          await store.ingestMeetingSource(
            m,
            _source('ar-$i', 'فاتورة الشحن رقم $i', meetingId: 'mx'),
          );
        }
      });

      ChunkSearchRequest request(
        int limit, [
        List<String> alternatives = const ['فاتورة الشحن'],
      ]) => ChunkSearchRequest(
        query: 'courier invoice',
        meetingIds: {'mx'},
        limit: limit,
        alternatives: [for (final a in alternatives) QueryVariant(a)],
      );

      test(
        'each wording counts equally, so one language cannot fill the list',
        () async {
          final onlyEnglish = await store.searchChunks(
            ChunkSearchRequest(
              query: 'courier invoice',
              meetingIds: {'mx'},
              limit: 4,
            ),
          );
          expect(
            onlyEnglish.passages.map((p) => p.ref.sourceId),
            everyElement(startsWith('en-')),
          );
          final mixed = await store.searchChunks(request(4));
          final ids = mixed.passages.map((p) => p.ref.sourceId).toList();
          // Each wording's first and second hits.
          expect(ids.where((id) => id.startsWith('ar-')), hasLength(2));
          expect(ids.where((id) => id.startsWith('en-')), hasLength(2));
        },
      );

      test('more wordings never lower the query\'s own scores', () async {
        Future<double> top(List<String> alternatives) async =>
            (await store.searchChunks(request(8, alternatives))).passages
                .where((p) => p.ref.sourceId.startsWith('en-'))
                .first
                .score;
        final one = await top(['فاتورة الشحن']);
        expect(await top(['فاتورة الشحن', 'Rechnung', 'factura']), one);
      });

      test(
        'a chunk several wordings found appears once, ranked first',
        () async {
          // A second wording that also finds the English chunks.
          final result = await store.searchChunks(
            request(8, ['فاتورة الشحن', 'courier invoice']),
          );
          final ids = [for (final p in result.passages) p.ref.sourceId];
          expect(ids.toSet(), hasLength(8));
          expect(ids.take(4), everyElement(startsWith('en-')));
          expect(ids.skip(4), everyElement(startsWith('ar-')));
          final scores = [for (final p in result.passages) p.score];
          expect(
            scores,
            orderedEquals(
              List<double>.of(scores)..sort((a, b) => b.compareTo(a)),
            ),
          );
        },
      );

      test(
        'a wording that finds nothing changes neither ranks nor scores',
        () async {
          List<(String, double)> view(ChunkSearchResult r) => [
            for (final p in r.passages) (p.ref.sourceId, p.score),
          ];
          // Semantic scores make the query's own fused scores differ from
          // a plain rank fusion of its ranking.
          final vectors = {('en-1', 1, 0): 0.9, ('en-3', 1, 0): 0.8};
          ChunkSearchRequest withVectors(List<QueryVariant> alternatives) =>
              ChunkSearchRequest(
                query: 'courier invoice',
                meetingIds: {'mx'},
                limit: 8,
                vectorScores: vectors,
                alternatives: alternatives,
              );
          final alone = await store.searchChunks(withVectors(const []));
          expect(alone.passages, isNotEmpty);
          // The query finds results; its translation finds none.
          expect(
            view(
              await store.searchChunks(withVectors([QueryVariant('zzzqx')])),
            ),
            view(alone),
          );
          // Only the translation finds results: as if it had been searched alone.
          final arabicAlone = await store.searchChunks(
            ChunkSearchRequest(
              query: 'فاتورة الشحن',
              meetingIds: {'mx'},
              limit: 8,
            ),
          );
          expect(
            view(
              await store.searchChunks(
                ChunkSearchRequest(
                  query: 'zzzqx',
                  meetingIds: {'mx'},
                  limit: 8,
                  alternatives: [QueryVariant('فاتورة الشحن')],
                ),
              ),
            ),
            view(arabicAlone),
          );
        },
      );

      test(
        'a translation never puts an older equal-score passage first',
        () async {
          final archive = MemoryStore.inMemory();
          addTearDown(archive.close);
          final meeting = _meeting('inv', 70, 'Invoices');
          Future<void> add(String id, String text, int minutes) =>
              archive.ingestMeetingSource(
                meeting,
                SourceInput(
                  eventId: 'e-$id',
                  sourceId: id,
                  revision: 1,
                  kind: SourceKind.transcript,
                  content: text,
                  recordedAt: _t0.add(Duration(minutes: minutes)),
                  ingestedAt: _t0.add(Duration(minutes: minutes)),
                  finalized: true,
                  meetingId: 'inv',
                ),
              );
          // 198 older French passages the translation finds, then the older
          // amount, then its revision.
          for (var i = 0; i < 198; i++) {
            await add('fr-$i', 'facture fournisseur numéro $i', i);
          }
          await add('old', 'invoice amount 28 approved', 300);
          await add('new', 'invoice amount 47 approved', 400);
          // Equal hybrid scores: equal BM25, and E5 slightly prefers the
          // revision, so each is first in one branch.
          final vectors = {('new', 1, 0): 0.9, ('old', 1, 0): 0.8};
          Future<List<String>> top(List<QueryVariant> alternatives) async => [
            for (final p in (await archive.searchChunks(
              ChunkSearchRequest(
                query: 'invoice amount',
                meetingIds: {'inv'},
                limit: 2,
                vectorScores: vectors,
                alternatives: alternatives,
              ),
            )).passages)
              p.ref.sourceId,
          ];
          final alone = await top(const []);
          expect(alone, ['new', 'old']);
          // A French wording that finds neither amount.
          final translated = await top([QueryVariant('facture fournisseur')]);
          expect(translated.first, alone.first);
          expect(translated, isNot(contains('old')));
          // One that finds nothing at all leaves the result unchanged.
          expect(await top([QueryVariant('zzzqx')]), alone);
        },
      );

      test('each wording brings its own semantic scores', () async {
        final result = await store.searchChunks(
          ChunkSearchRequest(
            query: 'zzzqx',
            meetingIds: {'mx'},
            limit: 2,
            alternatives: [
              QueryVariant('yyyqx', vectorScores: {('ar-2', 1, 0): 0.9}),
            ],
          ),
        );
        expect(result.semantic, isTrue);
        expect(result.passages.single.ref.sourceId, 'ar-2');
        expect(result.passages.single.matchedBy, {'semantic'});
      });

      test('time order keeps every wording\'s matches', () async {
        final result = await store.searchChunks(
          ChunkSearchRequest(
            query: 'courier invoice',
            meetingIds: {'mx'},
            order: SearchOrder.newest,
            limit: 8,
            alternatives: [QueryVariant('فاتورة الشحن')],
          ),
        );
        expect(result.passages, hasLength(8));
      });
    });

    test('passages keep only known languages, never guessed ones', () async {
      final store = MemoryStore.inMemory();
      addTearDown(store.close);
      for (final (id, text, reported, configured) in [
        ('a', 'one two', 'en', const <String>[]),
        // A reported language wins over the configured ones.
        ('b', 'three four', 'en', ['fr', 'en']),
        // Configured for French and English: both count.
        ('c', 'cinq five', null, ['fr', 'en']),
        // Unknown: Arabic script is not a language signal.
        ('d', 'واحد اثنان', null, const <String>[]),
        ('e', 'sept', 'de', const <String>[]),
      ]) {
        await store.ingest(
          SourceInput(
            eventId: 'e-$id',
            sourceId: id,
            revision: 1,
            kind: SourceKind.userMessage,
            content: text,
            recordedAt: _t0,
            ingestedAt: _t0,
            finalized: true,
            language: reported,
            configuredLanguages: configured,
          ),
        );
      }
      // Regional tags count by their primary subtag, once per passage.
      await store.ingest(
        SourceInput(
          eventId: 'e-f',
          sourceId: 'f',
          revision: 1,
          kind: SourceKind.userMessage,
          content: 'neuf',
          recordedAt: _t0,
          ingestedAt: _t0,
          finalized: true,
          configuredLanguages: ['fr-CA', 'fr', 'fr-FR'],
        ),
      );
      await store.deleteSource('e', operationId: 'gone');
      expect(await store.archiveLanguages(), [
        (language: 'en', passages: 3),
        (language: 'fr', passages: 2),
      ]);
      final c = (await store.readSource('c'))!.input;
      expect(SourceInput.fromJson(c.toJson()).configuredLanguages, [
        'fr',
        'en',
      ]);
      expect(c.passageLanguages, ['fr', 'en']);
      expect(
        () => SourceInput(
          eventId: 'x',
          sourceId: 'x',
          revision: 1,
          kind: SourceKind.userMessage,
          content: 'x',
          recordedAt: _t0,
          ingestedAt: _t0,
          finalized: true,
          configuredLanguages: ['English'],
        ),
        throwsArgumentError,
      );
    });

    test('benchmarks load story languages as configured languages', () async {
      final cedar = await Benchmark.load(
        Directory('../../eval/benchmarks/cedar'),
      );
      final byId = {for (final m in cedar.meetings) m.meeting.id: m.languages};
      expect(byId['c01'], ['en']);
      expect(byId['c04'], ['ar', 'en', 'fr']);
      final store = await cedar.materialize();
      addTearDown(store.close);
      expect((await store.archiveLanguages()).map((e) => e.language).toSet(), {
        'en',
        'ar',
        'fr',
      });
    });

    test('citation check flags corrected and withdrawn sources', () async {
      final m1 = SourceRef(sourceId: 'src-m1', revision: 1);
      final m4 = SourceRef(sourceId: 'src-m4', revision: 1);
      await store.ingest(
        _source('src-m1', '$_kickoff\nfix', meetingId: 'm1', revision: 2),
      );
      await store.deleteSource('src-m4', operationId: 'gone');
      final report = await store.checkCitations([m1, m4]);
      expect(report.superseded.single.sourceId, 'src-m1');
      expect(report.withdrawn.single.sourceId, 'src-m4');
    });
  });
}
