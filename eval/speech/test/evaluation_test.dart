import 'dart:convert';
import 'dart:io';

import 'package:agp_speech_eval/scoring.dart';
import 'package:test/test.dart';

void main() {
  test('scores insertions, deletions and substitutions independently', () {
    expect(editDistance(['a', 'b', 'c'], ['a', 'c']), 1);
    expect(editDistance(['a', 'c'], ['a', 'b', 'c']), 1);
    expect(editDistance(['a'], ['b']), 1);
    expect(editDistance(<String>[], ['a', 'b']), 2);
    expect(editDistance(['a', 'b'], <String>[]), 2);
  });

  test('tokens retain Arabic letters, names and mixed script', () {
    expect(words('الخَمِيس،  Sprint BACKLOG!  ليـلى 2026.'), [
      'الخميس',
      'sprint',
      'backlog',
      'ليلى',
      '2026',
    ]);
    expect(words('أمل'), isNot(words('امل')));
  });

  test(
    'CLI labels all three fixture cohorts as zero-inference evidence',
    () async {
      final result = await Process.run(Platform.resolvedExecutable, [
        'run',
        'bin/run.dart',
        '--transport',
      ]);
      expect(result.exitCode, 0, reason: result.stderr as String);
      final report =
          jsonDecode(result.stdout as String) as Map<String, Object?>;
      expect(report['evidence'], 'injected-transport-and-scoring');
      expect(report['inferenceRuns'], 0);
      expect(report['model'], isNull);
      final cases = (report['cases'] as List<Object?>)
          .cast<Map<String, Object?>>();
      expect(cases.map((c) => c['cohort']), [
        'english',
        'arabic',
        'code-switch',
      ]);
      expect(cases.map((c) => c['wordErrors']), [0, 1, 0]);
      expect(cases.map((c) => c['characterErrors']), [0, 4, 0]);
      expect(cases.map((c) => c['termsFound']), [2, 1, 2]);
      expect(cases.map((c) => c['timestampPairs']), [1, 0, 1]);
      expect(cases.map((c) => c['meanAbsoluteBoundaryErrorMs']), [
        15.0,
        null,
        15.0,
      ]);
    },
  );

  test(
    'CLI requires one explicit mode and a complete local model selection',
    () async {
      final result = await Process.run(Platform.resolvedExecutable, [
        'run',
        'bin/run.dart',
        '--model',
        'multilingual',
      ]);
      expect(result.exitCode, 64);
      expect(result.stdout, isEmpty);
      expect(result.stderr, contains('supply all five'));
    },
  );
}
