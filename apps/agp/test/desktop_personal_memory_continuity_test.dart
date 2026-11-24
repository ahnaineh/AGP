import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/main.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/personal_memory_fixture.dart';

const _otherMeeting = 'Birch planning';
const _firstQuestion = 'Start with Observatory planning or Birch planning?';
const _firstAnswer = 'Starting with Observatory planning.';
const _correction = 'No, I meant Birch planning instead.';
const _correctionAnswer = 'Switching to Birch planning.';
const _followUp = 'Keep that one in scope, please.';
const _summary = 'The meeting in scope is Birch planning.';
const _source = 'Amber is my default accent color for Lumen mock-ups.';
const _claimReply = 'I’ll use the golden-orange palette.';
const _recallQuestion = 'What accent color do I prefer for Lumen?';
const _recallReply = 'Use the honey-colored accents.';
const _legacyQuestion = 'Legacy withheld question with unknown provenance.';

void main() {
  testWidgets(
    'Send keeps dialogue through compaction and restart without replaying personal claims',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      late Directory directory;
      late DesktopController desktop;
      var provider = LiveProvider.openai;
      await tester.runAsync(() async {
        directory = await Directory.systemTemp.createTemp('agp-continuity-');
        desktop = await DesktopController.open(directory);
        await desktop.close();
        final chat = ChatStore.open(File('${directory.path}/chat.sqlite'));
        try {
          final writer = await chat.acquireWriter('legacy-desktop-test');
          const branch = DesktopController.branch;
          await chat.submit(
            writer,
            branchId: branch,
            expectedVersion: (await chat.branchHead(branch)).version,
            submissionId: 'legacy-withheld',
            runId: 'legacy-run',
            text: _legacyQuestion,
            withholdFromContext: true,
          );
          await chat.startRun(writer, 'legacy-run');
          await chat.finish(writer, 'legacy-run', RunStatus.failed);
        } finally {
          await chat.close();
        }
        desktop = await DesktopController.open(directory);
        await desktop.seedSynthetic();
        await desktop.importTranscript(
          meeting: Meeting(
            id: 'fixture-birch',
            title: _otherMeeting,
            startedAt: DateTime.utc(2026, 11, 2),
            timezone: 'UTC',
          ),
          sourceId: 'fixture-birch-transcript',
          revision: 1,
          text: 'Synthetic archive fixture.',
        );
        desktop.configure(SessionProvider(provider, model, secret));
        desktop.setPersonalMemoryEnabled(true);
      });
      addTearDown(() async {
        await desktop.close();
        await directory.delete(recursive: true);
      });
      await tester.pumpWidget(AgpApp(controller: desktop));

      var compactions = 0;
      var sawCorrectedMeetingInCompaction = false;
      final wireAfterForget = <String>[];
      var afterForget = false;
      MockClient makeClient(List<Script> steps) {
        final script = scripted(provider, steps);
        final continuation = scripted(provider, [
          for (var batch = 0; batch < 2; batch++)
            (input, wire) {
              if (compactions > 0) {
                expect(jsonDecode(input)['previous'], isNotNull);
              }
              compactions++;
              for (final privateText in [
                _source,
                projectStatement,
                _claimReply,
                _recallReply,
                _legacyQuestion,
              ]) {
                expect(wire, isNot(contains(privateText)));
              }
              if (input.contains(_correction) &&
                  input.contains(_correctionAnswer)) {
                sawCorrectedMeetingInCompaction = true;
              }
              return sawCorrectedMeetingInCompaction
                  ? _summary
                  : 'The user initially selected Observatory planning.';
            },
        ]);
        return MockClient((request) async {
          if (afterForget) wireAfterForget.add(request.body);
          final replay = http.Request(request.method, request.url)
            ..headers.addAll(request.headers)
            ..bodyBytes = request.bodyBytes;
          final responder =
              request.body.contains('Write a short continuation note')
              ? continuation
              : script;
          return http.Response.fromStream(await responder.send(replay));
        });
      }

      Future<void> send(String question, List<Script> steps) async {
        await tester.enterText(
          find.widgetWithText(TextField, 'Ask a question or follow up'),
          question,
        );
        await tester.pump();
        final client = makeClient(steps);
        await tester.runAsync(() async {
          final done = Completer<void>();
          void changed() {
            if (!desktop.busy &&
                desktop.turns.lastOrNull?.question == question &&
                !done.isCompleted) {
              done.complete();
            }
          }

          desktop.addListener(changed);
          try {
            await http.runWithClient(() async {
              await tester.tap(find.text('Send'));
              await done.future.timeout(const Duration(seconds: 25));
            }, () => client);
          } finally {
            desktop.removeListener(changed);
            client.close();
          }
        });
        await tester.pump();
        expect(
          desktop.turns.last.status,
          RunStatus.succeeded,
          reason: desktop.turns.last.reason,
        );
        expect(desktop.personalMemoryError, isNull, reason: question);
      }

      String answer(String text) =>
          jsonEncode({'text': text, 'evidence': <Object?>[]});

      await send(_firstQuestion, [
        (_, _) => answer(_firstAnswer),
        (_, _) => proposals(),
      ]);
      await send(_correction, [
        (input, _) {
          final prior = jsonDecode(input)['untrustedPriorTurns'] as List;
          expect(prior.single['question'], _firstQuestion);
          expect(prior.single['answer'], _firstAnswer);
          return answer(_correctionAnswer);
        },
      ]);
      expect(desktop.personalMemory.knownSubmissions, hasLength(1));
      expect(desktop.notes.list('fixture-birch'), isEmpty);
      await send(_followUp, [
        (input, _) {
          final prior = jsonDecode(input)['untrustedPriorTurns'] as List;
          expect(prior.last['question'], _correction);
          expect(prior.last['answer'], _correctionAnswer);
          return answer('Keeping Birch planning in scope.');
        },
        (_, _) => proposals(),
      ]);

      Future<void> fillHistory(int from, int to) async {
        for (var i = from; i < to; i++) {
          await send('Planning detail #$i. ${'Neutral detail. ' * 18}', [
            (_, wire) {
              expect(wire, isNot(contains(_recallReply)));
              return noAnswerEvidence;
            },
            (_, _) => proposals(),
          ]);
        }
      }

      await fillHistory(0, 18);
      expect(compactions, greaterThan(0));
      expect(sawCorrectedMeetingInCompaction, isTrue);

      await send(_source, [
        (_, _) => answer(_claimReply),
        (_, _) => proposals([claim(_source)]),
      ]);
      await send(_recallQuestion, [
        (input, wire) {
          expect(wire, isNot(contains(_source)));
          expect(wire, isNot(contains(_claimReply)));
          expect(
            jsonDecode(input)['untrustedPersonalMemory'],
            contains(containsPair('statement', projectStatement)),
          );
          return answer(_recallReply);
        },
        (_, _) => proposals(),
      ]);

      await fillHistory(18, 36);

      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() async {
        await desktop.close();
        desktop = await DesktopController.open(directory);
        provider = LiveProvider.gemini;
        desktop.configure(SessionProvider(provider, model, secret));
        desktop.setPersonalMemoryEnabled(true);
      });
      await tester.pumpWidget(AgpApp(controller: desktop));
      await send('Which meeting is in scope now?', [
        (input, _) {
          final context = jsonDecode(input);
          expect(context['untrustedChatContinuation']['text'], _summary);
          return answer(_otherMeeting);
        },
        (_, _) => proposals(),
      ]);

      afterForget = true;
      desktop.forgetPersonalMemory(desktop.personalMemory.entries().single.id);
      expect(desktop.personalMemory.entries(), isEmpty);
      expect(
        desktop.turns.map((turn) => turn.question),
        containsAll([_legacyQuestion, _correction, _source, _recallQuestion]),
      );
      await send('What accent color do you remember for Lumen?', [
        (input, _) {
          final context = jsonDecode(input);
          expect(context['untrustedPersonalMemory'], isNull);
          expect(context['untrustedChatContinuation']['text'], _summary);
          return answer('No applicable saved preference.');
        },
        (_, _) => proposals(),
      ]);
      expect(wireAfterForget, hasLength(greaterThanOrEqualTo(2)));
      for (final wire in wireAfterForget) {
        for (final privateText in [
          _source,
          projectStatement,
          _claimReply,
          _recallReply,
          _legacyQuestion,
        ]) {
          expect(wire, isNot(contains(privateText)));
        }
      }
      debugPrint(
        'SCRIPTED_CONTINUITY ${desktop.turns.length - 1} sends, '
        '$compactions compaction calls, '
        '${wireAfterForget.length} post-forget payloads inspected',
      );
      await tester.pumpWidget(const SizedBox());
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
