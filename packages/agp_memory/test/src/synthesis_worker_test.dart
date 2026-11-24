@Timeout(Duration(minutes: 2))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp_memory/agp_memory.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

final epoch = DateTime.utc(2026);
SourceInput input(
  String id, {
  int revision = 1,
  String? text,
  bool finalized = true,
  String? meeting = 'm',
  int second = 0,
}) => SourceInput(
  eventId: '$id:$revision',
  sourceId: id,
  revision: revision,
  kind: SourceKind.transcript,
  content: text ?? id,
  recordedAt: epoch.add(Duration(seconds: second)),
  ingestedAt: epoch,
  finalized: finalized,
  meetingId: meeting,
  reason: revision == 1 ? null : 'transcription correction',
);

Future<void> seed(MemoryStore store) async {
  await store.putMeeting(
    Meeting(id: 'm', title: 'Meeting', startedAt: epoch, timezone: 'UTC'),
  );
  await store.ingest(input('a', text: 'Proposal: Friday'));
}

PageDraft scripted(SynthesisInput data) => PageDraft(
  id: SynthesisWorker.accountId(data.manifest.meetingId),
  title: 'Meeting account',
  kind: 'meeting',
  reason: 'Scripted complete pass',
  blocks: [
    for (final s in data.manifest.sources)
      MemoryBlock(
        id: s.input.sourceId,
        heading: 'Evidence',
        body: s.input.content,
        evidence: [
          SourceRef(
            sourceId: s.input.sourceId,
            revision: s.input.revision,
            startUtf16: 0,
            endUtf16: s.input.content.length,
          ),
        ],
      ),
  ],
);

Matcher fails(String code) =>
    throwsA(isA<MemoryException>().having((e) => e.code, 'code', code));

void main() {
  test(
    'no-change publication preserves new dependencies without revision churn',
    () async {
      final store = MemoryStore.inMemory();
      try {
        await seed(store);
        final worker = SynthesisWorker(
          store,
          (data) async => data.currentPage ?? scripted(data),
        );
        await worker.runOne();
        await store.ingest(input('b', text: 'Friday remains correct'));
        final before = await store.sequence;
        final result = await worker.runOne();
        expect(result.status, 'committed');
        expect(result.receipt!.changedRevisions, isEmpty);
        expect(await store.sequence, greaterThan(before));
        expect(
          (await store.pageReadSet('meeting-account:m')).map((s) => s.sourceId),
          contains('b'),
        );
        expect((await store.readPage('meeting-account:m'))!.revision, 1);
        await store.deleteSource('b', operationId: 'delete-b');
        expect((await store.readPage('meeting-account:m'))!.page, isNull);
      } finally {
        await store.close();
      }
    },
  );

  late Directory workerBuild;
  late String crashWorker;
  setUpAll(() async {
    workerBuild = await Directory.systemTemp.createTemp('synthesis-worker-');
    final build = await Process.run(Platform.resolvedExecutable, [
      'build',
      'cli',
      '--target',
      'example/synthesis_demo.dart',
      '--output',
      workerBuild.path,
    ]);
    expect(build.exitCode, 0, reason: '${build.stdout} ${build.stderr}');
    crashWorker =
        '${workerBuild.path}/bundle/bin/synthesis_demo${Platform.isWindows ? '.exe' : ''}';
    expect(await File(crashWorker).exists(), isTrue);
  });
  tearDownAll(() async {
    await workerBuild.delete(recursive: true);
  });

  late MemoryStore store;
  late DateTime now;
  setUp(() async {
    now = epoch;
    store = MemoryStore.inMemory(clock: () => now);
    await seed(store);
  });
  tearDown(() => store.close());

  test(
    'full manifest, atomic receipt/completion, no-op no semantic churn',
    () async {
      await store.ingest(input('b', text: 'Agreement: Monday', second: 1));
      final worker = SynthesisWorker(
        store,
        (data) async => PageDraft.fromJson({
          ...scripted(data).toJson(),
          'reason': data.currentPage == null ? 'first' : 'reviewed again',
        }),
      );
      final first = await worker.runOne();
      expect(first.status, 'committed');
      expect(first.reason, isNull);
      final state = (await store.inspectSynthesis(first.jobId!))!;
      final manifest = state['manifest'] as Map<String, dynamic>;
      expect((manifest['sources'] as List).length, 2);
      final seq = await store.sequence;
      final page = await store.readPage('meeting-account:m');
      final reader = await MemoryRun.start(store, runId: 'foreground-reader');
      final second = await worker.runOne();
      expect(second.status, 'committed');
      expect(second.receipt!.changedRevisions, isEmpty);
      expect(second.receipt!.jobIds, isEmpty);
      expect(await store.sequence, seq);
      expect(
        (await store.readPage('meeting-account:m'))!.revision,
        page!.revision,
      );
      await reader.finish();
      expect((await worker.runOne()).status, 'idle');
      final indexing = (await store.inspectJobs()).where(
        (j) => j['kind'] == 'reindex_page',
      );
      expect(indexing.single['attempts'], 0);
      expect(indexing.single['status'], 'pending');
    },
  );

  test('executor crash before commit retries bounded fresh attempts', () async {
    final worker = SynthesisWorker(
      store,
      (_) async => throw StateError('crash'),
      maxAttempts: 2,
      retryDelay: Duration.zero,
    );
    expect((await worker.runOne()).status, 'deferred');
    expect((await worker.runOne()).status, 'blocked');
    expect((await worker.runOne()).status, 'idle');
    expect(await store.readPage('meeting-account:m'), isNull);
    final job = (await store.inspectJobs()).single;
    expect(job['status'], 'pending');
    expect(job['attempts'], 2);
    expect(
      (await store.inspectSynthesis(job['id']! as String))!['manifest'],
      isNull,
    );
  });

  test(
    'failed final release recovers committed receipt without publication twice',
    () async {
      final worker = SynthesisWorker(
        store,
        (data) async => scripted(data),
        afterCommit: (_) async => throw StateError('final response failed'),
      );
      final result = await worker.runOne();
      expect(result.status, 'committed');
      expect(result.reason, 'recovered_receipt');
      expect(
        (await worker.recover(result.jobId!))!.receipt!.operationId,
        result.receipt!.operationId,
      );
      expect((await worker.runOne()).status, 'idle');
      expect((await store.readPage('meeting-account:m'))!.revision, 1);
    },
  );

  test('lease takeover fences old read, renew, and publication', () async {
    final old = (await store.claimJob(
      supportedKinds: {'synthesize_source'},
      leaseDuration: const Duration(seconds: 1),
    ))!;
    final run = await MemoryRun.start(store, runId: 'old', lease: old);
    final manifest = await run.readMeetingManifest();
    await run.readPage('meeting-account:m');
    now = now.add(const Duration(seconds: 2));
    final next = (await store.claimJob(supportedKinds: {'synthesize_source'}))!;
    expect(next.token, old.token + 1);
    await expectLater(
      store.renewJob(old, const Duration(minutes: 1)),
      fails('lease_conflict'),
    );
    await expectLater(
      run.commit(
        operationId: 'old',
        pages: [scripted(SynthesisInput(manifest, null))],
      ),
      fails('lease_conflict'),
    );
    expect(await store.readPage('meeting-account:m'), isNull);
    await store.finishJob(next);
  });

  test('foreground page mutation fences stale dispatch result', () async {
    final result = await SynthesisWorker(store, (data) async {
      final foreground = await MemoryRun.start(store, runId: 'foreground');
      await foreground.readPage('meeting-account:m');
      await foreground.readSource('a');
      await foreground.commit(
        operationId: 'user-correction',
        pages: [
          PageDraft(
            id: 'meeting-account:m',
            title: 'User correction',
            reason: 'user request',
            blocks: [
              MemoryBlock(
                id: 'b',
                heading: '',
                body: 'Keep this correction',
                evidence: [SourceRef(sourceId: 'a', revision: 1)],
              ),
            ],
          ),
        ],
      );
      return scripted(data);
    }).runOne();
    expect(result.status, 'deferred');
    expect(result.reason, 'context_conflict');
    expect(
      (await store.readPage('meeting-account:m'))!.page!.title,
      'User correction',
    );
    expect((await store.inspectSynthesis(result.jobId!))!['receipt'], isNull);
  });

  test(
    'source correction differs from later evidence in exact current manifest',
    () async {
      final worker = SynthesisWorker(store, (data) async => scripted(data));
      await worker.runOne();
      await store.ingest(input('a', revision: 2, text: 'Proposal: Thursday'));
      await store.ingest(
        input('b', text: 'Later agreement: Monday', second: 10),
      );
      final result = await worker.runOne();
      expect(result.status, 'committed');
      final page = (await store.readPage('meeting-account:m'))!.page!;
      expect(page.blocks.map((b) => b.body), [
        'Proposal: Thursday',
        'Later agreement: Monday',
      ]);
      expect(page.blocks.first.evidence.single.revision, 2);
      expect(page.blocks.last.evidence.single.sourceId, 'b');
      final manifest =
          (await store.inspectSynthesis(result.jobId!))!['manifest'] as Map;
      expect(
        (manifest['sources'] as List).map(
          (dynamic s) => (s as Map)['revision'],
        ),
        [2, 1],
      );
      // Old primary revision remains explicitly addressable; not a third event.
      expect(
        (await store.readSource('a', revision: 1))!.input.content,
        'Proposal: Friday',
      );
    },
  );

  test(
    'deletion, policy changes and cancellation reject late executor output',
    () async {
      final policy = await SynthesisWorker(store, (data) async {
        await store.setPolicyVersion(1, 2);
        return scripted(data);
      }).runOne();
      expect(policy.status, 'fenced');
      expect(await store.readPage('meeting-account:m'), isNull);
      final deletion = await SynthesisWorker(store, (data) async {
        await store.deleteSource('a', operationId: 'delete');
        return scripted(data);
      }).runOne();
      expect(deletion.status, 'fenced');
      expect(await store.readPage('meeting-account:m'), isNull);
      await store.ingest(input('b'));
      final cancellation = SynthesisCancellation();
      final cancelled = await SynthesisWorker(store, (data) async {
        cancellation.cancel();
        return scripted(data);
      }).runOne(cancellation: cancellation);
      expect(cancelled.status, 'deferred');
      expect(cancelled.reason, 'cancelled');
      expect(await store.readPage('meeting-account:m'), isNull);
    },
  );

  test('cancellation interrupts an executor that never returns', () async {
    final entered = Completer<void>();
    final token = SynthesisCancellation();
    final future = SynthesisWorker(store, (_) {
      entered.complete();
      return Completer<PageDraft>().future;
    }).runOne(cancellation: token);
    await entered.future;
    token.cancel();
    final result = await future.timeout(const Duration(seconds: 1));
    expect(result.reason, 'cancelled');
    expect(await store.readPage('meeting-account:m'), isNull);
  });

  test('expiry during publication validation rolls back all writes', () async {
    final lease = (await store.claimJob(
      supportedKinds: {'synthesize_source'},
    ))!;
    final manifest = await store.meetingManifest(lease);
    final source = manifest.sources.single;
    final seq = await store.sequence;
    await expectLater(
      store.commit(
        ChangeSet(
          operationId: 'expire',
          runId: 'host',
          lease: lease,
          expectedSequence: seq,
          expectedPageRevisions: {'meeting-account:m': 0},
          sourceReads: [
            SourceRead(
              sourceId: source.input.sourceId,
              revision: source.input.revision,
              generation: source.generation,
            ),
          ],
          pages: [scripted(SynthesisInput(manifest, null))],
        ),
        synthesisManifest: manifest,
        beforePublish: () {
          now = now.add(const Duration(minutes: 2));
        },
      ),
      fails('lease_conflict'),
    );
    expect(await store.sequence, seq);
    expect(await store.readPage('meeting-account:m'), isNull);
    expect(await store.inspectOperation('expire'), isNull);
    expect(await store.inspectSynthesis(lease.id), isNull);
  });

  test('executor timeout never publishes a late response', () async {
    final pending = Completer<PageDraft>();
    SynthesisInput? supplied;
    final result = await SynthesisWorker(store, (data) {
      supplied = data;
      return pending.future;
    }, executionTimeout: const Duration(milliseconds: 10)).runOne();
    expect(result.reason, 'execution_timeout');
    pending.complete(scripted(supplied!));
    await Future<void>.delayed(Duration.zero);
    expect(await store.readPage('meeting-account:m'), isNull);
  });

  test(
    'oversized and unfinished scopes blocked before dispatch, never covered',
    () async {
      await store.ingest(input('b'));
      var calls = 0;
      final blocked = await SynthesisWorker(store, (data) async {
        calls++;
        return scripted(data);
      }, maxSources: 1).runOne();
      expect(blocked.status, 'blocked');
      expect(blocked.reason, 'oversized_scope');
      expect(calls, 0);
      expect(
        (await store.inspectSynthesis(blocked.jobId!))!['manifest'],
        isNull,
      );
      await store.ingest(input('c', finalized: false));
      final unfinished = await SynthesisWorker(store, (data) async {
        calls++;
        return scripted(data);
      }).runOne();
      expect(unfinished.reason, 'unfinished_scope');
      expect(calls, 0);
    },
  );

  test(
    'bookkeeping renewal and deferral do not invalidate foreground runs',
    () async {
      final run = await MemoryRun.start(store, runId: 'reader');
      final lease = (await store.claimJob(
        supportedKinds: {'synthesize_source'},
      ))!;
      await store.renewJob(lease, const Duration(minutes: 2));
      await store.deferJob(lease, reason: 'busy');
      await run.finish();
    },
  );

  const account = 'meeting-account:m';

  test(
    'short synthesis retains dependencies of prior prose it consumes',
    () async {
      final worker = SynthesisWorker(store, (data) async => scripted(data));
      await worker.runOne(meetingId: 'm');
      final prior = (await store.readPage(account))!;
      await store.ingest(input('outside', meeting: null));
      await store.commit(
        ChangeSet(
          operationId: 'add-context',
          runId: 'foreground',
          expectedPageRevisions: {account: prior.revision},
          sourceReads: [
            ...await store.pageReadSet(account),
            SourceRead(sourceId: 'outside', revision: 1, generation: 1),
          ],
          pages: [prior.page!],
        ),
      );
      await store.ingest(input('b'));
      final updated = await SynthesisWorker(store, (data) async {
        expect(data.currentPage, isNotNull);
        expect(data.manifest.sources.map((s) => s.input.sourceId), ['a', 'b']);
        return scripted(data);
      }).runOne(meetingId: 'm');
      expect(updated.status, 'committed', reason: updated.reason);
      expect(
        (await store.pageReadSet(account)).map((r) => r.sourceId),
        unorderedEquals(['a', 'b', 'outside']),
      );
      await store.excludeSource('outside', operationId: 'exclude-context');
      expect((await store.readPage(account))!.page, isNull);
    },
  );

  test(
    'corrected account is rediscovered and opens the current original',
    () async {
      final worker = SynthesisWorker(store, (data) async {
        expect(data.currentPage, isNull);
        return scripted(data);
      });
      expect((await worker.runOne(meetingId: 'm')).status, 'committed');
      await store.ingest(input('a', revision: 2, text: 'Proposal: Monday'));
      final rebuilt = await worker.runOne(meetingId: 'm');
      expect(rebuilt.status, 'committed', reason: rebuilt.reason);
      final run = await MemoryRun.start(
        store,
        runId: 'discover',
        readOnly: true,
      );
      final startup = await run.notebookStartup(
        'Proposal Monday',
        openingQuery: 'Proposal Monday',
      );
      expect(
        startup.pages.single.snapshot.revision,
        rebuilt.receipt!.changedRevisions[account],
      );
      expect(startup.opening!.ref.revision, 2);
      expect(
        (await run.openCitedPassage(startup.opening!.ref))!.text,
        'Proposal: Monday',
      );
      expect((await run.notebookStartup('Friday')).pages, isEmpty);
      await run.finish();
      expect((await worker.runOne(meetingId: 'm')).status, 'idle');
    },
  );

  for (final purge in [false, true]) {
    test(
      'worker rebuilds survivors after ${purge ? 'deletion' : 'exclusion'} and retires the empty account',
      () async {
        await store.ingest(input('b', text: 'Surviving evidence', second: 1));
        var dispatches = 0;
        final worker = SynthesisWorker(store, (data) async {
          expect(data.currentPage, isNull);
          dispatches++;
          return scripted(data);
        });
        expect((await worker.runOne(background: true)).status, 'committed');
        final withdraw = purge ? store.deleteSource : store.excludeSource;
        final withdrawal = await withdraw('a', operationId: 'withdraw-a');
        expect((await store.readPage(account))!.page, isNull);
        final repaired = await worker.runOne(background: true);
        expect(repaired.jobId, withdrawal.jobIds.single);
        expect(repaired.status, 'committed', reason: repaired.reason);
        expect(
          (await store.readPage(account))!.page!.blocks.single.body,
          'Surviving evidence',
        );
        expect((await store.pageReadSet(account)).single.sourceId, 'b');
        expect((await store.readPage(account, revision: 1))!.page, isNull);
        expect(
          (await store.recentMeetingSynthesis(
            'm',
          )).first.coverage.single.sourceId,
          'b',
        );

        final second = await withdraw('b', operationId: 'withdraw-b');
        final retired = await worker.runOne(background: true);
        expect(retired.jobId, second.jobIds.single);
        expect(retired.status, 'committed', reason: retired.reason);
        final tombstone = (await store.readPage(account))!;
        expect(tombstone.page, isNull);
        expect(tombstone.health, EvidenceHealth.sourceRemoved);
        expect(retired.receipt!.changedRevisions, {
          account: tombstone.revision,
        });
        expect(retired.receipt!.jobIds, isEmpty);
        expect(dispatches, 2);
        expect(
          (await worker.recover(retired.jobId!))!.receipt!.sequence,
          retired.receipt!.sequence,
        );
        expect((await worker.runOne(background: true)).status, 'idle');

        await store.ingest(input('c', text: 'New evidence'));
        expect((await worker.runOne(background: true)).status, 'committed');
        expect(
          (await store.readPage(account))!.page!.blocks.single.body,
          'New evidence',
        );
      },
    );
  }

  test(
    'background repair resumes an expired, unstarted lease after reopening',
    () async {
      final dir = await Directory.systemTemp.createTemp(
        'synthesis-repair-restart-',
      );
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/store.sqlite');
      var disk = MemoryStore.open(file, clock: () => now);
      String jobId;
      try {
        await seed(disk);
        await disk.ingest(input('b'));
        expect(
          (await SynthesisWorker(
            disk,
            (data) async => scripted(data),
          ).runOne(background: true)).status,
          'committed',
        );
        jobId = (await disk.deleteSource(
          'a',
          operationId: 'delete-a',
        )).jobIds.single;
        final lease = await disk.claimJob(
          supportedKinds: {'repair_page', 'synthesize_source'},
          includeAccountRepairs: true,
          backgroundSynthesis: true,
          leaseDuration: const Duration(seconds: 1),
        );
        expect(lease!.id, jobId);
      } finally {
        await disk.close();
      }
      disk = MemoryStore.open(file, clock: () => now);
      try {
        final worker = SynthesisWorker(disk, (data) async {
          expect(data.currentPage, isNull);
          expect(data.manifest.sources.single.input.sourceId, 'b');
          return scripted(data);
        });
        expect((await worker.runOne(background: true)).status, 'idle');
        expect(
          await disk.timeUntilSynthesisLeaseExpiry(),
          const Duration(seconds: 1),
        );
        now = now.add(const Duration(seconds: 2));
        final result = await worker.runOne(background: true);
        expect(result.status, 'committed', reason: result.reason);
        expect(result.jobId, jobId);
        expect(
          (await worker.recover(jobId))!.receipt!.sequence,
          result.receipt!.sequence,
        );
      } finally {
        await disk.close();
      }
    },
  );

  test(
    'withdrawal fences synthesis and then supersedes an in-flight repair',
    () async {
      final initial = SynthesisWorker(store, (data) async => scripted(data));
      await store.ingest(input('b'));
      expect((await initial.runOne(background: true)).status, 'committed');
      await store.ingest(input('c'));
      final entered = Completer<void>();
      final release = Completer<void>();
      final inFlight = SynthesisWorker(store, (data) async {
        expect(data.currentPage, isNotNull);
        entered.complete();
        await release.future;
        return scripted(data);
      }).runOne(background: true);
      await entered.future;
      final exclusion = await store.excludeSource(
        'a',
        operationId: 'exclude-a',
      );
      release.complete();
      final rejected = await inFlight;
      expect(rejected.receipt, isNull);
      expect(rejected.reason, 'context_conflict');
      expect((await store.readPage(account))!.page, isNull);

      late String replacementJob;
      final repairing = await SynthesisWorker(store, (data) async {
        expect(data.currentPage, isNull);
        expect(data.manifest.sources.map((s) => s.input.sourceId), ['b', 'c']);
        replacementJob = (await store.deleteSource(
          'b',
          operationId: 'delete-b',
        )).jobIds.single;
        return scripted(data);
      }).runOne(background: true);
      expect(repairing.jobId, exclusion.jobIds.single);
      expect(repairing.status, 'fenced');
      expect(repairing.receipt, isNull);

      final repaired = await initial.runOne(background: true);
      expect(repaired.status, 'committed', reason: repaired.reason);
      expect(repaired.jobId, replacementJob);
      expect((await store.readPage(account))!.page!.blocks.single.body, 'c');
      expect((await initial.runOne(background: true)).status, 'idle');
    },
  );

  test('abandoned expired attempts are also bounded', () async {
    for (var i = 0; i < 2; i++) {
      await store.claimJob(
        supportedKinds: {'synthesize_source'},
        leaseDuration: const Duration(seconds: 1),
      );
      now = now.add(const Duration(seconds: 2));
    }
    var calls = 0;
    final result = await SynthesisWorker(store, (data) async {
      calls++;
      return scripted(data);
    }, maxAttempts: 2).runOne();
    expect(result.reason, 'attempts_exhausted');
    expect(calls, 0);
  });

  test(
    'atomic rollback includes page, indexes, coverage, receipt and completion',
    () async {
      final dir = await Directory.systemTemp.createTemp('synthesis-rollback-');
      final file = File('${dir.path}/store.sqlite');
      final disk = MemoryStore.open(file);
      try {
        await seed(disk);
        final raw = sqlite3.open(file.path);
        raw.execute(
          "CREATE TRIGGER fail_coverage BEFORE INSERT ON synthesis_state "
          "BEGIN SELECT RAISE(ABORT,'injected transaction failure'); END",
        );
        raw.close();
        final seq = await disk.sequence;
        // Deferring also touches this table, so both writes deliberately fail.
        await expectLater(
          SynthesisWorker(disk, (data) async => scripted(data)).runOne(),
          throwsA(anything),
        );
        expect(await disk.sequence, seq);
        expect(await disk.readPage('meeting-account:m'), isNull);
        final job = (await disk.inspectJobs()).single;
        expect(job['status'], 'leased');
        expect(await disk.inspectOperation('synthesis:${job['id']}'), isNull);
        expect(await disk.inspectSynthesis(job['id']! as String), isNull);
      } finally {
        await disk.close();
        await dir.delete(recursive: true);
      }
    },
  );

  test(
    'real process exits before and after publication survive reopen',
    () async {
      for (final phase in ['before', 'after']) {
        final dir = await Directory.systemTemp.createTemp(
          'synthesis-crash-$phase-',
        );
        final file = File('${dir.path}/memory.sqlite');
        final process = await Process.run(crashWorker, [
          '--database=${file.path}',
          '--crash=$phase',
        ]);
        expect(
          process.exitCode,
          phase == 'before' ? 71 : 72,
          reason: '${process.stdout} ${process.stderr}',
        );
        final disk = MemoryStore.open(
          file,
          clock: () => epoch.add(const Duration(minutes: 2)),
        );
        try {
          final jobs = (await disk.inspectJobs())
              .where((j) => j['kind'] == 'synthesize_source')
              .toList();
          final first = jobs.first;
          final worker = SynthesisWorker(disk, (data) async => scripted(data));
          if (phase == 'before') {
            expect(await disk.readPage('meeting-account:demo'), isNull);
            expect(await worker.recover(first['id']! as String), isNull);
            expect((await worker.runOne()).status, 'committed');
            expect((await disk.readPage('meeting-account:demo'))!.revision, 1);
          } else {
            expect(first['status'], 'succeeded');
            final receipt = (await worker.recover(
              first['id']! as String,
            ))!.receipt!;
            expect(receipt.changedRevisions['meeting-account:demo'], 1);
            expect((await disk.readPage('meeting-account:demo'))!.revision, 1);
            expect(
              (await worker.recover(first['id']! as String))!.receipt!.sequence,
              receipt.sequence,
            );
          }
        } finally {
          await disk.close();
          await dir.delete(recursive: true);
        }
      }
    },
  );

  test(
    'background process exits never redispatch unchanged evidence',
    () async {
      for (final phase in ['before', 'after']) {
        final dir = await Directory.systemTemp.createTemp('background-crash-');
        final file = File('${dir.path}/memory.sqlite');
        final process = await Process.run(crashWorker, [
          '--database=${file.path}',
          '--crash=$phase',
          '--background',
        ]);
        expect(process.exitCode, phase == 'before' ? 71 : 72);
        final disk = MemoryStore.open(
          file,
          clock: () => epoch.add(const Duration(minutes: 2)),
        );
        try {
          var dispatches = 0;
          final worker = SynthesisWorker(disk, (data) async {
            dispatches++;
            return scripted(data);
          });
          const account = 'meeting-account:demo';
          final revision = (await disk.readPage(account))?.revision;
          expect(revision, phase == 'before' ? null : 1);
          expect((await worker.runOne(background: true)).status, 'idle');
          expect((await disk.readPage(account))?.revision, revision);
          expect(dispatches, 0);

          await disk.ingest(input('new-evidence', meeting: 'demo', second: 2));
          expect((await worker.runOne(background: true)).status, 'committed');
          expect((await worker.runOne(background: true)).status, 'idle');
          expect((await worker.runOne(meetingId: 'demo')).status, 'idle');
          expect(dispatches, 1);
        } finally {
          await disk.close();
          await dir.delete(recursive: true);
        }
      }
    },
  );

  for (final version in [2, 3, 4, 6]) {
    test(
      'v$version upgrades preserve queued work and authoritative sequence',
      () async {
        final dir = await Directory.systemTemp.createTemp(
          'synthesis-v$version-',
        );
        final file = File('${dir.path}/old.sqlite');
        final raw = sqlite3.open(file.path);
        final schema =
            jsonDecode(
                  File(
                    'drift_schemas/memory/drift_schema_v$version.json',
                  ).readAsStringSync(),
                )
                as Map;
        for (final dynamic entity in schema['fixed_sql'] as List) {
          for (final dynamic sql in (entity as Map)['sql'] as List) {
            if ((sql as Map)['dialect'] == 'sqlite') {
              raw.execute(sql['sql'] as String);
            }
          }
        }
        raw.execute('INSERT INTO store_meta(id,sequence) VALUES(1,17)');
        raw.execute(
          "INSERT INTO outbox_jobs(id,kind,target_id,target_revision,commit_sequence) VALUES('legacy','reindex_page','p',1,17)",
        );
        if (version == 4) {
          raw.execute(
            "INSERT INTO synthesis_state(job_id,outcome,reason) VALUES('legacy','blocked','oversized_scope')",
          );
        }
        if (version == 6) {
          raw.execute(
            "INSERT INTO archive_identity VALUES (1,'preserved-identity')",
          );
        }
        raw.execute('PRAGMA user_version=$version');
        raw.close();
        final disk = MemoryStore.open(file);
        try {
          expect(await disk.sequence, 17);
          expect((await disk.inspectJobs()).single['id'], 'legacy');
          final legacy = await disk.inspectSynthesis('legacy');
          expect(legacy?['reason'], version == 4 ? 'oversized_scope' : null);
          final upgraded = sqlite3.open(file.path);
          try {
            expect(
              upgraded.select('PRAGMA user_version').single['user_version'],
              7,
            );
            expect(
              upgraded.select('SELECT * FROM synthesis_progress'),
              isEmpty,
            );
            expect(
              upgraded.select('SELECT * FROM synthesis_stage_admissions'),
              isEmpty,
            );
            if (version == 6) {
              expect(
                upgraded
                    .select('SELECT * FROM archive_identity')
                    .single
                    .values
                    .last,
                'preserved-identity',
              );
            }
          } finally {
            upgraded.close();
          }
          expect(
            (await SynthesisWorker(
              disk,
              (data) async => scripted(data),
            ).runOne()).status,
            'idle',
          );
        } finally {
          await disk.close();
          await dir.delete(recursive: true);
        }
      },
    );
  }
}
