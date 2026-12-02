import 'dart:io';
import 'package:agp_memory/agp_memory.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:test/test.dart';
import 'memory_store_test.dart' as f;

PageDraft inferred(String id, {String? parent}) => PageDraft(
  id: id,
  title: 'Derived',
  parentId: parent,
  reason: 'Interpret context',
  blocks: [
    MemoryBlock(
      id: 'b',
      heading: '',
      body: 'Friday remains the plan',
      inference: true,
    ),
  ],
);
void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });
  late MemoryStore store;
  setUp(() {
    store = MemoryStore.inMemory();
  });
  tearDown(() async {
    await store.close();
  });
  test(
    'derived pages inherit provenance; deletion fences all historical content',
    () async {
      await store.ingest(f.source());
      await store.commit(f.change('a', [f.page('a')]));
      await store.commit(
        ChangeSet(
          operationId: 'b',
          runId: 'run',
          expectedPageRevisions: {'a': 1, 'b': 0},
          sourceReads: await store.pageReadSet('a'),
          pages: [inferred('b')],
        ),
      );
      await store.commit(
        ChangeSet(
          operationId: 'c',
          runId: 'run',
          expectedPageRevisions: {'b': 1, 'c': 0},
          sourceReads: await store.pageReadSet('b'),
          pages: [inferred('c')],
        ),
      );
      final reads = await store.pageReadSet('c');
      await store.deleteSource('source', operationId: 'delete');
      for (final id in ['a', 'b', 'c']) {
        expect((await store.readPage(id))!.revision, 2);
        expect((await store.readPage(id))!.page, isNull);
        expect((await store.readPage(id, revision: 1))!.page, isNull);
      }
      await expectLater(store.revalidate(reads), f.error('source_unavailable'));
      await expectLater(
        store.commit(
          ChangeSet(
            operationId: 'resurrect',
            runId: 'run',
            expectedPageRevisions: {'c': 2},
            sourceReads: [],
            pages: [inferred('c')],
          ),
        ),
        f.error('source_unavailable'),
      );
    },
  );
  for (final purge in [true, false]) {
    test(
      'host rebuild after ${purge ? 'deletion' : 'exclusion'} needs fresh evidence',
      () async {
        await store.ingest(f.source());
        await store.commit(f.change('create', [f.page('p')]));
        if (purge) {
          await store.deleteSource('source', operationId: 'delete');
        } else {
          await store.excludeSource('source', operationId: 'exclude');
        }
        await store.ingest(
          SourceInput(
            eventId: 'fresh',
            sourceId: 'fresh',
            revision: 1,
            kind: SourceKind.userMessage,
            content: 'Monday',
            recordedAt: DateTime.utc(2026),
            ingestedAt: DateTime.utc(2026),
            finalized: true,
          ),
        );
        final proposal = ChangeSet(
          operationId: 'rebuild',
          runId: 'run',
          expectedPageRevisions: {'p': 2},
          sourceReads: [
            SourceRead(sourceId: 'fresh', revision: 1, generation: 1),
          ],
          pages: [
            PageDraft(
              id: 'p',
              title: 'Current',
              reason: 'Rebuild',
              blocks: [
                MemoryBlock(
                  id: 'current',
                  heading: '',
                  body: 'Monday',
                  evidence: [SourceRef(sourceId: 'fresh', revision: 1)],
                ),
              ],
            ),
          ],
        );
        await expectLater(
          store.commit(proposal),
          f.error('source_unavailable'),
        );
        await store.commit(proposal, rebuildUnavailable: true);
        expect((await store.readPage('p'))!.page!.blocks.single.body, 'Monday');
        expect((await store.readPage('p', revision: 1))!.page, isNull);
      },
    );
  }
  test('leased synthesis must consume its own source revision', () async {
    await store.ingest(f.source());
    final lease = (await store.claimJob())!;
    await expectLater(
      store.commit(
        ChangeSet(
          operationId: 'wrong',
          runId: 'run',
          expectedPageRevisions: {'x': 0},
          sourceReads: [],
          pages: [inferred('x')],
          lease: lease,
        ),
      ),
      f.error('lease_conflict'),
    );
    expect(await store.readPage('x'), isNull);
    expect((await store.inspectJobs()).single['status'], 'leased');
    await store.commit(
      ChangeSet(
        operationId: 'right',
        runId: 'run',
        expectedPageRevisions: {'p': 0},
        sourceReads: [
          SourceRead(sourceId: 'source', revision: 1, generation: 1),
        ],
        pages: [f.page('p')],
        lease: lease,
      ),
    );
    expect(
      (await store.inspectJobs()).firstWhere(
        (j) => j['id'] == lease.id,
      )['status'],
      'succeeded',
    );
  });
  test(
    'new parent and child commit together; final graph cycles reject atomically',
    () async {
      await store.commit(
        ChangeSet(
          operationId: 'tree',
          runId: 'run',
          expectedPageRevisions: {'child': 0, 'parent': 0},
          sourceReads: [],
          pages: [
            inferred('child', parent: 'parent'),
            inferred('parent'),
          ],
        ),
      );
      final seq = await store.sequence;
      await expectLater(
        store.commit(
          ChangeSet(
            operationId: 'cycle',
            runId: 'run',
            expectedPageRevisions: {'child': 1, 'parent': 1},
            sourceReads: [],
            pages: [
              inferred('parent', parent: 'child'),
              inferred('child', parent: 'parent'),
            ],
          ),
        ),
        f.error('invalid_request'),
      );
      expect(await store.sequence, seq);
      expect((await store.readPage('parent'))!.page!.parentId, isNull);
    },
  );
  test(
    'a second connection to the same archive fails with archive_in_use',
    () async {
      final dir = await Directory.systemTemp.createTemp('agp-concurrent-');
      final file = File('${dir.path}/memory.sqlite');
      final a = MemoryStore.open(file), b = MemoryStore.open(file);
      try {
        await a.ingest(f.source());
        await expectLater(
          b.sequence,
          throwsA(
            isA<MemoryException>().having(
              (e) => e.code,
              'code',
              'archive_in_use',
            ),
          ),
        );
        // The failed opener changed nothing and the writer keeps working.
        expect(
          (await a.commit(f.change('writer-a', [f.page('p')]))).sequence,
          greaterThan(0),
        );
        expect((await a.readPage('p'))!.revision, 1);
      } finally {
        await a.close();
        await b.close();
      }
      // Closing the writer releases the archive for the next opener.
      final c = MemoryStore.open(file);
      try {
        expect((await c.readPage('p'))!.revision, 1);
      } finally {
        await c.close();
        await dir.delete(recursive: true);
      }
    },
  );
}
