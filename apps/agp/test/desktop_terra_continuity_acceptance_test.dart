import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_evidence.dart';
import 'package:agp/main.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:http/testing.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../../packages/agp_agent/test/support/writer_handoff.dart';
import 'support/personal_memory_fixture.dart' as seed;

typedef _Json = Map<String, dynamic>;

class _RealHttp extends HttpOverrides {}

void main() {
  final env = Platform.environment;
  final path = env['AGP_CONTINUITY_FIXTURE'];
  final out = env['AGP_CONTINUITY_OUTPUT'];
  final keyFile = env['AGP_CONTINUITY_KEY_FILE'];
  final effort = env['AGP_CONTINUITY_EFFORT'];
  if (path == null || out == null || keyFile == null) {
    test('live continuity acceptance is opt-in', () {}, skip: true);
    return;
  }
  if (effort != 'low' && effort != 'medium') throw StateError('Invalid effort');
  final fixture = jsonDecode(File(path).readAsStringSync()) as _Json;
  final protected = fixture['protected'] as _Json;
  final meetings = (fixture['meetings'] as List<Object?>).cast<_Json>();
  final steps = (fixture['steps'] as List<Object?>).cast<_Json>();
  final questions = <String, String>{
    'clarification': fixture['clarification'] as String,
    for (final step in steps) step['id'] as String: step['question'] as String,
  };
  final originals = {
    for (final meeting in meetings)
      for (final source in (meeting['sources'] as List<Object?>).cast<_Json>())
        source['id'] as String: source['text'] as String,
  };

  testWidgets('Terra $effort compacted meeting continuity', (tester) async {
    final trace = File('$out/trace.jsonl');
    expect(trace.existsSync(), isFalse);
    void log(_Json event) => trace.writeAsStringSync(
      '${jsonEncode(event)}\n',
      mode: FileMode.append,
    );
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    late final Directory workspace;
    late DesktopController desktop;
    var closed = false;
    final seeded = <String, (String, String)>{};
    void connect({bool personalMemory = false}) {
      desktop.configure(
        SessionProvider(
          LiveProvider.openai,
          'gpt-6.1-terra',
          'fixture-placeholder',
        ),
      );
      desktop.setPersonalMemoryEnabled(personalMemory);
    }

    Future<void> importGroup(bool newer) async {
      for (final (index, meeting) in meetings.indexed) {
        if ((meeting['newer'] == true) != newer) continue;
        final target = Meeting(
          id: meeting['id'] as String,
          title: meeting['title'] as String,
          startedAt: DateTime.utc(2032, 6, newer ? 22 : index + 2),
          timezone: 'UTC',
        );
        for (final source
            in (meeting['sources'] as List<Object?>).cast<_Json>()) {
          await desktop.importTranscript(
            meeting: target,
            sourceId: source['id'] as String,
            revision: 1,
            text: source['text'] as String,
          );
        }
      }
    }

    Future<void> mutateClosedChat(
      Future<void> Function(ChatStore, WriterToken) fn,
    ) async {
      await desktop.close();
      closed = true;
      final chat = ChatStore.open(File('${workspace.path}/chat.sqlite'));
      try {
        final writer = await chat.acquireWriter('synthetic-continuity-seed');
        await fn(chat, writer);
      } finally {
        await chat.close();
      }
      desktop = await DesktopController.open(workspace);
      closed = false;
    }

    Future<void> seedTurn(
      ChatStore chat,
      WriterToken writer,
      String id,
      String question,
      String answer,
    ) async {
      seeded[id] = (question, answer);
      const branch = DesktopController.branch;
      await chat.submit(
        writer,
        branchId: branch,
        expectedVersion: (await chat.branchHead(branch)).version,
        submissionId: 'seed-$id',
        runId: id,
        text: question,
      );
      await chat.startRun(writer, id);
      await chat.appendText(
        writer,
        id,
        jsonEncode({
          'version': 2,
          'text': answer,
          'evidence': <Object?>[],
          'sourceSequence': 0,
          'automaticContext': true,
          'provider': 'openai',
          'model': 'deterministic-fixture',
          'modelCalls': 0,
          'toolCalls': 0,
          'internalOperations': 0,
        }),
      );
      await chat.finish(writer, id, RunStatus.succeeded);
    }

    await tester.runAsync(() async {
      workspace = await Directory(out).createTemp('desktop-');
      desktop = await DesktopController.open(workspace);
      await importGroup(false);
      await mutateClosedChat((chat, writer) async {
        final first = fixture['initialDialogue'] as _Json;
        await seedTurn(
          chat,
          writer,
          'initial-scope',
          first['question'] as String,
          first['answer'] as String,
        );
      });
      desktop.configure(
        SessionProvider(LiveProvider.openai, seed.model, seed.secret),
      );
      desktop.setPersonalMemoryEnabled(true);
      final teach = seed.scripted(LiveProvider.openai, [
        (_, _) => jsonEncode({
          'text': protected['sourceReply'],
          'evidence': <Object?>[],
        }),
        (_, _) => seed.proposals([
          seed.claim(
            protected['source'] as String,
            statement: protected['statement'] as String,
            title: 'Caption stamp',
            key: 'caption-stamp',
            label: '',
            scope: 'global',
          ),
        ]),
      ]);
      try {
        await desktop.ask(protected['source'] as String, client: teach);
      } finally {
        teach.close();
      }
      final personal = desktop.personalMemory.entries().single;
      expect(
        desktop.personalMemory.sources(personal.id).single.quote,
        protected['source'],
      );
      final recall = seed.scripted(LiveProvider.openai, [
        (_, wire) {
          expect(wire, contains(protected['statement']));
          return jsonEncode({
            'text': protected['recallReply'],
            'evidence': <Object?>[],
          });
        },
        (_, _) => seed.proposals(),
      ]);
      try {
        await desktop.ask(protected['recall'] as String, client: recall);
      } finally {
        recall.close();
      }
      expect(desktop.turns.last.answer?['automaticContext'], isFalse);
      desktop.forgetPersonalMemory(personal.id);
      expect(desktop.personalMemory.entries(), isEmpty);
      expect(
        desktop.turns.any((turn) => turn.question == protected['source']),
        isTrue,
      );
      connect(personalMemory: true);
      log({
        'phase': 'setup',
        'scripted_personal_calls': 4,
        'forgotten': true,
        'effort': effort,
      });
    });
    addTearDown(() async {
      if (!closed) await tester.runAsync(desktop.close);
    });
    Future<void> mount() => tester.pumpWidget(AgpApp(controller: desktop));
    await mount();
    final endpoint = Uri.parse('https://api.openai.com/v1/responses');
    final key = File(keyFile).readAsStringSync().trim();
    final transport = IOClient(_RealHttp().createHttpClient(null));
    addTearDown(transport.close);
    var attempts = 0;
    var admitted = 0;
    final published = <String, Map<String, dynamic>?>{};
    final sensitive = <String>[
      'VIOLET-WREN',
      'LILAC-FINCH',
      'ORCHID-KITE',
      protected['source'] as String,
    ];
    Future<void> send(String id) async {
      final question = questions[id]!;
      await tester.enterText(
        find.widgetWithText(TextField, 'Ask a question or follow up'),
        question,
      );
      await tester.pump();
      await tester.runAsync(() async {
        final count = desktop.turns.length;
        final noteCounts = [
          for (final m in meetings)
            desktop.notes.list(m['id'] as String).length,
        ];
        final personalization = desktop.personalMemory.knownSubmissions.toSet();
        final memoryRevision = desktop.personalMemory.revision;
        final first = admitted;
        final clock = Stopwatch()..start();
        var transportFailed = false;
        final client = MockClient((incoming) async {
          final attempt = ++attempts;
          final body = jsonDecode(incoming.body) as _Json;
          final isSummary = incoming.body.contains(
            'Write a short continuation note',
          );
          final input = (body['input'] as List<Object?>).cast<_Json>();
          final type = isSummary
              ? 'summary'
              : body['max_output_tokens'] == 1600
              ? 'personal-extraction'
              : input.any(
                  (row) =>
                      row['role'] == 'user' &&
                      row['content'] is String &&
                      (row['content'] as String).contains('"originalQuestion"'),
                )
              ? 'investigator'
              : 'main';
          final leak = sensitive.where(incoming.body.contains).toList();
          if (leak.isNotEmpty ||
              incoming.url != endpoint ||
              body['model'] != 'gpt-6.1-terra' ||
              body['store'] != false ||
              type == 'personal-extraction' ||
              admitted >= 28 ||
              admitted - first >= 9) {
            log({
              'phase': 'blocked',
              'step': id,
              'attempt': attempt,
              'kind': type,
              'protected_markers': leak,
            });
            throw StateError('Continuity admission blocked');
          }
          body['reasoning'] = {
            ...?body['reasoning'] as Map<String, dynamic>?,
            'effort': effort,
          };
          final call = ++admitted;
          log({
            'phase': 'admitted',
            'step': id,
            'attempt': attempt,
            'call': call,
            'kind': type,
            'bytes': utf8.encode(jsonEncode(body)).length,
            'input': [
              for (final row in input)
                if (row['type'] != 'reasoning' && row['role'] != 'system') row,
            ],
            'offered': _offered(input),
          });
          try {
            final request = http.Request('POST', endpoint)
              ..followRedirects = false
              ..headers['content-type'] = 'application/json'
              ..headers['authorization'] = 'Bearer $key'
              ..body = jsonEncode(body);
            final response = await http.Response.fromStream(
              await transport.send(request),
            );
            final result = jsonDecode(response.body) as _Json;
            transportFailed = response.statusCode != 200;
            log({
              'phase': 'response',
              'step': id,
              'call': call,
              'kind': type,
              'http': response.statusCode,
              'status': result['status'],
              'model': result['model'],
              'usage': result['usage'],
              'output': [
                for (final row
                    in (result['output'] as List<Object?>? ?? []).cast<_Json>())
                  if (row['type'] == 'function_call' ||
                      row['type'] == 'message')
                    row,
              ],
            });
            return response;
          } catch (error) {
            transportFailed = true;
            log({
              'phase': 'transport-error',
              'step': id,
              'call': call,
              'type': '${error.runtimeType}',
            });
            rethrow;
          }
        });
        try {
          await http.runWithClient(() async {
            await tester.tap(find.widgetWithText(FilledButton, 'Send'));
            while (desktop.providerBusy || desktop.turns.length == count) {
              if (clock.elapsed > const Duration(seconds: 100)) {
                throw StateError('Desktop Send stalled at $id');
              }
              await Future<void>.delayed(const Duration(milliseconds: 30));
            }
          }, () => client);
        } finally {
          client.close();
        }
        final turn = desktop.turns.last;
        expect(turn.question, question);
        published[id] = turn.answer;
        log({
          'phase': 'step',
          'step': id,
          'run_id': turn.runId,
          'sequence': turn.submissionSequence,
          'status': turn.status.name,
          'reason': turn.reason,
          'answer': turn.answer,
          'calls': admitted - first,
          'elapsed_ms': clock.elapsedMilliseconds,
          'note_state_unchanged': listEquals(noteCounts, [
            for (final m in meetings)
              desktop.notes.list(m['id'] as String).length,
          ]),
          'personal_state_unchanged':
              memoryRevision == desktop.personalMemory.revision &&
              personalization.length ==
                  desktop.personalMemory.knownSubmissions.length &&
              personalization.containsAll(
                desktop.personalMemory.knownSubmissions,
              ),
          'learning_error': desktop.personalMemoryError,
        });
        if (transportFailed) throw StateError('Live transport failed at $id');
      });
      await tester.pumpAndSettle();
    }

    await send('clarification');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      final filler = fixture['neutral'] as _Json;
      await mutateClosedChat((chat, writer) async {
        final count = filler['count'] as int;
        for (var i = 1; i <= count; i++) {
          final question = i == count
              ? filler['tail'] as String
              : (filler['question'] as String).replaceAll('{i}', '$i');
          await seedTurn(
            chat,
            writer,
            'filler-$i',
            question,
            filler['answer'] as String,
          );
        }
      });
      connect();
    });
    await mount();
    await send('referent');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      final db = sqlite3.open(
        '${workspace.path}/chat.sqlite',
        mode: OpenMode.readOnly,
      );
      try {
        final rows = db.select(
          'SELECT through_sequence, summary FROM chat_continuations WHERE branch_id=?',
          [DesktopController.branch],
        );
        log({
          'phase': 'checkpoint',
          'rows': [for (final row in rows) Map<String, Object?>.of(row)],
        });
      } finally {
        db.close();
      }
      await desktop.close();
      closed = true;
      desktop = await DesktopController.open(workspace);
      closed = false;
      expect(desktop.turns.last.answer, published['referent']);
      await importGroup(true);
      await mutateClosedChat((chat, writer) async {
        final activity = fixture['newActivity'] as _Json;
        for (final (tag, kind) in [
          ('start', MeetingActivityKind.recordingStarted),
          ('end', MeetingActivityKind.recordingEnded),
        ]) {
          await chat.recordMeetingActivity(
            writer,
            branchId: DesktopController.branch,
            activity: MeetingActivity(
              eventId: 'synthetic-new-$tag',
              meetingId: activity['meetingId'] as String,
              kind: kind,
              occurredAt: DateTime.parse(activity[tag] as String),
              recordingText: 'Synthetic recording $tag metadata.',
            ),
          );
        }
      });
      connect();
      log({
        'phase': 'restart-with-activity',
        'retained_turns': desktop.turns.length,
      });
    });
    await mount();
    for (final step in steps.skip(1)) {
      if (env['AGP_CONTINUITY_SKIP_HOLDOUT'] == '1' &&
          step['id'] == 'holdout') {
        continue;
      }
      await send(step['id'] as String);
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      await desktop.close();
      closed = true;
      desktop = await DesktopController.open(workspace);
      closed = false;
      for (final entry in seeded.entries) {
        final turn = desktop.turns.singleWhere(
          (turn) => turn.runId == entry.key,
        );
        expect((turn.question, turn.answer?['text']), entry.value);
      }
      final verified = <_Json>[];
      for (final entry in published.entries) {
        final turn = desktop.turns.singleWhere(
          (turn) => turn.question == questions[entry.key],
        );
        expect(turn.answer, entry.value);
        for (final wire
            in (turn.answer?['evidence'] as List<Object?>? ?? [])
                .cast<_Json>()) {
          final ref = SourceRef.fromJson(wire);
          final reopened = await readSavedExcerpt(desktop.memory, ref);
          expect(ref.revision, 1);
          expect(
            reopened.excerpt.text,
            originals[ref.sourceId]!.substring(ref.startUtf16!, ref.endUtf16!),
          );
          verified.add({
            'step': entry.key,
            'source': wire,
            'text': reopened.excerpt.text,
          });
        }
      }
      log({
        'phase': 'final-restart',
        'seeded_turns_exact': seeded.length,
        'forgotten_still_visible': desktop.turns.any(
          (turn) => turn.question == protected['source'],
        ),
        'personal_entries': desktop.personalMemory.entries().length,
        'citations': verified,
        'admitted': admitted,
        'attempts': attempts,
      });
    });
  }, timeout: const Timeout(Duration(minutes: 7)));
}

List<_Json> _offered(List<_Json> input) => [
  for (final row in input)
    if (row['type'] == 'function_call_output')
      if (jsonDecode(row['output'] as String) case final _Json output
          when output.containsKey('excerpts'))
        readWriterHandoff(output),
];
