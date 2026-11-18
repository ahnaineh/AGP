import 'package:agp_memory/agp_memory.dart';
import 'package:test/test.dart';
import 'memory_run_test.dart' as f;

void main() {
  late MemoryStore store;
  setUp(() => store = MemoryStore.inMemory());
  tearDown(() => store.close());

  test(
    'nonterminal checkpoint observes policy without reading hidden evidence',
    () async {
      await store.ingest(f.source());
      final run = await MemoryRun.start(store, runId: 'fence');
      await run.checkpoint();
      expect(run.hasReadSource(SourceRef(sourceId: 's', revision: 1)), isFalse);
      expect(run.callsUsed, 1);
      await store.setPolicyVersion(1, 2);
      await expectLater(run.checkpoint(), f.fails('policy_denied'));
    },
  );
  test(
    'page search uses current prose and filters unavailable pages before limit',
    () async {
      await store.ingest(f.source());
      await store.commit(
        ChangeSet(
          operationId: 'create',
          runId: 'run',
          expectedPageRevisions: {'a': 0},
          sourceReads: [SourceRead(sourceId: 's', revision: 1, generation: 1)],
          pages: [f.page('a', ref: SourceRef(sourceId: 's', revision: 1))],
        ),
      );
      expect((await store.findPages('DERIVED')).single.pageId, 'a');
      expect(await store.findPages('reason'), isEmpty);
      await store.commit(
        ChangeSet(
          operationId: 'other',
          runId: 'run',
          expectedPageRevisions: {'b': 0},
          sourceReads: [],
          pages: [f.page('b')],
        ),
      );
      await store.excludeSource('s', operationId: 'exclude');
      expect((await store.findPages('derived', limit: 1)).single.pageId, 'b');
      final ranked = await store.searchNotebook('What was derived?', limit: 1);
      expect(ranked.hits.single.pageId, 'b');
      expect(await store.readNotebookPage('a'), isNull);
      await store.deleteSource('s', operationId: 'delete');
      expect((await store.findPages('title')).map((p) => p.pageId), ['b']);
    },
  );
  test('bounded notebook search reports omitted oversized pages', () async {
    await store.commit(
      ChangeSet(
        operationId: 'oversized-notebook',
        runId: 'writer',
        expectedPageRevisions: {'large': 0},
        sourceReads: [],
        pages: [
          PageDraft(
            id: 'large',
            title: 'Retrospective',
            reason: 'Archive notes',
            blocks: [
              MemoryBlock(
                id: 'body',
                heading: 'Alignment',
                body: '界' * 25000,
                inference: true,
              ),
            ],
          ),
        ],
      ),
    );
    final result = await store.searchNotebook('When was the alignment?');
    expect(result.hits, isEmpty);
    expect(result.scanLimited, isTrue);
    final page = await store.readNotebookPage('large');
    expect(page!.page, isNull);
    expect((await store.findPages('Alignment')).single.pageId, 'large');
  });

  test(
    'search context propagates provenance and fences negative page results',
    () async {
      await store.ingest(f.source());
      await store.commit(
        ChangeSet(
          operationId: 'create',
          runId: 'run',
          expectedPageRevisions: {'a': 0},
          sourceReads: [SourceRead(sourceId: 's', revision: 1, generation: 1)],
          pages: [f.page('a', ref: SourceRef(sourceId: 's', revision: 1))],
        ),
      );
      final run = await MemoryRun.start(store, runId: 'derive');
      expect(await run.findPages('derived'), hasLength(1));
      await run.readPage('b');
      await run.commit(operationId: 'derive', pages: [f.page('b')]);
      await run.finish();
      final negative = await MemoryRun.start(store, runId: 'negative');
      expect(await negative.findPages('missing'), isEmpty);
      await store.deleteSource('s', operationId: 'delete');
      expect((await store.readPage('b'))!.page, isNull);
      await expectLater(negative.finish(), f.fails('context_conflict'));
    },
  );
}
