import 'dart:async';
import 'dart:io';

import 'package:agp_memory/agp_memory.dart';
import 'package:test/test.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;

final _time = DateTime.utc(2026, 11, 10);
SourceInput source({
  String event = 'event-1',
  int revision = 1,
  String content = 'Launch on Friday',
  String? speaker,
}) => SourceInput(
  eventId: event,
  sourceId: 'source',
  revision: revision,
  kind: SourceKind.userMessage,
  content: content,
  recordedAt: _time,
  ingestedAt: _time,
  finalized: true,
  reason: revision > 1 ? 'Correction' : null,
  speakerLabel: speaker,
);
PageDraft page(String id, {List<PageLink> links = const []}) => PageDraft(
  id: id,
  title: 'Launch',
  reason: 'Summarize evidence',
  links: links,
  blocks: [
    MemoryBlock(
      id: 'block',
      heading: 'Schedule',
      body: 'Friday',
      evidence: [SourceRef(sourceId: 'source', revision: 1)],
    ),
  ],
);
ChangeSet change(
  String operation,
  List<PageDraft> pages, {
  int expected = 0,
  int generation = 1,
}) => ChangeSet(
  operationId: operation,
  runId: 'run',
  expectedPageRevisions: {for (final p in pages) p.id: expected},
  sourceReads: [
    SourceRead(sourceId: 'source', revision: 1, generation: generation),
  ],
  pages: pages,
);
Matcher error(String code) =>
    throwsA(isA<MemoryException>().having((e) => e.code, 'code', code));

void main() {
  test('archive close waits for an active snapshot transaction', () async {
    final dir = await Directory.systemTemp.createTemp('agp-archive-close-');
    addTearDown(() => dir.delete(recursive: true));
    final store = MemoryStore.open(
      File('${dir.path}${Platform.pathSeparator}memory.sqlite'),
    );
    await store.ingest(source());
    final entered = Completer<void>();
    final resume = Completer<void>();
    final reading = store.observeRun(() async {
      entered.complete();
      await resume.future;
      return (await store.readSource('source'))?.input.content;
    });
    final outcome = reading.then<Object?>(
      (read) => read.value,
      onError: (Object error) => error,
    );
    await entered.future;

    final closing = store.close();
    final closedEarly = await Future.any([
      closing.then((_) => true),
      Future<bool>.delayed(const Duration(milliseconds: 200), () => false),
    ]);
    resume.complete();
    final result = await outcome.timeout(const Duration(seconds: 5));
    await closing.timeout(const Duration(seconds: 5));
    expect(closedEarly, isFalse);
    expect(result, 'Launch on Friday');
  });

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
    'event retries preserve the original receipt and reject changed metadata',
    () async {
      final first = await store.ingest(source());
      expect((await store.ingest(source())).toJson(), first.toJson());
      expect(await store.sequence, first.sequence);
      await expectLater(
        store.ingest(source(speaker: 'Alice')),
        error('idempotency_conflict'),
      );
      final jobs = await store.inspectJobs();
      await store.ingest(source(event: 'other'));
      expect(await store.sequence, first.sequence);
      expect(await store.inspectJobs(), jobs);
      await expectLater(
        store.ingest(source(event: 'metadata', speaker: 'Bob')),
        error('idempotency_conflict'),
      );
    },
  );

  test(
    'correction invalidates evidence and rejects an old source read set',
    () async {
      await store.ingest(source());
      await store.commit(change('create', [page('p')]));
      await store.ingest(
        source(event: 'correction', revision: 2, content: 'Monday'),
      );
      expect((await store.readPage('p'))!.health, EvidenceHealth.stale);
      await expectLater(
        store.commit(change('stale-source', [page('p')], expected: 1)),
        error('version_conflict'),
      );
    },
  );

  test(
    'page versions prevent lost updates and operation keys bind payloads',
    () async {
      await store.ingest(source());
      final proposal = change('create', [page('p')]);
      final receipt = await store.commit(proposal);
      expect((await store.commit(proposal)).toJson(), receipt.toJson());
      await expectLater(
        store.commit(change('create', [page('other')])),
        error('idempotency_conflict'),
      );
      await expectLater(
        store.commit(change('lost-update', [page('p')])),
        error('version_conflict'),
      );
    },
  );

  test(
    'invalid link rolls back every page, receipt, job, and sequence',
    () async {
      await store.ingest(source());
      final sequence = await store.sequence;
      final jobs = await store.inspectJobs();
      await expectLater(
        store.commit(
          change('invalid', [
            page('a'),
            page('b', links: [PageLink(targetPageId: 'missing')]),
          ]),
        ),
        error('invalid_request'),
      );
      expect(await store.readPage('a'), isNull);
      expect(await store.readPage('b'), isNull);
      expect(await store.inspectOperation('invalid'), isNull);
      expect(await store.sequence, sequence);
      expect(await store.inspectJobs(), jobs);
    },
  );

  test(
    'deletion redacts pinned history and prevents source resurrection',
    () async {
      await store.ingest(source());
      await store.commit(change('create', [page('p')]));
      await store.deleteSource('source', operationId: 'delete');
      final historical = (await store.readPage('p', revision: 1))!;
      expect(historical.page, isNull);
      expect(historical.health, EvidenceHealth.sourceRemoved);
      await expectLater(
        store.ingest(source(event: 'resurrect', revision: 2)),
        error('source_unavailable'),
      );
    },
  );

  test(
    'exclusion withholds derived content including historical revisions',
    () async {
      await store.ingest(source());
      await store.commit(change('create', [page('p')]));
      await store.excludeSource('source', operationId: 'exclude');
      expect((await store.readPage('p'))!.page, isNull);
      expect((await store.readPage('p', revision: 1))!.page, isNull);
    },
  );

  test(
    'expired leases are reclaimed with a fence against the previous worker',
    () async {
      var now = _time;
      final leasedStore = MemoryStore.inMemory(clock: () => now);
      addTearDown(leasedStore.close);
      await leasedStore.ingest(source());
      final first = (await leasedStore.claimJob())!;
      now = now.add(const Duration(minutes: 2));
      final second = (await leasedStore.claimJob())!;
      expect(second.id, first.id);
      expect(second.token, greaterThan(first.token));
      await expectLater(leasedStore.finishJob(first), error('lease_conflict'));
      await leasedStore.finishJob(second);
    },
  );

  test('policy changes fence old proposals', () async {
    await store.ingest(source());
    final proposal = change('old-policy', [page('p')]);
    await store.setPolicyVersion(1, 2);
    await expectLater(store.commit(proposal), error('policy_denied'));
    expect(await store.readPage('p'), isNull);
  });
  test('expired lease cannot commit pages', () async {
    var now = _time;
    final leased = MemoryStore.inMemory(clock: () => now);
    addTearDown(leased.close);
    await leased.ingest(source());
    final lease = (await leased.claimJob())!;
    now = now.add(const Duration(minutes: 2));
    await expectLater(
      leased.commit(
        ChangeSet(
          operationId: 'expired-commit',
          runId: 'worker',
          expectedPageRevisions: {'p': 0},
          sourceReads: [
            SourceRead(sourceId: 'source', revision: 1, generation: 1),
          ],
          pages: [page('p')],
          lease: lease,
        ),
      ),
      error('lease_conflict'),
    );
    expect(await leased.readPage('p'), isNull);
    expect(await leased.inspectOperation('expired-commit'), isNull);
  });

  test('receipt and outbox survive reopening the database', () async {
    final directory = await Directory.systemTemp.createTemp('agp-memory-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/memory.sqlite');
    final first = MemoryStore.open(file);
    final receipt = await first.ingest(source());
    final jobs = await first.inspectJobs();
    await first.close();
    final reopened = MemoryStore.open(file);
    addTearDown(reopened.close);
    expect((await reopened.ingest(source())).toJson(), receipt.toJson());
    expect(await reopened.inspectJobs(), jobs);
    expect(
      (await reopened.readSource('source'))!.input.content,
      'Launch on Friday',
    );
  });
}
