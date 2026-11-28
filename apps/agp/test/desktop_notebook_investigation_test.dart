import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../../packages/agp_agent/test/support/writer_handoff.dart';

typedef _Json = Map<String, dynamic>;

void main() {
  for (final (scenario, priorSucceeds) in [
    ('related', false),
    ('unrelated', false),
    ('deleted', false),
    ('oversized', false),
    ('related', true),
    ('resume', true),
    ('unrelated', true),
    ('conversation with unused checkpoint', true),
    ('deleted', true),
    ('ambiguous', true),
  ]) {
    final status = priorSucceeds ? 'succeeded' : 'failed';
    test('reopened follow-up after a $status turn ($scenario)', () async {
      final directory = await Directory.systemTemp.createTemp(
        'agp-scoped-follow-up-',
      );
      addTearDown(() => directory.delete(recursive: true));
      var desktop = await DesktopController.open(directory);
      addTearDown(() => desktop.close());
      const subject = 'Moraine beacon calibration';
      const otherSubject = 'Marine beacon calibration';
      final prior = switch (scenario) {
        'oversized' => 'When did the $subject happen ${'é' * 260}?',
        'ambiguous' => 'When did the $subject or the $otherSubject happen?',
        _ => 'When did the $subject happen?',
      };
      const occurrence = 'The $subject took place on May 17, 2036.';
      const initial = 'The $subject was originally planned for April 28, 2036.';
      const distractor =
          'The original target for the $otherSubject was March 9, 2036.';
      const transcript = '$distractor\n$initial\n$occurrence';
      await desktop.importTranscript(
        meeting: Meeting(
          id: 'station-meeting',
          title: 'Maintenance committee',
          startedAt: DateTime.utc(2036, 5, 22),
          timezone: 'UTC',
        ),
        sourceId: 'station-transcript',
        revision: 1,
        text: transcript,
      );
      SourceRef span(String quote) {
        final start = transcript.indexOf(quote);
        return SourceRef(
          sourceId: 'station-transcript',
          revision: 1,
          // Include the boundary so the writer can offer a complete sentence.
          startUtf16: start == 0 ? 0 : start - 1,
          endUtf16: start + quote.length,
        );
      }

      final writer = await MemoryRun.start(desktop.memory, runId: 'notebook');
      await writer.readSource('station-transcript');
      await writer.readPage('station-notes');
      await writer.commit(
        operationId: 'station-notebook',
        pages: [
          PageDraft(
            id: 'station-notes',
            title: 'Maintenance notes',
            reason: 'Record the two workstreams',
            blocks: [
              MemoryBlock(
                id: 'other-calibration',
                heading: 'Original target for the $otherSubject',
                body: 'The $otherSubject had a provisional target.',
                evidence: [span(distractor)],
              ),
              MemoryBlock(
                id: 'calibration',
                heading: '$subject planning and completion',
                body: 'The $subject was scheduled and later completed.',
                evidence: [span(initial), span(occurrence)],
              ),
            ],
          ),
        ],
      );
      await writer.finish();

      _Json leadFor(_Json task, String blockId, SourceRef ref) {
        final blocks = (task['untrustedNotebook']['blocks'] as List)
            .cast<_Json>();
        final block = blocks.firstWhere(
          (block) => block['block_id'] == blockId,
        );
        return (block['original_leads'] as List).cast<_Json>().singleWhere(
          (lead) => jsonEncode(lead['source']) == jsonEncode(ref.toJson()),
        );
      }

      desktop.configure(
        SessionProvider(LiveProvider.openai, 'follow-up-demo', 'offline'),
      );
      const rejected = 'UNRELEASED_DRAFT from the failed child';
      String? firstInvestigation;
      final first = _OfflineModel('follow-up-demo', (call, input, wire) {
        switch (call) {
          case 0:
            return _call('memory_search', 'first', {'query': subject});
          case 1:
            final lead = leadFor(_user(input), 'calibration', span(occurrence));
            return _call('agp_expand_passage', 'open-first', {
              'passage_id': lead['passage_id'],
            });
          case 2:
            final output = _output(input);
            expect(output['text'], '\n$occurrence');
            if (priorSucceeds) {
              return _message({
                'text': occurrence,
                'evidence': [output['citation_handle']],
              });
            }
            return _message({
              'text': rejected,
              'evidence': [
                {
                  ...(output['source'] as _Json),
                  'end_utf16': span(occurrence).endUtf16! - 1,
                },
              ],
            });
          case 3:
            expect(priorSucceeds, isTrue);
            final result = _output(input);
            firstInvestigation = result['investigation_id'] as String;
            return _selectStatement(result, occurrence);
          default:
            throw StateError('Unexpected first turn model dispatch');
        }
      });
      addTearDown(first.client.close);
      await desktop.ask(prior, client: first.client);
      first.verify(priorSucceeds ? 4 : 3);
      final firstTurn = desktop.turns.single;
      expect(firstTurn.status.name, status, reason: firstTurn.reason);
      if (priorSucceeds) {
        expect(firstTurn.answer!['text'], contains(occurrence));
        expect(firstTurn.answer!['evidence'], [span(occurrence).toJson()]);
      } else {
        expect(firstTurn.reason, 'child_unread_evidence');
        expect(firstTurn.encodedAnswer, isEmpty);
      }
      await desktop.close();

      desktop = await DesktopController.open(directory);
      desktop.configure(
        SessionProvider(LiveProvider.openai, 'follow-up-demo', 'offline'),
      );
      expect(desktop.turns.single.question, prior);
      expect(desktop.turns.single.status.name, status);
      expect(desktop.turns.single.encodedAnswer, firstTurn.encodedAnswer);
      if (scenario == 'conversation with unused checkpoint') {
        const question = 'When is Christmas?';
        const answer = 'Christmas is on December 25.';
        final conversation = _OfflineModel('follow-up-demo', (call, input, _) {
          expect(call, 0);
          final task = _user(input);
          expect(task['currentQuestion'], question);
          expect(task['untrustedFollowUpToSequence'], isNull);
          final turns = (task['untrustedPriorTurns'] as List).cast<_Json>();
          expect(firstInvestigation, isNotNull);
          expect(task['untrustedAvailableInvestigations'], [
            {
              'investigation_id': firstInvestigation,
              'prior_turn': turns.single['sequence'],
            },
          ]);
          return _message({'text': answer, 'evidence': <Object?>[]});
        });
        addTearDown(conversation.client.close);
        await desktop.ask(question, client: conversation.client);
        conversation.verify(1);
        final saved = desktop.turns.last;
        expect(saved.status.name, 'succeeded', reason: saved.reason);
        expect(saved.answer!['text'], answer);
        expect(saved.answer!['evidence'], isEmpty);
        return;
      }
      if (scenario == 'deleted') {
        final writer = await desktop.chat.acquireWriter('delete-fixture');
        await desktop.chat.deleteTurn(
          writer,
          branchId: DesktopController.branch,
          runId: firstTurn.runId,
        );
        await desktop.close();
        desktop = await DesktopController.open(directory);
        desktop.configure(
          SessionProvider(LiveProvider.openai, 'follow-up-demo', 'offline'),
        );
        expect(desktop.turns, isEmpty);
      }

      final related = scenario == 'related' || scenario == 'resume';
      final clarify = !related && scenario != 'unrelated';
      final followUp = switch (scenario) {
        'unrelated' => 'What was the original target for the $otherSubject?',
        'resume' => 'When was this initially scheduled?',
        _ => 'Was that the original target?',
      };
      final fresh = _OfflineModel('follow-up-demo', (call, input, wire) {
        expect(jsonEncode(wire), isNot(contains(rejected)));
        expect(
          clarify,
          isFalse,
          reason: 'An unresolved referent needs no search',
        );
        expect(
          (wire['tools'] as List).cast<_Json>().map((tool) => tool['name']),
          isNot(contains('memory_update')),
        );
        final task = _user(input);
        switch (call) {
          case 0:
            expect(task['currentQuestion'], followUp);
            final turns = (task['untrustedPriorTurns'] as List).cast<_Json>();
            expect(turns.single['question'], prior);
            expect(turns.single['status'], status);
            expect(
              turns.single['answer'],
              priorSucceeds ? contains(occurrence) : isNull,
            );
            expect(
              task['untrustedAvailableInvestigations'],
              priorSucceeds
                  ? [
                      {
                        'investigation_id': firstInvestigation,
                        'prior_turn': turns.single['sequence'],
                      },
                    ]
                  : isNull,
            );
            expect(
              task['untrustedFollowUpToSequence'],
              related ? turns.single['sequence'] : isNull,
            );
            final blocks =
                task['untrustedNotebookOrientation']['blocks'] as List;
            expect(
              blocks.first['block_id'],
              related ? 'calibration' : 'other-calibration',
            );
            // Reproduce the live misrouting even with the corrected main
            // context. The host must carry the selected scope to the child.
            return _call('memory_search', 'fresh', {
              'query': 'original target for the $otherSubject',
              if (related) 'referents': [otherSubject],
              if (scenario == 'resume') 'investigation_id': firstInvestigation,
            });
          case 1:
            expect(task['originalQuestion'], followUp);
            expect(
              task['investigationQuery'],
              related ? isNull : 'original target for the $otherSubject',
            );
            expect(task['untrustedFollowUpReferents'], isNull);
            expect(task['untrustedPriorQuestion'], related ? prior : isNull);
            if (scenario == 'resume') {
              final hints = task['untrustedInvestigationHints'] as _Json;
              final checked = (hints['checked_passages'] as List).cast<_Json>();
              expect(
                checked.map((passage) => passage['source']),
                contains(equals(span(occurrence).toJson())),
              );
            } else {
              expect(task, isNot(contains('untrustedInvestigationHints')));
            }
            expect(task, isNot(contains('untrustedPriorTurns')));
            expect(jsonEncode(task), isNot(contains(occurrence)));
            if (!related) expect(jsonEncode(task), isNot(contains(prior)));
            final blocks = task['untrustedNotebook']['blocks'] as List;
            expect(
              blocks.first['block_id'],
              related ? 'calibration' : 'other-calibration',
            );
            final lead = related
                ? leadFor(task, 'calibration', span(initial))
                : leadFor(task, 'other-calibration', span(distractor));
            return _call('agp_expand_passage', 'open-fresh', {
              'passage_id': lead['passage_id'],
            });
          case 2:
            final output = _output(input);
            expect(output['text'], related ? '\n$initial' : distractor);
            return _message({
              'text': output['text'],
              'evidence': [output['citation_handle']],
              if (related) 'open_questions': ['replacement_terms'],
            });
          case 3:
            final result = _output(input);
            expect(
              (result['excerpts'] as List).cast<_Json>().map((e) => e['text']),
              contains(related ? '\n$initial' : distractor),
            );
            return _selectStatement(result, related ? initial : distractor);
          default:
            throw StateError('Unexpected follow-up model dispatch');
        }
      });
      addTearDown(fresh.client.close);
      await desktop.ask(followUp, client: fresh.client);
      fresh.verify(clarify ? 0 : 4);
      final saved = desktop.turns.last;
      expect(saved.status.name, 'succeeded', reason: saved.reason);
      if (clarify) {
        expect(saved.answer!['text'], 'Which event are you referring to?');
        expect(saved.answer!['evidence'], isEmpty);
        expect(saved.answer, isNot(contains('investigationCheckpoints')));
      } else {
        expect(saved.answer!['text'], contains(related ? initial : distractor));
        expect(saved.answer!['text'], isNot(contains(occurrence)));
        if (related) {
          expect(
            saved.answer!['text'],
            contains('the replacement decision and its conditions'),
          );
        }
        expect(saved.answer!['evidence'], [
          span(related ? initial : distractor).toJson(),
        ]);
      }
    });
  }

  test('offline desktop agent follows a chronology block to its original', () async {
    final directory = await Directory.systemTemp.createTemp(
      'agp-notebook-demo-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final desktop = await DesktopController.open(directory);
    addTearDown(desktop.close);
    const question =
        'When did the first ridge antenna alignment actually happen?';
    const proposal = 'A tentative slot was penciled in for 2027-04-09.';
    const occurrence =
        '📡 The crew aligned the array on 2027-04-23 using the backup mount only.';
    final transcript =
        '$proposal\n${'📻 Unrelated instrument log.\n' * 2100}$occurrence\n'
        'The next crew changed the batteries.';
    final recordedAt = DateTime.utc(2027, 4, 26);
    await desktop.importTranscript(
      meeting: Meeting(
        id: 'field-meeting',
        title: 'Field engineering retrospective',
        startedAt: recordedAt,
        timezone: 'UTC',
      ),
      sourceId: 'transcript',
      revision: 1,
      text: transcript,
    );
    final writer = await MemoryRun.start(
      desktop.memory,
      runId: 'demo-notebook',
    );
    await writer.readSource('transcript');
    await writer.readPage('field-notes');
    SourceRef span(String quote) {
      final start = transcript.indexOf(quote);
      return SourceRef(
        sourceId: 'transcript',
        revision: 1,
        startUtf16: start,
        endUtf16: start + quote.length,
      );
    }

    await writer.commit(
      operationId: 'demo-notebook',
      pages: [
        PageDraft(
          id: 'field-notes',
          title: 'Ridge antenna work',
          reason: 'Distinguish the planned and completed work',
          blocks: [
            MemoryBlock(
              id: 'proposal',
              heading: 'Alignment planning',
              body: 'The crew proposed a provisional alignment slot.',
              evidence: [span(proposal)],
            ),
            MemoryBlock(
              id: 'completion',
              heading: 'Ridge antenna alignment completion',
              body: 'The first ridge antenna alignment happened after authorization.',
              evidence: [span(occurrence)],
            ),
          ],
        ),
      ],
    );
    await writer.finish();

    // This exercises the production controller, Genkit assistant, investigator,
    // provider adapter and stores. Only the model's wire responses are scripted.
    desktop.configure(
      SessionProvider(LiveProvider.openai, 'notebook-demo', 'offline'),
    );
    var calls = 0;
    Object? scriptFailure;
    late _Json delivered;
    final client = MockClient((request) async {
      try {
        final wire = jsonDecode(request.body) as _Json;
        expect(wire['store'], isFalse);
        final input = (wire['input'] as List).cast<_Json>();
        final user = input.firstWhere(
          (item) => item['role'] == 'user',
        )['content'];
        final lastOutput = input
            .where((item) => item['type'] == 'function_call_output')
            .lastOrNull?['output'] as String?;
        final output = lastOutput == null
            ? null
            : jsonDecode(lastOutput) as _Json;
        final response = switch (calls++) {
          0 => _call('memory_search', 'investigate', {'query': user}),
          1 => _call('agp_find_pages', 'find', {
            'query': (jsonDecode(user as String) as _Json)['originalQuestion'],
          }),
          2 => _selectBlock(output!),
          3 => _openCitation(output!),
          4 => _investigatorAnswer(delivered = output!),
          5 => _assistantAnswer(readWriterHandoff(output!), delivered),
          _ => throw StateError('Unexpected model dispatch'),
        };
        if (calls == 1) expect(request.body, isNot(contains(occurrence)));
        if (calls == 2) {
          final task = jsonDecode(user as String) as _Json;
          final opening = task['untrustedNotebookOriginal'] as _Json;
          expect(opening['block_id'], 'completion');
          expect(opening['text'], contains(occurrence));
          expect(
            opening['text'],
            contains('The next crew changed the batteries.'),
          );
        }
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'model': 'notebook-demo',
              'status': 'completed',
              'usage': {'input_tokens': 3400, 'output_tokens': 120},
              'output': [response],
            }),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      } catch (error) {
        scriptFailure = error;
        rethrow;
      }
    });
    addTearDown(client.close);
    await desktop.ask(question, client: client);
    if (scriptFailure case final failure?) throw failure;

    expect(calls, 6);
    final saved = desktop.turns.single;
    expect(saved.status.name, 'succeeded', reason: saved.reason);
    final answer = saved.answer!;
    expect(answer['text'], contains('Original excerpt: “$occurrence”'));
    expect(
      answer['text'],
      contains('I couldn’t verify that the event happened'),
    );
    expect(answer['evidence'], [span(occurrence).toJson()]);
    final cited = SourceRef.fromJson(
      (answer['evidence'] as List).single as _Json,
    );
    expect(
      transcript.substring(cited.startUtf16!, cited.endUtf16!),
      occurrence,
    );
    expect(delivered['text'], occurrence);
  });
}

class _OfflineModel {
  _OfflineModel(String model, _Json Function(int, List<_Json>, _Json) script) {
    client = MockClient((request) async {
      try {
        final wire = jsonDecode(request.body) as _Json;
        expect(wire['store'], isFalse);
        final response = script(
          calls++,
          (wire['input'] as List).cast<_Json>(),
          wire,
        );
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'model': model,
              'status': 'completed',
              'usage': {'input_tokens': 3400, 'output_tokens': 120},
              'output': [response],
            }),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      } catch (error, stack) {
        failure = (error, stack);
        rethrow;
      }
    });
  }

  late final http.Client client;
  int calls = 0;
  (Object, StackTrace)? failure;

  void verify(int count) {
    if (failure case (final error, final stack)?) {
      Error.throwWithStackTrace(error, stack);
    }
    expect(calls, count);
  }
}

_Json _user(List<_Json> input) => jsonDecode(
  input.firstWhere((item) =>
      item['role'] == 'user' && (item['content'] as String).startsWith('{'))['content'] as String,
) as _Json;

_Json _output(List<_Json> input) =>
        readWriterHandoff(jsonDecode(
      input.lastWhere((item) => item['type'] == 'function_call_output')['output'] as String,
    ) as _Json);

_Json _selectBlock(_Json output) {
  final hit = (output['hits'] as List).first as _Json;
  return _call('agp_read_page', 'read', {
    'id': hit['page_id'],
    'revision': hit['revision'],
    'block_id': (hit['matching_block_ids'] as List).first,
  });
}

_Json _openCitation(_Json output) {
  final block = (output['page']['blocks'] as List).single as _Json;
  final ref = (block['evidence'] as List).single as _Json;
  return _call('agp_expand_passage', 'open', {'passage_id': ref['passage_id']});
}

_Json _investigatorAnswer(_Json output) => _message({
  'text': output['text'],
  'evidence': [output['source']],
});

_Json _assistantAnswer(_Json output, _Json delivered) {
  expect(
    readWriterHandoff(output)['excerpts'],
    contains(equals({'source': delivered['source'], 'text': delivered['text']})),
  );
  return _message({
    'temporal': {
      'intent': 'occurrence',
      'subject': 'array',
      'statements': [
        {'quote': delivered['text'], 'source': delivered['source']},
      ],
    },
  });
}

_Json _selectStatement(_Json output, String quote) {
  final statement = (output['statements'] as List).cast<_Json>().firstWhere(
    (statement) => statement['text'] == quote,
  );
  return _message({
    'text': quote,
    'evidence': [statement['id']],
  });
}

_Json _call(String tool, String id, _Json arguments) => {
  'type': 'function_call',
  'status': 'completed',
  'name': tool,
  'call_id': id,
  'arguments': jsonEncode(arguments),
};

_Json _message(_Json answer) => {
  'type': 'message',
  'role': 'assistant',
  'status': 'completed',
  'content': [
    {'type': 'output_text', 'text': jsonEncode(answer)},
  ],
};
