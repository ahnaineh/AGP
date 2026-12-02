import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:genkit/genkit.dart';
import 'package:test/test.dart';

import '../../tool/cassette.dart';
import '../../tool/openrouter_model.dart';

String _completion(String text, {double cost = 0.001}) => jsonEncode({
  'choices': [
    {
      'message': {'role': 'assistant', 'content': text},
      'finish_reason': 'stop',
    },
  ],
  'usage': {'prompt_tokens': 10, 'completion_tokens': 2, 'cost': cost},
});

Future<String> _ask(
  ChatTransport transport,
  SpendLedger ledger,
  String question, {
  Duration Function(int)? backoff,
}) async {
  final ai = Genkit(isDevEnv: false, promptDir: null);
  try {
    final model = backoff == null
        ? defineOpenRouterModel(
            ai,
            modelId: 'test/model',
            transport: transport,
            ledger: ledger,
          )
        : defineOpenRouterModel(
            ai,
            modelId: 'test/model',
            transport: transport,
            ledger: ledger,
            backoff: backoff,
          );
    final r = await ai.generate<Object?, dynamic>(
      model: model,
      messages: [
        Message(
          role: Role.user,
          content: [TextPart(text: question)],
        ),
      ],
    );
    return r.text;
  } finally {
    await ai.shutdown();
  }
}

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('cassette-'));
  tearDown(() => dir.delete(recursive: true));

  test(
    'a replay serves recorded answers and spend without a network',
    () async {
      var live = 0;
      final record = QuestionTape.record('q1', (body) async {
        live++;
        return (status: 200, body: _completion('answer $live'));
      });
      final recordedLedger = SpendLedger(capUsd: 1);
      expect(await _ask(record.transport, recordedLedger, 'hello'), 'answer 1');
      final files = RunFiles('${dir.path}/run.json')
        ..add(record, record.trace())
        ..write();

      final replay = QuestionTape.replay(
        'q1',
        readCassette(files.cassette)['q1']!,
      );
      final replayLedger = SpendLedger(capUsd: 1);
      expect(await _ask(replay.transport, replayLedger, 'hello'), 'answer 1');
      replay.checkComplete();
      expect(live, 1);
      expect(replayLedger.spentUsd, recordedLedger.spentUsd);
      final trace = replay.trace();
      expect(
        (trace['calls']! as List).single,
        containsPair('model', 'test/model'),
      );
      expect((trace['last_request_messages']! as Map)['test/model'], [
        {'role': 'user', 'content': 'hello'},
      ]);
    },
  );

  test('a changed request is reported as a divergence', () async {
    final record = QuestionTape.record(
      'q1',
      (_) async => (status: 200, body: _completion('yes')),
    );
    await _ask(record.transport, SpendLedger(capUsd: 1), 'original');
    final replay = QuestionTape.replay('q1', record.exchanges);
    // The model call fails; the tape keeps the reason.
    expect(await _ask(replay.transport, SpendLedger(capUsd: 1), 'changed'), '');
    expect(replay.divergence?.reason, 'request differs');
    expect(replay.checkComplete, throwsA(isA<ReplayDivergence>()));
  });

  test('a recorded timeout and retry replay in the same order', () async {
    var calls = 0;
    final record = QuestionTape.record('q1', (_) async {
      if (calls++ == 0) throw TimeoutException('slow');
      return (status: 200, body: _completion('after retry'));
    });
    expect(
      await _ask(record.transport, SpendLedger(capUsd: 1), 'q'),
      'after retry',
    );
    expect(record.exchanges.map((e) => e.status), [null, 200]);
    final replay = QuestionTape.replay('q1', record.exchanges);
    expect(
      await _ask(
        replay.transport,
        SpendLedger(capUsd: 1),
        'q',
        backoff: (_) => Duration.zero,
      ),
      'after retry',
    );
    replay.checkComplete();
  });

  test('a replay that stops early is incomplete', () async {
    final record = QuestionTape.record(
      'q1',
      (_) async => (status: 200, body: _completion('one')),
    );
    await _ask(record.transport, SpendLedger(capUsd: 1), 'a');
    await _ask(record.transport, SpendLedger(capUsd: 1), 'b');
    final replay = QuestionTape.replay('q1', record.exchanges);
    await _ask(replay.transport, SpendLedger(capUsd: 1), 'a');
    expect(replay.checkComplete, throwsA(isA<ReplayDivergence>()));
  });
}
