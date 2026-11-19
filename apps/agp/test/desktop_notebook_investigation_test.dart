import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

typedef _Json = Map<String, dynamic>;

void main() {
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
        final user = input.singleWhere(
          (item) => item['role'] == 'user',
        )['content'];
        final lastOutput = input.last['output'] as String?;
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
          5 => _assistantAnswer(output!, delivered),
          _ => throw StateError('Unexpected model dispatch'),
        };
        if (calls < 5) expect(request.body, isNot(contains(occurrence)));
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'model': 'notebook-demo',
              'status': 'completed',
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
  expect(output['excerpts'], [
    {'source': delivered['source'], 'text': delivered['text']},
  ]);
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
