import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';

import '../../../packages/agp_agent/test/support/writer_handoff.dart';
import 'desktop_integration_test.dart'
    show call, message, offlineProvider, openAiResponse;

typedef Json = Map<String, dynamic>;

void main() {
  const question = 'What was the original target for the observatory evening?';
  // The desktop's opaque IDs have a variable-width decimal random suffix.
  final desktopId = RegExp(r'd\d{16}-\d{1,10}\b');
  const intent = 'original target for the observatory evening';
  for (final (label, ask, delegate, search, eligible) in [
    ('matching label', question, intent, 'observatory evening', true),
    ('different label', question, intent, 'observatory evening', false),
    ('multiple labels', question, intent, 'observatory evening', false),
    ('aligned', question, intent, 'observatory evening', true),
    ('unrelated', question, 'summarize venue notes', 'telescope', false),
    ('identifier', question, 'AB-120', 'AB-120', false),
    (
      'ambiguous',
      'What was the original target for the observatory or school?',
      intent,
      'observatory',
      false,
    ),
    (
      'no hit',
      'What was the original target for the Zygofrax?',
      'original target for Zygofrax',
      'Zygofrax',
      true,
    ),
    ('refocus', question, intent, 'telescope', true),
    ('repeat', question, intent, 'observatory evening', true),
    ('repeat writer', question, intent, intent, true),
    ('fresh again', question, intent, 'observatory evening', true),
    ('continue', question, intent, 'observatory evening', true),
    ('stale handle', question, intent, 'observatory evening', true),
  ]) {
    test('first search desktop comparison: $label', () async {
      final metrics = <Json>[];
      final multi = ['fresh again', 'continue', 'stale handle'].contains(label);
      for (final prime in [false, true]) {
        final dir = await Directory.systemTemp.createTemp('agp-first-search-');
        final desktop = await DesktopController.open(dir);
        final sizes = <int>[];
        final normalizedSizes = <int>[];
        final selected = <Object?>[];
        var child = 0;
        String? firstHandle;
        Object? failure;
        StackTrace? trace;
        final client = MockClient((request) async {
          try {
            sizes.add(request.bodyBytes.length);
            normalizedSizes.add(
              utf8
                  .encode(request.body.replaceAll(desktopId, 'fixture-id'))
                  .length,
            );
            final json = jsonDecode(request.body) as Json;
            final input = (json['input'] as List).cast<Json>();
            final task = jsonDecode(
              input.lastWhere((i) => i['role'] == 'user')['content'] as String,
            ) as Json;
            final outputs = [
              for (final i in input)
                if (i['type'] == 'function_call_output')
                  jsonDecode(i['output'] as String) as Json,
            ];
            if (task.containsKey('currentQuestion')) {
              if (outputs.isEmpty || (multi && outputs.length == 1)) {
                child++;
                return openAiResponse(
                  call('memory_search', {
                    'query': delegate,
                    if (label == 'matching label')
                      'referents': ['Observatory evening'],
                    if (label == 'different label')
                      'referents': ['school evening'],
                    if (label == 'multiple labels')
                      'referents': ['observatory evening', 'school evening'],
                    if (label == 'continue' && child == 2)
                      'investigation_id': outputs.single['investigation_id'],
                  }, 'delegate-$child'),
                );
              }
              return openAiResponse(
                message(
                  jsonEncode({
                    'text': '',
                    'evidence': [
                      for (final s
                          in (readWriterHandoff(outputs.last)['statements']
                                      as List? ??
                                  [])
                              .take(1))
                        s['id'],
                    ],
                  }),
                ),
              );
            }
            final initial = task['untrustedInitialSearch'] as Json?;
            expect(initial != null, prime && eligible && child == 1);
            if (label == 'continue' && child == 2) {
              expect(task, contains('untrustedInvestigationHints'));
            }
            if (label == 'stale handle' && child == 2) {
              return openAiResponse(
                message(
                  jsonEncode({
                    'text': '',
                    'evidence': [firstHandle],
                  }),
                ),
              );
            }
            if (outputs.isEmpty &&
                (initial == null ||
                    ['refocus', 'repeat', 'repeat writer'].contains(label))) {
              return openAiResponse(
                call('agp_search_passages', {'query': search}, 'find'),
              );
            }
            final hits =
                ((outputs.isEmpty ? initial! : outputs.single)['hits'] as List)
                    .cast<Json>();
            if (label.startsWith('repeat') && initial != null) {
              expect(hits, initial['hits']);
            }
            if (label == 'no hit' || label == 'identifier') {
              expect(hits, isEmpty);
            }
            if (hits.isNotEmpty) {
              final id = hits.first['passage_id'] as String;
              if (child == 2) expect(id, isNot(firstHandle));
              firstHandle ??= id;
              selected.add(hits.first['source']);
            }
            return openAiResponse(
              message(
                jsonEncode({
                  'text': '',
                  'evidence': [if (hits.isNotEmpty) hits.first['passage_id']],
                  'open_questions': ['missing_original'],
                }),
              ),
            );
          } catch (e, st) {
            failure = e;
            trace = st;
            rethrow;
          }
        });
        try {
          await desktop.seedSynthetic();
          desktop.configure(offlineProvider());
          await desktop.ask(ask, client: client, primeDecisionSearch: prime);
          if (failure != null) Error.throwWithStackTrace(failure!, trace!);
          final turn = desktop.turns.single;
          if (label == 'stale handle') {
            expect(turn.reason, 'child_unread_evidence');
            expect(turn.answer, isNull);
          } else {
            expect(turn.status, RunStatus.succeeded, reason: turn.reason);
          }
          metrics.add({
            'requests': sizes.length,
            'bytes': sizes.reduce((a, b) => a + b),
            'normalizedBytes': normalizedSizes.reduce((a, b) => a + b),
            'selected': selected,
            'answer': turn.answer?['text'],
          });
        } finally {
          client.close();
          await desktop.close();
          await dir.delete(recursive: true);
        }
      }
      final saved =
          eligible && !['refocus', 'repeat', 'repeat writer'].contains(label)
          ? 1
          : 0;
      expect(
        metrics.last['requests'],
        (metrics.first['requests'] as int) - saved,
      );
      expect(metrics.last['selected'], metrics.first['selected']);
      expect(metrics.last['answer'], metrics.first['answer']);
      if (!eligible) {
        expect(
          metrics.last['normalizedBytes'],
          metrics.first['normalizedBytes'],
        );
      }
      stdout.writeln(
        '$label: ${metrics.map((m) => "${m['requests']} requests, ${m['bytes']} bytes").join(" -> ")}',
      );
    });
  }
}
