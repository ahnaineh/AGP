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
      await store.deleteSource('s', operationId: 'delete');
      expect((await store.findPages('title')).map((p) => p.pageId), ['b']);
    },
  );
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
