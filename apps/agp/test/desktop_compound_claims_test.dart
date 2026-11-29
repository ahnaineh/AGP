import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_evidence.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';

import '../../../packages/agp_agent/test/support/writer_handoff.dart';
import 'desktop_integration_test.dart' show call, message, offlineProvider;
import 'desktop_model_led_investigation_test.dart'
    show Json, input, reply, results;

void main() {
  late Directory directory;
  late DesktopController desktop;

  Future<void> open() async {
    desktop = await DesktopController.open(directory);
    desktop.configure(offlineProvider());
  }

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('agp-compound-send-');
    await open();
  });

  tearDown(() async {
    await desktop.close();
    await directory.delete(recursive: true);
  });

  Future<String> send({
    required String question,
    required Map<String, String> originals,
    required String selectedQuote,
    required List<String> gaps,
    required Set<String> expectedQuotes,
    required String search,
  }) async {
    final meeting = Meeting(
      id: 'meeting',
      title: 'Planning review',
      startedAt: DateTime.utc(2031),
      timezone: 'UTC',
    );
    for (final entry in originals.entries) {
      await desktop.importTranscript(
        meeting: meeting,
        sourceId: entry.key,
        revision: 1,
        text: entry.value,
      );
    }
    var calls = 0;
    await desktop.ask(
      question,
      client: MockClient((request) async {
        final outputs = results(input(request));
        switch (++calls) {
          case 1:
            return reply([
              call('memory_search', {'query': search}, 'memory'),
            ]);
          case 2:
            return reply([
              call('agp_search_passages', {
                'query': search,
                'meeting_id': meeting.id,
              }, 'open'),
            ]);
          case 3:
            final hits = outputs.last['hits'] as List;
            return reply([
              message(
                jsonEncode({
                  'evidence': [for (final hit in hits) hit['passage_id']],
                  'open_questions': <Object?>[],
                }),
              ),
            ]);
          case 4:
            final handoff = readWriterHandoff(outputs.last);
            expect(handoff, isNot(contains('record_request')));
            final statements = (handoff['statements'] as List).cast<Json>();
            final selected = statements.singleWhere(
              (row) => row['text'] == selectedQuote,
            );
            return reply([
              message(
                jsonEncode({
                  'claims': [
                    {
                      'kind': 'paraphrase',
                      'evidence': [selected['id']],
                    },
                  ],
                  'gaps': gaps,
                }),
              ),
            ]);
          default:
            throw StateError('An extra provider call was dispatched');
        }
      }),
    );
    final turn = desktop.turns.last;
    expect(turn.status, RunStatus.succeeded, reason: turn.reason);
    expect(calls, 4);
    final answer = turn.answer!;
    final refs = (answer['evidence'] as List)
        .cast<Json>()
        .map(SourceRef.fromJson)
        .toList();
    await desktop.close();
    await open();
    expect(desktop.turns.last.answer!['text'], answer['text']);
    final quotes = <String>{};
    for (final ref in refs) {
      final opened = await readSavedExcerpt(desktop.memory, ref);
      final quote = originals[ref.sourceId]!.substring(
        ref.startUtf16!,
        ref.endUtf16!,
      );
      expect(opened.excerpt.text, quote);
      quotes.add(quote);
    }
    expect(quotes, expectedQuotes);
    return answer['text'] as String;
  }

  test(
    'owner, deadline and adjacent person use independent evidence',
    () async {
      const deadline = 'The violet gasket audit is due Friday at noon.';
      const unassigned = 'No one accepted responsibility.';
      const duty = 'Inez Mora will deliver the test sheet on Tuesday.';
      final answer = await send(
        question: 'Who owns the violet gasket audit, when is it due, and what separate action did Inez Mora agree to and when?',
        originals: {
          'audit': '$deadline $unassigned $duty',
          'decoy': 'The violet gasket audit checklist is due Monday. Inez Mora owns the violet gasket audit checklist.',
        },
        expectedQuotes: {deadline, unassigned, duty},
        selectedQuote: duty,
        gaps: ['owner', 'time'],
        search: 'violet gasket audit',
      );
      expect(
        answer,
        allOf(
          contains('violet gasket audit was unassigned'),
          contains('Friday at noon'),
          contains(duty),
          isNot(contains('checklist')),
          isNot(contains('couldn’t verify')),
        ),
      );
    },
  );

  test('only the replacement transfers, while a separate commitment stays', () async {
    const previous = 'We chose pallet 12 for the return order.';
    const duty = 'Nia Patel will submit the delivery receipt by Tuesday.';
    const replacement =
        'Replace pallet 12 with pallet 21 for the return order.';
    const limit = 'The pallet choice was the only change.';
    final answer = await send(
      question: 'Which pallet are we using now, which option did it replace, and what separate commitment still stands, including who and when?',
      originals: {
        'initial': '$previous $duty',
        'update': '$replacement $limit',
        'decoy':
            'Proposal: Replace pallet 12 with pallet 88 for the return order.',
      },
      expectedQuotes: {previous, duty, replacement, limit},
      selectedQuote: previous,
      gaps: ['answer', 'assignee', 'time'],
      search: 'pallet return order',
    );
    expect(
      answer,
      allOf(
        contains('replaces pallet 12 with pallet 21'),
        contains(duty),
        isNot(contains('pallet 88')),
        isNot(contains('couldn’t verify')),
      ),
    );
  });
}
