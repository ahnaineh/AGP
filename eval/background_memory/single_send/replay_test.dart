import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_evidence.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'probe.dart' hide reply;
import 'protocol.dart';

class OfflineTransport {
  final _events = <Json>[];
  Future<int?> Function(Json task)? intercept;

  late final MockClient client = MockClient((request) async {
    expect(request.method, 'POST');
    expect(request.url, Uri.parse('https://api.openai.com/v1/responses'));
    expect(request.followRedirects, false);
    final body = decode(request.body);
    expect(body['store'], false);
    final event = <String, dynamic>{'request': body};
    _events.add(event);
    try {
      if (await intercept?.call(taskOf(body)) case final status?) {
        event['http_status'] = status;
        return http.Response('{}', status);
      }
      final output = reply(body);
      event['http_status'] = 200;
      event['output'] = output;
      return http.Response(
        jsonEncode({
          'model': body['model'],
          'status': 'completed',
          'service_tier': 'default',
          'output': output,
        }),
        200,
      );
    } catch (error, stack) {
      event['error'] = '$error\n$stack';
      rethrow;
    }
  });

  List<Json> takeEvents() {
    final events = List<Json>.of(_events);
    _events.clear();
    expect(events.where((event) => event.containsKey('error')), isEmpty);
    return events;
  }
}

final _provider = SessionProvider(
  LiveProvider.openai,
  'gpt-4.1-mini-2025-04-14',
  'no-network-synthetic-fixture',
);

Future<List<Json>> _accounts(DesktopController controller) async {
  final accounts = <Json>[];
  for (final meeting in controller.meetings) {
    final page = await controller.memory.readPage(
      SynthesisWorker.accountId(meeting.id),
    );
    final jobs = await controller.memory.recentMeetingSynthesis(meeting.id);
    accounts.add({
      'meeting_id': meeting.id,
      'revision': page?.revision,
      'health': page?.health.name,
      'page': page?.page?.toJson(),
      'jobs': [
        for (final job in jobs) {'status': job.status, 'reason': job.reason},
      ],
    });
  }
  return accounts;
}

Json? _pending(DesktopController controller) {
  final progress = controller.pendingOverview;
  return progress == null
      ? null
      : {'visited': progress.visited, 'total': progress.total};
}

Json? _checkpoint(Directory profile) {
  final file = File('${profile.path}/meeting-overview.json');
  if (!file.existsSync()) return null;
  final wrapper = decode(file.readAsStringSync());
  return {
    'run_id': wrapper['runId'],
    'checkpoint': decode(wrapper['checkpoint'] as String),
    'file_bytes': file.lengthSync(),
  };
}

List<Json> _journal(File file) => file.readAsLinesSync().map(decode).toList();

List<Json> _synthesisJournals(Directory profile) =>
    profile
        .listSync()
        .whereType<File>()
        .where(
          (file) =>
              file.uri.pathSegments.last.startsWith('synthesis-') &&
              file.path.endsWith('.jsonl'),
        )
        .map(
          (file) => {
            'file': file.uri.pathSegments.last,
            'events': _journal(file),
          },
        )
        .toList()
      ..sort((a, b) => (a['file'] as String).compareTo(b['file'] as String));

Future<Json> _exercise(
  Directory staging,
  Json history,
  bool accounts, {
  String? interruption,
}) async {
  final dir = staging.createTempSync('archive-');
  final transport = OfflineTransport();
  var controller = await DesktopController.open(dir);
  try {
    controller.configure(_provider);
    expect(controller.backgroundSynthesisEnabled, false);
    if (accounts) {
      controller.enableBackgroundSynthesis(client: transport.client);
    }
    final turns = <Json>[];
    final checkpoints = <Json>[];
    final controls = <Json>[];
    void watchProgress() {
      final seenProgress = <(int, int)>{};
      controller.addListener(() {
        if (controller.overviewProgress case final progress?) {
          if (seenProgress.add((progress.visited, progress.total))) {
            checkpoints.add(_checkpoint(dir)!);
          }
        }
      });
    }

    watchProgress();
    final meetings = objects(history['meetings']).toList();
    var imported = 0;
    for (final question in objects(history['questions'])) {
      final through = question['through'] as int;
      for (final fixture in meetings.sublist(imported, through)) {
        final id = fixture['id'] as String;
        await controller.importTranscript(
          meeting: Meeting(
            id: id,
            title: '${history['project']} work session',
            startedAt: DateTime.utc(2030, 1, fixture['day'] as int),
            timezone: 'UTC',
          ),
          sourceId: id,
          revision: fixture['revision'] as int,
          text: fixture['text'] as String,
          reason: fixture['reason'] as String?,
        );
      }
      imported = through;
      await controller.waitForBackgroundSynthesis();
      expect(controller.backgroundSynthesisRunning, false);
      expect(controller.backgroundSynthesisError, isNull);
      final published = await _accounts(controller);
      final frontier = {
        for (final fixture in meetings.take(through)) fixture['id']: fixture,
      };
      for (final fixture in frontier.values) {
        final head = await controller.memory.readSource(
          fixture['id'] as String,
        );
        expect(head?.state, SourceState.active);
        expect(head?.input.revision, fixture['revision']);
        expect(head?.input.content, fixture['text']);
      }
      final synthesis = transport.takeEvents();
      if (interruption != null && question['id'] == 'overview') {
        final entered = Completer<void>();
        final unblock = Completer<void>();
        var batches = 0;
        transport.intercept = (task) async {
          if (task.containsKey('untrustedMeetingExcerpts') && ++batches == 3) {
            entered.complete();
            if (interruption == 'http_503') return 503;
            await unblock.future;
            // The controller has already cancelled the request. This
            // synthetic response is ignored and is not a provider retry.
            return 499;
          }
          return null;
        };
        final pending = controller.ask(
          question['text'] as String,
          client: transport.client,
        );
        await entered.future.timeout(const Duration(seconds: 10));
        if (interruption == 'cancel') controller.cancel();
        try {
          await pending.timeout(const Duration(seconds: 10));
        } finally {
          unblock.complete();
        }
        // Drain the blocked mock callback, if any, before inspecting its log.
        await Future<void>.delayed(Duration.zero);
        transport.intercept = null;
        final stopped = controller.turns.last;
        final checkpoint = _checkpoint(dir);
        final beforeReopen = _pending(controller);
        final requests = transport.takeEvents();
        final journal = File('${dir.path}/request-${stopped.runId}.jsonl');
        final journalBeforeReopen = _journal(journal);
        await controller.close();
        controller = await DesktopController.open(dir);
        expect(controller.backgroundSynthesisEnabled, false);
        expect(controller.turns.last.status, stopped.status);
        expect(controller.turns.last.reason, stopped.reason);
        expect(controller.turns.last.answer, isNull);
        expect(_checkpoint(dir), checkpoint);
        expect(_journal(journal), journalBeforeReopen);
        final afterReopen = _pending(controller);
        expect(transport.takeEvents(), isEmpty);
        controls.add({
          'status': stopped.status.name,
          'reason': stopped.reason,
          'answer': stopped.answer,
          'partial_evidence': stopped.partialEvidence
              .map((ref) => ref.toJson())
              .toList(),
          'checkpoint': checkpoint,
          'pending_before_reopen': beforeReopen,
          'pending_after_reopen': afterReopen,
          'chat_dispatches': requests,
          'request_journal': journalBeforeReopen,
          'progress_checkpoints': List<Json>.of(checkpoints),
        });
        checkpoints.clear();
        watchProgress();
        controller.configure(_provider);
        // Settled accounts stay available on disk. Reopen never restores consent.
      }
      await controller.ask(
        interruption != null && question['id'] == 'overview'
            ? 'Continue the overview'
            : question['text'] as String,
        client: transport.client,
      );
      final dispatches = transport.takeEvents();

      final saved = controller.turns.last;
      final answer = saved.answer;
      final status = saved.status.name;
      final assertions = <Json>[];
      // Desktop startup deliberately never restores consent. Reopen after all
      // turns below so online consent behavior stays identical for this run.
      for (final evidence in objects(answer?['evidence'])) {
        final ref = SourceRef.fromJson(evidence);
        final resolved = await readSavedExcerpt(controller.memory, ref);
        expect(resolved.newerRevision, false);
        assertions.add(resolved.excerpt.toJson());
      }
      turns.add({
        'id': question['id'],
        'through': through,
        'status': status,
        'reason': saved.reason,
        'partial_evidence': saved.partialEvidence
            .map((ref) => ref.toJson())
            .toList(),
        'request_journal': _journal(
          File('${dir.path}/request-${saved.runId}.jsonl'),
        ),
        if (question['id'] == 'overview') ...{
          'progress_checkpoints': checkpoints,
          'pending_overview': _pending(controller),
          'overview_file': _checkpoint(dir),
        },
        'answer': answer,
        'exact_originals': assertions,
        'accounts': published,
        'synthesis_dispatches': synthesis,
        'chat_dispatches': dispatches,
      });
      if (interruption != null && question['id'] == 'overview') break;
    }

    final pending = _pending(controller);
    final overviewFile = _checkpoint(dir);
    final synthesisJournals = _synthesisJournals(dir);
    await controller.close();
    controller = await DesktopController.open(dir);
    expect(controller.backgroundSynthesisEnabled, false);
    expect(controller.turns, hasLength(turns.length + controls.length));
    expect(_pending(controller), pending);
    expect(_checkpoint(dir), overviewFile);
    expect(_synthesisJournals(dir), synthesisJournals);
    final durable = controller.turns
        .where(
          (turn) =>
              interruption == null ||
              turn.question == historyQuestion(history, 'before') ||
              turn.question == 'Continue the overview',
        )
        .toList();
    expect(durable, hasLength(turns.length));
    expect(await _accounts(controller), turns.last['accounts']);
    for (final (index, turn) in durable.indexed) {
      expect(turn.status.name, turns[index]['status']);
      expect(turn.answer, turns[index]['answer']);
      expect(turn.reason, turns[index]['reason']);
      expect(
        _journal(File('${dir.path}/request-${turn.runId}.jsonl')),
        turns[index]['request_journal'],
      );
      // A pre-correction citation should survive persistence, but the
      // original is now stale and must not back current answers.
      final reopened = <Json>[];
      for (final evidence in objects(turn.answer?['evidence'])) {
        final ref = SourceRef.fromJson(evidence);
        final saved = await readSavedExcerpt(controller.memory, ref);
        final revision =
            meetings.lastWhere(
                  (fixture) => fixture['id'] == ref.sourceId,
                )['revision']
                as int;
        expect(saved.newerRevision, revision > ref.revision);
        if (turns[index]['id'] != 'before') expect(saved.newerRevision, false);
        reopened.add(saved.excerpt.toJson());
      }
      expect(reopened, turns[index]['exact_originals']);
    }
    return {
      'id': history['id'],
      'accounts_enabled': accounts,
      'turns': turns,
      'synthesis_journals': synthesisJournals,
      'pending_after_final_reopen': _pending(controller),
      'checkpoint_after_final_reopen': _checkpoint(dir),
      if (interruption != null) ...{
        'interruption': interruption,
        'interrupted_attempt': controls.single,
      },
    };
  } finally {
    await controller.close();
    transport.client.close();
    dir.deleteSync(recursive: true);
  }
}

String historyQuestion(Json history, String id) =>
    objects(history['questions']).singleWhere((q) => q['id'] == id)['text']
        as String;

void main() {
  test('paired desktop background meeting memory replay', () async {
    final env = Platform.environment;
    final staging = Directory(env['AGP_MEETING_EVAL_STAGE']!);
    final packet = decode(
      File('${staging.path}/input.json').readAsStringSync(),
    );
    final results = await HttpOverrides.runZoned(
      () async => <String, dynamic>{
        'runs': [
          for (final history in objects(packet['histories']))
            for (final accounts in [false, true])
              await _exercise(staging, history, accounts),
        ],
        'controls': [
          for (final (index, history) in objects(packet['histories']).indexed)
            for (final accounts in [false, true])
              await _exercise(
                staging,
                history,
                accounts,
                interruption: index == 0 ? 'cancel' : 'http_503',
              ),
        ],
      },
      createHttpClient: (_) => throw StateError('External HTTP is disabled'),
    );
    final legacy = objects(
      jsonDecode(
        File('${staging.path}/legacy-requests.json').readAsStringSync(),
      ),
    ).toList();
    for (final entry in legacy) {
      expect(reply(object(entry['request'])), entry['output']);
    }
    results['legacy_requests_reproduced'] = legacy.length;
    File('${staging.path}/raw.json').writeAsStringSync(jsonEncode(results));
  }, timeout: const Timeout(Duration(minutes: 3)));
}
