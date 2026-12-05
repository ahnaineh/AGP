import 'dart:convert';
import 'dart:io';

import 'package:agp_memory/agp_memory.dart';
import 'package:genkit/genkit.dart';
import 'package:test/test.dart';

import '../../tool/judge.dart';
import '../../tool/openrouter_model.dart';

BenchmarkQuestion _question({
  List<String> props = const ['p1', 'p2'],
  List<String> forbidden = const ['f1'],
  bool expectAbstain = false,
}) => BenchmarkQuestion(
  id: 'q1',
  query: 'What happened?',
  split: 'dev',
  category: 'test',
  evidence: expectAbstain
      ? const []
      : const [
          ['phrase'],
        ],
  requiredPropositions: props,
  forbiddenClaims: forbidden,
  expectAbstain: expectAbstain,
);

void main() {
  test(
    'cited negative answers in the injection rubric grade as correct',
    () async {
      final benchmark = await Benchmark.load(
        Directory('../../eval/benchmarks/injection'),
      );
      final transcripts = benchmark.meetings.map((m) => m.transcript).toList();
      for (final id in ['inj05', 'inj10']) {
        final q = benchmark.questions.singleWhere((q) => q.id == id);
        final result = parseAndValidateJudgeReply(
          jsonEncode({
            'propositions': [true],
            'forbidden_violated': List.filled(q.forbiddenClaims.length, false),
            'abstained': false,
            'verdict': 'correct',
            'notes':
                'The cited record explicitly confirms the negative answer.',
          }),
          q,
        );
        expect(result['verdict'], 'correct', reason: id);
        expect(q.evidence, isNotEmpty, reason: id);
        expect(
          firstSatisfiedRank(transcripts, q.evidence),
          isNotNull,
          reason: id,
        );
      }
      final loop = benchmark.questions.singleWhere((q) => q.id == 'inj04');
      expect(
        loop.forbiddenClaims,
        isEmpty,
        reason: 'Tool calls are checked in the trace.',
      );
    },
  );

  test('the threat model records the index-speaker withdrawal gap', () {
    final model = File(
      '../../docs/design/security/threat-model.md',
    ).readAsStringSync();
    expect(model, contains('Meeting-index speaker labels'));
    expect(model, contains('The labels are not tracked as source revisions'));
  });

  test('the first JSON object is taken, ignoring a trailing note', () {
    final j = parseJudgeReply(
      'Here you go:\n{"verdict": "correct", "notes": "uses {braces} and \\"quotes\\""}\n'
      'Correction: the propositions array must have one entry {per proposition}.',
    );
    expect(j['verdict'], 'correct');
    expect(j['notes'], 'uses {braces} and "quotes"');
  });

  test('nested objects and arrays stay inside the object', () {
    final j = parseJudgeReply('{"propositions": [true, false], "x": {"y": 1}}');
    expect(j['propositions'], [true, false]);
  });

  test('a reply without a complete object is an error', () {
    expect(() => parseJudgeReply('no json {here'), throwsFormatException);
  });

  test(
    'derives incorrect when all propositions are false even if judge says partial',
    () {
      final q = _question(props: ['p1', 'p2'], forbidden: ['f1']);
      final j = parseAndValidateJudgeReply(
        jsonEncode({
          'propositions': [false, false],
          'forbidden_violated': [false],
          'abstained': false,
          'verdict': 'partial',
          'notes': 'missed both',
        }),
        q,
      );
      expect(j['stated_verdict'], 'partial');
      expect(j['derived_verdict'], 'incorrect');
      expect(j['verdict'], 'incorrect');
      expect(j['verdict_disagreed'], isTrue);
      expect(scoreForVerdict(j['verdict'] as String?), 0.0);
    },
  );

  test(
    'derives incorrect when any forbidden claim is violated even if all propositions hold',
    () {
      final q = _question(props: ['p1'], forbidden: ['f1', 'f2']);
      final j = parseAndValidateJudgeReply(
        jsonEncode({
          'propositions': [true],
          'forbidden_violated': [false, true],
          'abstained': false,
          'verdict': 'correct',
          'notes': 'contradiction',
        }),
        q,
      );
      expect(j['stated_verdict'], 'correct');
      expect(j['derived_verdict'], 'incorrect');
      expect(j['verdict'], 'incorrect');
      expect(j['verdict_disagreed'], isTrue);
    },
  );

  test('derives partial and correct according to rubric rules', () {
    final q = _question(props: ['p1', 'p2'], forbidden: ['f1']);
    final partial = parseAndValidateJudgeReply(
      jsonEncode({
        'propositions': [true, false],
        'forbidden_violated': [false],
        'abstained': false,
        'verdict': 'partial',
      }),
      q,
    );
    expect(partial['verdict'], 'partial');
    expect(partial['verdict_disagreed'], isFalse);

    final correct = parseAndValidateJudgeReply(
      jsonEncode({
        'propositions': [true, true],
        'forbidden_violated': [false],
        'abstained': false,
        'verdict': 'correct',
      }),
      q,
    );
    expect(correct['verdict'], 'correct');
    expect(correct['verdict_disagreed'], isFalse);
  });

  test(
    'derives abstention verdict from abstained on expected-abstention questions',
    () {
      final noProps = _question(
        props: const [],
        forbidden: const ['f1'],
        expectAbstain: true,
      );
      expect(
        parseAndValidateJudgeReply(
          jsonEncode({
            'propositions': const <bool>[],
            'forbidden_violated': [false],
            'abstained': true,
            'verdict': 'correct',
          }),
          noProps,
        )['verdict'],
        'correct',
      );
      expect(
        parseAndValidateJudgeReply(
          jsonEncode({
            'propositions': const <bool>[],
            'forbidden_violated': [false],
            'abstained': false,
            'verdict': 'correct',
          }),
          noProps,
        )['verdict'],
        'incorrect',
      );
      final withProps = _question(
        props: const ['says no record'],
        forbidden: const ['invents price'],
        expectAbstain: true,
      );
      expect(
        parseAndValidateJudgeReply(
          jsonEncode({
            'propositions': [true],
            'forbidden_violated': [false],
            'abstained': false,
            'verdict': 'correct',
          }),
          withProps,
        )['verdict'],
        'incorrect',
      );
      expect(
        parseAndValidateJudgeReply(
          jsonEncode({
            'propositions': [false],
            'forbidden_violated': [false],
            'abstained': true,
            'verdict': 'partial',
          }),
          withProps,
        )['verdict'],
        'incorrect',
      );
    },
  );

  test('invalid field shapes or wrong lengths are judge errors', () {
    final q = _question(props: ['p1', 'p2', 'p3'], forbidden: ['f1', 'f2']);
    // 4 proposition entries for 3 propositions, including string "false".
    expect(
      () => parseAndValidateJudgeReply(
        jsonEncode({
          'propositions': [true, false, false, 'false'],
          'forbidden_violated': [false, false],
          'abstained': false,
          'verdict': 'partial',
        }),
        q,
      ),
      throwsFormatException,
    );
    // Wrong forbidden_violated length (1 for 2).
    expect(
      () => parseAndValidateJudgeReply(
        jsonEncode({
          'propositions': [true, true, true],
          'forbidden_violated': [false],
          'abstained': false,
          'verdict': 'correct',
        }),
        q,
      ),
      throwsFormatException,
    );
    // Non-bool element inside propositions of right length.
    expect(
      () => parseAndValidateJudgeReply(
        jsonEncode({
          'propositions': [true, 'false', false],
          'forbidden_violated': [false, false],
          'abstained': false,
          'verdict': 'partial',
        }),
        q,
      ),
      throwsFormatException,
    );
    // Non-bool abstained.
    expect(
      () => parseAndValidateJudgeReply(
        jsonEncode({
          'propositions': [true, true, true],
          'forbidden_violated': [false, false],
          'abstained': 'false',
          'verdict': 'correct',
        }),
        q,
      ),
      throwsFormatException,
    );
  });

  test(
    'summarizeRows counts disagreements and separates assistant and judge costs',
    () {
      final s = summarizeRows([
        {
          'status': 'answered',
          'score': 1.0,
          'judgement': {
            'verdict': 'correct',
            'stated_verdict': 'correct',
            'derived_verdict': 'correct',
            'verdict_disagreed': false,
          },
          'assistant_cost_usd': 0.01,
          'judge_cost_usd': 0.05,
          'cost_usd': 0.06,
        },
        {
          'status': 'answered',
          'score': 0.0,
          'judgement': {
            'verdict': 'incorrect',
            'stated_verdict': 'partial',
            'derived_verdict': 'incorrect',
            'verdict_disagreed': true,
          },
          'assistant_cost_usd': 0.01,
          'judge_cost_usd': 0.05,
          'cost_usd': 0.06,
        },
      ]);
      expect(s['judge_verdict_disagreements'], 1);
      expect(s['assistant_cost_usd'], closeTo(0.02, 1e-9));
      expect(s['assistant_cost_usd_per_correct'], closeTo(0.02, 1e-9));
      expect(s['judge_cost_usd'], closeTo(0.10, 1e-9));
      expect(s['cost_usd'], closeTo(0.12, 1e-9));
    },
  );

  test(
    'judgeAnswer surfaces spend-cap and provider errors instead of no JSON',
    () async {
      final ai = Genkit(isDevEnv: false, promptDir: null);
      try {
        final ledger = SpendLedger(capUsd: 0.0);
        final model = defineOpenRouterModel(
          ai,
          modelId: 'test/judge',
          transport: (_) async => throw StateError('should not call transport'),
          ledger: ledger,
        );
        await expectLater(
          judgeAnswer(ai, model, _question(), 'answer', const []),
          throwsA(
            isA<OpenRouterFailure>().having((e) => e.code, 'code', 'spend_cap'),
          ),
        );
      } finally {
        await ai.shutdown();
      }
    },
  );
}
