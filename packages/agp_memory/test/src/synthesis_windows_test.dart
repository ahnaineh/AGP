import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp_memory/agp_memory.dart';
import 'package:test/test.dart';

import 'synthesis_worker_test.dart' show epoch, input, seed;

const account = 'meeting-account:m';

SynthesisWorker worker(MemoryStore store, {int maxAttempts = 3}) =>
    SynthesisWorker(
      store,
      (_) async => throw StateError('Expected windowed execution'),
      retryDelay: Duration.zero,
      maxAttempts: maxAttempts,
    );

SynthesisTimelineNote note(SynthesisSpan span) =>
    SynthesisTimelineNote(span.number, 'Scripted observation');

PageDraft proposal(String meeting, Iterable<SourceRef> refs) => PageDraft(
  id: SynthesisWorker.accountId(meeting),
  title: 'Meeting account',
  kind: 'meeting',
  reason: 'Offline scripted reconciliation',
  blocks: [
    MemoryBlock(
      id: 'account',
      heading: 'Account',
      body: 'Reconciled meeting account.',
      evidence: refs.toList(),
    ),
  ],
);

void main() {
  test('synthesis orders 30-second WAVs on the capture clock', () async {
    final store = MemoryStore.inMemory();
    addTearDown(store.close);
    await seed(store);
    for (final (tag, start) in [('b', 0), ('c', 30000), ('a', 60000)]) {
      await store.ingest(
        SourceInput(
          eventId: 'rollover-$tag',
          sourceId: 'asr/session/mic/initial/batch/mono/$tag-1-0',
          revision: 1,
          meetingId: 'm',
          kind: SourceKind.transcript,
          finalized: true,
          content: 'Capture at $start',
          recordedAt: epoch,
          ingestedAt: epoch,
          startMs: start,
          endMs: start + 250,
        ),
      );
    }
    final lease = (await store.claimJob(
      synthesisMeetingId: 'm',
      longSynthesis: true,
    ))!;
    final manifest = await store.meetingManifest(lease);
    expect(manifest.sources.map((row) => row.input.startMs).whereType<int>(), [
      0,
      30000,
      60000,
    ]);
  });

  test(
    'capture manifests order windows and segments numerically within each track',
    () async {
      final store = MemoryStore.inMemory();
      addTearDown(store.close);
      await seed(store);
      const prefix = 'asr/session/mic/initial';
      const expected = [
        'a',
        '$prefix/part-2/90/2',
        '$prefix/part-2/90/10',
        '$prefix/part-2/100/0',
        '$prefix/part-10/1000/0',
        'asr/session/playback/initial/part-1/0/0',
      ];
      for (final id in expected.skip(1).toList().reversed) {
        await store.ingest(input(id));
      }
      final lease = (await store.claimJob(
        synthesisMeetingId: 'm',
        longSynthesis: true,
      ))!;
      final manifest = await store.meetingManifest(lease);
      expect(manifest.sources.map((s) => s.input.sourceId), expected);
    },
  );

  test(
    'a reconciled checkpoint publishes after lease expiry without a request',
    () async {
      final dir = await Directory.systemTemp.createTemp(
        'synthesis-reconcile-resume-',
      );
      final file = File('${dir.path}/memory.sqlite');
      var now = epoch;
      var store = MemoryStore.open(file, clock: () => now);
      addTearDown(() async {
        await store.close();
        await dir.delete(recursive: true);
      });
      await seed(store);
      final lease = (await store.claimJob(
        synthesisMeetingId: 'm',
        longSynthesis: true,
      ))!;
      final manifest = await store.meetingManifest(lease);
      final plan = SynthesisWindowPlan(manifest);
      await store.prepareSynthesisProgress(lease, manifest, plan, 'script-v1');
      await store.admitSynthesisStage(lease, manifest, maxAttempts: 3);
      final span = plan.windows.single.spans.first;
      await store.saveSynthesisStage(
        lease,
        manifest,
        plan,
        notes: [note(span)],
        checkCancellation: () {},
      );
      await store.admitSynthesisStage(lease, manifest, maxAttempts: 3);
      await store.saveSynthesisStage(
        lease,
        manifest,
        plan,
        proposal: proposal('m', [span.reference]),
        checkCancellation: () {},
      );
      expect(await store.readPage(account), isNull);
      await store.close();
      now = lease.expiresAt.add(const Duration(seconds: 1));
      store = MemoryStore.open(file, clock: () => now);
      var dispatches = 0;
      final resumed = await worker(store).runOne(
        meetingId: 'm',
        longSynthesis: LongSynthesis(
          executorId: 'script-v1',
          maxRequests: 1,
          executeWindow: (_) async {
            dispatches++;
            return [];
          },
          reconcile: (_, _) async {
            dispatches++;
            return proposal('m', [span.reference]);
          },
        ),
      );
      expect(resumed.status, 'committed');
      expect(resumed.jobId, lease.id);
      expect(dispatches, 0);
      expect((await store.readPage(account))!.revision, 1);
    },
  );

  test('bounded stages hold the meeting and charge failed attempts', () async {
    final store = MemoryStore.inMemory();
    addTearDown(store.close);
    await seed(store);
    await store.ingest(input('b'));
    final runner = worker(store, maxAttempts: 2);
    var windowCalls = 0;
    var reconciliationCalls = 0;
    LongSynthesis mode(String id) => LongSynthesis(
      executorId: id,
      maxRequests: 1,
      executeWindow: (window) async {
        windowCalls++;
        final other = await store.claimJob(
          supportedKinds: {'synthesize_source'},
          synthesisMeetingId: 'm',
        );
        expect(other, isNull);
        return [note(window.spans.first)];
      },
      reconcile: (meeting, evidence) async {
        reconciliationCalls++;
        // This source-wide citation was never reopened.
        return proposal(meeting, [
          SourceRef(sourceId: evidence.first.span.source.sourceId, revision: 1),
        ]);
      },
    );
    Future<SynthesisOutcome> step([String id = 'script-v1']) =>
        runner.runOne(meetingId: 'm', longSynthesis: mode(id));

    expect((await step()).status, 'in_progress');
    expect((await runner.runOne(meetingId: 'm')).status, 'idle');
    expect((await step('different-executor')).reason, 'executor_mismatch');
    expect(reconciliationCalls, 0);
    expect((await step()).status, 'deferred');
    expect((await step()).status, 'blocked');
    expect((await step()).status, 'idle');
    expect(windowCalls, 1);
    expect(reconciliationCalls, 2);
    expect(await store.readPage(account), isNull);
  });

  test('an oversized UTF-8 note rejects its entire window', () async {
    final store = MemoryStore.inMemory();
    addTearDown(store.close);
    await seed(store);
    await store.ingest(input('b', text: 'Tentative until sign-off.'));
    final runner = worker(store, maxAttempts: 2);
    final atLimit = 'é' * 210;
    expect(utf8.encode(atLimit), hasLength(420));
    var calls = 0;
    final mode = LongSynthesis(
      executorId: 'script-v1',
      maxRequests: 2,
      executeWindow: (window) async {
        calls++;
        return [
          note(window.spans.first),
          SynthesisTimelineNote(window.spans.last.number, '${atLimit}x'),
        ];
      },
      reconcile: (_, _) async =>
          fail('Reconciliation requires the full window'),
    );
    Future<SynthesisOutcome> step() =>
        runner.runOne(meetingId: 'm', longSynthesis: mode);

    final first = await step();
    expect(first.status, 'deferred');
    expect(first.reason, 'window_note_too_large');
    expect(calls, 1);
    final job = (await store.recentMeetingSynthesis(
      'm',
    )).singleWhere((job) => job.id == first.jobId);
    expect(job.completedWindows, 0);
    expect(job.receipt, isNull);
    expect((await step()).status, 'blocked');
    expect((await step()).status, 'idle');
    expect(calls, 2);
    expect(await store.readPage(account), isNull);
  });

  for (final mutation in ['correction', 'deletion', 'policy']) {
    test(
      '$mutation fences result and discards completed checkpoints',
      () async {
        final store = MemoryStore.inMemory();
        addTearDown(store.close);
        await seed(store);
        await store.ingest(input('b', text: 'An original awaiting review.'));
        final runner = worker(store);
        var changed = false;
        final mode = LongSynthesis(
          executorId: 'script-v1',
          maxRequests: 1,
          executeWindow: (window) async => [note(window.spans.last)],
          reconcile: (meeting, evidence) async {
            expect(evidence.single.span.source.sourceId, 'b');
            expect(evidence.single.span.source.revision, 1);
            switch (mutation) {
              case 'correction':
                await store.ingest(
                  input('b', revision: 2, text: 'Corrected wording.'),
                );
              case 'deletion':
                await store.deleteSource('b', operationId: 'delete-b');
              case 'policy':
                final previous = await store.policyVersion;
                await store.setPolicyVersion(previous, previous + 1);
            }
            changed = true;
            return proposal(meeting, [evidence.single.span.reference]);
          },
        );
        expect(
          (await runner.runOne(meetingId: 'm', longSynthesis: mode)).status,
          'in_progress',
        );
        expect(
          (await store.recentMeetingSynthesis(
            'm',
          )).any((j) => j.completedWindows == 1),
          isTrue,
        );
        final result = await runner.runOne(meetingId: 'm', longSynthesis: mode);
        expect(changed, isTrue);
        expect(result.status, anyOf('deferred', 'fenced'));
        expect(await store.readPage(account), isNull);
        expect(
          (await store.recentMeetingSynthesis(
            'm',
          )).every((j) => j.completedWindows == null),
          isTrue,
        );
        final restarted = LongSynthesis(
          executorId: 'script-v2',
          maxRequests: 1,
          executeWindow: (window) async {
            final revisions = {
              for (final s in window.spans)
                s.source.sourceId: s.source.revision,
            };
            expect(revisions['b'], switch (mutation) {
              'correction' => 2,
              'deletion' => null,
              _ => 1,
            });
            return [note(window.spans.first)];
          },
          reconcile: (_, _) async => fail('A stale checkpoint was reused'),
        );
        expect(
          (await runner.runOne(
            meetingId: 'm',
            longSynthesis: restarted,
          )).status,
          'in_progress',
        );
      },
    );
  }

  final harborPath = Platform.environment['AGP_HARBORPULSE_SOURCES'];
  final attachment = Platform.environment['AGP_HARBORPULSE_TRANSCRIPT'];
  test(
    'the complete HarborPulse attachment fits as one imported original',
    () async {
      final store = MemoryStore.inMemory();
      addTearDown(store.close);
      final text = await File(attachment!).readAsString();
      expect(utf8.encode(text).length, greaterThan(100000));
      await seed(store);
      await store.ingest(input('a', revision: 2, text: text));
      final spans = <int, SynthesisSpan>{};
      var windows = 0;
      final result = await worker(store).runOne(
        meetingId: 'm',
        longSynthesis: LongSynthesis(
          executorId: 'harborpulse-script-v1',
          maxRequests: SynthesisWindowPlan.maxWindows + 1,
          executeWindow: (window) async {
            windows++;
            spans.addEntries(window.spans.map((s) => MapEntry(s.number, s)));
            return [note(window.spans.first)];
          },
          reconcile: (meeting, evidence) async {
            expect(await store.readPage(account), isNull);
            expect(evidence, hasLength(windows));
            expect(spans.values.map((s) => s.text).join(), text);
            return proposal(meeting, evidence.map((e) => e.span.reference));
          },
        ),
      );
      expect(result.status, 'committed', reason: result.reason);
      expect(windows, inInclusiveRange(2, SynthesisWindowPlan.maxWindows));
      expect(
        (await store.recentMeetingSynthesis(
          'm',
        )).first.coverage.single.revision,
        2,
      );
    },
    skip: attachment == null
        ? 'Set AGP_HARBORPULSE_TRANSCRIPT to the original attachment'
        : false,
  );

  test(
    'original HarborPulse meetings with an interrupted demo and restart',
    () async {
      final sources = (jsonDecode(File(harborPath!).readAsStringSync()) as List)
          .cast<Map<String, dynamic>>();
      expect(sources, hasLength(15));
      final dir = await Directory.systemTemp.createTemp('hp-window-replay-');
      final database = File('${dir.path}/memory.sqlite');
      var store = MemoryStore.open(database);
      addTearDown(() async {
        await store.close();
        await dir.delete(recursive: true);
      });
      final replayed = <int>[];
      for (final source in sources) {
        final id = source['id'] as String;
        final original = source['text'] as String;
        final recorded = DateTime.parse(source['recorded_at'] as String);
        final pageId = SynthesisWorker.accountId(id);
        await store.ingestMeetingSource(
          Meeting(id: id, title: id, startedAt: recorded, timezone: 'UTC'),
          SourceInput(
            eventId: id,
            sourceId: id,
            revision: 1,
            kind: SourceKind.transcript,
            content: original,
            recordedAt: recorded,
            ingestedAt: epoch,
            finalized: true,
            meetingId: id,
          ),
        );

        final seen = <int, SynthesisSpan>{};
        final calls = <int>[];
        var reconciliations = 0;
        const finalAvailability =
            'Public service availability remains unapproved.';
        final demo = id == 'harborpulse-demo-and-next-steps';
        final admitted = Completer<void>();
        final interruptedProvider = Completer<List<SynthesisTimelineNote>>();
        var interrupt = false;
        final mode = LongSynthesis(
          executorId: 'harborpulse-script-v1',
          maxRequests: 1,
          executeWindow: (window) async {
            calls.add(window.number);
            if (interrupt) {
              admitted.complete();
              return interruptedProvider.future;
            }
            if (seen.isNotEmpty) {
              expect(window.spans.first.number, seen.keys.last);
            }
            for (final span in window.spans) {
              seen[span.number] = span;
              expect(span.text, original.substring(span.start, span.end));
            }
            final representative = window.spans.firstWhere(
              (span) => span.text.contains(finalAvailability),
              orElse: () => window.spans.first,
            );
            return [note(representative)];
          },
          reconcile: (meeting, evidence) async {
            reconciliations++;
            expect(
              evidence.map((e) => e.window),
              List.generate(evidence.length, (i) => i + 1),
            );
            expect(seen.values.map((s) => s.text).join(), original);
            if (demo) {
              expect(
                evidence.first.span.text,
                contains('invite-only Mill Creek site walk'),
              );
              expect(evidence.last.span.text, contains(finalAvailability));
            }
            return proposal(meeting, evidence.map((e) => e.span.reference));
          },
        );
        Future<SynthesisOutcome> step([SynthesisCancellation? cancel]) =>
            worker(
              store,
            ).runOne(meetingId: id, longSynthesis: mode, cancellation: cancel);

        final short = await SynthesisWorker(
          store,
          (_) async => fail('Oversized short route must not dispatch'),
          maxInputBytes: 1024,
        ).runOne(meetingId: id);
        expect(short.reason, 'oversized_scope');
        var result = await step();
        expect(result.status, 'in_progress');
        expect(result.jobId, short.jobId);
        expect(await store.readPage(pageId), isNull);
        if (demo) {
          interrupt = true;
          final cancellation = SynthesisCancellation();
          final attempt = step(cancellation);
          await admitted.future;
          cancellation.cancel();
          expect((await attempt).reason, 'cancelled');
          expect(await store.readPage(pageId), isNull);
          expect(
            (await store.recentMeetingSynthesis(id)).single.completedWindows,
            1,
          );
          interruptedProvider.completeError(
            StateError('Disconnected executor'),
          );
          await store.close();
          store = MemoryStore.open(database);
          interrupt = false;
        }

        for (var i = 0; i < SynthesisWindowPlan.maxWindows; i++) {
          result = await step();
          if (result.status != 'in_progress') break;
          expect(await store.readPage(pageId), isNull);
        }
        expect(result.status, 'committed', reason: '$id: ${result.reason}');
        expect(reconciliations, 1);
        final windows =
            (await store.inspectSynthesis(
                  result.jobId!,
                ))!['manifest']['windows']
                as List;
        final total = windows.length;
        replayed.add(total);
        expect(calls, [
          for (var i = 1; i <= total; i++) ...[i, if (demo && i == 2) i],
        ]);
        final page = (await store.readPage(pageId))!.page!;
        expect(page.blocks.single.evidence, hasLength(total));
        for (final ref in page.blocks.single.evidence) {
          expect(ref.sourceId, id);
          expect(ref.revision, 1);
          expect(ref.startUtf16, isNotNull);
          expect(ref.endUtf16, lessThanOrEqualTo(original.length));
        }
        final job = (await store.recentMeetingSynthesis(id)).single;
        expect(
          job.completedWindows,
          isNull,
        ); // The unpublished checkpoint was removed.
        expect(job.totalWindows, total);
        expect(job.coverage.single.revision, 1);
      }
      expect(replayed.every((count) => count >= 2), isTrue);
    },
    skip: harborPath == null
        ? 'Set AGP_HARBORPULSE_SOURCES to the original source projection'
        : false,
  );
}
