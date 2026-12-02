import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import '../../tool/compare_runs.dart';

File _writeReport(
  Directory dir,
  String name, {
  required List<Map<String, Object?>> rows,
  String? benchmarkHash = 'hash-v1',
  Map<String, Object?>? spend,
  Map<String, Object?>? rejudged,
  String? judgeModel,
  Map<String, Object?>? grading,
  // A report written before grading metadata: no rules version.
  bool ungraded = false,
}) {
  final file = File('${dir.path}/$name');
  file.writeAsStringSync(
    jsonEncode({
      'benchmark': 'mini',
      'benchmark_hash': ?benchmarkHash,
      'judge_model': ?judgeModel,
      'grading':
          grading ??
          (ungraded
              ? null
              : {
                  'judge_model': judgeModel ?? 'test/judge',
                  'rules_version': 2,
                }),
      'spend': ?spend,
      'rejudged': ?rejudged,
      'questions': rows,
    }),
  );
  return file;
}

Map<String, Object?> _row(
  String id, {
  String split = 'test',
  String category = 'fact',
  String verdict = 'correct',
  double? score,
  double? assistantCost,
  double? judgeCost,
  double? costUsd,
  Map<String, Object?>? rejudged,
}) => {
  'id': id,
  'split': split,
  'category': category,
  'status': 'answered',
  'judgement': {'verdict': verdict},
  'score':
      score ??
      (verdict == 'correct'
          ? 1.0
          : verdict == 'partial'
          ? 0.5
          : 0.0),
  'model_latency_ms': 1000,
  'assistant_cost_usd': ?assistantCost,
  'judge_cost_usd': ?judgeCost,
  'cost_usd': ?costUsd,
  'rejudged': ?rejudged,
};

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('compare-'));
  tearDown(() => dir.delete(recursive: true));

  test('reports assistant cost per correct separately from judge cost', () {
    final a = _writeReport(
      dir,
      'agent.json',
      rows: [
        _row(
          't1',
          verdict: 'correct',
          assistantCost: 0.01,
          judgeCost: 0.05,
          costUsd: 0.06,
        ),
        _row(
          't2',
          verdict: 'incorrect',
          assistantCost: 0.01,
          judgeCost: 0.05,
          costUsd: 0.06,
        ),
      ],
    );
    final b = _writeReport(
      dir,
      'single.json',
      rows: [
        _row(
          't1',
          verdict: 'correct',
          assistantCost: 0.002,
          judgeCost: 0.05,
          costUsd: 0.052,
        ),
        _row(
          't2',
          verdict: 'incorrect',
          assistantCost: 0.002,
          judgeCost: 0.05,
          costUsd: 0.052,
        ),
      ],
    );
    final out = StringBuffer();
    final err = StringBuffer();
    final code = runCompareRuns(
      [
        '--split',
        'test',
        '--run',
        'agent=${a.path}',
        '--run',
        'single=${b.path}',
        '--baseline',
        'single',
      ],
      outSink: out,
      errSink: err,
    );
    expect(code, 0, reason: err.toString());
    final text = out.toString();
    expect(text, contains('Assistant cost / correct'));
    expect(text, contains('Judge cost / run'));
    // Agent: 0.02 assistant / 1 correct = $0.0200; judge = $0.1000.
    expect(text, contains(r'$0.0200'));
    // Single: 0.004 assistant / 1 correct = $0.0040; judge = $0.1000.
    expect(text, contains(r'$0.0040'));
    expect(text, contains(r'$0.1000'));
  });

  test(
    'partial cost data does not look cheaper; legacy total spend works for any full-coverage split',
    () {
      // Partial cost on a subset selection (report has dev + test, comparing test): must be n/a.
      final partial = _writeReport(
        dir,
        'partial.json',
        spend: {'spent_usd': 0.50},
        rows: [
          _row(
            'd1',
            split: 'dev',
            verdict: 'correct',
            assistantCost: 0.01,
            judgeCost: 0.02,
            costUsd: 0.03,
          ),
          _row(
            't1',
            split: 'test',
            verdict: 'correct',
            assistantCost: 0.01,
            judgeCost: 0.02,
            costUsd: 0.03,
          ),
          _row('t2', split: 'test', verdict: 'correct'), // missing cost!
        ],
      );
      // Legacy test-only report (no per-row cost, spend covers all rows in test split).
      final legacyTestOnly = _writeReport(
        dir,
        'legacy-test.json',
        spend: {'spent_usd': 0.20},
        rows: [
          _row('t1', split: 'test', verdict: 'correct'),
          _row('t2', split: 'test', verdict: 'correct'),
        ],
      );
      final out = StringBuffer();
      final err = StringBuffer();
      final code = runCompareRuns(
        [
          '--split',
          'test',
          '--run',
          'partial=${partial.path}',
          '--run',
          'legacy=${legacyTestOnly.path}',
        ],
        outSink: out,
        errSink: err,
      );
      expect(code, 0, reason: err.toString());
      final lines = out.toString().split('\n');
      final partialLine = lines.firstWhere((l) => l.startsWith('| partial |'));
      final legacyLine = lines.firstWhere((l) => l.startsWith('| legacy |'));
      // Partial subset MUST be n/a (not $0.0050 or $0.0150!).
      expect(partialLine, contains('| n/a | n/a |'));
      // Legacy test-only report covers all its rows on --split test -> uses total spend ($0.20 / 2 = $0.1000).
      expect(legacyLine, contains(r'n/a (total: $0.1000)'));
    },
  );

  test(
    'refuses when repeat runs pooled into one config have different question IDs',
    () {
      final r1 = _writeReport(dir, 'r1.json', rows: [_row('t1'), _row('t2')]);
      final r2 = _writeReport(dir, 'r2.json', rows: [_row('t1')]);
      final err = StringBuffer();
      final code = runCompareRuns(
        ['--split', 'test', '--run', 'agent=${r1.path},${r2.path}'],
        outSink: StringBuffer(),
        errSink: err,
      );
      expect(code, 65);
      expect(err.toString(), contains('do not share question IDs'));
    },
  );

  test(
    'refuses mixed effective labels unless --allow-mixed-labels is passed and printed',
    () {
      final v1 = _writeReport(
        dir,
        'v1.json',
        benchmarkHash: 'hash-v1',
        rows: [_row('t1'), _row('t2')],
      );
      final v2Rejudged = _writeReport(
        dir,
        'v2.json',
        benchmarkHash: 'hash-v1',
        rejudged: {
          'original_benchmark_hash': 'hash-v1',
          'benchmark_hash': 'hash-v2',
          'questions': ['t1'],
        },
        rows: [
          _row('t1', rejudged: {'benchmark_hash': 'hash-v2'}),
          _row('t2'),
        ],
      );
      // Without flag -> refused.
      final err = StringBuffer();
      final blocked = runCompareRuns(
        [
          '--split',
          'test',
          '--run',
          'a=${v1.path}',
          '--run',
          'b=${v2Rejudged.path}',
        ],
        outSink: StringBuffer(),
        errSink: err,
      );
      expect(blocked, 65);
      expect(err.toString(), contains('mixed effective labels'));

      // With --allow-mixed-labels -> succeeds and prints notice in output.
      final out = StringBuffer();
      final allowed = runCompareRuns(
        [
          '--split',
          'test',
          '--run',
          'a=${v1.path}',
          '--run',
          'b=${v2Rejudged.path}',
          '--allow-mixed-labels',
        ],
        outSink: out,
        errSink: StringBuffer(),
      );
      expect(allowed, 0);
      expect(out.toString(), contains('--allow-mixed-labels'));

      // Matching effective labels (both rejudged t1 to hash-v2) -> succeeds without flag.
      final v2Match = _writeReport(
        dir,
        'v2b.json',
        benchmarkHash: 'hash-v1',
        rejudged: {
          'original_benchmark_hash': 'hash-v1',
          'benchmark_hash': 'hash-v2',
          'questions': ['t1'],
        },
        rows: [
          _row('t1', rejudged: {'benchmark_hash': 'hash-v2'}),
          _row('t2'),
        ],
      );
      expect(
        runCompareRuns(
          [
            '--split',
            'test',
            '--run',
            'a=${v2Rejudged.path}',
            '--run',
            'b=${v2Match.path}',
          ],
          outSink: StringBuffer(),
          errSink: StringBuffer(),
        ),
        0,
      );
    },
  );

  test('refuses to compare or pool runs with different graders', () {
    const judge = 'anthropic/claude-sonnet-5.5';
    final rows = [_row('t1'), _row('t2', verdict: 'partial')];
    // The same answers graded before grading metadata, and after a rules
    // change: only the grader differs.
    final original = _writeReport(
      dir,
      'original.json',
      rows: rows,
      judgeModel: judge,
      ungraded: true,
    );
    final regraded = _writeReport(
      dir,
      'regraded.json',
      rows: rows,
      judgeModel: judge,
      grading: {'judge_model': judge, 'rules_version': 2},
    );
    for (final runs in [
      ['--run', 'a=${original.path}', '--run', 'b=${regraded.path}'],
      ['--run', 'a=${original.path},${regraded.path}'],
    ]) {
      final err = StringBuffer();
      expect(
        runCompareRuns(
          ['--split', 'test', ...runs],
          outSink: StringBuffer(),
          errSink: err,
        ),
        65,
      );
      expect(err.toString(), contains('graded differently'));
      expect(err.toString(), contains('unknown rules'));
      expect(err.toString(), contains('rules v2'));
    }

    final out = StringBuffer();
    expect(
      runCompareRuns(
        [
          '--split',
          'test',
          '--run',
          'a=${original.path}',
          '--run',
          'b=${regraded.path}',
          '--allow-mixed-grading',
        ],
        outSink: out,
        errSink: StringBuffer(),
      ),
      0,
    );
    expect(out.toString(), contains('--allow-mixed-grading enabled'));

    // A row-level grader overrides the report's.
    final rowGraded = _writeReport(
      dir,
      'row-graded.json',
      rows: [
        for (final r in rows)
          {
            ...r,
            'grading': {'judge_model': judge, 'rules_version': 2},
          },
      ],
      judgeModel: judge,
    );
    final same = StringBuffer();
    expect(
      runCompareRuns(
        [
          '--split',
          'test',
          '--run',
          'a=${regraded.path}',
          '--run',
          'b=${rowGraded.path}',
        ],
        outSink: same,
        errSink: StringBuffer(),
      ),
      0,
    );
    expect(same.toString(), contains('Grader: $judge, rules v2.'));
  });

  test('refuses reports without a rules version even if they agree', () {
    // Both graded before rules versions were recorded, possibly by different
    // parsers: the graders are unknown, not equal.
    final rows = [_row('t1'), _row('t2', verdict: 'partial')];
    final a = _writeReport(dir, 'a.json', rows: rows, ungraded: true);
    final b = _writeReport(dir, 'b.json', rows: rows, ungraded: true);
    final err = StringBuffer();
    expect(
      runCompareRuns(
        ['--split', 'test', '--run', 'a=${a.path}', '--run', 'b=${b.path}'],
        outSink: StringBuffer(),
        errSink: err,
      ),
      65,
    );
    expect(err.toString(), contains('grading rules are unknown'));
    final out = StringBuffer();
    expect(
      runCompareRuns(
        [
          '--split',
          'test',
          '--run',
          'a=${a.path}',
          '--run',
          'b=${b.path}',
          '--allow-mixed-grading',
        ],
        outSink: out,
        errSink: StringBuffer(),
      ),
      0,
    );
    expect(out.toString(), contains('different or unknown graders'));
  });

  test('an unknown rejudge price shows as n/a, not as no rejudge', () {
    final report = _writeReport(
      dir,
      'rejudged.json',
      rows: [
        {
          ..._row('t1', assistantCost: 0.01, judgeCost: 0.05),
          'rejudge_attempts': [
            {'id': 'a1', 'judge_cost_usd': 0.02, 'succeeded': true},
            {'id': 'a2', 'judge_cost_usd': null, 'succeeded': false},
          ],
        },
        _row('t2', assistantCost: 0.01, judgeCost: 0.05),
      ],
      rejudged: {
        'questions': ['t1'],
        'judge_spend': {'spent_usd': 0.02},
      },
    );
    final out = StringBuffer();
    expect(
      runCompareRuns(
        ['--split', 'test', '--run', 'x=${report.path}'],
        outSink: out,
        errSink: StringBuffer(),
      ),
      0,
    );
    expect(out.toString(), contains(r'$0.1000 (+n/a rejudge)'));
  });

  test('costs with an unanswered request are labelled known charges', () {
    final report = _writeReport(
      dir,
      'lost.json',
      rows: [
        _row('t1', assistantCost: 0.02, judgeCost: 0.05),
        {
          ..._row('t2', verdict: 'incorrect', assistantCost: 0, judgeCost: 0),
          'status': 'failed',
          'unknown_charges': {'assistant': 1},
        },
      ],
    );
    final out = StringBuffer();
    expect(
      runCompareRuns(
        ['--split', 'test', '--run', 'x=${report.path}'],
        outSink: out,
        errSink: StringBuffer(),
      ),
      0,
    );
    expect(
      out.toString(),
      contains(r'$0.0200 (known charges; 1 unanswered request) | $0.0500 |'),
    );
  });
}
