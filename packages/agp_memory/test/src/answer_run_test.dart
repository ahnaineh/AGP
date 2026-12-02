import 'package:agp_memory/agp_memory.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:test/test.dart';

import 'memory_store_test.dart' as f;

void main() {
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);
  late MemoryStore store;
  setUp(() => store = MemoryStore.inMemory());
  tearDown(() => store.close());

  test(
    'a summary read records its sources; withdrawing one stops the run',
    () async {
      final source = f.source();
      await store.ingest(source);
      await store.commit(f.change('a', [f.page('a')]));
      final run = await AnswerRun.start(store, runId: 'r');
      expect(await run.readNotesPage('a'), isNotNull);
      expect(
        run.delivered(
          SourceRef(sourceId: source.sourceId, revision: source.revision),
        ),
        isTrue,
      );
      await run.checkpoint();
      await store.deleteSource(source.sourceId, operationId: 'gone');
      await expectLater(run.checkpoint(), f.error('evidence_withdrawn'));
    },
  );

  test('unread and out-of-bounds spans cannot be released', () async {
    await store.ingest(f.source());
    final ref = SourceRef(
      sourceId: 'source',
      revision: 1,
      startUtf16: 0,
      endUtf16: 999,
    );
    final fresh = await AnswerRun.start(store, runId: 'unread');
    await expectLater(fresh.release([ref]), f.error('unshown_citation'));
    final forged = await AnswerRun.start(store, runId: 'bad-bounds');
    forged.recordShown([ref]);
    await expectLater(forged.release([ref]), f.error('invalid_request'));
    final partial = await AnswerRun.start(store, runId: 'partial');
    await partial.readSource('source', maxChars: 6);
    await expectLater(
      partial.release([
        SourceRef(sourceId: 'source', revision: 1, startUtf16: 0, endUtf16: 9),
      ]),
      f.error('unshown_citation'),
    );
  });

  test(
    'current summary reads withhold corrections and preserve original provenance',
    () async {
      await store.ingest(f.source());
      await store.commit(f.change('write', [f.page('launch')]));
      await store.ingest(
        f.source(event: 'monday', revision: 2, content: 'Launch on Monday'),
      );
      final run = await AnswerRun.start(store, runId: 'correction');
      expect((await store.pageDependencies('launch')).single.revision, 1);
      // The writer's read set still tracks the current head.
      expect((await store.pageReadSet('launch')).single.revision, 2);
      expect(await run.readNotesPage('launch'), isNull);
      expect(await run.findNotes('Launch'), isEmpty);
      expect(
        run.delivered(SourceRef(sourceId: 'source', revision: 2)),
        isFalse,
      );
    },
  );

  test(
    'an explicitly requested older revision survives the checkpoint',
    () async {
      await store.ingest(f.source());
      await store.ingest(
        f.source(event: 'monday', revision: 2, content: 'Launch on Monday'),
      );
      final run = await AnswerRun.start(store, runId: 'history');
      expect(await run.readSource('source', revision: 1), isNotNull);
      expect(run.deliveredRevisions.single.historical, isTrue);
      await run.checkpoint(requireCurrent: true);
      final current = await AnswerRun.start(store, runId: 'current');
      expect(await current.readSource('source', revision: 2), isNotNull);
      expect(current.deliveredRevisions.single.historical, isFalse);
      await store.deleteSource('source', operationId: 'gone');
      await expectLater(run.checkpoint(), f.error('evidence_withdrawn'));
    },
  );

  test(
    'stale summaries do not crowd a supported one out of the limit',
    () async {
      await store.ingest(f.source());
      await store.commit(
        f.change('stale', [for (final id in 'abcdef'.split('')) f.page(id)]),
      );
      await store.ingest(
        f.source(event: 'monday', revision: 2, content: 'Launch on Monday'),
      );
      final other = SourceInput(
        eventId: 'other-1',
        sourceId: 'other',
        revision: 1,
        kind: SourceKind.userMessage,
        content: 'Launch on Friday',
        recordedAt: DateTime.utc(2026, 11, 10),
        ingestedAt: DateTime.utc(2026, 11, 10),
        finalized: true,
      );
      await store.ingest(other);
      final base = f.page('z');
      await store.commit(
        ChangeSet(
          operationId: 'supported',
          runId: 'run',
          expectedPageRevisions: {'z': 0},
          sourceReads: [
            SourceRead(sourceId: 'other', revision: 1, generation: 1),
          ],
          pages: [
            PageDraft(
              id: 'z',
              title: base.title,
              reason: base.reason,
              blocks: [
                MemoryBlock(
                  id: 'block',
                  heading: 'Schedule',
                  body: 'Friday',
                  evidence: [SourceRef(sourceId: 'other', revision: 1)],
                ),
              ],
            ),
          ],
        ),
      );
      final run = await AnswerRun.start(store, runId: 'limit');
      final hits = await run.findNotes('Launch schedule');
      expect(hits.map((h) => h.pageId), ['z']);
    },
  );
}
