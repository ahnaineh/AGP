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

const _partyQuestion =
    'Alder Loom used to supply our cable. Which supplier did we choose for cables? '
    'What work did Alder Loom keep?';
const _transfer =
    'Mara: We are switching our cable supplier from Alder Loom to Birch Loom.';
const _approval =
    'Mara: I approved the Birch Loom purchase order for 380 dollars.';
const _retained = 'Nia: Alder Loom still handles cable warranty claims.';
const _option = 'Mara: Birch Loom is one option for the cable order.';
const _otherTopic =
    'Mara: We are switching our pump supplier from Alder Loom to Birch Loom.';
const _roleQuestion = 'Who was assigned RX-773 for maintenance?';
const _duty = 'Nia: I am assigned to maintain RX-773.';
const _spare = 'RX-737 remains in reserve.';
const _roleOriginal = '$_duty $_spare';

final _meeting = Meeting(
  id: 'writer-test',
  title: 'Archive writer test',
  startedAt: DateTime.utc(2031, 6, 1),
  timezone: 'UTC',
);

List<_Json> _input(_Json wire) => (wire['input'] as List).cast<_Json>();

_Json _toolResult(_Json wire) => jsonDecode(
  _input(wire)
          .lastWhere((part) => part['type'] == 'function_call_output')['output']
      as String,
) as _Json;

String _offer(_Json wire, String quote) =>
    (readWriterHandoff(wire)['statements'] as List).cast<_Json>().singleWhere(
          (offer) => offer['text'] == quote,
        )['id']
        as String;

_Json _claims(List<String> ids, {List<String> gaps = const []}) => message(
  jsonEncode({
    'claims': [
      for (final id in ids)
        {
          'kind': 'paraphrase',
          'evidence': [id],
        },
    ],
    'gaps': gaps,
  }),
);

_Json _discovery(int index, _Json wire, String query) => switch (index) {
  0 => call('memory_search', {'query': query}, 'delegate'),
  1 => call('agp_search_passages', {'query': query, 'limit': 5}, 'search'),
  2 => message(
    jsonEncode({
      'evidence': [
        for (final hit in _toolResult(wire)['hits'] as List<Object?>)
          (hit as _Json)['passage_id'],
      ],
      'open_questions': <String>[],
    }),
  ),
  _ => fail('Unexpected discovery request'),
};

Future<void> main() async {
  late Directory directory;
  late DesktopController desktop;

  Future<void> reopen() async {
    desktop = await DesktopController.open(directory);
    desktop.configure(offlineProvider());
  }

  Future<void> seed(String text, {int revision = 1}) =>
      desktop.importTranscript(
        meeting: _meeting,
        sourceId: 'writer-original',
        revision: revision,
        text: text,
        reason: revision == 1 ? null : 'Correct record',
      );

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('agp-writer-retry-');
    await reopen();
  });
  tearDown(() async {
    await desktop.close();
    await directory.delete(recursive: true);
  });

  test('compose independent scoped facets from opened originals before the writer', () async {
    const original =
        'Aya: The Fern Depot review was scheduled for 6 April. Lina has the spare key.';
    const moved =
        'Eli: The Fern Depot review moved to 9 April. The Fern Depot radios have no assigned custodian. '
        'Jules will collect the name tags.';
    const elsewhere =
        'Mara: Fern Deck reserved 27 stools. Omar has the spare key.';
    for (final (index, title, text) in [
      (1, 'Fern Depot agenda', original),
      (2, 'Fern Depot revised agenda', moved),
      (3, 'Fern Deck logistics', elsewhere),
    ]) {
      await desktop.importTranscript(
        meeting: Meeting(
          id: 'fern-$index',
          title: title,
          startedAt: DateTime.utc(2031, 6, index),
          timezone: 'UTC',
        ),
        sourceId: 'fern-source-$index',
        revision: 1,
        text: text,
      );
    }

    for (final (query, fragments, spans) in [
      (
        'Who has the Fern Depot spare key?',
        ['Lina has the spare key.'],
        [original],
      ),
      (
        'How many stools did Fern Depot reserve, and who is collecting the name tags there?',
        [
          'couldn’t verify how many stools',
          'Jules will collect the name tags.',
        ],
        [
          'The Fern Depot radios have no assigned custodian. Jules will collect the name tags.',
        ],
      ),
      (
        'For the Fern Depot review, what was the original date, what did it move to, and who now has custody of the radios?',
        ['6 April', '9 April', 'no assigned custodian'],
        [
          'Aya: The Fern Depot review was scheduled for 6 April.',
          'Eli: The Fern Depot review moved to 9 April.',
          'The Fern Depot radios have no assigned custodian.',
        ],
      ),
    ]) {
      var requests = 0;
      final client = MockClient((request) async {
        final index = requests++;
        expect(
          index,
          lessThan(3),
          reason: 'Resolved facets bypass the writer.',
        );
        return openAiResponse(
          _discovery(
            index,
            jsonDecode(request.body) as _Json,
            'Fern Depot Fern Deck review spare key name tags stools radios',
          ),
        );
      });
      await desktop.ask(query, client: client, primeDecisionSearch: false);
      client.close();
      expect(requests, 3, reason: query);
      final answer = desktop.turns.last.answer!;
      for (final fragment in fragments) {
        expect(answer['text'], contains(fragment));
      }
      expect(answer['text'], isNot(contains('27')));
      expect(
        answer['text'],
        isNot(contains('verify the requested event date')),
      );
      final opened = [
        for (final ref in answer['evidence'] as List)
          (await readSavedExcerpt(
            desktop.memory,
            SourceRef.fromJson(ref as _Json),
          )).excerpt.text,
      ];
      expect(opened, unorderedEquals(spans));
    }
  });

  for (final (variant, transfer, released) in [
    ('unique same-topic transfer', _transfer, true),
    ('select delegated action', _transfer, true),
    ('explicit other artifact', _transfer, false),
    ('unrelated contract', _otherTopic, false),
    ('option only', _option, false),
    ('different speaker', _transfer.replaceFirst('Mara:', 'Nia:'), false),
    ('closer unrelated contract', '$_transfer\n$_otherTopic', false),
    (
      'ambiguous same-topic suppliers',
      '$_transfer\n${_transfer.replaceAll('Birch Loom', 'Cedar Loom')}',
      false,
    ),
  ]) {
    test('party selection: $variant', () async {
      final approval = variant == 'explicit other artifact'
          ? _approval.replaceFirst('purchase order', 'pump purchase order')
          : _approval;
      const delegated = 'Ravi may place it tomorrow.';
      final selectDelegation = variant == 'select delegated action';
      final action = selectDelegation ? '$approval $delegated' : approval;
      final original = '$transfer\n$action\n$_retained';
      await seed(original);
      var requests = 0;
      final client = MockClient((request) async {
        final wire = jsonDecode(request.body) as _Json;
        final index = requests++;
        if (index < 3) {
          return openAiResponse(
            _discovery(index, wire, 'Alder Loom Birch Loom cable'),
          );
        }
        expect(index, 3);
        final result = _toolResult(wire);
        return openAiResponse(
          _claims([
            _offer(result, selectDelegation ? delegated : approval),
            _offer(result, _retained),
          ]),
        );
      });
      addTearDown(client.close);
      await desktop.ask(
        _partyQuestion,
        client: client,
        primeDecisionSearch: false,
      );
      expect(requests, 4);
      final answer = desktop.turns.single.answer!;
      expect(answer['text'], contains(_retained.split(': ').last));
      if (released) {
        expect(answer['text'], contains(_transfer.split(': ').last));
        expect(answer['text'], contains(approval.split(': ').last));
        if (selectDelegation) expect(answer['text'], contains(delegated));
      } else {
        expect(answer['text'], isNot(contains(approval.split(': ').last)));
        expect(answer['text'], isNot(contains(transfer.split(': ').last)));
        expect(answer['text'], isNot(contains(_transfer.split(': ').last)));
      }
      print('RELEASED: ${answer['text']}');
      final ref = SourceRef.fromJson(
        (answer['evidence'] as List).single as _Json,
      );
      expect(
        (await readSavedExcerpt(desktop.memory, ref)).excerpt.text,
        original,
      );
    });
  }

  for (final action in ['retry', 'corrected source', 'unissued statement']) {
    test('offline writer recovery: $action', () async {
      await seed(_roleOriginal);
      var initialRequests = 0;
      final initial = MockClient((request) async {
        final wire = jsonDecode(request.body) as _Json;
        final index = initialRequests++;
        if (index < 3) {
          return openAiResponse(_discovery(index, wire, 'RX-773'));
        }
        expect(index, 3);
        _offer(_toolResult(wire), _duty);
        throw const SocketException(
          'scripted disconnect after writer dispatch',
        );
      });
      addTearDown(initial.close);
      await desktop.ask(
        _roleQuestion,
        client: initial,
        primeDecisionSearch: false,
      );
      final turn = desktop.turns.single;
      expect(turn.status, RunStatus.failed);
      expect(turn.reason, 'provider_protocol_or_transport');
      expect(desktop.hasSavedWriterHandoff(turn.runId), isTrue);
      final saved = File(
        '${directory.path}/investigation-progress/${turn.runId}.json',
      );
      final reserved =
          (jsonDecode(saved.readAsStringSync())['tokens']
              as _Json)['estimated'];
      expect(reserved, greaterThan(0));

      if (action == 'corrected source') {
        await seed('RX-773 was issued to Reyes.', revision: 2);
      }
      await desktop.close();
      await reopen();
      expect(initialRequests, 4);
      expect(desktop.busy, isFalse);
      expect(desktop.turns.single.runId, turn.runId);
      var retryRequests = 0;
      final retry = MockClient((request) async {
        retryRequests++;
        final wire = jsonDecode(request.body) as _Json;
        expect(wire['tools'] as List? ?? [], isEmpty);
        expect(
          _input(wire).where((part) => part['type'] == 'function_call'),
          isEmpty,
        );
        final handoff = _input(wire)
            .map((part) => part['content'])
            .whereType<String>()
            .singleWhere(
              (text) => text.startsWith('{"untrustedArchiveWriterHandoff"'),
            );
        final packet = {
          'excerpts': jsonDecode(handoff)['untrustedArchiveWriterHandoff'],
        };
        return openAiResponse(
          _claims([
            if (action == 'unissued statement')
              'unissued'
            else
              _offer(packet, _duty),
          ], gaps: []),
        );
      });
      addTearDown(retry.close);

      await desktop.continueInvestigation(turn.runId, client: retry);
      expect(desktop.turns.single.runId, turn.runId);
      if (action == 'corrected source') {
        expect(desktop.hasSavedWriterHandoff(turn.runId), isFalse);
        expect(desktop.canRestartInvestigation(turn.runId), isTrue);
        expect(retryRequests, 0);
        expect(
          (jsonDecode(saved.readAsStringSync())['tokens']
              as _Json)['estimated'],
          reserved,
        );
        return;
      }

      expect(retryRequests, 1);
      if (action == 'unissued statement') {
        expect(desktop.turns.single.reason, 'unread_evidence');
        expect(desktop.turns.single.answer, isNull);
        return;
      }

      final answer = desktop.turns.single.answer!;
      expect(answer['text'], contains(_duty.split(': ').last));

      expect((answer['investigationTokens'] as _Json)['estimated'], reserved);
      print('RELEASED: ${answer['text']}');
      final ref = SourceRef.fromJson(
        (answer['evidence'] as List).single as _Json,
      );
      await desktop.close();
      await reopen();
      expect(desktop.turns.single.answer, answer);
      expect(
        (await readSavedExcerpt(desktop.memory, ref)).excerpt.text,
        _roleOriginal,
      );
      expect(saved.existsSync(), isFalse);
    });
  }
}
