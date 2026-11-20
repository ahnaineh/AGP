import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';

import '../tool/fixtures/meeting_overview.dart' show message, reply;

const _target = 'Station 0 approved a tracking change.';
const _decoy = 'Station 19 approved a tracking change.';
const _broadQuery = 'Summarize all our meetings.';

void main() {
  for (final provider in LiveProvider.values) {
    group(provider.name, () {
      late DesktopController controller;
      late List<int> progress;

      setUp(() async {
        final directory = await Directory.systemTemp.createTemp(
          'agp-archive-scope-',
        );
        addTearDown(() => directory.delete(recursive: true));
        controller = await DesktopController.open(directory);
        addTearDown(controller.close);
        controller.configure(
          SessionProvider(provider, 'scripted', 'OFFLINE-ONLY'),
        );
        for (var i = 0; i < 35; i++) {
          await controller.importTranscript(
            meeting: Meeting(
              id: 'm$i',
              title: 'Meeting $i',
              startedAt: DateTime.utc(2025, 1, i + 1),
              timezone: 'UTC',
            ),
            sourceId: 's$i',
            revision: 1,
            text: 'Station $i approved a tracking change.',
          );
        }
        progress = [];
        controller.addListener(() {
          if (controller.overviewProgress case final value?) {
            progress.add(value.visited);
          }
        });
      });

      for (final question in [
        'What changed in Meeting 0?',
        'Can you recap what we covered at the very first meeting?',
        'Summarize all our meetings from last week.',
        'What were our recent meetings about?',
        'Give me the main takeaways from all meetings about tracking.',
        'Résume toutes nos réunions, sauf les plus récentes.',
      ]) {
        test('rejects broad route for "$question"', () async {
          var calls = 0;
          final client = MockClient((request) async {
            expect(request.body, isNot(contains('untrustedMeetingExcerpts')));
            expect(request.body, isNot(contains(_decoy)));
            if (++calls == 1) {
              expect(request.body, contains(question));
              // The model supplied broader text than the user's question.
              return reply(provider, _broadCall);
            }
            expect(calls, 2);
            expect(_toolOutput(provider, request.body), {
              'status': 'archive_scope_unconfirmed',
            });
            return reply(provider, message(_noEvidence));
          });
          addTearDown(client.close);
          await controller.ask(question, client: client);
          final turn = controller.turns.last;
          expect(turn.status, RunStatus.succeeded, reason: turn.reason);
          expect(turn.answer!['evidence'], isEmpty);
          expect(turn.answer!['modelCalls'], 2);
          expect(turn.answer!['toolCalls'], 1);
          expect(turn.answer!['meetingOverviewCheckpoint'], isNull);
          expect(progress, isEmpty);
          expect(controller.pendingOverview, isNull);
        });
      }

      test('preserves the focus of a recent-meetings request', () async {
        final client = MockClient((request) async {
          expect(request.body, isNot(contains('untrustedMeetingExcerpts')));
          return reply(provider, message(_noEvidence));
        });
        addTearDown(client.close);
        await controller.ask(
          'What were our recent meetings about?',
          client: client,
        );
        final turn = controller.turns.last;
        expect(turn.status, RunStatus.succeeded, reason: turn.reason);
        expect(turn.answer!['modelCalls'], 1);
        expect(turn.answer!['toolCalls'], 0);
        expect(progress, isEmpty);
      });

      test('does not broaden a contextual overview', () async {
        var calls = 0;
        final client = MockClient((request) async {
          expect(request.body, isNot(contains('untrustedMeetingExcerpts')));
          switch (++calls) {
            case 1:
              return reply(provider, message(_noEvidence));
            case 2:
              expect(request.body, contains('Meeting 0 and Meeting 1'));
              return reply(provider, _broadCall);
            default:
              expect(_toolOutput(provider, request.body), {
                'status': 'archive_scope_unconfirmed',
              });
              return reply(provider, message(_noEvidence));
          }
        });
        addTearDown(client.close);
        await controller.ask(
          'Compare Meeting 0 and Meeting 1.',
          client: client,
        );
        await controller.ask('What were these meetings about?', client: client);
        expect(controller.turns.last.answer?['modelCalls'], 2);
        expect(progress, isEmpty);
      });

      test('recovers via focused search and cites Meeting 0', () async {
        var calls = 0;
        final client = MockClient((request) async {
          expect(request.body, isNot(contains('untrustedMeetingExcerpts')));
          expect(request.body, isNot(contains(_decoy)));
          switch (++calls) {
            case 1:
              return reply(provider, _broadCall);
            case 2:
              expect(_toolOutput(provider, request.body), {
                'status': 'archive_scope_unconfirmed',
              });
              return reply(
                provider,
                _call('memory_search', 'focused', {
                  'query': 'What changed in Meeting 0?',
                }),
              );
            case 3:
              return reply(
                provider,
                _call('agp_search_passages', 'original', {
                  'query': 'tracking change',
                  'meeting_id': 'm0',
                }),
              );
            case 4:
              final hit =
                  (_toolOutput(provider, request.body)['hits'] as List).single
                      as Map;
              expect(hit['text'], _target);
              return reply(
                provider,
                message({
                  'text': _target,
                  'evidence': [hit['passage_id']],
                }),
              );
            case 5:
              final handoff = _toolOutput(provider, request.body);
              expect(handoff['text'], _target);
              return reply(
                provider,
                message({'text': _target, 'evidence': handoff['evidence']}),
              );
            default:
              fail('Unexpected extra provider request');
          }
        });
        addTearDown(client.close);
        await controller.ask('What changed in Meeting 0?', client: client);
        final turn = controller.turns.last;
        expect(turn.status, RunStatus.succeeded, reason: turn.reason);
        final answer = turn.answer!;
        expect(answer['text'], _target);
        expect(answer['modelCalls'], 5);
        expect(answer['toolCalls'], 3);
        final ref = SourceRef.fromJson(
          (answer['evidence'] as List).single as Map<String, dynamic>,
        );
        expect(ref.sourceId, 's0');
        expect((await controller.memory.readCitedPassage(ref))?.text, _target);
        expect(progress, isEmpty);
        expect(controller.pendingOverview, isNull);
      });

      test(
        'accepts an explicit whole-archive paraphrase from the model route',
        () async {
          const question =
              'Could you recap all of our meetings, from oldest to newest?';
          var calls = 0;
          final client = MockClient((request) async {
            if (++calls == 1) {
              expect(request.body, contains(question));
              return reply(provider, _broadCall);
            }
            final wire = jsonDecode(request.body) as Map<String, dynamic>;
            final task = _lastTask(provider, wire);
            final excerpts = task['untrustedMeetingExcerpts'] as List?;
            if (excerpts == null) {
              return reply(
                provider,
                message({
                  'points': [1],
                }),
              );
            }
            final excerpt = excerpts.first as Map;
            return reply(
              provider,
              message({
                'points': [
                  {
                    'text': excerpt['text'],
                    'evidence': [excerpt['passage_id']],
                  },
                ],
              }),
            );
          });
          addTearDown(client.close);
          await controller.ask(question, client: client);
          final turn = controller.turns.last;
          expect(turn.status, RunStatus.succeeded, reason: turn.reason);
          expect(turn.answer!['modelCalls'], 8);
          expect(turn.answer!['toolCalls'], 1);
          expect(turn.answer!['text'], contains('visited 18 of 35'));
          expect(controller.pendingOverview?.visited, 18);
        },
      );
    });
  }
}

const _noEvidence = {
  'text': 'I need focused meeting evidence.',
  'evidence': <Object?>[],
};

final _broadCall = _call('memory_search', 'broad', {
  'query': _broadQuery,
  'coverage': 'all_meetings',
});

Map<String, Object?> _call(
  String name,
  String id,
  Map<String, Object?> arguments,
) => {
  'type': 'function_call',
  'status': 'completed',
  'name': name,
  'call_id': id,
  'arguments': jsonEncode(arguments),
};

Map<String, dynamic> _toolOutput(LiveProvider provider, String body) {
  final wire = jsonDecode(body) as Map<String, dynamic>;
  if (provider == LiveProvider.openai) {
    final item = (wire['input'] as List).last as Map;
    expect(item['type'], 'function_call_output');
    return jsonDecode(item['output'] as String) as Map<String, dynamic>;
  }
  final item = (wire['contents'] as List).last as Map;
  final part = (item['parts'] as List).single as Map;
  return part['functionResponse']['response']['output'] as Map<String, dynamic>;
}

Map<String, dynamic> _lastTask(
  LiveProvider provider,
  Map<String, dynamic> wire,
) {
  final openAi = provider == LiveProvider.openai;
  final last = (wire[openAi ? 'input' : 'contents'] as List).last as Map;
  final text = openAi
      ? last['content']
      : (last['parts'] as List).single['text'];
  return jsonDecode(text as String) as Map<String, dynamic>;
}
