import 'package:agp_memory/agp_memory.dart';
import 'package:test/test.dart';

SourceInput source(String id, String text, {int revision = 1}) => SourceInput(
  eventId: '$id-$revision',
  sourceId: id,
  revision: revision,
  kind: SourceKind.transcript,
  content: text,
  recordedAt: DateTime.utc(2026),
  ingestedAt: DateTime.utc(2026),
  finalized: true,
  reason: revision > 1 ? 'Corrected transcript' : null,
);

void main() {
  late MemoryStore store;
  setUp(() => store = MemoryStore.inMemory());
  tearDown(() => store.close());

  test(
    'distinct exact and typo matches retain canonical text and offsets',
    () async {
      final text =
          '\ufeffHeader\u0000\n'
          'The permit is provisional.\n'
          '${'💧 unrelated words.\n' * 340}'
          'The permit was approved only for calibration.\n'
          '${'💧 unrelated words.\n' * 90}';
      await store.ingest(source('meeting', text));

      final found = await store.searchPassages('perimt');
      expect(found.scanLimited, isFalse);
      expect(found.hits, hasLength(2));
      expect(found.hits.first.text, contains('provisional'));
      expect(found.hits.last.text, contains('only for calibration'));
      for (final hit in found.hits) {
        expect(hit.source.sourceId, 'meeting');
        expect(hit.source.revision, 1);
        expect(hit.hasFuzzyMatch, isTrue);
        expect(hit.end - hit.start, lessThanOrEqualTo(720));
        expect(hit.text, text.substring(hit.start, hit.end));
      }
      for (final query in ['permt', 'permitt', 'parmit']) {
        expect((await store.searchPassages(query)).hits, hasLength(2));
      }
      expect(
        (await store.searchPassages('permit')).hits.first.hasFuzzyMatch,
        isFalse,
      );
      expect((await store.searchPassages('nonexistent')).hits, isEmpty);
    },
  );

  test(
    'expansion is bounded, navigable, and fenced to the exact revision',
    () async {
      final text =
          '💧 intro\n'
          '${'The background continued.\n' * 40}'
          'The unique stormgate decision was confined to calibration.\n'
          '${'The operator monitored the readings.\n' * 140}';
      await store.ingest(source('meeting', text));
      final run = await MemoryRun.start(store, runId: 'search', readOnly: true);
      final hit = (await run.searchPassages('stormgate')).hits.single;
      expect(run.hasReadSource(hit.source), isFalse);
      expect(run.hasPassageEvidence(hit.source), isTrue);
      final after = (await run.expandPassage(
        hit,
        direction: PassageDirection.after,
      ))!;
      expect(after.start, hit.end);
      expect(after.text, text.substring(after.start, after.end));
      expect(after.end - after.start, lessThanOrEqualTo(1400));
      final around = (await run.expandPassage(hit))!;
      expect(around.start, lessThan(hit.start));
      expect(around.end, greaterThan(hit.end));
      final repeated = (await run.expandPassage(around))!;
      expect(repeated.end - repeated.start, lessThanOrEqualTo(2120));

      await store.ingest(source('meeting', 'A revised decision.', revision: 2));
      expect(await store.expandPassage(hit), isNull);
      await expectLater(
        run.expandPassage(after),
        throwsA(
          isA<MemoryException>().having(
            (e) => e.code,
            'code',
            'context_conflict',
          ),
        ),
      );
      expect((await store.searchPassages('stormgate')).hits, isEmpty);
    },
  );

  test(
    'scanning signals a bounded tail and supports the full desktop import cap',
    () async {
      final long = 'x' * (256 * 1024 - 24);
      await store.ingest(source('desktop', '$long\nThe stormgate opened.'));
      final found = await store.searchPassages('stormgate');
      expect(found.hits.single.text, contains('stormgate opened'));
      expect(found.scanLimited, isFalse);
      await store.ingest(source('oversize', '$long${'💧' * 20}\ninaccessible'));
      final limited = await store.searchPassages('inaccessible');
      expect(limited.hits, isEmpty);
      expect(limited.scanLimited, isTrue);
    },
  );

  test(
    'exact hardware identifiers do not fuzzy-match neighboring identifiers',
    () async {
      await store.ingest(
        source('devices', 'Sensor HP-140 has a wrong sticker.'),
      );
      expect((await store.searchPassages('HP-140')).hits, hasLength(1));
      expect((await store.searchPassages('HP-141')).hits, isEmpty);
      expect((await store.searchPassages('141')).hits, isEmpty);
      expect((await store.searchPassages('HP-140-R')).hits, isEmpty);
      await store.ingest(source('suffix', 'Replacement HP-140-R is ready.'));
      expect((await store.searchPassages('HP-140-R')).hits, hasLength(1));
      expect((await store.searchPassages('HP-140')).hits, hasLength(1));
    },
  );
}
