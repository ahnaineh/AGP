import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_evidence.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'probe.dart';

class OfflineTransport {
  final events = <Json>[];
  late final client = MockClient((request) async {
    expect(request.method, 'POST');
    expect(request.url, Uri.parse('https://api.openai.com/v1/responses'));
    expect(request.followRedirects, false);
    final body = decode(request.body);
    expect(body['store'], false);
    final reply = intercept(body);
    events.add({
      'role': reply.role,
      'request_bytes': request.bodyBytes.length,
      'request': body,
      'output': reply.response,
    });
    return http.Response(
      jsonEncode({
        'model': body['model'],
        'status': 'completed',
        'output': [reply.response],
      }),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  });

  List<Json> drain() {
    final captured = List<Json>.of(events);
    events.clear();
    return captured;
  }
}

Future<List<Json>> _accounts(DesktopController controller) async => [
  for (final meeting in controller.meetings)
    await _account(controller, meeting.id),
];

Future<Json> _account(DesktopController controller, String id) async {
  final page = await controller.memory.readPage(SynthesisWorker.accountId(id));
  final jobs = await controller.memory.recentMeetingSynthesis(id);
  return {
    'source_id': id,
    'health': page?.health.name,
    'page_revision': page?.revision,
    'page': page?.page?.toJson(),
    'jobs': [
      for (final job in jobs) {'status': job.status, 'reason': job.reason},
    ],
  };
}

Future<Json> _exercise(
  Directory stage,
  Json plan,
  String arm,
  String wording,
) async {
  final profile = stage.createTempSync('profile-');
  final transport = OfflineTransport();
  var controller = await DesktopController.open(profile);
  try {
    controller.configure(
      SessionProvider(
        LiveProvider.openai,
        'gpt-4.1-mini-2025-04-14',
        'synthetic-offline-key',
      ),
    );
    expect(controller.backgroundSynthesisEnabled, false);
    final records = objects(plan['meetings']).toList();
    final frontier = <String, int>{};
    final turns = <Json>[];
    var imported = 0;
    for (final entry in objects(plan['cases'])) {
      final through = entry['through'] as int;
      final imports = <Json>[];
      for (final record in records.sublist(imported, through)) {
        final id = record['id'] as String;
        final revision = record['revision'] as int;
        final meeting = Meeting(
          id: id,
          title: record['title'] as String,
          startedAt: DateTime.utc(2031, 3, record['day'] as int),
          timezone: 'UTC',
        );
        final original = File(
          '${stage.path}/inputs/transcripts/${record['file']}',
        ).readAsStringSync();
        final timer = Stopwatch()..start();
        await controller.importTranscript(
          meeting: meeting,
          sourceId: id,
          revision: revision,
          text: original,
          reason: revision == 1
              ? 'Synthetic fixture import'
              : 'Recorder corrected the transcript',
        );
        final importUs = timer.elapsedMicroseconds;
        frontier[id] = revision;
        final stored = await controller.memory.readSource(id);
        expect(stored?.input.content, original);
        expect(stored?.input.revision, revision);
        final event = <String, dynamic>{
          'source_id': id,
          'revision': revision,
          'import_us': importUs,
        };
        if (arm != 'absent' && (revision == 1 || arm == 'refreshed')) {
          timer
            ..reset()
            ..start();
          final steps = <Json>[];
          var outcome = await controller.synthesizeMeeting(
            id,
            client: transport.client,
          );
          steps.add({'status': outcome.status, 'reason': outcome.reason});
          if (outcome.reason == 'oversized_scope') {
            for (var step = 0; step < 32; step++) {
              outcome = await controller.synthesizeMeeting(
                id,
                client: transport.client,
                windowed: true,
              );
              steps.add({'status': outcome.status, 'reason': outcome.reason});
              if (outcome.status != 'in_progress') break;
            }
          }
          expect(outcome.status, 'committed', reason: '$id r$revision $steps');
          event.addAll({
            'synthesis_us': timer.elapsedMicroseconds,
            'synthesis_status': outcome.status,
            'synthesis_steps': steps,
            'synthesis_reason': outcome.reason,
            'synthesis_requests': transport.drain(),
          });
        }
        imports.add(event);
      }
      imported = through;
      final accounts = await _accounts(controller);
      final question = entry[wording] as String;
      final timer = Stopwatch()..start();
      await controller.ask(question, client: transport.client);
      final askUs = timer.elapsedMicroseconds;
      final dispatches = transport.drain();
      final saved = controller.turns.last;
      final citationRows = <Json>[];
      for (final citation in objects(saved.answer?['evidence'])) {
        final ref = SourceRef.fromJson(citation);
        final resolution = await readSavedExcerpt(controller.memory, ref);
        citationRows.add({
          ...resolution.excerpt.toJson(),
          'newer_revision': resolution.newerRevision,
        });
      }
      turns.add({
        'id': entry['id'],
        'question': question,
        'frontier': Map.of(frontier),
        'accounts': accounts,
        'imports': imports,
        'ask_us': askUs,
        'status': saved.status.name,
        'reason': saved.reason,
        'answer': saved.answer,
        'requests': dispatches,
        'citations_at_answer': citationRows,
      });
    }
    await controller.close();
    controller = await DesktopController.open(profile);
    expect(controller.turns, hasLength(turns.length));
    expect(await _accounts(controller), turns.last['accounts']);
    for (final (index, turn) in controller.turns.indexed) {
      final recorded = turns[index];
      expect(turn.status.name, recorded['status']);
      expect(turn.reason, recorded['reason']);
      expect(turn.answer, recorded['answer']);
      recorded['citations_after_reopen'] = [
        for (final citation in objects(turn.answer?['evidence']))
          await _reopen(controller, frontier, citation),
      ];
    }
    return {'account_arm': arm, 'wording': wording, 'turns': turns};
  } finally {
    await controller.close();
    transport.client.close();
    profile.deleteSync(recursive: true);
  }
}

Future<Json> _reopen(
  DesktopController controller,
  Map<String, int> frontier,
  Json citation,
) async {
  final ref = SourceRef.fromJson(citation);
  final resolution = await readSavedExcerpt(controller.memory, ref);
  expect(resolution.newerRevision, frontier[ref.sourceId]! > ref.revision);
  return {
    ...resolution.excerpt.toJson(),
    'newer_revision': resolution.newerRevision,
  };
}

void main() {
  test('frozen long-meeting desktop replay', () async {
    final stage = Directory(Platform.environment['LONG_MEMORY_STAGE']!);
    final plan = decode(
      File('${stage.path}/inputs/plan.json').readAsStringSync(),
    );
    final result = await HttpOverrides.runZoned(
      () async => [
        for (final wording in ['literal', 'paraphrase'])
          for (final arm in ['absent', 'stale', 'refreshed'])
            await _exercise(stage, plan, arm, wording),
      ],
      createHttpClient: (_) => throw StateError('External HTTP is disabled'),
    );
    File('${stage.path}/raw.json').writeAsStringSync(jsonEncode(result));
  }, timeout: const Timeout(Duration(minutes: 3)));
}
