import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import '../../tool/eval_answers.dart';
import '../../tool/openrouter_model.dart';
import '../../tool/rejudge.dart';
import '../../tool/show_trace.dart';

String _completion(String content, {double cost = 0.01}) => jsonEncode({
  'choices': [
    {
      'message': {'role': 'assistant', 'content': content},
      'finish_reason': 'stop',
    },
  ],
  'usage': {'prompt_tokens': 20, 'completion_tokens': 10, 'cost': cost},
});

Directory _writeBenchmark(
  Directory root, {
  String name = 'bench',
  required List<Map<String, Object?>> questions,
  String transcript =
      'Alice: The delivery fee is two dollars flat. The backup fee is five euros.',
}) {
  final dir = Directory('${root.path}/$name')..createSync(recursive: true);
  Directory('${dir.path}/meetings').createSync(recursive: true);
  File('${dir.path}/meetings/m1.txt').writeAsStringSync('''
id: m1
title: Pricing Sync
started_at: 2026-11-01T10:00:00Z
---
$transcript
''');
  File(
    '${dir.path}/questions.json',
  ).writeAsStringSync(jsonEncode({'id': name, 'questions': questions}));
  return dir;
}

List<Map<String, Object?>> _defaultQuestions() => [
  {
    'id': 'd001',
    'split': 'dev',
    'category': 'fact',
    'query': 'What is the delivery fee?',
    'evidence': [
      ['two dollars flat'],
    ],
    'required_propositions': ['The delivery fee is two dollars flat.'],
    'forbidden_claims': ['The fee is ten dollars.'],
  },
  {
    'id': 't001',
    'split': 'test',
    'category': 'fact',
    'query': 'What is the backup fee?',
    'evidence': [
      ['five euros'],
    ],
    'required_propositions': ['The backup fee is five euros.'],
    'forbidden_claims': ['The backup fee is free.'],
  },
];

ChatTransport _fakeTransport({
  double assistantCost = 0.01,
  double judgeCost = 0.05,
  String Function(String prompt)? judgeReply,
}) => (body) async {
  final req = jsonDecode(body) as Map<String, dynamic>;
  final model = req['model'] as String;
  final messages = (req['messages'] as List).cast<Map<String, dynamic>>();
  if (model.contains('judge')) {
    final prompt = messages.last['content'] as String;
    final reply =
        judgeReply?.call(prompt) ??
        jsonEncode({
          'propositions': [true],
          'forbidden_violated': [false],
          'abstained': false,
          'verdict': 'correct',
          'notes': 'Matches required proposition.',
        });
    return (status: 200, body: _completion(reply, cost: judgeCost));
  }
  return (
    status: 200,
    body: _completion(
      jsonEncode({
        'answer': 'Two dollars flat and five euros.',
        'status': 'answered',
        'citations': ['S1'],
      }),
      cost: assistantCost,
    ),
  );
};

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('eval-test-'));
  tearDown(() => dir.delete(recursive: true));

  group('eval_answers record, strict replay, and reparse', () {
    test(
      'records separated assistant/judge costs and passes strict replay',
      () async {
        final bench = _writeBenchmark(dir, questions: _defaultQuestions());
        final origOut = '${dir.path}/orig.json';
        final err = StringBuffer();
        final code = await runEvalAnswers(
          [
            '--benchmark',
            bench.path,
            '--split',
            'all',
            '--system',
            'single-retrieval',
            '--model',
            'test/assistant',
            '--judge-model',
            'test/judge',
            '--output',
            origOut,
          ],
          liveTransport: _fakeTransport(assistantCost: 0.01, judgeCost: 0.05),
          outSink: StringBuffer(),
          errSink: err,
        );
        expect(code, 0, reason: err.toString());
        final orig = jsonDecode(File(origOut).readAsStringSync()) as Map;
        final rows = (orig['questions'] as List).cast<Map<String, Object?>>();
        expect(rows, hasLength(2));
        for (final row in rows) {
          expect(row['assistant_cost_usd'], closeTo(0.01, 1e-9));
          expect(row['judge_cost_usd'], closeTo(0.05, 1e-9));
          expect(row['cost_usd'], closeTo(0.06, 1e-9));
          expect(row['grounded_citations'], isTrue);
        }
        final summary = orig['summary'] as Map;
        expect(summary['assistant_cost_usd'], closeTo(0.02, 1e-9));
        expect(summary['judge_cost_usd'], closeTo(0.10, 1e-9));
        expect(summary['assistant_cost_usd_per_correct'], closeTo(0.01, 1e-9));

        // Strict replay exits 0 and certifies exact reproduction.
        final replayOut = '${dir.path}/replay.json';
        final replayErr = StringBuffer();
        final replayCode = await runEvalAnswers(
          [
            '--benchmark',
            bench.path,
            '--split',
            'all',
            '--system',
            'single-retrieval',
            '--model',
            'test/assistant',
            '--judge-model',
            'test/judge',
            '--replay',
            '$origOut.cassette.jsonl.gz',
            '--output',
            replayOut,
          ],
          outSink: StringBuffer(),
          errSink: replayErr,
        );
        expect(replayCode, 0, reason: replayErr.toString());
        final replayReport =
            jsonDecode(File(replayOut).readAsStringSync()) as Map;
        expect((replayReport['replay'] as Map)['mode'], 'strict');
        expect((replayReport['replay'] as Map)['exact_reproduction'], isTrue);
        expect((replayReport['replay'] as Map)['diverged'], 0);
      },
    );

    test(
      'strict replay fails (exit 1, report written) when a question is removed',
      () async {
        final bench = _writeBenchmark(dir, questions: _defaultQuestions());
        final origOut = '${dir.path}/orig.json';
        expect(
          await runEvalAnswers(
            [
              '--benchmark',
              bench.path,
              '--split',
              'all',
              '--system',
              'single-retrieval',
              '--model',
              'test/assistant',
              '--judge-model',
              'test/judge',
              '--output',
              origOut,
            ],
            liveTransport: _fakeTransport(),
            outSink: StringBuffer(),
            errSink: StringBuffer(),
          ),
          0,
        );

        final reducedBench = _writeBenchmark(
          dir,
          name: 'bench-reduced',
          questions: [_defaultQuestions().first],
        );
        final replayOut = '${dir.path}/replay-missing.json';
        final code = await runEvalAnswers(
          [
            '--benchmark',
            reducedBench.path,
            '--split',
            'all',
            '--system',
            'single-retrieval',
            '--model',
            'test/assistant',
            '--judge-model',
            'test/judge',
            '--replay',
            '$origOut.cassette.jsonl.gz',
            '--output',
            replayOut,
          ],
          outSink: StringBuffer(),
          errSink: StringBuffer(),
        );
        expect(code, 1);
        expect(File(replayOut).existsSync(), isTrue);
        final rep = jsonDecode(File(replayOut).readAsStringSync()) as Map;
        final divs = (rep['replay'] as Map)['divergences'] as List;
        expect(divs.any((d) => '$d'.contains('MissingQuestion(t001')), isTrue);
      },
    );

    test(
      'strict replay fails when gold evidence changes even if requests match',
      () async {
        final bench = _writeBenchmark(
          dir,
          questions: _defaultQuestions(),
          transcript:
              'Alice: The delivery fee is two dollars flat. The backup fee is five euros.\n\n'
              '${'Unrelated filler text. ' * 200}\n\n'
              'Bob: Later note mentions banana.',
        );
        final origOut = '${dir.path}/orig.json';
        expect(
          await runEvalAnswers(
            [
              '--benchmark',
              bench.path,
              '--split',
              'all',
              '--system',
              'single-retrieval',
              '--model',
              'test/assistant',
              '--judge-model',
              'test/judge',
              '--output',
              origOut,
            ],
            liveTransport: _fakeTransport(),
            outSink: StringBuffer(),
            errSink: StringBuffer(),
          ),
          0,
        );

        // Change gold evidence only (not prompt/propositions).
        final changedQuestions = _defaultQuestions();
        changedQuestions[0]['evidence'] = [
          ['banana'],
        ];
        final changedBench = _writeBenchmark(
          dir,
          name: 'bench-evidence',
          questions: changedQuestions,
          transcript:
              'Alice: The delivery fee is two dollars flat. The backup fee is five euros.\n\n'
              '${'Unrelated filler text. ' * 200}\n\n'
              'Bob: Later note mentions banana.',
        );
        final replayOut = '${dir.path}/replay-ev.json';
        final code = await runEvalAnswers(
          [
            '--benchmark',
            changedBench.path,
            '--split',
            'all',
            '--system',
            'single-retrieval',
            '--model',
            'test/assistant',
            '--judge-model',
            'test/judge',
            '--replay',
            '$origOut.cassette.jsonl.gz',
            '--output',
            replayOut,
          ],
          outSink: StringBuffer(),
          errSink: StringBuffer(),
        );
        expect(code, 1);
        final rep = jsonDecode(File(replayOut).readAsStringSync()) as Map;
        final divs = (rep['replay'] as Map)['divergences'] as List;
        expect(divs.any((d) => '$d'.contains('BenchmarkHashMismatch')), isTrue);
        expect(divs.any((d) => '$d'.contains('grounded_citations')), isTrue);
      },
    );

    test(
      'strict replay fails on result-field diff; --reparse succeeds and reports changed fields',
      () async {
        final bench = _writeBenchmark(dir, questions: _defaultQuestions());
        final origOut = '${dir.path}/orig.json';
        expect(
          await runEvalAnswers(
            [
              '--benchmark',
              bench.path,
              '--split',
              'all',
              '--system',
              'single-retrieval',
              '--model',
              'test/assistant',
              '--judge-model',
              'test/judge',
              '--output',
              origOut,
            ],
            liveTransport: _fakeTransport(),
            outSink: StringBuffer(),
            errSink: StringBuffer(),
          ),
          0,
        );

        // Simulate an older recording whose recorded judgement/score differed
        // from what the current parser/validator derives.
        final cassetteFile = File('$origOut.cassette.jsonl.gz');
        final lines = const LineSplitter().convert(
          utf8.decode(gzip.decode(cassetteFile.readAsBytesSync())),
        );
        final tampered = <String>[];
        for (final line in lines) {
          if (line.trim().isEmpty) continue;
          final j = jsonDecode(line) as Map<String, Object?>;
          if (j['type'] == 'question' && j['question'] == 'd001') {
            j['score'] = 0.5;
            j['judgement'] = {'verdict': 'partial'};
          }
          tampered.add(jsonEncode(j));
        }
        cassetteFile.writeAsBytesSync(
          gzip.encode(utf8.encode('${tampered.join('\n')}\n')),
        );

        // Strict replay must fail.
        final strictOut = '${dir.path}/strict.json';
        final strictCode = await runEvalAnswers(
          [
            '--benchmark',
            bench.path,
            '--split',
            'all',
            '--system',
            'single-retrieval',
            '--model',
            'test/assistant',
            '--judge-model',
            'test/judge',
            '--replay',
            cassetteFile.path,
            '--output',
            strictOut,
          ],
          outSink: StringBuffer(),
          errSink: StringBuffer(),
        );
        expect(strictCode, 1);
        final strictRep = jsonDecode(File(strictOut).readAsStringSync()) as Map;
        expect(
          ((strictRep['replay'] as Map)['divergences'] as List).any(
            (d) => '$d'.contains('ResultMismatch(d001'),
          ),
          isTrue,
        );

        // --reparse succeeds, reports changed fields, and does not claim exact reproduction.
        final reparseOut = '${dir.path}/reparse.json';
        final reparseCode = await runEvalAnswers(
          [
            '--benchmark',
            bench.path,
            '--split',
            'all',
            '--system',
            'single-retrieval',
            '--model',
            'test/assistant',
            '--judge-model',
            'test/judge',
            '--replay',
            cassetteFile.path,
            '--reparse',
            '--output',
            reparseOut,
          ],
          outSink: StringBuffer(),
          errSink: StringBuffer(),
        );
        expect(reparseCode, 0);
        final reparseRep =
            jsonDecode(File(reparseOut).readAsStringSync()) as Map;
        final replayMeta = reparseRep['replay'] as Map;
        expect(replayMeta['mode'], 'reparse');
        expect(replayMeta['exact_reproduction'], isFalse);
        expect(replayMeta['changed_questions'], 1);
        final change = (replayMeta['changes'] as List).single as Map;
        expect(change['id'], 'd001');
        expect(change['fields'], containsAll(['judgement', 'score']));
      },
    );

    test(
      'subset --only replay of a cap-limited recording restores starting spend',
      () async {
        final bench = _writeBenchmark(dir, questions: _defaultQuestions());
        final origOut = '${dir.path}/capped.json';
        // d001 spends 0.30 (agent) + 0.30 (judge) = 0.60 >= cap 0.50, so t001 hits spend_cap.
        expect(
          await runEvalAnswers(
            [
              '--benchmark',
              bench.path,
              '--split',
              'all',
              '--system',
              'single-retrieval',
              '--model',
              'test/assistant',
              '--judge-model',
              'test/judge',
              '--spend-cap',
              '0.5',
              '--output',
              origOut,
            ],
            liveTransport: _fakeTransport(assistantCost: 0.30, judgeCost: 0.30),
            outSink: StringBuffer(),
            errSink: StringBuffer(),
          ),
          0,
        );
        final orig = jsonDecode(File(origOut).readAsStringSync()) as Map;
        final t001 = ((orig['questions'] as List).cast<Map<String, Object?>>())
            .firstWhere((r) => r['id'] == 't001');
        expect(t001['status'], 'failed');
        expect(t001['starting_spent_usd'], closeTo(0.60, 1e-9));

        // Subset replay of t001 alone restores starting_spent_usd = 0.60 and reproduces the cap refusal.
        final subsetOut = '${dir.path}/subset.json';
        final err = StringBuffer();
        final subsetCode = await runEvalAnswers(
          [
            '--benchmark',
            bench.path,
            '--split',
            'all',
            '--only',
            't001',
            '--system',
            'single-retrieval',
            '--model',
            'test/assistant',
            '--judge-model',
            'test/judge',
            '--replay',
            '$origOut.cassette.jsonl.gz',
            '--output',
            subsetOut,
          ],
          outSink: StringBuffer(),
          errSink: err,
        );
        expect(subsetCode, 0, reason: err.toString());
        final sub = jsonDecode(File(subsetOut).readAsStringSync()) as Map;
        final subRow = (sub['questions'] as List).single as Map;
        expect(subRow['id'], 't001');
        expect(subRow['status'], 'failed');
        expect((sub['replay'] as Map)['diverged'], 0);
      },
    );
  });

  group('rejudge validation, grounded_citations, errors, and replay', () {
    Future<({Directory bench, String reportPath})> recordBase() async {
      final bench = _writeBenchmark(
        dir,
        questions: _defaultQuestions(),
        transcript:
            'Alice: The delivery fee is two dollars flat. The backup fee is five euros.\n\n'
            '${'Unrelated filler text. ' * 200}\n\n'
            'Bob: Later note mentions banana.',
      );
      final reportPath = '${dir.path}/base.json';
      expect(
        await runEvalAnswers(
          [
            '--benchmark',
            bench.path,
            '--split',
            'all',
            '--system',
            'single-retrieval',
            '--model',
            'test/assistant',
            '--judge-model',
            'test/judge',
            '--output',
            reportPath,
          ],
          liveTransport: _fakeTransport(assistantCost: 0.01, judgeCost: 0.05),
          outSink: StringBuffer(),
          errSink: StringBuffer(),
        ),
        0,
      );
      return (bench: bench, reportPath: reportPath);
    }

    test(
      'exits 64 when --only contains an id missing from report or benchmark',
      () async {
        final base = await recordBase();
        var calls = 0;
        final code = await runRejudge(
          [
            '--benchmark',
            base.bench.path,
            '--report',
            base.reportPath,
            '--only',
            'd001,nonexistent',
            '--output',
            '${dir.path}/bad-only.json',
          ],
          liveTransport: (_) async {
            calls++;
            throw StateError('must not call');
          },
          outSink: StringBuffer(),
          errSink: StringBuffer(),
        );
        expect(code, 64);
        expect(calls, 0);
      },
    );

    test(
      'refuses before calling judge when trace is missing or mismatched',
      () async {
        final base = await recordBase();
        var calls = 0;
        // Missing traces file.
        final missingCode = await runRejudge(
          [
            '--benchmark',
            base.bench.path,
            '--report',
            base.reportPath,
            '--traces',
            '${dir.path}/no-such.traces.jsonl.gz',
            '--only',
            'd001',
            '--output',
            '${dir.path}/out1.json',
          ],
          liveTransport: (_) async {
            calls++;
            throw StateError('must not call');
          },
          outSink: StringBuffer(),
          errSink: StringBuffer(),
        );
        expect(missingCode, isNot(0));
        expect(calls, 0);

        // Tampered trace answer.
        final origTraces = const LineSplitter().convert(
          utf8.decode(
            gzip.decode(
              File('${base.reportPath}.traces.jsonl.gz').readAsBytesSync(),
            ),
          ),
        );
        final badAnswerTrace = File('${dir.path}/bad-answer.traces.jsonl.gz');
        badAnswerTrace.writeAsBytesSync(
          gzip.encode(
            utf8.encode(
              '${origTraces.map((l) {
                final j = jsonDecode(l) as Map<String, Object?>;
                if (j['id'] == 'd001') j['answer'] = 'DIFFERENT ANSWER';
                return jsonEncode(j);
              }).join('\n')}\n',
            ),
          ),
        );
        final badAnswerCode = await runRejudge(
          [
            '--benchmark',
            base.bench.path,
            '--report',
            base.reportPath,
            '--traces',
            badAnswerTrace.path,
            '--only',
            'd001',
            '--output',
            '${dir.path}/out2.json',
          ],
          liveTransport: (_) async {
            calls++;
            throw StateError('must not call');
          },
          outSink: StringBuffer(),
          errSink: StringBuffer(),
        );
        expect(badAnswerCode, isNot(0));
        expect(calls, 0);

        // Tampered trace citations.
        final badCiteTrace = File('${dir.path}/bad-cite.traces.jsonl.gz');
        badCiteTrace.writeAsBytesSync(
          gzip.encode(
            utf8.encode(
              '${origTraces.map((l) {
                final j = jsonDecode(l) as Map<String, Object?>;
                if (j['id'] == 'd001') j['citations'] = const <Object?>[];
                return jsonEncode(j);
              }).join('\n')}\n',
            ),
          ),
        );
        final badCiteCode = await runRejudge(
          [
            '--benchmark',
            base.bench.path,
            '--report',
            base.reportPath,
            '--traces',
            badCiteTrace.path,
            '--only',
            'd001',
            '--output',
            '${dir.path}/out3.json',
          ],
          liveTransport: (_) async {
            calls++;
            throw StateError('must not call');
          },
          outSink: StringBuffer(),
          errSink: StringBuffer(),
        );
        expect(badCiteCode, isNot(0));
        expect(calls, 0);
      },
    );

    test(
      'recomputes grounded_citations, records rejudge cost under provenance, and supports offline replay',
      () async {
        final base = await recordBase();
        // Update evidence on d001 to a phrase not in the cited passage.
        final updatedQs = _defaultQuestions();
        updatedQs[0]['evidence'] = [
          ['banana'],
        ];
        final updatedBench = _writeBenchmark(
          dir,
          name: 'bench-updated',
          questions: updatedQs,
          transcript:
              'Alice: The delivery fee is two dollars flat. The backup fee is five euros.\n\n'
              '${'Unrelated filler text. ' * 200}\n\n'
              'Bob: Later note mentions banana.',
        );
        final rejOut = '${dir.path}/rejudged.json';
        final rejCode = await runRejudge(
          [
            '--benchmark',
            updatedBench.path,
            '--report',
            base.reportPath,
            '--only',
            'd001',
            '--output',
            rejOut,
          ],
          liveTransport: _fakeTransport(judgeCost: 0.03),
          outSink: StringBuffer(),
          errSink: StringBuffer(),
        );
        expect(rejCode, 0);
        final rep = jsonDecode(File(rejOut).readAsStringSync()) as Map;
        final d001 = ((rep['questions'] as List).cast<Map<String, Object?>>())
            .firstWhere((r) => r['id'] == 'd001');
        expect(d001['grounded_citations'], isFalse);
        // Original row costs stay intact; rejudge charge is under rejudged provenance.
        expect(d001['assistant_cost_usd'], closeTo(0.01, 1e-9));
        expect(d001['judge_cost_usd'], closeTo(0.05, 1e-9));
        expect(
          (d001['rejudged'] as Map)['judge_cost_usd'],
          closeTo(0.03, 1e-9),
        );
        expect(
          (d001['rejudged'] as Map)['previous_grounded_citations'],
          isTrue,
        );

        // Re-run rejudge offline using the recorded rejudge cassette.
        final replayRejOut = '${dir.path}/rejudged-replay.json';
        final replayErr = StringBuffer();
        final replayRejCode = await runRejudge(
          [
            '--benchmark',
            updatedBench.path,
            '--report',
            base.reportPath,
            '--only',
            'd001',
            '--replay',
            '$rejOut.cassette.jsonl.gz',
            '--output',
            replayRejOut,
          ],
          outSink: StringBuffer(),
          errSink: replayErr,
        );
        expect(replayRejCode, 0, reason: replayErr.toString());
        final replayRep =
            jsonDecode(File(replayRejOut).readAsStringSync()) as Map;
        final rd001 =
            ((replayRep['questions'] as List).cast<Map<String, Object?>>())
                .firstWhere((r) => r['id'] == 'd001');
        expect(rd001['grounded_citations'], isFalse);
        expect(
          (rd001['rejudged'] as Map)['judge_cost_usd'],
          closeTo(0.03, 1e-9),
        );

        // Verify show_trace renders rejudge_calls and identifies the verdict source.
        final traceLines = const LineSplitter().convert(
          utf8.decode(
            gzip.decode(File('$rejOut.traces.jsonl.gz').readAsBytesSync()),
          ),
        );
        final d001Trace = traceLines
            .map((l) => jsonDecode(l) as Map<String, Object?>)
            .firstWhere((t) => t['id'] == 'd001');
        final md = renderTrace(d001Trace);
        expect(md, contains('## Rejudge calls'));
        expect(md, contains('Rejudge #1'));
        expect(md, contains('Verdict source: rejudge #1'));
      },
    );

    test(
      'preserves real spend-cap failure, writes partial results, and exits 1',
      () async {
        final base = await recordBase();
        final rejOut = '${dir.path}/partial-rejudge.json';
        // Cap 0.04 allows d001 (0.05 -> after d001 spent=0.05 >= 0.04), so t001 hits spend_cap.
        final code = await runRejudge(
          [
            '--benchmark',
            base.bench.path,
            '--report',
            base.reportPath,
            '--only',
            'd001,t001',
            '--spend-cap',
            '0.04',
            '--output',
            rejOut,
          ],
          liveTransport: _fakeTransport(judgeCost: 0.05),
          outSink: StringBuffer(),
          errSink: StringBuffer(),
        );
        expect(code, 1);
        expect(File(rejOut).existsSync(), isTrue);
        final rep = jsonDecode(File(rejOut).readAsStringSync()) as Map;
        final rejudged = rep['rejudged'] as Map;
        expect(rejudged['questions'], ['d001']);
        final errors = rejudged['errors'] as Map;
        expect(errors['t001'], contains('OpenRouterFailure(spend_cap'));
        expect(errors['t001'], isNot(contains('Judge returned no JSON')));
      },
    );
  });
}
