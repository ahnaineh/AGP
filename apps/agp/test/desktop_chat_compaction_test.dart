import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:agp/desktop_controller.dart';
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
      var expectedMetered = 0;
      var expectedEstimate = false;
      var allHistoryBytes = 0;
      var sawOriginal = false;
      var sawClarification = false;
      var summaryUnavailable = false;
      Map<String, dynamic>? followUp;
      final started = Stopwatch()..start();
      MockClient mock(LiveProvider provider) => MockClient((request) async {
        final size = request.bodyBytes.length;
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final isOpenAI = provider == LiveProvider.openai;
        expect(
          request.url.host,
          isOpenAI ? 'api.openai.com' : 'generativelanguage.googleapis.com',
        );
        final input = isOpenAI
            ? (body['input'] as List).last['content'] as String
            : (body['contents'] as List).last['parts'][0]['text'] as String;
        final data = jsonDecode(input) as Map<String, dynamic>;
        if (request.body.contains('Write a short continuation note')) {
          summaryCalls++;
          summaryBytes += size;
          if (summaryCalls == 1) {
            summaryUnavailable = true;
            expectedEstimate = true;
            return http.Response('', 503);
          }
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
          expectedMetered += 30;
          return _response(
            provider,
            note.isEmpty ? 'Project discussion continued.' : note,
            input: 28,
          );
        }
        expectedMetered += 10;
        bytes.add(size);
        if (data['currentQuestion'] == _question) {
          followUp = data;
          return _response(
            provider,
            '{"text":"$_oldFact, Orchard and $_otherMeeting.","evidence":[]}',
          );
        }
        if (summaryUnavailable) {
          expect(data['historyTruncated'], isTrue);
          summaryUnavailable = false;
        } else {
          expect(data['historyTruncated'], isNull);
        }
        expect(
          data['untrustedMeetingActivity'],
          contains(containsPair('kind', 'transcriptImported')),
        );
        expect(input, isNot(contains('SYNTHETIC EXPLORATION FIXTURE')));
        return _response(provider, '{"text":"Recorded.","evidence":[]}');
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
        expectedMetered = 0;
        expectedEstimate = false;
        await desktop.ask(question, client: openai);
        final usage = desktop.turns.last.answer?['investigationTokens'] as Map?;
        expect(usage?['metered'], expectedMetered);
        expect((usage?['estimated'] as int) > 0, expectedEstimate);
        if (i == 1) {
          expect(desktop.personalMemory.knownSubmissions, isEmpty);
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
      expect(followUp!['historyTruncated'], isNull);
      expect(
        sawClarification,
        isTrue,
        reason:
            'The opted-in clarification should reach compaction as dialogue.',
      );
      final continuation = followUp!['untrustedChatContinuation']['text'];
      expect(continuation, contains(_oldFact));
      expect(continuation, contains(_meetingReferent));
      expect(
        jsonEncode(followUp!['untrustedPriorTurns']),
        contains(_latestCorrection),
      );
      expect(desktop.turns.length, turns + 1);
      expect(
        desktop.turns.last.answer?['text'],
        '$_oldFact, Orchard and $_otherMeeting.',
      );
      expect(desktop.personalMemory.knownSubmissions, isEmpty);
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
