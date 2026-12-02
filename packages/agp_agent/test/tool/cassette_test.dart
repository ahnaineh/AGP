import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp_agent/agp_agent.dart' show ProviderCredential, LiveProvider;
import 'package:genkit/genkit.dart';
import 'package:http/http.dart' as http;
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
  test('the recording boundary blocks a key in a judge request', () async {
    const key = 'sk-or-v1-offline-judge-request-canary';
    final tape = QuestionTape.record(
      'q1',
      (_) async => fail('No credential-bearing HTTP request should be sent'),
      credential: ProviderCredential(LiveProvider.openrouter, key),
    );
    final body = jsonEncode({
      'messages': [
        {'role': 'user', 'content': 'Grade the answer $key'},
      ],
    });
    final blocked = throwsA(
      isA<OpenRouterFailure>().having(
        (e) => e.code,
        'code',
        credentialInRequest,
      ),
    );
    await expectLater(tape.transportFor('judge')(body), blocked);
    expect(tape.exchanges.single.request, isNull);
    expect(tape.exchanges.single.status, isNull);
    expect(unknownCharges(tape.exchanges), 0);
    expect(jsonEncode(tape.trace()), isNot(contains(key)));
    expect(jsonEncode(tape.exchanges.single.toJson()), isNot(contains(key)));
    final replay = QuestionTape.replay('q1', tape.exchanges);
    await expectLater(replay.transportFor('judge')(body), blocked);
    expect(jsonEncode(replay.trace()), isNot(contains(key)));
    replay.checkComplete();
  });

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
      expect((trace['conversation']! as Map)['agent'], [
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
    // A live run stops after a timeout; recordings made before that rule
    // retried, and replay that order.
    expect(
      await _ask(
        record.transport,
        SpendLedger(capUsd: 1, stopOnUnknownCharge: false),
        'q',
      ),
      'after retry',
    );
    expect(record.exchanges.map((e) => e.status), [null, 200]);
    final replay = QuestionTape.replay('q1', record.exchanges);
    expect(
      await _ask(
        replay.transport,
        SpendLedger(capUsd: 1, stopOnUnknownCharge: false),
        'q',
        backoff: (_) => Duration.zero,
      ),
      'after retry',
    );
    replay.checkComplete();
  });

  test('a network error is recorded and replayed as a failure', () async {
    var calls = 0;
    final record = QuestionTape.record('q1', (_) async {
      if (calls++ == 0) throw const SocketException('connection reset');
      return (status: 200, body: _completion('unused'));
    });
    // The first call fails; the model call fails with it.
    expect(await _ask(record.transport, SpendLedger(capUsd: 1), 'q'), '');
    expect(record.exchanges.single.status, isNull);
    expect(record.exchanges.single.error, contains('SocketException'));
    final replay = QuestionTape.replay('q1', record.exchanges);
    expect(await _ask(replay.transport, SpendLedger(capUsd: 1), 'q'), '');
    replay.checkComplete();
    expect(replay.divergence, isNull);
  });

  test('a replay ignores the spend cap of the replaying run', () async {
    final record = QuestionTape.record(
      'q1',
      (_) async => (status: 200, body: _completion('paid', cost: 5)),
    );
    await _ask(record.transport, SpendLedger(capUsd: 10), 'q');
    await _ask(record.transport, SpendLedger(capUsd: 10), 'q');
    final replay = QuestionTape.replay('q1', record.exchanges);
    // eval_answers gives replays an effectively unlimited cap.
    final ledger = SpendLedger(capUsd: 1e9);
    await _ask(replay.transport, ledger, 'q');
    await _ask(replay.transport, ledger, 'q');
    replay.checkComplete();
    expect(ledger.spentUsd, 10);
  });

  test('an unreadable 200 body is traced as raw text, not thrown', () {
    final tape = QuestionTape.record('q1', (_) async => throw StateError(''))
      ..exchanges.add(
        Exchange(
          sequence: 0,
          hash: 'x',
          role: 'agent',
          status: 200,
          body: 'not json',
          latencyMs: 1,
        ),
      );
    final call = (tape.trace()['calls']! as List).single as Map;
    expect(call['response'], {'unparseable_body': 'not json'});
    // A 200 response with no readable cost has an unknown price, not zero.
    expect(exchangeCost(tape.exchanges.single), isNull);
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

  test('a flipped exchange role is reported as a divergence', () async {
    final record = QuestionTape.record(
      'q1',
      (_) async => (status: 200, body: _completion('yes')),
    );
    await _ask(record.transportFor('agent'), SpendLedger(capUsd: 1), 'q');
    final flipped = [
      Exchange.fromJson({...record.exchanges.single.toJson(), 'role': 'judge'}),
    ];
    final replay = QuestionTape.replay('q1', flipped);
    expect(
      await _ask(replay.transportFor('agent'), SpendLedger(capUsd: 1), 'q'),
      '',
    );
    expect(replay.divergence?.reason, contains('role differs'));
    expect(replay.checkComplete, throwsA(isA<ReplayDivergence>()));
  });

  test('cassette header and per-question records round-trip', () {
    final files = RunFiles('${dir.path}/meta.json')
      ..setHeader(
        CassetteHeader(
          benchmark: 'mini',
          benchmarkHash: 'abc123',
          splits: ['dev', 'test'],
          capUsd: 0.5,
          questionIds: ['q1', 'q2'],
        ),
      )
      ..addQuestion(
        RecordedQuestion(
          id: 'q1',
          split: 'dev',
          startingSpentUsd: 0.0,
          status: 'answered',
          answer: 'Two dollars.',
          answerStatus: 'answered',
          citations: const [],
          judgement: const {'verdict': 'correct'},
          score: 1.0,
          groundedCitations: true,
        ),
      )
      ..write();
    final data = readCassetteData(files.cassette);
    expect(data.header?.benchmarkHash, 'abc123');
    expect(data.header?.capUsd, 0.5);
    expect(data.header?.questionIds, ['q1', 'q2']);
    expect(data.questions['q1']?.startingSpentUsd, 0.0);
    expect(data.questions['q1']?.answer, 'Two dollars.');
    expect(data.questions['q1']?.groundedCitations, isTrue);
  });

  test(
    'a transport error is thrown identically when recorded and replayed',
    () async {
      final record = QuestionTape.record(
        'q1',
        (_) async => throw const SocketException('connection reset'),
      );
      Object? live, replayed;
      try {
        await record.transportFor('judge')('{}');
      } on Object catch (e) {
        live = e;
      }
      final replay = QuestionTape.replay('q1', record.exchanges);
      try {
        await replay.transportFor('judge')('{}');
      } on Object catch (e) {
        replayed = e;
      }
      expect(live, isA<RecordedTransportError>());
      expect(replayed, isA<RecordedTransportError>());
      expect('$replayed', '$live');
      expect(replay.divergence, isNull);
    },
  );

  test('a response without a reported cost has an unknown price', () async {
    Exchange exchange(int? status, String? body) => Exchange(
      sequence: 0,
      hash: 'x',
      role: 'agent',
      status: status,
      body: body,
      latencyMs: 1,
    );
    final unpriced = jsonEncode({
      'choices': [
        {
          'message': {'role': 'assistant', 'content': 'hi'},
          'finish_reason': 'stop',
        },
      ],
      'usage': {'prompt_tokens': 10, 'completion_tokens': 2},
    });
    expect(exchangeCost(exchange(200, unpriced)), isNull);
    expect(exchangeCost(exchange(200, _completion('x', cost: 0.5))), 0.5);
    // No response: counted as an unknown charge, not priced.
    expect(exchangeCost(exchange(null, null)), 0);
    expect(unknownCharges([exchange(null, null), exchange(200, unpriced)]), 1);
    expect(
      sumExchangeCosts([
        exchange(200, _completion('x')),
        exchange(200, unpriced),
      ]),
      isNull,
    );

    final ledger = SpendLedger(capUsd: 1);
    await _ask((_) async => (status: 200, body: unpriced), ledger, 'q');
    expect(ledger.toJson()['spent_usd'], isNull);
    expect(ledger.spentLabel, 'n/a');
  });

  test('restored replay spend counts toward the cap, not the run', () async {
    final ledger = SpendLedger(capUsd: 1)..capSpentUsd = 0.9;
    await _ask(
      (_) async => (status: 200, body: _completion('x', cost: 0.2)),
      ledger,
      'q',
    );
    expect(ledger.spentUsd, closeTo(0.2, 1e-9));
    expect(ledger.toJson()['spent_usd'], closeTo(0.2, 1e-9));
    // 0.9 restored + 0.2 spent is over the cap: the next call is refused
    // before it is sent.
    var sent = 0;
    final reply = await _ask(
      (_) async {
        sent++;
        return (status: 200, body: _completion('x'));
      },
      ledger,
      'q',
    );
    expect(reply, '');
    expect(sent, 0);
  });

  test(
    'every response is charged before a retry, and the cap sees it',
    () async {
      // A provider error inside an HTTP 200 that still reports a cost.
      final billedError = jsonEncode({
        'error': {'message': 'overloaded'},
        'usage': {'cost': 0.75},
      });
      var sent = 0;
      final ledger = SpendLedger(capUsd: 0.5);
      final tape = QuestionTape.record('q', (_) async {
        sent++;
        return (status: 200, body: billedError);
      });
      await _ask(
        tape.transportFor('agent'),
        ledger,
        'q',
        backoff: (_) => Duration.zero,
      );
      // 0.75 >= 0.50: the retries are refused before they are sent.
      expect(sent, 1);
      expect(ledger.spentUsd, 0.75);
      expect(sumExchangeCosts(tape.exchanges), ledger.spentUsd);

      // A malformed 200 has an unknown price in the row and the ledger alike.
      final malformed = SpendLedger(capUsd: 5);
      final tape2 = QuestionTape.record(
        'q',
        (_) async => (status: 200, body: 'not json'),
      );
      await _ask(tape2.transportFor('agent'), malformed, 'q');
      expect(sumExchangeCosts(tape2.exchanges), isNull);
      expect(malformed.toJson()['spent_usd'], isNull);
    },
  );

  test('a request with no response is an unknown charge', () async {
    final ledger = SpendLedger(capUsd: 1);
    final tape = QuestionTape.record(
      'q',
      (_) async => throw http.ClientException('Connection closed'),
    );
    await _ask(tape.transportFor('agent'), ledger, 'q');
    expect(unknownCharges(tape.exchanges), 1);
    expect(ledger.toJson()['unknown_charges'], 1);
    expect(ledger.spentLabel, r'$0.000 (known charges)');
  });

  test('structural cassette defects are reported, not merged', () {
    final file = File('${dir.path}/bad.cassette.jsonl.gz');
    final lines = [
      {'type': 'header', 'benchmark_hash': 'h'},
      {'type': 'question', 'question': 'q1', 'split': 'dev'},
      {'type': 'question', 'question': 'q1', 'split': 'dev'},
      for (final seq in [5, 6])
        {
          'question': 'q1',
          'seq': seq,
          'sha256': 'x',
          'role': 'agent',
          'status': 200,
          'body': '{}',
          'latency_ms': 1,
        },
    ];
    file.writeAsBytesSync(
      gzip.encode(utf8.encode('${lines.map(jsonEncode).join('\n')}\n')),
    );
    final problems = strictFormatProblems(readCassetteData(file));
    expect(problems, contains(startsWith('DuplicateRecord(q1')));
    expect(problems, contains(startsWith('ExchangeSequence(q1')));
    expect(problems, contains('MissingMetadata(q1: starting_spent_usd)'));
  });

  test('the cap total is exact: ten 0.01 charges reach a 0.10 cap', () async {
    final ledger = SpendLedger(capUsd: 0.1);
    var sent = 0;
    ChatTransport costing(double cost) => (_) async {
      sent++;
      return (status: 200, body: _completion('x', cost: cost));
    };
    for (var i = 0; i < 10; i++) {
      await _ask(costing(0.01), ledger, 'q$i');
    }
    expect(sent, 10);
    // A float sum stays at 0.09999999999999999 and lets this one through.
    expect(await _ask(costing(0.5), ledger, 'q10'), '');
    expect(sent, 10);
  });

  test(
    'an unpriced or unanswered live request counts as a fixed bound',
    () async {
      var sent = 0;
      Future<({int status, String body})> counted() async {
        sent++;
        return (status: 200, body: _completion('x'));
      }

      final unpriced = jsonEncode({
        'choices': [
          {
            'message': {'role': 'assistant', 'content': 'hi'},
            'finish_reason': 'stop',
          },
        ],
        'usage': {'prompt_tokens': 10, 'completion_tokens': 2},
      });
      const bound = SpendLedger.unknownChargeUsd;
      // Under a cap of one bound, an unpriced response stops the run.
      final tight = SpendLedger(capUsd: bound);
      await _ask((_) async => (status: 200, body: unpriced), tight, 'q');
      expect(await _ask((_) => counted(), tight, 'q'), '');
      expect(sent, 0);

      // With headroom, each timed-out attempt counts one bound and the run
      // goes on.
      var timeouts = 0;
      final roomy = SpendLedger(capUsd: 1);
      await _ask(
        (_) async {
          timeouts++;
          throw TimeoutException('slow');
        },
        roomy,
        'q',
        backoff: (_) => Duration.zero,
      );
      expect(timeouts, greaterThan(0));
      expect(roomy.capSpentMicros, timeouts * SpendLedger.toMicros(bound));
      expect(await _ask((_) => counted(), roomy, 'q'), isNot(''));
      expect(sent, 1);

      // Replays of recordings made before this rule count them as zero.
      final legacy = SpendLedger(capUsd: bound, stopOnUnknownCharge: false);
      await _ask((_) async => (status: 200, body: unpriced), legacy, 'q');
      await _ask((_) => counted(), legacy, 'q');
      expect(sent, 2);
    },
  );
}
