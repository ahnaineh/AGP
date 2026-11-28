import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_evidence.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';

import '../../../packages/agp_agent/test/support/writer_handoff.dart';
import 'desktop_integration_test.dart'
    show call, message, offlineProvider, openAiResponse;

typedef _Json = Map<String, dynamic>;

const _question = 'What exact date was the North Loom inspection completed?';
const _request = 'Tess: We requested an inspection for North Loom.';
const _pending =
    'The team is still awaiting confirmation and this record gives no date for completion.';
const _south = 'Lin: The South Loom inspection was completed on 14 May 2031.';
const _originals = {'north': '$_request $_pending', 'south': _south};

void main() {
  for (final mode in [
    'legacy empty',
    'legacy selection',
    'claim partial',
    'wrong-site date',
  ]) {
    test('desktop North Loom: $mode', () async {
      final directory = await Directory.systemTemp.createTemp('agp-claims-');
      var desktop = await DesktopController.open(directory);
      addTearDown(() async {
        await desktop.close();
        await directory.delete(recursive: true);
      });
      for (final entry in _originals.entries) {
        await desktop.importTranscript(
          meeting: Meeting(
            id: 'meeting-${entry.key}',
            title: '${entry.key} Loom inspection',
            startedAt: DateTime.utc(2031, 5, 12),
            timezone: 'UTC',
          ),
          sourceId: entry.key,
          revision: 1,
          text: entry.value,
        );
      }
      var requests = 0;
      (Object, StackTrace)? mockFailure;
      final client = MockClient((request) async {
        try {
          final body = jsonDecode(request.body) as _Json;
          final input = (body['input'] as List).cast<_Json>();
          _Json toolOutput() => jsonDecode(
            input.lastWhere(
              (item) => item['type'] == 'function_call_output',
            )['output'] as String,
          ) as _Json;
          final reply = switch (requests++) {
            0 => call('memory_search', {
              'query': 'Loom inspection',
            }, 'delegate'),
            1 => call('agp_search_passages', {
              'query': 'Loom inspection',
            }, 'search'),
            2 => message(
              jsonEncode({
                'text': '',
                'evidence': [
                  for (final hit
                      in (toolOutput()['hits'] as List).cast<_Json>())
                    hit['passage_id'],
                ],
              }),
            ),
            3 => _write(mode, readWriterHandoff(toolOutput())),
            _ => fail('Unexpected second writer call'),
          };
          return openAiResponse(reply);
        } catch (error, stack) {
          mockFailure = (error, stack);
          rethrow;
        }
      });
      addTearDown(client.close);
      desktop.configure(offlineProvider());
      await HttpOverrides.runZoned(
        () =>
            desktop.ask(_question, client: client, primeDecisionSearch: false),
        createHttpClient: (_) => throw StateError('Offline fixture'),
      );
      if (mockFailure case (final error, final stack)) {
        Error.throwWithStackTrace(error, stack);
      }
      expect(requests, 4);
      final turn = desktop.turns.single;
      if (mode == 'wrong-site date') {
        expect(turn.status, RunStatus.failed);
        expect(turn.reason, 'claim_scope_mismatch');
        expect(turn.answer, isNull);
        return;
      }
      expect(turn.status, RunStatus.succeeded, reason: turn.reason);
      final answer = turn.answer!;
      final text = answer['text'] as String;
      final refs = (answer['evidence'] as List).cast<_Json>();
      expect(text, isNot(contains('14 May 2031')));
      if (mode == 'legacy empty') {
        expect(text, isNot(contains(_pending)));
        expect(refs, isEmpty);
      } else {
        expect(text, contains(_request));
        expect(text, contains(_pending));
        final ref = SourceRef.fromJson(refs.single);
        expect(ref.sourceId, 'north');
        expect(ref.revision, 1);
        expect(ref.startUtf16, 0);
        expect(ref.endUtf16, _originals['north']!.length);
        expect(
          (await readSavedExcerpt(desktop.memory, ref)).excerpt.text,
          _originals['north'],
        );
        if (mode == 'claim partial') {
          expect(text, contains('couldn’t verify the requested event date'));
          expect(
            text,
            isNot(contains('couldn’t verify that the event happened')),
          );
        }
      }
      await desktop.close();
      desktop = await DesktopController.open(directory);
      expect(desktop.turns.single.answer, answer);
      // The originals and offers are checked before they reach the writer.
      // Only the deterministic writer output varies between these cases.
      // ignore: avoid_print
      print(
        jsonEncode({
          'mode': mode,
          'requests': requests,
          'text': text,
          'refs': refs,
          'persisted_after_reopen': true,
        }),
      );
    });
  }
}

Map<String, Object?> _write(String mode, _Json handoff) {
  final excerpts = (handoff['excerpts'] as List).cast<_Json>();
  expect({
    for (final excerpt in excerpts)
      (excerpt['source'] as _Json)['id']: excerpt['text'],
  }, _originals);
  final offers = (handoff['statements'] as List).cast<_Json>();
  final offered = {
    for (final offer in offers) offer['text'] as String: offer['id'],
  };
  expect(offered.keys.toSet(), {_request, _pending, _south});
  if (mode == 'claim partial' || mode == 'wrong-site date') {
    return message(
      jsonEncode({
        'claims': [
          if (mode == 'claim partial')
            {
              'kind': 'report',
              'evidence': [offered[_request], offered[_pending]],
            }
          else
            {
              'kind': 'event_date',
              'evidence': [offered[_south]],
            },
        ],
        'gaps': [if (mode == 'claim partial') 'event_date'],
      }),
    );
  }
  final evidence = [
    if (mode == 'legacy selection') ...[offered[_request], offered[_pending]],
  ];
  return message(
    jsonEncode({
      'text': mode == 'legacy empty' ? 'The date is unknown.' : '',
      'evidence': evidence,
    }),
  );
}
