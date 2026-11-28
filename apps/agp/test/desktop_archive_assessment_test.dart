import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_evidence.dart';
import 'package:agp/main.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../../packages/agp_agent/test/support/writer_handoff.dart';
import 'desktop_integration_test.dart' show call, message, offlineProvider;
import 'desktop_model_led_investigation_test.dart'
    show Json, input, reply, results;

const _question = 'What happened to the gate permit for Indigo and Amber?';
const _initial =
    'On March 1, the gate permit was approved for Indigo at 09:00.';
const _withdrawal = 'On March 2, the gate permit for Indigo was withdrawn.';
const _replacement = 'On March 3, the gate permit was restored only for Amber.';

void main() {
  testWidgets('Send reassesses a tested lead and can pursue another meeting', (
    tester,
  ) async {
    late final DesktopController desktop;
    late final Directory dir;
    await tester.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('agp-archive-assess-');
      desktop = await DesktopController.open(dir);
      desktop.configure(offlineProvider());
      for (final (id, day, transcript) in [
        ('approval', 1, _initial),
        ('withdrawal', 2, _withdrawal),
        ('replacement', 3, _replacement),
        ('other', 4, 'The Violet gate permit is a proposal pending review.'),
      ]) {
        await desktop.importTranscript(
          meeting: Meeting(
            id: id,
            title: 'Permit records, day $day',
            startedAt: DateTime.utc(2034, 3, day),
            timezone: 'UTC',
          ),
          sourceId: id,
          revision: 1,
          text: transcript,
        );
      }
    });
    addTearDown(
      () => tester.runAsync(() async {
        await desktop.close();
        await dir.delete(recursive: true);
      }),
    );

    var requests = 0;
    final handles = <String, String>{};
    final client = MockClient((request) async {
      final wire = jsonDecode(request.body) as Json;
      final messages = input(request);
      final outputs = results(messages);
      for (final result in outputs) {
        for (final hit in (result['hits'] as List? ?? []).cast<Json>()) {
          final source = hit['source'] as Json;
          handles[source['id'] as String] = hit['passage_id'] as String;
        }
      }
      final assessment =
          (messages.last['content'] as String?)?.startsWith(
            'Assess the material already available',
          ) ??
          false;
      final step = ++requests;
      List<Object?> lookup(String meeting, String query) => [
        call('agp_search_passages', {
          'query': query,
          'meeting_id': meeting,
        }, 'search-$step'),
      ];
      http.Response lead(String text) => reply([
        message(jsonEncode({'investigate': text})),
      ]);
      switch (step) {
        case 1:
          expect(outputs, isEmpty);
          expect(request.body, contains(_question));
          for (final original in [_initial, _withdrawal, _replacement]) {
            expect(request.body, isNot(contains(original)));
          }
          return reply([
            call('memory_search', {'query': _question}, 'delegate'),
          ]);
        case 2:
          return reply(lookup('approval', 'Indigo gate permit'));
        case 3:
          return reply(lookup('approval', 'Indigo permit March'));
        case 4:
          expect(outputs.last['investigation_delta']['new_original_spans'], 0);
          return reply(lookup('approval', 'approval gate Indigo'));
        case 5:
          expect(assessment, isTrue);
          expect(wire['tools'], isEmpty);
          return lead('Check the March 2 meeting for an Indigo withdrawal.');
        case 6:
          expect(request.body, contains('March 2 meeting'));
          expect(wire['tools'], isNotEmpty);
          return reply(lookup('withdrawal', 'Indigo permit withdrawn'));
        case 7:
          expect(assessment, isTrue);
          expect(wire['tools'], isEmpty);
          expect(request.body, contains(_withdrawal));
          return lead(
            'Check the March 3 meeting for the scope of restoration.',
          );
        case 8:
          expect(request.body, contains('scope of restoration'));
          expect(wire['tools'], isNotEmpty);
          return reply(lookup('replacement', 'gate permit restored Amber'));
        case 9:
          expect(assessment, isTrue);
          expect(wire['tools'], isEmpty);
          expect(request.body, contains(_replacement));
          return reply([
            message(
              jsonEncode({
                'evidence': [
                  for (final id in ['approval', 'withdrawal', 'replacement'])
                    handles[id]!,
                ],
                'open_questions': <String>[],
              }),
            ),
          ]);
        case 10:
          final handoff = readWriterHandoff(outputs.last);
          final statements = (handoff['statements'] as List).cast<Json>();
          return reply([
            message(
              jsonEncode({
                'claims': [
                  for (final original in [_initial, _withdrawal, _replacement])
                    {
                      'kind': 'report',
                      'evidence': [
                        statements.singleWhere(
                          (s) => s['text'] == original,
                        )['id'],
                      ],
                    },
                ],
                'gaps': <String>[],
              }),
            ),
          ]);
        default:
          throw StateError('Unexpected request $step');
      }
    });
    addTearDown(client.close);

    await tester.pumpWidget(AgpApp(controller: desktop));
    await tester.enterText(
      find.widgetWithText(TextField, 'Ask a question or follow up'),
      _question,
    );
    await tester.pump();
    await tester.runAsync(
      () => http.runWithClient(() async {
        await tester.tap(find.widgetWithText(FilledButton, 'Send'));
        final wait = Stopwatch()..start();
        while (desktop.busy || desktop.turns.isEmpty) {
          if (wait.elapsed > const Duration(seconds: 15)) {
            throw StateError('Desktop Send did not settle');
          }
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      }, () => client),
    );
    await tester.pumpAndSettle();

    final turn = desktop.turns.single;
    expect(turn.status, RunStatus.succeeded, reason: turn.reason);
    expect(requests, 10);
    final text = turn.answer!['text'] as String;
    expect(text, contains('approved for Indigo at 09:00'));
    expect(text, contains('Indigo was withdrawn'));
    expect(text, contains('restored only for Amber'));
    expect(text, isNot(contains('Violet')));
    final refs = (turn.answer!['evidence'] as List).cast<Json>();
    expect(refs.map((ref) => ref['id']).toSet(), {
      'approval',
      'withdrawal',
      'replacement',
    });
    for (final wire in refs) {
      final ref = SourceRef.fromJson(wire);
      final exact = await tester.runAsync(
        () => readSavedExcerpt(desktop.memory, ref),
      );
      expect(
        exact!.excerpt.text,
        {
          'approval': _initial,
          'withdrawal': _withdrawal,
          'replacement': _replacement,
        }[ref.sourceId],
      );
    }
  });
}
