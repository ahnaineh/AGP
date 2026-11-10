import 'package:agp_memory/agp_memory.dart';
import 'package:test/test.dart';
import 'dart:io';
import 'package:sqlite3/sqlite3.dart';

final time = DateTime.utc(2026);
SourceInput source({int revision = 1, String id = 's'}) => SourceInput(
  eventId: '$id-$revision',
  sourceId: id,
  revision: revision,
  kind: SourceKind.userMessage,
  content: 'private original',
  recordedAt: time,
  ingestedAt: time,
  finalized: true,
  reason: revision > 1 ? 'correction' : null,
);
PageDraft page(String id, {SourceRef? ref}) => PageDraft(
  id: id,
  title: 'title',
  reason: 'reason',
  blocks: [
    MemoryBlock(
      id: 'b',
      heading: '',
      body: 'derived',
      inference: ref == null,
      evidence: ref == null ? [] : [ref],
    ),
  ],
);
Matcher fails(String code) =>
    throwsA(isA<MemoryException>().having((e) => e.code, 'code', code));

void main() {
  late MemoryStore store;
  setUp(() => store = MemoryStore.inMemory());
  tearDown(() => store.close());

  test(
    'host owns targets, evidence ledger, receipt, and final fence',
    () async {
      await store.ingest(source());
      final run = await MemoryRun.start(store, runId: 'r');
      expect(await run.readPage('new'), isNull);
      await run.readSource('s');
      final receipt = await run.commit(
        operationId: 'c',
        pages: [page('new', ref: SourceRef(sourceId: 's', revision: 1))],
      );
      expect(receipt.changedRevisions['new'], 1);
      expect(run.hasReadSource(SourceRef(sourceId: 's', revision: 1)), isTrue);
      await run.finish();
      await expectLater(run.readSource('s'), fails('run_closed'));
      expect(
        () => run.trace.first['status'] = 'changed',
        throwsUnsupportedError,
      );
      expect(run.trace.toString(), isNot(contains('private original')));
    },
  );

  test('unobserved target and source citations cannot be fabricated', () async {
    await store.ingest(source());
    final run = await MemoryRun.start(store, runId: 'r');
    await expectLater(
      run.commit(operationId: 'c', pages: [page('new')]),
      fails('unobserved_page'),
    );
    final other = await MemoryRun.start(store, runId: 'other');
    await other.readPage('new');
    await expectLater(
      other.commit(
        operationId: 'c',
        pages: [page('new', ref: SourceRef(sourceId: 's', revision: 1))],
      ),
      fails('unobserved_evidence'),
    );
  });

  test(
    'negative source, negative page and empty searches fence new evidence',
    () async {
      for (final kind in ['source', 'page', 'search']) {
        final run = await MemoryRun.start(store, runId: kind);
        if (kind == 'source') await run.readSource('unknown');
        if (kind == 'page') await run.readPage('unknown');
        if (kind == 'search') expect(await run.findSources('missing'), isEmpty);
        await store.ingest(source(id: kind));
        await expectLater(run.finish(), fails('context_conflict'));
        await expectLater(run.findSources('anything'), fails('run_closed'));
      }
    },
  );

  test('deletion and policy changes fence reads and result release', () async {
    await store.ingest(source());
    final deleted = await MemoryRun.start(store, runId: 'delete');
    await deleted.readSource('s');
    await store.deleteSource('s', operationId: 'delete');
    await expectLater(deleted.readSource('s'), fails('context_conflict'));
    final policy = await MemoryRun.start(store, runId: 'policy');
    await store.setPolicyVersion(1, 2);
    await expectLater(policy.finish(), fails('policy_denied'));
  });

  test(
    'shared budget includes queries and finish; cancel is cooperative',
    () async {
      final run = await MemoryRun.start(store, runId: 'budget', maxCalls: 1);
      await run.findSources('x');
      await expectLater(run.finish(), fails('budget_exhausted'));
      final cancelled = await MemoryRun.start(store, runId: 'cancel');
      cancelled.cancel();
      await expectLater(cancelled.readPage('x'), fails('cancelled'));
    },
  );

  test(
    'concurrent operations are rejected without losing first read',
    () async {
      final run = await MemoryRun.start(store, runId: 'r');
      final first = run.readPage('new');
      await expectLater(run.readPage('other'), fails('run_busy'));
      await first;
      await run.commit(operationId: 'c', pages: [page('new')]);
      await run.finish();
    },
  );

  test(
    'historical originals record current head and exact observed revision',
    () async {
      await store.ingest(source());
      await store.ingest(source(revision: 2));
      final run = await MemoryRun.start(store, runId: 'r');
      expect((await run.readSource('s', revision: 1))!.input.revision, 1);
      expect(run.hasReadSource(SourceRef(sourceId: 's', revision: 2)), isFalse);
      await run.readPage('new');
      await run.commit(
        operationId: 'c',
        pages: [
          page(
            'new',
            ref: SourceRef(sourceId: 's', revision: 1, historical: true),
          ),
        ],
      );
      await run.finish();
    },
  );

  test(
    'pinned page context preserves old primary provenance transitively',
    () async {
      await store.ingest(source());
      var run = await MemoryRun.start(store, runId: 'seed');
      await run.readSource('s');
      await run.readPage('old');
      await run.commit(
        operationId: 'seed',
        pages: [page('old', ref: SourceRef(sourceId: 's', revision: 1))],
      );
      await store.ingest(source(revision: 2));
      run = await MemoryRun.start(store, runId: 'derive');
      await run.readPage('old', revision: 1);
      await run.readPage('new');
      await run.commit(operationId: 'derive', pages: [page('new')]);
      await store.deleteSource('s', operationId: 'delete');
      expect((await store.readPage('new'))!.page, isNull);
    },
  );

  test(
    'page edits invalidate existing context and unobserved pinned targets',
    () async {
      final stale = await MemoryRun.start(store, runId: 'stale');
      await stale.readPage('new');
      final writer = await MemoryRun.start(store, runId: 'writer');
      await writer.readPage('new');
      await writer.commit(operationId: 'write', pages: [page('new')]);
      await expectLater(
        stale.commit(operationId: 'stale', pages: [page('new')]),
        fails('context_conflict'),
      );
      final pinned = await MemoryRun.start(store, runId: 'pinned');
      await pinned.readPage('new', revision: 1);
      await expectLater(
        pinned.commit(operationId: 'pinned', pages: [page('new')]),
        fails('unobserved_page'),
      );
    },
  );
  test('cancellation during an asynchronous read prevents release', () async {
    await store.ingest(source());
    final run = await MemoryRun.start(store, runId: 'cancel-read');
    final pending = run.readSource('s');
    run.cancel();
    await expectLater(pending, fails('cancelled'));
  });

  test('concurrent source correction cannot release a mixed snapshot', () async {
    await store.ingest(source());
    final run = await MemoryRun.start(store, runId: 'race');
    final pending = run.readSource('s');
    // Attach the handler before racing the write so no async error is unhandled.
    final observed = pending.then<Object?>(
      (value) => value,
      onError: (Object error) => error,
    );
    await store.ingest(source(revision: 2));
    final result = await observed;
    if (result is MemoryException) {
      expect(result.code, 'context_conflict');
    } else {
      // A result released before the correction remains caller-owned; the
      // mandatory final boundary must still reject the now stale run.
      expect((result as SourceSnapshot).input.revision, 1);
      await expectLater(run.finish(), fails('context_conflict'));
    }
  });

  test(
    'cancelling after commit preserves receipt and blocks final release',
    () async {
      final run = await MemoryRun.start(store, runId: 'receipt');
      await run.readPage('new');
      final receipt = await run.commit(
        operationId: 'commit',
        pages: [page('new')],
      );
      run.cancel();
      expect(
        (await store.inspectOperation('commit'))!.toJson(),
        receipt.toJson(),
      );
      await expectLater(run.finish(), fails('cancelled'));
    },
  );
  test('read only runs deny all page proposals', () async {
    final run = await MemoryRun.start(store, runId: 'read', readOnly: true);
    await run.readPage('new');
    await expectLater(
      run.commit(operationId: 'write', pages: [page('new')]),
      fails('policy_denied'),
    );
    expect(await store.readPage('new'), isNull);
  });

  test(
    'inference from historical original retains exact consumed revision',
    () async {
      final dir = await Directory.systemTemp.createTemp('memory-run-');
      final file = File('${dir.path}/memory.sqlite');
      await store.close();
      final disk = MemoryStore.open(file);
      try {
        await disk.ingest(source());
        await disk.ingest(source(revision: 2));
        final run = await MemoryRun.start(disk, runId: 'historical');
        await run.readSource('s', revision: 1);
        await run.readPage('derived');
        await run.commit(operationId: 'derive', pages: [page('derived')]);
        await disk.close();
        final db = sqlite3.open(file.path);
        try {
          final dependencies = db
              .select(
                "SELECT source_revision FROM source_dependencies WHERE page_id='derived'",
              )
              .map((row) => row['source_revision'])
              .toSet();
          expect(dependencies, contains(1));
        } finally {
          db.close();
        }
      } finally {
        await disk.close();
        await dir.delete(recursive: true);
      }
    },
  );
}
