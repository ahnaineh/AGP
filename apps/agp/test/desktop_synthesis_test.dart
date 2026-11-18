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

  testWidgets('meeting account opens offline and gates synthesis on consent', (
    tester,
  ) async {
    await tester.runAsync(() => source('a', 'Monday was suggested.'));
    await tester.pumpWidget(AgpApp(controller: controller));
    Future<void> openDialog() async {
      await tester.tap(find.text('Meeting account'));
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
      expect(find.text('Recent synthesis jobs'), findsOneWidget);
    }

    await openDialog();
    expect(
      find.text('Connect a provider to synthesize this meeting.'),
      findsOneWidget,
    );
    final button = find.widgetWithText(FilledButton, 'Synthesize once');
    final windowButton = find.widgetWithText(
      FilledButton,
      'Run next window step',
    );
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    expect(tester.widget<FilledButton>(windowButton).onPressed, isNull);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    configure();
    await tester.pumpAndSettle();
    await openDialog();
    expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
    expect(tester.widget<FilledButton>(windowButton).onPressed, isNotNull);
    expect(find.textContaining('can incur charges'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(
      directory.listSync().where((file) => file.path.endsWith('.jsonl')),
      isEmpty,
    );
    await tester.pumpWidget(const SizedBox());
  });
}
