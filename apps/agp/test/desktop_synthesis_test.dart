import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/main.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const meetingId = 'launch';
const accountId = 'meeting-account:$meetingId';

http.Response _response(Object proposal) => http.Response(
  jsonEncode({
    'model': 'offline-model',
    'status': 'completed',
    'usage': {'input_tokens': 100, 'output_tokens': 40, 'total_tokens': 140},
    'output': [
      {
        'type': 'message',
        'status': 'completed',
        'role': 'assistant',
        'content': [
          {'type': 'output_text', 'text': jsonEncode(proposal)},
        ],
      },
    ],
  }),
  200,
);

Map<String, dynamic> _input(http.Request request) {
  final wire = jsonDecode(request.body) as Map<String, dynamic>;
  expect(wire['model'], 'offline-model');
  expect(wire['tools'], anyOf(null, isEmpty));
  expect(wire['max_output_tokens'], 2048);
  final user = (wire['input'] as List).last as Map;
  expect(user['role'], 'user');
  return jsonDecode(user['content'] as String) as Map<String, dynamic>;
}

Map<String, Object> _proposal(String body, List<int> sources) => {
  'blocks': [
    {'id': 'date', 'heading': 'Launch date', 'body': body, 'sources': sources},
  ],
};

void main() {
  late Directory directory;
  late DesktopController controller;
  late Meeting meeting;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('agp-desktop-synthesis-');
    controller = await DesktopController.open(directory);
    meeting = Meeting(
      id: meetingId,
      title: 'Launch planning',
      startedAt: DateTime.utc(2026, 10, 1),
      timezone: 'UTC',
    );
  });

  tearDown(() async {
    await controller.close();
    await directory.delete(recursive: true);
  });

  void configure() => controller.configure(
    SessionProvider(LiveProvider.openai, 'offline-model', 'OFFLINE-ONLY'),
  );

  Future<void> source(
    String id,
    String content, {
    int revision = 1,
    int minute = 0,
  }) async {
    await controller.memory.ingestMeetingSource(
      meeting,
      SourceInput(
        eventId: '$id-$revision',
        sourceId: id,
        revision: revision,
        kind: SourceKind.transcript,
        content: content,
        recordedAt: meeting.startedAt.add(Duration(minutes: minute)),
        ingestedAt: meeting.startedAt.add(Duration(minutes: minute)),
        finalized: true,
        meetingId: meetingId,
        reason: revision > 1 ? 'Corrected the transcript wording' : null,
      ),
    );
    await controller.refresh();
    await controller.selectMeeting(meeting);
  }

  test('selected meeting synthesis handles correction, supersession and restart', () async {
    // This unrelated job is first in queue. Consent applies to Launch only.
    await controller.seedSynthetic();
    await source('a', 'The initial proposal was Friday.');
    const revised = 'The initial proposal was Thursday.';
    const later = 'We agreed on Monday if supplier approval arrives.';
    const finalAccount =
        'Thursday was proposed. The team later agreed on Monday, conditional on supplier approval.';
    var requests = 0;
    final client = MockClient((request) async {
      final input = _input(request);
      final evidence = (input['sources'] as List).cast<Map<String, dynamic>>();
      final texts = evidence.map((source) => source['text']).toList();
      expect(texts.any((text) => '$text'.contains('SYNTHETIC')), false);
      switch (++requests) {
        case 1:
          expect(texts, ['The initial proposal was Friday.']);
          return _response(_proposal('Friday was proposed.', [1]));
        case 2:
          expect(texts, [revised]);
          expect(evidence.single['revision'], 2);
          expect(
            evidence.single['correction_reason'],
            'Corrected the transcript wording',
          );
          expect(input['previous_blocks'], isNull);
          expect(request.body, isNot(contains('Friday')));
          return _response(_proposal('Thursday was proposed.', [1]));
        case 3:
          expect(evidence.map((s) => s['source_id']), ['a', 'b', 'c']);
          expect(texts, [revised, later, 'The supplier has yet to respond.']);
          return _response(_proposal(finalAccount, [1, 2]));
        case 4:
          expect(
            input['previous_blocks'],
            _proposal(finalAccount, [1, 2])['blocks'],
          );
          // Changing citation order alone does not create a revision.
          return _response(_proposal(finalAccount, [2, 1]));
        default:
          throw StateError('Unexpected request');
      }
    });
    addTearDown(client.close);
    expect(
      () => controller.synthesizeMeeting(meetingId, client: client),
      throwsStateError,
    );
    configure();
    expect(requests, 0);
    final first = await controller.synthesizeMeeting(meetingId, client: client);
    expect(first.status, 'committed', reason: first.reason);
    expect(first.receipt!.changedRevisions, {accountId: 1});
    expect(
      (await controller.memory.recentMeetingSynthesis('synthetic-planning'))
          .single
          .attempts,
      0,
    );

    await source('a', revised, revision: 2);
    final stale = (await controller.memory.readPage(accountId))!;
    expect(stale.health, isNot(EvidenceHealth.supported));
    final correctedRevision = stale.revision + 1;
    final corrected = await controller.synthesizeMeeting(
      meetingId,
      client: client,
    );
    expect(corrected.status, 'committed', reason: corrected.reason);
    expect(corrected.receipt!.changedRevisions, {accountId: correctedRevision});
    final correction = (await controller.memory.readPage(accountId))!
        .page!
        .blocks
        .single;
    expect(correction.body, 'Thursday was proposed.');
    expect(correction.evidence.single.revision, 2);
    expect(
      (await controller.memory.readSource('a', revision: 1))!.input.content,
      contains('Friday'),
    );

    await source('b', later, minute: 10);
    await source('c', 'The supplier has yet to respond.', minute: 20);
    final supersession = await controller.synthesizeMeeting(
      meetingId,
      client: client,
    );
    expect(supersession.status, 'committed', reason: supersession.reason);
    final finalRevision = correctedRevision + 1;
    expect(supersession.receipt!.changedRevisions, {accountId: finalRevision});
    final seq = await controller.memory.sequence;
    final noChange = await controller.synthesizeMeeting(
      meetingId,
      client: client,
    );
    expect(noChange.status, 'committed', reason: noChange.reason);
    expect(noChange.receipt!.changedRevisions, isEmpty);
    expect(noChange.receipt!.jobIds, isEmpty);
    expect(await controller.memory.sequence, seq);

    await controller.close();
    controller = await DesktopController.open(directory);
    expect(controller.configuration, isNull);
    final page = (await controller.memory.readPage(accountId))!;
    expect(page.revision, finalRevision);
    expect(page.page!.blocks.single.body, finalAccount);
    expect(
      page.page!.blocks.single.evidence.map((s) => (s.sourceId, s.revision)),
      [('a', 2), ('b', 1)],
    );
    final jobs = await controller.memory.recentMeetingSynthesis(meetingId);
    expect(jobs.first.status, 'completed');
    expect(jobs.first.receipt!.operationId, noChange.receipt!.operationId);
    expect(jobs.first.coverage.map((r) => (r.sourceId, r.revision)), [
      ('a', 2),
      ('b', 1),
      ('c', 1),
    ]);
    expect(requests, 4);
    final journals = directory.listSync().whereType<File>().where(
      (file) => file.path.contains('synthesis-meeting-account-v1-'),
    );
    expect(journals.length, 4);
    for (final journal in journals) {
      final content = journal.readAsStringSync();
      expect(content, contains('usage_observed'));
      expect(content, isNot(contains('OFFLINE-ONLY')));
      expect(content, isNot(contains('was proposed')));
    }
  });

  test(
    'oversized full scope is blocked before generation and remains inspectable',
    () async {
      await source('long', 'Long source with no truncation. ' * 2000);
      configure();
      var requests = 0;
      final client = MockClient((_) async {
        requests++;
        throw StateError('Oversized evidence must stay local');
      });
      addTearDown(client.close);
      final result = await controller.synthesizeMeeting(
        meetingId,
        client: client,
      );
      expect(result.status, 'blocked');
      expect(result.reason, 'oversized_scope');
      expect(requests, 0);
      expect(await controller.memory.readPage(accountId), isNull);
      expect(
        (await controller.memory.readSource('long'))!.input.content.length,
        64000,
      );
      await controller.close();
      controller = await DesktopController.open(directory);
      final job = (await controller.memory.recentMeetingSynthesis(meetingId))
          .single;
      expect(job.status, 'blocked');
      expect(job.reason, 'oversized_scope');
      expect(job.receipt, isNull);
      expect(job.coverage, isEmpty);
    },
  );

  test('fabricated citation blocks publication', () async {
    await source('a', 'Monday was suggested.');
    configure();
    final client = MockClient(
      (_) async => _response(_proposal('Monday was approved.', [2])),
    );
    addTearDown(client.close);
    final result = await controller.synthesizeMeeting(
      meetingId,
      client: client,
    );
    expect(result.status, 'blocked');
    expect(result.reason, 'invalid_proposal');
    expect(await controller.memory.readPage(accountId), isNull);
  });

  test('cancelling an in-flight request fences late output', () async {
    await source('a', 'Monday was suggested.');
    configure();
    final entered = Completer<void>();
    final output = Completer<http.Response>();
    final client = MockClient((_) {
      entered.complete();
      return output.future;
    });
    addTearDown(client.close);
    final pending = controller.synthesizeMeeting(meetingId, client: client);
    await entered.future;
    controller.cancel();
    final result = await pending;
    expect(result.reason, 'cancelled');
    output.complete(_response(_proposal('Monday was suggested.', [1])));
    expect(await controller.memory.readPage(accountId), isNull);
    expect(
      (await controller.memory.recentMeetingSynthesis(meetingId)).single.status,
      'deferred',
    );
  });

  test(
    'windowed desktop action requests one stage and publishes reconciled spans',
    () async {
      final original = List.filled(
        190,
        'Review the calibration and keep approval conditional.',
      ).join('\n');
      await source('a', original);
      configure();
      final seen = <int>[];
      var requests = 0;
      final client = MockClient((request) async {
        requests++;
        final input = _input(request);
        final spans = (input['spans'] as List).cast<Map<String, dynamic>>();
        for (final span in spans) {
          expect(
            span['text'],
            original.substring(
              span['start_utf16'] as int,
              span['end_utf16'] as int,
            ),
          );
        }
        if (input['window'] != null) {
          final number = spans.first['number'] as int;
          seen.add(number);
          return _response({
            'notes': [
              {'span': number, 'summary': 'Approval is conditional.'},
            ],
          });
        }
        expect((input['timeline'] as List).length, seen.length);
        expect(spans.map((s) => s['number']), seen);
        return _response({
          'blocks': [
            {
              'id': 'approval',
              'heading': 'Calibration',
              'body': 'Approval requires calibration.',
              'spans': seen,
            },
          ],
        });
      });
      addTearDown(client.close);
      SynthesisOutcome? result;
      for (var i = 0; i <= SynthesisWindowPlan.maxWindows; i++) {
        result = await controller.synthesizeMeeting(
          meetingId,
          client: client,
          windowed: true,
        );
        expect(requests, i + 1);
        if (result.status != 'in_progress') break;
        expect(await controller.memory.readPage(accountId), isNull);
      }
      expect(result?.status, 'committed', reason: result?.reason);
      expect(seen.length, greaterThan(1));
      final evidence = (await controller.memory.readPage(accountId))!
          .page!
          .blocks
          .single
          .evidence;
      expect(evidence, hasLength(seen.length));
      expect(
        evidence.every((r) => r.revision == 1 && r.startUtf16 != null),
        isTrue,
      );
    },
  );

  Future<void> importSource(String id, {int revision = 1, String? text}) =>
      controller.importTranscript(
        meeting: meeting,
        sourceId: id,
        revision: revision,
        text: text ?? 'Recorded evidence from $id, revision $revision.',
        reason: revision > 1 ? 'Correction' : null,
      );

  test(
    'opt-in drains imported evidence once and wakes for corrections',
    () async {
      final frontiers = <List<(String, int)>>[];
      final client = MockClient((request) async {
        final sources = (_input(request)['sources'] as List)
            .cast<Map<String, dynamic>>();
        frontiers.add([
          for (final source in sources)
            (source['source_id'] as String, source['revision'] as int),
        ]);
        return _response(
          _proposal('Evidence reviewed ${frontiers.length}.', [1]),
        );
      });
      addTearDown(client.close);

      await importSource('a');
      configure();
      await importSource('b');
      await controller.waitForBackgroundSynthesis();
      expect(frontiers, isEmpty);
      expect(await controller.memory.readPage(accountId), isNull);

      controller.enableBackgroundSynthesis(client: client);
      await controller.waitForBackgroundSynthesis();
      expect(frontiers, [
        [('a', 1), ('b', 1)],
      ]);
      expect((await controller.memory.readPage(accountId))!.revision, 1);

      await importSource('a', revision: 2);
      await controller.waitForBackgroundSynthesis();
      expect(frontiers, [
        [('a', 1), ('b', 1)],
        [('a', 2), ('b', 1)],
      ]);
      final revision = (await controller.memory.readPage(accountId))!.revision;

      await controller.close();
      controller = await DesktopController.open(directory);
      expect(controller.configuration, isNull);
      expect(controller.backgroundSynthesisEnabled, isFalse);
      configure();
      await controller.waitForBackgroundSynthesis();
      expect(frontiers, hasLength(2));
      controller.enableBackgroundSynthesis(client: client);
      await controller.waitForBackgroundSynthesis();
      expect(frontiers, hasLength(2));
      expect((await controller.memory.readPage(accountId))!.revision, revision);
    },
  );

  final longTranscript = List.generate(
    840,
    (i) => 'Minute $i: calibrate first, then approve the rollout.',
  ).join('\n');

  http.Response windowResponse(Map<String, dynamic> input) {
    final spans = (input['spans'] as List).cast<Map<String, dynamic>>();
    if (input['window'] != null) {
      return _response({
        'notes': [
          {
            'span': spans.last['number'],
            'summary': 'Calibrate before approval.',
          },
        ],
      });
    }
    final timeline = (input['timeline'] as List).cast<Map<String, dynamic>>();
    expect(
      spans.map((span) => span['number']),
      timeline.map((note) => note['span']),
    );
    return _response({
      'blocks': [
        {
          'id': 'approval',
          'heading': 'Rollout approval',
          'body': 'Calibration must precede approval.',
          'spans': spans.map((span) => span['number']).toList(),
        },
      ],
    });
  }

  test(
    'one background opt-in drains the full window plan and reconciles',
    () async {
      await importSource('intro');
      await importSource('long', text: longTranscript);
      configure();
      final stages = <int>[];
      final client = MockClient((request) async {
        final input = _input(request);
        stages.add(input['window'] as int? ?? 0);
        expect(await controller.memory.readPage(accountId), isNull);
        return windowResponse(input);
      });
      addTearDown(client.close);

      await controller.waitForBackgroundSynthesis();
      expect(stages, isEmpty);
      controller.enableBackgroundSynthesis(client: client);
      await controller.waitForBackgroundSynthesis();
      final jobs = await controller.memory.recentMeetingSynthesis(meetingId);
      final job = jobs.singleWhere((job) => job.status == 'completed');
      final total = job.totalWindows!;
      expect(total, inInclusiveRange(2, SynthesisWindowPlan.maxWindows));
      expect(stages, [for (var n = 1; n <= total; n++) n, 0]);
      expect(job.coverage.map((ref) => (ref.sourceId, ref.revision)), [
        ('intro', 1),
        ('long', 1),
      ]);
      expect(jobs.where((job) => job.status == 'cancelled'), hasLength(1));

      final saved = await controller.memory.inspectSynthesis(job.id);
      final coverage = (saved!['manifest'] as Map)['windows'] as List;
      final longSpans = <int, (int, int)>{
        for (final window in coverage.cast<List<dynamic>>())
          for (final span in window.cast<List<dynamic>>())
            if (span[1] == 2) span[0] as int: (span[2] as int, span[3] as int),
      };
      var end = 0;
      for (final (start, stop) in longSpans.values) {
        expect(start, end);
        end = stop;
      }
      expect(end, longTranscript.length);
      final page = (await controller.memory.readPage(accountId))!;
      for (final ref in page.page!.blocks.single.evidence) {
        expect(ref.revision, 1);
        expect(ref.startUtf16, isNotNull);
        expect(await controller.memory.readCitedPassage(ref), isNotNull);
      }
      controller.pauseBackgroundSynthesis();
      controller.enableBackgroundSynthesis(client: client);
      await controller.waitForBackgroundSynthesis();
      expect(stages, hasLength(total + 1));
    },
  );

  test(
    'a clean manual checkpoint resumes only with consent and its executor',
    () async {
      await importSource('intro');
      await importSource('long', text: longTranscript);
      configure();
      final stages = <int>[];
      final client = MockClient((request) async {
        final input = _input(request);
        stages.add(input['window'] as int? ?? 0);
        return windowResponse(input);
      });
      addTearDown(client.close);
      final manual = await controller.synthesizeMeeting(
        meetingId,
        client: client,
        windowed: true,
      );
      expect(manual.status, 'in_progress');
      expect(stages, [1]);

      controller.configure(
        SessionProvider(LiveProvider.openai, 'different-model', 'OFFLINE-ONLY'),
      );
      controller.enableBackgroundSynthesis(client: client);
      await controller.waitForBackgroundSynthesis();
      expect(stages, [1]);
      final job = (await controller.memory.recentMeetingSynthesis(meetingId))
          .singleWhere((job) => job.id == manual.jobId);
      expect(job.reason, 'executor_mismatch');
      expect(job.completedWindows, 1);

      configure();
      expect(controller.backgroundSynthesisEnabled, isFalse);
      await controller.waitForBackgroundSynthesis();
      expect(stages, [1]);
      void pauseAfterNextCheckpoint() {
        if (!controller.backgroundSynthesisRunning &&
            controller.backgroundSynthesisEnabled &&
            stages.length == 2) {
          controller.pauseBackgroundSynthesis();
        }
      }

      controller.addListener(pauseAfterNextCheckpoint);
      controller.enableBackgroundSynthesis(client: client);
      await controller.waitForBackgroundSynthesis();
      controller.removeListener(pauseAfterNextCheckpoint);
      expect(stages, [1, 2]);
      expect(controller.backgroundSynthesisEnabled, isFalse);
      expect(await controller.memory.readPage(accountId), isNull);

      controller.enableBackgroundSynthesis(client: client);
      await controller.waitForBackgroundSynthesis();
      expect(stages, [for (var n = 1; n <= job.totalWindows!; n++) n, 0]);
      final completed = (await controller.memory.recentMeetingSynthesis(
        meetingId,
      )).singleWhere((job) => job.status == 'completed');
      expect(completed.id, manual.jobId);
    },
  );

  for (final interruptedStage in [2, 0]) {
    test(
      'unknown delivery at ${interruptedStage == 0 ? 'reconciliation' : 'a window'} '
      'requires a manual retry after reopen',
      () async {
        await importSource('long', text: longTranscript);
        configure();
        final entered = Completer<Map<String, dynamic>>();
        final lateResponse = Completer<http.Response>();
        final stages = <int>[];
        var interrupt = true;
        final client = MockClient((request) async {
          final input = _input(request);
          final stage = input['window'] as int? ?? 0;
          stages.add(stage);
          if (interrupt && stage == interruptedStage) {
            entered.complete(input);
            return lateResponse.future;
          }
          return windowResponse(input);
        });
        addTearDown(client.close);
        controller.enableBackgroundSynthesis(client: client);
        final input = await entered.future.timeout(const Duration(seconds: 10));
        final closing = controller.close();
        lateResponse.complete(windowResponse(input));
        await closing;

        controller = await DesktopController.open(directory);
        await controller.selectMeeting(meeting);
        expect(await controller.memory.readPage(accountId), isNull);
        final stopped = (await controller.memory.recentMeetingSynthesis(
          meetingId,
        )).single;
        expect(stopped.hasUncheckpointedAttempt, isTrue);
        expect(
          stopped.completedWindows,
          interruptedStage == 0 ? stopped.totalWindows : 1,
        );
        final requestCount = stages.length;
        interrupt = false;
        configure();
        controller.enableBackgroundSynthesis(client: client);
        await controller.waitForBackgroundSynthesis();
        expect(stages, hasLength(requestCount));

        final attempt = await controller.synthesizeMeeting(
          meetingId,
          client: client,
          windowed: true,
        );
        expect(stages[requestCount], interruptedStage);
        expect(
          attempt.status,
          interruptedStage == 0 ? 'committed' : 'in_progress',
        );
        await controller.waitForBackgroundSynthesis();
        expect(stages, [
          for (var n = 1; n <= stopped.totalWindows!; n++) ...[
            n,
            if (n == interruptedStage) n,
          ],
          0,
          if (interruptedStage == 0) 0,
        ]);
        expect(await controller.memory.readPage(accountId), isNotNull);
      },
    );
  }

  test('window admissions survive a temporary change to the exact manifest', () async {
    await importSource('intro');
    await importSource('long', text: longTranscript);
    configure();
    final stages = <int>[];
    final entered = Completer<void>();
    final lateResponse = Completer<http.Response>();
    var interrupt = true;
    final client = MockClient((request) async {
      final input = _input(request);
      final stage = input['window'] as int? ?? 0;
      stages.add(stage);
      if (interrupt && stage == 2) {
        entered.complete();
        return lateResponse.future;
      }
      return windowResponse(input);
    });
    addTearDown(client.close);

    // The manual claim leaves the newest sibling trigger available.
    final first = await controller.synthesizeMeeting(
      meetingId,
      client: client,
      windowed: true,
    );
    expect(first.status, 'in_progress');
    controller.enableBackgroundSynthesis(client: client);
    await entered.future.timeout(const Duration(seconds: 10));
    controller.pauseBackgroundSynthesis();
    lateResponse.complete(http.Response('Late response', 503));
    await controller.waitForBackgroundSynthesis();
    expect(stages, [1, 2]);

    await importSource('temporary');
    await controller.memory.excludeSource(
      'temporary',
      operationId: 'exclude-temporary',
    );
    interrupt = false;
    controller.enableBackgroundSynthesis(client: client);
    await controller.waitForBackgroundSynthesis();
    expect(stages, [1, 2]);
    final jobs = await controller.memory.recentMeetingSynthesis(meetingId);
    expect(
      jobs.singleWhere((job) => job.sourceId == 'long').reason,
      'background_stage_already_attempted',
    );

    // A manual replay can rebuild the lost first checkpoint. The next stage
    // remains fenced by its own admission even though its attempt count reset.
    final replay = await controller.synthesizeMeeting(
      meetingId,
      client: client,
      windowed: true,
    );
    expect(replay.status, 'in_progress');
    await controller.waitForBackgroundSynthesis();
    expect(stages, [1, 2, 1]);
    expect(
      (await controller.memory.recentMeetingSynthesis(meetingId))
          .singleWhere((job) => job.id == replay.jobId)
          .reason,
      'background_stage_already_attempted',
    );
    expect(await controller.memory.readPage(accountId), isNull);
  });

  test(
    'dense reconciliation keeps every selected original within the wire budget',
    () async {
      await importSource('long', text: longTranscript);
      configure();
      final stages = <int>[];
      final selected = <int, String>{};
      var reconciliationBytes = 0;
      final client = MockClient((request) async {
        final input = _input(request);
        final stage = input['window'] as int? ?? 0;
        stages.add(stage);
        final spans = (input['spans'] as List<dynamic>)
            .cast<Map<String, dynamic>>();
        if (stage == 0) {
          reconciliationBytes = request.bodyBytes.length;
          expect(input['timeline'], isNull);
          expect({
            for (final span in spans)
              span['number'] as int: span['text'] as String,
          }, selected);
          return _response({
            'blocks': [
              {
                'id': 'approval',
                'heading': 'Rollout approval',
                'body': 'Calibration must precede approval.',
                'spans': spans.map((span) => span['number']).toList(),
              },
            ],
          });
        }
        final choices = spans.take(SynthesisTimelineNote.maxNotes);
        for (final span in choices) {
          selected[span['number'] as int] = span['text'] as String;
        }
        return _response({
          'notes': [
            for (final span in choices)
              {
                'span': span['number'],
                'summary': '"' * SynthesisTimelineNote.maxSummaryBytes,
              },
          ],
        });
      });
      addTearDown(client.close);
      controller.enableBackgroundSynthesis(client: client);
      await controller.waitForBackgroundSynthesis();
      final job = (await controller.memory.recentMeetingSynthesis(meetingId))
          .single;
      expect(job.status, 'completed', reason: job.reason);
      expect(stages, [for (var n = 1; n <= job.totalWindows!; n++) n, 0]);
      expect(selected.length, greaterThan(job.totalWindows! * 2));
      final page = (await controller.memory.readPage(accountId))!.page!;
      final citations = page.blocks.single.evidence;
      expect(citations, hasLength(selected.length));
      for (final (index, ref) in citations.indexed) {
        final opened = (await controller.memory.readCitedPassage(ref))!;
        expect(opened.text, selected.values.elementAt(index));
      }
      stdout.writeln(
        'Dense reconciliation: ${selected.length} exact originals, '
        '${stages.length} scripted requests, $reconciliationBytes wire bytes',
      );
    },
  );

  test('evidence larger than the window plan stays visibly blocked', () async {
    final oversized = longTranscript * 3;
    await importSource('a', text: oversized);
    await importSource('b', text: oversized);
    configure();
    var requests = 0;
    final client = MockClient((_) async {
      requests++;
      return http.Response('Unexpected synthesis request', 500);
    });
    addTearDown(client.close);
    controller.enableBackgroundSynthesis(client: client);
    await controller.waitForBackgroundSynthesis();
    expect(requests, 0);
    final jobs = await controller.memory.recentMeetingSynthesis(meetingId);
    expect(jobs.first.status, 'blocked');
    expect(jobs.first.reason, 'long_scope_limit');
    expect(jobs.first.coverage, isEmpty);
    expect(await controller.memory.readPage(accountId), isNull);
    expect((await controller.memory.readSource('a'))!.input.content, oversized);
  });

  test(
    'an interrupted background request is not sent again after reopen',
    () async {
      await importSource('a');
      await importSource('b');
      configure();
      final admitted = Completer<void>();
      final result = Completer<http.Response>();
      var requests = 0;
      final interrupted = MockClient((request) {
        requests++;
        if (!admitted.isCompleted) admitted.complete();
        return result.future;
      });
      addTearDown(interrupted.close);

      controller.enableBackgroundSynthesis(client: interrupted);
      await admitted.future.timeout(const Duration(seconds: 10));
      final closing = controller.close();
      result.complete(_response(_proposal('Late result', [1])));
      await closing;
      controller = await DesktopController.open(directory);
      expect(await controller.memory.readPage(accountId), isNull);

      final healthy = MockClient((request) async {
        requests++;
        return _response(_proposal('New evidence reviewed.', [1]));
      });
      addTearDown(healthy.close);
      configure();
      controller.enableBackgroundSynthesis(client: healthy);
      await controller.waitForBackgroundSynthesis();
      expect(requests, 1);
      expect(await controller.memory.readPage(accountId), isNull);

      await importSource('a', revision: 2);
      await controller.waitForBackgroundSynthesis();
      expect(requests, 2);
      expect(await controller.memory.readPage(accountId), isNotNull);
    },
  );

  test(
    'changing provider and pausing require new background consent',
    () async {
      var requests = 0;
      final client = MockClient((request) async {
        requests++;
        return _response(_proposal('Evidence reviewed.', [1]));
      });
      addTearDown(client.close);
      configure();
      controller.enableBackgroundSynthesis(client: client);
      controller.pauseBackgroundSynthesis();
      await importSource('a');
      await controller.waitForBackgroundSynthesis();
      expect(requests, 0);

      controller.enableBackgroundSynthesis(client: client);
      controller.configure(
        SessionProvider(LiveProvider.gemini, 'different-model', 'OFFLINE-ONLY'),
      );
      await controller.waitForBackgroundSynthesis();
      expect(controller.backgroundSynthesisEnabled, isFalse);
      expect(requests, 0);
      configure();
      final manual = await controller.synthesizeMeeting(
        meetingId,
        client: client,
      );
      expect(manual.status, 'committed');
      expect(requests, 1);

      controller.enableBackgroundSynthesis(client: client);
      await controller.waitForBackgroundSynthesis();
      expect(requests, 1);
      controller.configure(null);
      expect(controller.backgroundSynthesisEnabled, isFalse);
    },
  );

  test(
    'failed background dispatch pauses and manual synthesis can retry',
    () async {
      await importSource('a');
      await importSource('b');
      configure();
      var requests = 0;
      final client = MockClient((request) async {
        requests++;
        if (requests == 1) return http.Response('unavailable', 503);
        return _response(_proposal('Recovered on explicit request.', [1]));
      });
      addTearDown(client.close);
      controller.enableBackgroundSynthesis(client: client);
      await controller.waitForBackgroundSynthesis();
      expect(requests, 1);
      expect(controller.backgroundSynthesisEnabled, isFalse);
      expect(controller.backgroundSynthesisError, contains('request failed'));
      expect(await controller.memory.readPage(accountId), isNull);

      controller.enableBackgroundSynthesis(client: client);
      await controller.waitForBackgroundSynthesis();
      expect(requests, 1);
      final manual = await controller.synthesizeMeeting(
        meetingId,
        client: client,
      );
      expect(manual.status, 'committed');
      expect(requests, 2);
    },
  );

  test('a stale lease delays fresh evidence until its lease expires', () async {
    await importSource('a');
    final staleLease = await controller.memory.claimJob(
      supportedKinds: {'synthesize_source'},
      leaseDuration: const Duration(seconds: 2),
    );
    expect(staleLease, isNotNull);
    await importSource('b');
    configure();

    final dispatched = Completer<void>();
    var requests = 0;
    final client = MockClient((request) async {
      requests++;
      final evidence = (_input(request)['sources'] as List)
          .cast<Map<String, dynamic>>();
      expect(evidence.map((source) => source['source_id']), ['a', 'b']);
      if (!dispatched.isCompleted) dispatched.complete();
      return _response(_proposal('Both sources reviewed.', [1, 2]));
    });
    addTearDown(client.close);
    controller.enableBackgroundSynthesis(client: client);
    await dispatched.future.timeout(const Duration(seconds: 10));
    await controller.waitForBackgroundSynthesis();
    expect(requests, 1);
    expect((await controller.memory.readPage(accountId))!.revision, 1);
  });

  testWidgets('background consent names provider, scope and possible charges', (
    tester,
  ) async {
    await tester.pumpWidget(AgpApp(controller: controller));
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Privacy & data'));
    await tester.pumpAndSettle();
    expect(find.text('Background synthesis'), findsOneWidget);
    final details = find.text('What background synthesis sends');
    await tester.ensureVisible(details);
    await tester.tap(details);
    await tester.pumpAndSettle();
    final enable = find.widgetWithText(FilledButton, 'Turn on');
    expect(tester.widget<FilledButton>(enable).onPressed, isNull);

    configure();
    await tester.pump();
    expect(
      find.textContaining('OpenAI · direct / offline-model'),
      findsWidgets,
    );
    expect(find.textContaining('queued and future'), findsOneWidget);
    expect(find.textContaining('may incur charges'), findsOneWidget);
    expect(
      find.textContaining('12 window requests plus one reconciliation'),
      findsOneWidget,
    );
    expect(find.textContaining('no session spending cap'), findsOneWidget);
    expect(tester.widget<FilledButton>(enable).onPressed, isNotNull);
    await tester.ensureVisible(enable);
    await tester.runAsync(() async {
      await tester.tap(enable);
      await controller.waitForBackgroundSynthesis();
    });
    await tester.pumpAndSettle();
    expect(controller.backgroundSynthesisEnabled, isTrue);

    await tester.tap(find.text('Turn off'));
    await tester.pumpAndSettle();
    expect(controller.backgroundSynthesisEnabled, isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('meeting account opens offline and gates synthesis on consent', (
    tester,
  ) async {
    await tester.runAsync(() => source('a', 'Monday was suggested.'));
    await tester.pumpWidget(AgpApp(controller: controller));
    await tester.tap(find.text('Meetings'));
    await tester.pumpAndSettle();
    Future<void> openDialog() async {
      final summary = find.text('Summary');
      await tester.ensureVisible(summary);
      expect(summary.hitTestable(), findsOneWidget);
      await tester.tap(summary);
      await tester.runAsync(() async {
        await tester.pump();
        final builder = tester
            .widget<FutureBuilder<(PageSnapshot?, List<MeetingSynthesisJob>)>>(
              find.byWidgetPredicate(
                (w) =>
                    w
                        is FutureBuilder<
                          (PageSnapshot?, List<MeetingSynthesisJob>)
                        >,
              ),
            );
        await builder.future;
      });
      await tester.pumpAndSettle();
      expect(find.text('Recent synthesis jobs'), findsNothing);
      expect(find.text('Add next part'), findsNothing);
      final details = find.text('Details');
      await tester.ensureVisible(details);
      await tester.tap(details);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Recent synthesis jobs'), findsOneWidget);
    }

    await openDialog();
    expect(find.text('Connect a provider to build a summary.'), findsOneWidget);
    final button = find.widgetWithText(FilledButton, 'Build summary');
    final windowButton = find.widgetWithText(TextButton, 'Add next part');
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    expect(tester.widget<TextButton>(windowButton).onPressed, isNull);
    final transcript = find.text('Transcript');
    await tester.ensureVisible(transcript);
    expect(transcript.hitTestable(), findsOneWidget);
    await tester.tap(transcript);
    await tester.pumpAndSettle();
    configure();
    await tester.pumpAndSettle();
    await openDialog();
    expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
    expect(tester.widget<TextButton>(windowButton).onPressed, isNotNull);
    for (final scope in [
      'eligible sources and existing account',
      'transcript window or selected original spans',
    ]) {
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is Tooltip &&
              (w.message ?? '').contains(scope) &&
              (w.message ?? '').contains('can incur charges'),
        ),
        findsOneWidget,
      );
    }
    await tester.ensureVisible(transcript);
    expect(transcript.hitTestable(), findsOneWidget);
    await tester.tap(transcript);
    await tester.pumpAndSettle();
    expect(
      directory.listSync().where((file) => file.path.endsWith('.jsonl')),
      isEmpty,
    );
    await tester.pumpWidget(const SizedBox());
  });
}
