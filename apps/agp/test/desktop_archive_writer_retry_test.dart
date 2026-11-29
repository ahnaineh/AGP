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
    'I saw Cedarwick in the old cable notes. Which supplier did we choose for cables? '
    'What work did Cedarwick keep?';
const _transfer =
    'Tess: I support switching our cable supplier from Cedarwick to Ashprint, '
    'provided the contract meets the quoted terms.';
const _approval = 'Tess: I approve an Ashprint contract for the quoted amount.';
const _retained = 'Lin: Cedarwick still handles the existing inspection.';
const _ambiguous =
    'Tess: I support switching our cable supplier from Cedarwick to Stonecrop, '
    'provided the contract meets the quoted terms.';
const _otherTopic =
    'Tess: I support switching our lift supplier from Cedarwick to Ashprint, '
    'provided the contract meets the quoted terms.';

const _roleQuestion = 'Was NX-70 assigned to someone? Give me more context.';
const _duty = 'Iris: I approve moving NX-61 once Kea signs the access form.';
const _spare = 'NX-70 remains in reserve.';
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

  for (final (variant, transfer, released) in [
    ('unique same-topic transfer', _transfer, true),
    ('unrelated contract', _otherTopic, false),
    (
      'longer prior name',
      _transfer.replaceFirst('Cedarwick', 'Cedarwick East'),
      false,
    ),
    ('competing suppliers', '$_transfer\n$_ambiguous', false),
    (
      'different approving speaker',
      _transfer.replaceFirst('Tess:', 'Oli:'),
      false,
    ),
  ]) {
    test('party selection: $variant', () async {
      final original = '$transfer\n$_approval\n$_retained';
      await seed(original);
      var requests = 0;
      final client = MockClient((request) async {
        final wire = jsonDecode(request.body) as _Json;
        final index = requests++;
        if (index < 3) {
          return openAiResponse(
            _discovery(index, wire, 'Cedarwick Ashprint cable'),
          );
        }
        expect(index, 3);
        final result = _toolResult(wire);
        return openAiResponse(
          _claims([_offer(result, _approval), _offer(result, _retained)]),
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
        expect(answer['text'], contains(_transfer));
        expect(answer['text'], contains(_approval));
      } else {
        expect(answer['text'], isNot(contains(_approval)));
      }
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
          return openAiResponse(_discovery(index, wire, 'NX-70'));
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
        await seed('NX-70 was issued to Reyes.', revision: 2);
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
          _claims(
            [
              if (action == 'unissued statement')
                'unissued'
              else
                _offer(packet, _duty),
            ],
            gaps: ['owner'],
          ),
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
      expect(answer['text'], contains(_roleOriginal));
      expect(answer['text'], contains('couldn’t verify who owns'));
      expect((answer['investigationTokens'] as _Json)['estimated'], reserved);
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
