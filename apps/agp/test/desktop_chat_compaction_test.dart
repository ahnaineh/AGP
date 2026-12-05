import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_provider_profiles.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _model = 'offline-compaction-fixture';
const _oldFact = 'Quartz-17';
const _latestCorrection = 'Use release gate Orchard instead of Willow.';
const _meetingClarification = 'No, I meant the other meeting';
const _firstMeeting = 'Observatory planning';
const _otherMeeting = 'Birch planning';
const _meetingReferent = 'The meeting in scope is $_otherMeeting.';
const _question =
    'What was the first project label, latest release gate and meeting in scope?';

http.Response _response(LiveProvider provider, String text, {int input = 8}) =>
    http.Response(
      jsonEncode(switch (provider) {
        LiveProvider.openai => {
          'model': _model,
          'status': 'completed',
          'usage': {'input_tokens': input, 'output_tokens': 2},
          'output': [
            {
              'type': 'message',
              'role': 'assistant',
              'status': 'completed',
              'content': [
                {'type': 'output_text', 'text': text},
              ],
            },
          ],
        },
        LiveProvider.gemini => {
          'modelVersion': _model,
          'usageMetadata': {
            'promptTokenCount': input,
            'candidatesTokenCount': 1,
            'thoughtsTokenCount': 1,
            'totalTokenCount': input + 2,
          },
          'candidates': [
            {
              'finishReason': 'STOP',
              'content': {
                'role': 'model',
                'parts': [
                  {'text': text},
                ],
              },
            },
          ],
        },
        _ => throw ArgumentError.value(provider),
      }),
      200,
    );

void main() {
  test(
    'a rejected chat key during compaction stops before answering',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'agp-compaction-auth-',
      );
      final desktop = await DesktopController.open(directory);
      addTearDown(() async {
        await desktop.close();
        await directory.delete(recursive: true);
      });
      desktop.configure(
        SessionProvider(LiveProvider.openai, _model, 'mock-only'),
      );
      var reject = false;
      final rejectedCompactions = <bool>[];
      final client = MockClient((request) async {
        final compaction = request.body.contains(
          'Write a short continuation note',
        );
        if (reject) {
          rejectedCompactions.add(compaction);
          return http.Response('{}', 401);
        }
        expect(compaction, isFalse);
        return _response(
          LiveProvider.openai,
          '{"answer":"Recorded.","citations":[]}',
        );
      });
      addTearDown(client.close);
      // The next question exceeds the 16-turn history window.
      for (var i = 0; i < 17; i++) {
        await desktop.ask('Project discussion $i', client: client);
        expect(desktop.turns.last.status, RunStatus.succeeded);
      }
      reject = true;
      await desktop.ask('Follow up on the discussion.', client: client);
      expect(rejectedCompactions, [true]);
      expect(desktop.turns.last.status, RunStatus.failed);
      expect(desktop.turns.last.reason, 'provider_auth');
      expect(desktop.turns.last.answer, isNull);
    },
  );

  for (final (summaryModel, summaryUpstream, status) in [
    ('fixture/summary', 'chat-upstream', 403),
    ('fixture/chat', 'summary-upstream', 403),
    ('fixture/chat', 'chat-upstream', 403),
    ('fixture/chat', 'summary-upstream', 401),
  ]) {
    test(
      'compaction HTTP $status on $summaryModel via $summaryUpstream leaves chat usable',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'agp-compaction-route-',
        );
        final desktop = await DesktopController.open(directory);
        addTearDown(() async {
          await desktop.close();
          await directory.delete(recursive: true);
        });
        const provider = LiveProvider.openrouter;
        const chatModel = 'fixture/chat';
        const chatUpstream = 'chat-upstream';
        const key = 'synthetic-shared-route-key';
        await desktop.saveProviderProfile(
          name: 'Shared OpenRouter',
          provider: provider,
          model: chatModel,
          keyChange: ProfileKeyChange.keep,
          key: key,
          authorizeForSession: true,
        );
        final id = desktop.providerProfiles.single.id;
        await desktop.assignProviderRole(ProviderRole.chat, (
          connectionId: id,
          model: chatModel,
          upstream: chatUpstream,
        ));
        await desktop.assignProviderRole(ProviderRole.compaction, (
          connectionId: id,
          model: summaryModel,
          upstream: summaryUpstream,
        ));
        expect(
          desktop.providerForRole(ProviderRole.compaction)?.credential,
          same(desktop.configuration?.credential),
        );

        final calls = <bool>[];
        var followUp = false;
        final client = MockClient((request) async {
          expect(request.headers['authorization'], 'Bearer $key');
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final routing = body['provider'] as Map<String, dynamic>;
          final compacting = request.body.contains(
            'Write a short continuation note',
          );
          expect(body['model'], compacting ? summaryModel : chatModel);
          expect(routing['only'], [
            compacting ? summaryUpstream : chatUpstream,
          ]);
          if (followUp) calls.add(compacting);
          if (compacting) {
            return http.Response(
              '{"error":{"message":"Summary refused"}}',
              status,
            );
          }
          if (followUp) {
            expect(request.body, contains('Project discussion 16'));
            expect(
              request.body,
              isNot(contains('Summary of our earlier conversation')),
            );
          }
          return http.Response(
            jsonEncode({
              'model': chatModel,
              'choices': [
                {
                  'finish_reason': 'stop',
                  'message': {
                    'role': 'assistant',
                    'content': '{"answer":"Recorded.","citations":[]}',
                  },
                },
              ],
            }),
            200,
          );
        });
        addTearDown(client.close);
        for (var i = 0; i < 17; i++) {
          await desktop.ask('Project discussion $i', client: client);
          expect(
            desktop.turns.last.status,
            RunStatus.succeeded,
            reason: desktop.turns.last.reason,
          );
        }
        followUp = true;
        await desktop.ask('Follow up on the discussion.', client: client);
        expect(calls, [true, false]);
        expect(
          desktop.turns.last.status,
          RunStatus.succeeded,
          reason: desktop.turns.last.reason,
        );
        expect(desktop.turns.last.answer?['text'], 'Recorded.');
      },
    );
  }

  test(
    'long-lived desktop chat bounds requests and continues on a reopened provider',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'agp-offline-continuation-',
      );
      var desktop = await DesktopController.open(directory);
      addTearDown(() async {
        await desktop.close();
        await directory.delete(recursive: true);
      });
      await desktop.seedSynthetic();
      await desktop.importTranscript(
        meeting: Meeting(
          id: 'synthetic-birch',
          title: _otherMeeting,
          startedAt: DateTime.utc(2026, 11, 2),
          timezone: 'UTC',
        ),
        sourceId: 'synthetic-birch-transcript',
        revision: 1,
        text: 'Synthetic fixture for the second meeting.',
      );
      const turns = 60;
      final bytes = <int>[];
      var summaryCalls = 0;
      var summaryBytes = 0;
      var allHistoryBytes = 0;
      var sawOriginal = false;
      var sawClarification = false;
      List<(String, String)>? followUp;
      final started = Stopwatch()..start();
      MockClient mock(LiveProvider provider) => MockClient((request) async {
        final size = request.bodyBytes.length;
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final isOpenAI = provider == LiveProvider.openai;
        expect(
          request.url.host,
          isOpenAI ? 'api.openai.com' : 'generativelanguage.googleapis.com',
        );
        // Conversation as (role, text), oldest first, without the system prompt.
        final turns = isOpenAI
            ? [
                for (final item in body['input'] as List)
                  if (item['role'] == 'user' || item['role'] == 'assistant')
                    (item['role'] as String, item['content'] as String),
              ]
            : [
                for (final c in body['contents'] as List)
                  for (final part in c['parts'] as List)
                    if (part['text'] is String)
                      (c['role'] as String, part['text'] as String),
              ];
        final input = turns.last.$2;
        if (request.body.contains('Write a short continuation note')) {
          summaryCalls++;
          summaryBytes += size;
          if (summaryCalls == 1) return http.Response('', 503);
          if (isOpenAI) {
            expect(body['store'], isFalse);
            expect(body['tools'], isEmpty);
            expect(body['previous_response_id'], isNull);
          }
          final hasOriginal = input.contains(_oldFact);
          sawOriginal |= hasOriginal;
          sawClarification |= input.contains(_meetingClarification);
          final note = [
            if (hasOriginal) 'The first project label is $_oldFact.',
            if (input.contains(_meetingReferent) ||
                (input.contains(_meetingClarification) &&
                    input.contains(_firstMeeting) &&
                    input.contains(_otherMeeting)))
              _meetingReferent
            else if (input.contains(_firstMeeting) &&
                input.contains(_otherMeeting))
              'The two meetings are $_firstMeeting and $_otherMeeting. '
                  'Initially focus on $_firstMeeting.',
          ].join(' ');
          return _response(
            provider,
            note.isEmpty ? 'Project discussion continued.' : note,
            input: 28,
          );
        }
        bytes.add(size);
        // Raw transcript text never enters a request unless a tool reads it.
        expect(request.body, isNot(contains('SYNTHETIC EXPLORATION FIXTURE')));
        if (input == _question) {
          followUp = turns;
          return _response(
            provider,
            '{"answer":"$_oldFact, Orchard and $_otherMeeting.","citations":[]}',
          );
        }
        return _response(provider, '{"answer":"Recorded.","citations":[]}');
      });

      desktop.configure(
        SessionProvider(LiveProvider.openai, _model, 'mock-only'),
      );
      final openai = mock(LiveProvider.openai);
      addTearDown(openai.close);
      for (var i = 0; i < turns; i++) {
        final question = switch (i) {
          0 =>
            'The first project label is $_oldFact. Compare $_firstMeeting '
                'and $_otherMeeting, starting with $_firstMeeting.',
          1 => _meetingClarification,
          final index when index == turns - 1 => _latestCorrection,
          _ => 'Project discussion #$i. ${'neutral planning detail ' * 17}',
        };
        allHistoryBytes += utf8.encode(jsonEncode(question)).length;
        if (i == 1) desktop.setPersonalMemoryEnabled(true);
        await desktop.ask(question, client: openai);
        if (i == 1) {
          expect(desktop.personalMemory.entries(), isEmpty);
          expect(desktop.personalMemoryError, isNull);
          expect(desktop.notes.list('synthetic-planning'), isEmpty);
          expect(desktop.notes.list('synthetic-birch'), isEmpty);
          desktop.setPersonalMemoryEnabled(false);
        }
        expect(
          desktop.turns.last.status,
          RunStatus.succeeded,
          reason: desktop.turns.last.reason,
        );
      }
      expect(summaryCalls, inInclusiveRange(2, 20));
      expect(sawOriginal, isTrue);
      expect(desktop.turns.first.question, contains(_oldFact));

      await desktop.close();
      desktop = await DesktopController.open(directory);
      desktop.configure(
        SessionProvider(LiveProvider.gemini, _model, 'mock-only'),
      );
      final gemini = mock(LiveProvider.gemini);
      addTearDown(gemini.close);
      await desktop.ask(_question, client: gemini);
      expect(
        desktop.turns.last.status,
        RunStatus.succeeded,
        reason: desktop.turns.last.reason,
      );
      expect(followUp, isNotNull);
      expect(
        sawClarification,
        isTrue,
        reason: 'The clarification should reach compaction as dialogue.',
      );
      // After reopening on another provider, the compacted summary carries
      // the first-turn fact and the clarified meeting into the request...
      final summary = followUp!
          .where((t) => t.$2.startsWith('Summary of our earlier conversation'))
          .single
          .$2;
      expect(summary, contains(_oldFact));
      expect(summary, contains(_meetingReferent));
      // ...and the latest correction is still a real prior turn.
      expect(
        followUp!.where((t) => t.$1 == 'user').map((t) => t.$2),
        contains(_latestCorrection),
      );
      expect(desktop.turns.length, turns + 1);
      expect(
        desktop.turns.last.answer?['text'],
        '$_oldFact, Orchard and $_otherMeeting.',
      );
      expect(desktop.notes.list('synthetic-planning'), isEmpty);
      expect(desktop.notes.list('synthetic-birch'), isEmpty);
      expect(bytes.length, turns + 1);
      final early = bytes.take(10).reduce(max);
      final late = bytes.skip(40).reduce(max);
      expect(late, lessThan(allHistoryBytes));
      expect(late, lessThan(14500));
      debugPrint(
        'Compaction fixture, ${turns + 1} answers: '
        'early peak $early B, late peak $late B, final ${bytes.last} B; '
        'prior questions alone $allHistoryBytes B; '
        '$summaryCalls summary calls and $summaryBytes total summary request B; '
        '${started.elapsedMilliseconds} ms.',
      );
    },
    // File-backed journal commits can be much slower on the shared build volume.
    timeout: const Timeout(Duration(minutes: 8)),
  );
}
