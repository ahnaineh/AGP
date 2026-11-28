// Offline adaptive policy, not a model-quality benchmark. The same policy and
// inputs run on PR33 and this change. Only host evidence-delta feedback varies.
import 'dart:async';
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
import 'desktop_model_led_investigation_test.dart' show input, results, reply;

typedef Json = Map<String, dynamic>;

void main() {
  for (final (scenario, adaptive) in [
    for (final scenario in [
      'ordinary',
      'reversal',
      'missing',
      'conflicting',
      'mixed',
      'redirect',
    ])
      for (final adaptive in [false, true]) (scenario, adaptive),
  ]) {
    testWidgets('matched Send convergence: $scenario (adaptive=$adaptive)', (
      tester,
    ) async {
      late DesktopController desktop;
      late Directory dir;
      const assignment =
          'Mara: The Waterfront orientation was scheduled for Reed Hall.';
      const pointer =
          'The confirmed replacement is recorded in the venue log under reference Beacon 17.';
      const confirmation = 'Beacon 17 is confirmed for Tuesday at Mica Studio.';
      final redirect = scenario == 'redirect';
      final subject = redirect ? 'Waterfront orientation' : 'VX-73';
      final question = redirect
          ? 'Where is the Waterfront orientation now?'
          : 'What is the VX-73 assignment and checklist status?';
      final early = switch (scenario) {
        'missing' =>
          'VX-73 is an unallocated spare. The checklist owner is not recorded.',
        'redirect' => '$assignment That booking was cancelled. $pointer',
        _ => 'VX-73 is allocated to Mira. The checklist is pending.',
      };
      final later = switch (scenario) {
        'reversal' => 'VX-73 correction: the allocation was for VX-74. VX-73 remains unallocated. Nila owns its checklist.',
        'redirect' => confirmation,
        'mixed' => 'VX-74 is assigned to Sorin. VX-73 was proposed for Sorin only. The approved VX-73 assignee is Davi.',
        'conflicting' => 'VX-73 remains allocated only if the access check passes. Mira disputes the allocation. No resolution is recorded.',
        _ => null,
      };
      final clock = Stopwatch()..start();
      var providerUs = 0, estimatedInput = 0, estimatedOutput = 0;
      await tester.runAsync(() async {
        dir = await Directory.systemTemp.createTemp('agp-convergence-');
        desktop = await DesktopController.open(dir);
        desktop.configure(offlineProvider());
        for (final (id, text) in [
          ('early', early),
          if (later != null) ('later', later),
          if (scenario == 'missing')
            ('later', 'VX-74 belongs to Imani. Imani owns its checklist.'),
        ]) {
          await desktop.importTranscript(
            meeting: Meeting(
              id: id,
              title: 'Spare review $id',
              startedAt: DateTime.utc(2033, 3, id == 'early' ? 1 : 2),
              timezone: 'UTC',
            ),
            sourceId: 'fixture-$id',
            revision: 1,
            text: text,
          );
        }
      });
      addTearDown(
        () => tester.runAsync(() async {
          await desktop.close();
          await dir.delete(recursive: true);
        }),
      );
      var requests = 0, bytes = 0, searches = 0, writerBytes = 0;
      var scopedLater = false;
      final opened = <String, Json>{};
      final handleBySpan = <String, String>{};
      var stableHandles = true;
      final client = MockClient((request) async {
        final callClock = Stopwatch()..start();
        http.Response respond(List<Object?> output) {
          final response = reply(output);
          providerUs += callClock.elapsedMicroseconds;
          estimatedOutput += (utf8.encode(jsonEncode(output)).length / 4)
              .ceil();
          return response;
        }

        requests++;
        estimatedInput += (request.bodyBytes.length / 4).ceil();
        bytes += request.bodyBytes.length;
        final messages = input(request);
        final outputs = results(messages);
        final child = messages.any(
          (m) =>
              m['role'] == 'user' &&
              (m['content'] as String).contains('"originalQuestion"'),
        );
        if (child) {
          for (final result in outputs) {
            for (final hit
                in (result['hits'] as List? ?? const <Object?>[])
                    .cast<Json>()) {
              final span = jsonEncode(hit['source']);
              final handle = hit['passage_id'] as String;
              if (handleBySpan.containsKey(span) &&
                  handleBySpan[span] != handle) {
                stableHandles = false;
              }
              handleBySpan[span] = handle;
              opened[span] = hit;
            }
          }
          final delta = outputs.lastOrNull?['investigation_delta'] as Json?;
          // On unchanged reads, assess the remaining question rather than
          // rephrasing forever. Baseline fallback exhausts six variants.
          final assess =
              (adaptive && delta?['new_original_spans'] == 0) ||
              searches >= (adaptive ? 6 : 1);
          if (assess && later != null && !scopedLater) {
            scopedLater = true;
            searches++;
            return respond([
              call('agp_search_passages', {
                'query': redirect ? 'Beacon 17' : subject,
                'meeting_id': 'later',
              }, 'later-$searches'),
            ]);
          }
          if (assess || scopedLater) {
            final handles = opened.values.map((h) => h['passage_id']).toList();
            // Honor evidence-only handoff only when actually offered by host.
            final lean =
                adaptive && request.body.contains('Final JSON may omit text');
            return respond([
              message(
                jsonEncode({
                  if (!lean)
                    'text': List<String>.filled(
                      18,
                      'Check the exact originals, scope, conditional language and missing details.',
                    ).join(' '),
                  'evidence': handles,
                  'open_questions': <String>[],
                }),
              ),
            ]);
          }
          searches++;
          return respond([
            call('agp_search_passages', {
              'query':
                  '$subject ${['assignment', 'checklist', 'spare', 'review', 'allocation', 'status'][((searches - 1) % 6)]}',
              'meeting_id': 'early',
            }, 'search-$searches'),
          ]);
        }
        if (outputs.isEmpty) {
          return respond([
            call('memory_search', {'query': question}, 'delegate'),
          ]);
        }
        writerBytes = request.bodyBytes.length;
        final handoff = readWriterHandoff(outputs.last);
        final excerpts = (handoff['excerpts'] as List).cast<Json>();
        expect(excerpts.map((e) => e['text']), contains(early));
        if (later != null) {
          expect(excerpts.map((e) => e['text']), contains(later));
        }
        return respond([
          message(
            jsonEncode({
              'claims': [
                if (redirect)
                  {
                    'kind': 'linked_location',
                    'evidence': [
                      for (final text in [assignment, pointer, confirmation])
                        (handoff['statements'] as List).cast<Json>().firstWhere(
                          (offer) => offer['text'] == text,
                        )['id'],
                    ],
                  }
                else
                  for (final offer
                      in (handoff['statements'] as List).cast<Json>().take(6))
                    if (scenario != 'mixed' ||
                        (offer['text'] as String).contains('approved VX-73') ||
                        (offer['text'] as String).contains(
                          'checklist is pending',
                        ))
                      {
                        'kind': 'report',
                        'evidence': [offer['id']],
                      },
              ],
              'gaps': [if (scenario == 'missing') 'answer'],
            }),
          ),
        ]);
      });
      addTearDown(client.close);
      await tester.pumpWidget(AgpApp(controller: desktop));
      await tester.enterText(
        find.widgetWithText(TextField, 'Ask a question or follow up'),
        question,
      );
      await tester.pump();
      clock.reset();
      await tester.runAsync(() async {
        await http.runWithClient(() async {
          await tester.tap(find.widgetWithText(FilledButton, 'Send'));
          final clock = Stopwatch()..start();
          while (desktop.busy || desktop.turns.isEmpty) {
            if (clock.elapsed > const Duration(seconds: 20)) {
              throw TimeoutException('Send stalled');
            }
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
        }, () => client);
      });
      clock.stop();
      await tester.pumpAndSettle();
      final turn = desktop.turns.single;
      expect(turn.status, RunStatus.succeeded, reason: turn.reason);
      final evidence = (turn.answer!['evidence'] as List).cast<Json>();
      expect(evidence.map((e) => e['id']).toSet(), {
        'fixture-early',
        if (later != null) 'fixture-later',
      });
      for (final ref in evidence) {
        final exact = await tester.runAsync(
          () => readSavedExcerpt(desktop.memory, SourceRef.fromJson(ref)),
        );
        expect(exact, isNotNull);
      }
      final answerText = turn.answer!['text'] as String;
      final requiredText = switch (scenario) {
        'ordinary' => ['allocated to Mira', 'checklist is pending'],
        'reversal' => [
          'allocation was for VX-74',
          'remains unallocated',
          'Nila owns its checklist',
        ],
        'conflicting' => [
          'only if the access check passes',
          'disputes the allocation',
          'No resolution',
        ],
        'mixed' => ['approved VX-73 assignee is Davi'],
        'redirect' => ['Mica Studio is the confirmed replacement location'],
        'missing' => ['unallocated spare', 'couldn’t verify'],
        _ => throw StateError('Unknown fixture'),
      };
      for (final text in requiredText) {
        expect(answerText, contains(text));
      }
      if (scenario == 'mixed') {
        expect(answerText, isNot(contains('VX-74 is assigned')));
      }
      expect(answerText, isNot(contains('Imani')));
      if (scenario == 'missing') {
        expect(answerText, contains('couldn’t verify'));
      }
      final counts = {
        'scenario': scenario,
        'adaptive': adaptive,
        'send_us': clock.elapsedMicroseconds,
        'mock_transport_us': providerUs,
        'measured_provider_tokens': null,
        'wire_output_estimate_utf8_div4': estimatedOutput,
        'kind': 'offline_scripted_adaptive_policy',
        'requests': requests,
        'searches': searches,
        'request_bytes': bytes,
        'writer_request_bytes': writerBytes,
        'input_token_estimate_utf8_div4': estimatedInput,
        'unique_spans': opened.length,
        'stable_handles': stableHandles,
        'reopened_citations': evidence.length,
      };
      // ignore: avoid_print
      print(jsonEncode(counts));
      final output = Platform.environment['AGP_CONVERGENCE_COUNTS'];
      if (output != null) {
        await tester.runAsync(
          () => File(output)
              .writeAsString('${jsonEncode(counts)}\n', mode: FileMode.append),
        );
      }
      await tester.pumpWidget(const SizedBox());
    });
  }
}
