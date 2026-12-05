// Compares answer-evaluation runs, with repeat runs per configuration.
//
//   dart run tool/compare_runs.dart --split test \
//     --run agent=a1.json,a2.json,a3.json \
//     --run single=s1.json,s2.json,s3.json --baseline single
//
// For each configuration: the mean score of each run, the mean over runs with
// a 95% bootstrap interval (questions resampled, each question's score
// averaged over that configuration's runs), outcome counts, assistant cost per
// correct answer (all attempts' assistant cost, failed and partial included),
// judge cost separately, and model latency. Repeat runs pooled into one
// configuration must share the same question IDs, and compared runs must share
// effective label hashes unless --allow-mixed-labels is passed. Every compared
// or pooled row must also share one grader (judge model and scoring-rule
// version) unless --allow-mixed-grading is passed, which the output notes; a
// row without a rules version has an unknown grader and needs the flag too.
// Rejudge cost includes every recorded re-grade attempt, failed ones too, and
// is n/a when any attempt's price is unknown. A cost that includes requests
// which got no response is labelled as known charges only.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:args/args.dart';

class Run {
  Run(this.path, Map<String, Object?> json)
    : totalSpend = ((json['spend'] as Map?)?['spent_usd'] as num?)?.toDouble(),
      benchmarkHash = json['benchmark_hash'] as String?,
      originalBenchmarkHash =
          ((json['rejudged'] as Map?)?['original_benchmark_hash'] as String?),
      rejudgedBenchmarkHash =
          ((json['rejudged'] as Map?)?['benchmark_hash'] as String?),
      rejudgedQuestions = {
        for (final id
            in ((json['rejudged'] as Map?)?['questions'] as List? ?? const []))
          if (id is String) id,
      },
      reportGrading =
          (json['grading'] as Map?)?.cast<String, Object?>() ??
          {
            'judge_model':
                json['judge_model'] ?? (json['config'] as Map?)?['judge_model'],
            'rules_version': null,
          },
      rows = {
        for (final r
            in (json['questions']! as List).cast<Map<String, Object?>>())
          r['id']! as String: r.cast<String, Object?>(),
      };
  final String path;

  /// The report's grader; reports written before grading metadata get their
  /// judge model and no rules version.
  final Map<String, Object?> reportGrading;
  final double? totalSpend;
  final String? benchmarkHash;
  final String? originalBenchmarkHash;
  final String? rejudgedBenchmarkHash;
  final Set<String> rejudgedQuestions;
  final Map<String, Map<String, Object?>> rows;

  /// Effective benchmark label hash used to grade [id] in this run: the
  /// row's rejudge hash if re-graded, otherwise the original benchmark hash.
  String? effectiveLabelHash(String id) {
    final row = rows[id];
    if (row == null) return null;
    final rowRejudged = row['rejudged'] as Map?;
    if (rowRejudged?['benchmark_hash'] case final String h) return h;
    if (rejudgedQuestions.contains(id) && rejudgedBenchmarkHash != null) {
      return rejudgedBenchmarkHash;
    }
    return originalBenchmarkHash ?? benchmarkHash;
  }

  Map<Object?, Object?> _grading(String id) =>
      (rows[id]?['grading'] as Map?) ?? reportGrading;

  /// Who graded [id] and under which rules, e.g.
  /// `anthropic/claude-sonnet-5.5, rules v2`.
  String grader(String id) {
    final g = _grading(id);
    final version = g['rules_version'];
    return '${g['judge_model'] ?? 'unknown judge'}, '
        '${version == null ? 'unknown rules' : 'rules v$version'}';
  }

  /// False when [id]'s grade does not record its rules version. Such a grade
  /// may come from any earlier parser, so it never matches another grade.
  bool rulesKnown(String id) => _grading(id)['rules_version'] != null;

  /// Judge cost of re-grading [id]: every recorded attempt, failed ones
  /// included. Zero if never re-graded; null if any attempt's price is
  /// unknown.
  double? rejudgeCost(String id) {
    final row = rows[id]!;
    if (row['rejudge_attempts'] case final List<Object?> attempts) {
      var total = 0.0;
      for (final a in attempts) {
        final cost = (a as Map)['judge_cost_usd'];
        if (cost is! num) return null;
        total += cost.toDouble();
      }
      return total;
    }
    if (row['rejudged'] case final Map<String, Object?> rejudged) {
      return (rejudged['judge_cost_usd'] as num?)?.toDouble();
    }
    return 0;
  }

  /// Requests for [id] by [role] ("assistant" or "judge") that got no
  /// response; each may have been charged at an unknown price.
  int unknownCharges(String id, String role) {
    final row = rows[id]!;
    var count =
        (((row['unknown_charges'] as Map?)?[role]) as num?)?.toInt() ?? 0;
    if (role == 'judge') {
      for (final a in (row['rejudge_attempts'] as List?) ?? const []) {
        count += ((a as Map)['unknown_charges'] as num?)?.toInt() ?? 0;
      }
    }
    return count;
  }
}

class Config {
  Config(this.label, this.runs);
  final String label;
  final List<Run> runs;

  double? score(String id) {
    final s = [
      for (final r in runs) (r.rows[id]?['score'] as num?)?.toDouble(),
    ];
    if (s.contains(null)) return null;
    return s.cast<double>().reduce((a, b) => a + b) / s.length;
  }
}

void main(List<String> args) => exit(runCompareRuns(args));

int runCompareRuns(
  List<String> args, {
  StringSink? outSink,
  StringSink? errSink,
}) {
  final outLog = outSink ?? stdout;
  final errLog = errSink ?? stderr;
  final parser = ArgParser()
    ..addMultiOption('run', splitCommas: false)
    ..addOption('split', allowed: ['dev', 'test', 'all'], defaultsTo: 'test')
    ..addOption('baseline')
    ..addOption('samples', defaultsTo: '10000')
    ..addOption('seed', defaultsTo: '503')
    ..addFlag('allow-mixed-labels', negatable: false)
    ..addFlag('allow-mixed-grading', negatable: false);
  final ArgResults o;
  try {
    o = parser.parse(args);
  } on FormatException catch (e) {
    errLog.writeln(e.message);
    return 64;
  }
  final configs = <Config>[];
  for (final spec in o.multiOption('run')) {
    final i = spec.indexOf('=');
    if (i < 1) {
      errLog.writeln('Use --run label=a.json,b.json: $spec');
      return 64;
    }
    final paths = spec
        .substring(i + 1)
        .split(',')
        .map((p) => p.trim())
        .where((p) => p.isNotEmpty)
        .toList();
    if (paths.isEmpty) {
      errLog.writeln('No report paths given for --run $spec');
      return 64;
    }
    configs.add(
      Config(spec.substring(0, i), [
        for (final p in paths)
          Run(
            p,
            jsonDecode(File(p).readAsStringSync()) as Map<String, Object?>,
          ),
      ]),
    );
  }
  if (configs.isEmpty) {
    errLog.writeln(parser.usage);
    return 64;
  }
  final split = o.option('split')!;
  final samples = int.parse(o.option('samples')!);
  final random = Random(int.parse(o.option('seed')!));
  final allowMixedLabels = o.flag('allow-mixed-labels');
  final allowMixedGrading = o.flag('allow-mixed-grading');

  bool inSplit(Map<String, Object?> r) => split == 'all' || r['split'] == split;
  Set<String> splitIdsOf(Run r) => {
    for (final e in r.rows.entries)
      if (inSplit(e.value)) e.key,
  };

  // Repeat runs pooled into one configuration must share the exact same
  // question IDs in the selected split.
  final configIds = <Config, List<String>>{};
  for (final c in configs) {
    final firstIds = splitIdsOf(c.runs.first);
    for (var i = 1; i < c.runs.length; i++) {
      final otherIds = splitIdsOf(c.runs[i]);
      final missing = firstIds.difference(otherIds).toList()..sort();
      final extra = otherIds.difference(firstIds).toList()..sort();
      if (missing.isNotEmpty || extra.isNotEmpty) {
        errLog.writeln(
          '${c.label}: repeat runs do not share question IDs in split "$split" '
          '(${c.runs.first.path} vs ${c.runs[i].path}'
          '${missing.isEmpty ? '' : '; missing: ${missing.join(', ')}'}${extra.isEmpty ? '' : '; extra: ${extra.join(', ')}'}).',
        );
        return 65;
      }
    }
    if (firstIds.isEmpty) {
      errLog.writeln('${c.label}: no question is in split "$split".');
      return 65;
    }
    final unscored = firstIds.where((id) => c.score(id) == null).length;
    if (unscored > 0) {
      errLog.writeln(
        '${c.label}: $unscored question(s) in split "$split" have no score.',
      );
      return 65;
    }
    configIds[c] = firstIds.toList()..sort();
  }

  // Check effective label hashes within each configuration and across
  // compared configurations on every shared question.
  final labelMismatches = <String, Set<String>>{};
  void checkLabelSet(String id, Iterable<Run> runs) {
    final hashes = <String?>{for (final r in runs) r.effectiveLabelHash(id)};
    if (hashes.length > 1) {
      labelMismatches[id] = {for (final h in hashes) h ?? '(none)'};
    }
  }

  final allIds = <String>{for (final list in configIds.values) ...list}.toList()
    ..sort();
  for (final id in allIds) {
    final runsWithId = [
      for (final c in configs)
        if (configIds[c]!.contains(id)) ...c.runs,
    ];
    checkLabelSet(id, runsWithId);
  }
  if (labelMismatches.isNotEmpty && !allowMixedLabels) {
    final sampleIds = (labelMismatches.keys.toList()..sort())
        .take(8)
        .join(', ');
    errLog.writeln(
      'Refusing to compare runs graded with mixed effective labels on '
      '${labelMismatches.length} question(s) ($sampleIds'
      '${labelMismatches.length > 8 ? ', …' : ''}). '
      'Re-grade with matching labels or pass --allow-mixed-labels.',
    );
    return 65;
  }

  // A different judge or scoring rule changes scores without any change in
  // the answers, so every compared or pooled row must share one grader.
  // A grade without a rules version may come from any earlier parser, so it
  // is unknown and never counts as the same grader as another.
  final graderRuns = <String, Set<String>>{};
  final unknownRules = <String>{};
  for (final c in configs) {
    for (final r in c.runs) {
      for (final id in configIds[c]!) {
        (graderRuns[r.grader(id)] ??= {}).add(r.path);
        if (!r.rulesKnown(id)) unknownRules.add(r.path);
      }
    }
  }
  final graders = graderRuns.keys.toList()..sort();
  final mixedGrading = graders.length > 1 || unknownRules.isNotEmpty;
  String describeGraders() => [
    for (final g in graders)
      '$g (${(graderRuns[g]!.toList()..sort()).join(', ')})',
  ].join('; ');
  if (mixedGrading && !allowMixedGrading) {
    errLog.writeln(
      graders.length > 1
          ? 'Refusing to compare or pool runs graded differently: '
                '${describeGraders()}. Re-grade with one judge and rule '
                'version, or pass --allow-mixed-grading.'
          : 'Refusing to compare or pool runs whose grading rules are '
                'unknown (no rules_version): '
                '${(unknownRules.toList()..sort()).join(', ')}. Re-derive '
                'them with eval_answers --replay --reparse, or pass '
                '--allow-mixed-grading.',
    );
    return 65;
  }

  final baseline = o.option('baseline') == null
      ? null
      : configs.where((c) => c.label == o.option('baseline')).firstOrNull ??
            (() {
              errLog.writeln(
                'Unknown --baseline ${o.option('baseline')}; labels: '
                '${configs.map((c) => c.label).join(', ')}.',
              );
              return null;
            })();
  if (o.option('baseline') != null && baseline == null) return 64;

  (double, double) interval(List<double> values) {
    final means = <double>[];
    for (var s = 0; s < samples; s++) {
      var sum = 0.0;
      for (var i = 0; i < values.length; i++) {
        sum += values[random.nextInt(values.length)];
      }
      means.add(sum / values.length);
    }
    means.sort();
    return (means[(samples * 0.025).floor()], means[(samples * 0.975).floor()]);
  }

  String f(double v, [int d = 3]) => v.toStringAsFixed(d);
  double mean(Iterable<double> v) => v.reduce((a, b) => a + b) / v.length;
  double sd(List<double> v) {
    if (v.length < 2) return 0;
    final m = mean(v);
    return sqrt(
      v.map((x) => (x - m) * (x - m)).reduce((a, b) => a + b) / (v.length - 1),
    );
  }

  final out = StringBuffer()
    ..writeln(
      'Split: $split. Score: 1 correct, 0.5 partial, 0 incorrect or failed.',
    );
  if (mixedGrading) {
    out.writeln(
      'Note: --allow-mixed-grading enabled; scores come from different or '
      'unknown graders: ${describeGraders()}.',
    );
  } else {
    out.writeln('Grader: ${graders.single}.');
  }
  if (allowMixedLabels) {
    if (labelMismatches.isNotEmpty) {
      final sampleIds = (labelMismatches.keys.toList()..sort())
          .take(8)
          .join(', ');
      out.writeln(
        'Note: --allow-mixed-labels enabled; compared runs use mixed effective '
        'labels on ${labelMismatches.length} question(s) ($sampleIds'
        '${labelMismatches.length > 8 ? ', …' : ''}).',
      );
    } else {
      out.writeln(
        'Note: --allow-mixed-labels enabled (all effective labels matched).',
      );
    }
  }
  out
    ..writeln()
    ..writeln(
      '| Configuration | Runs | Questions | Mean score (95% CI) | Run means | Run-to-run SD | Correct / partial / incorrect / failed (avg per run) | Unstable questions | Assistant cost / correct | Judge cost / run | Model latency p50 / p95 |',
    )
    ..writeln('|---|---|---|---|---|---|---|---|---|---|---|');

  for (final c in configs) {
    final qs = configIds[c]!;
    final perQuestion = [for (final id in qs) c.score(id)!];
    final runMeans = [
      for (final r in c.runs)
        mean([for (final id in qs) (r.rows[id]!['score'] as num).toDouble()]),
    ];
    final (lo, hi) = interval(perQuestion);
    double avg(bool Function(Map<String, Object?>) test) =>
        c.runs
            .map((r) => qs.where((id) => test(r.rows[id]!)).length)
            .reduce((a, b) => a + b) /
        c.runs.length;
    String verdict(Map<String, Object?> r) => r['status'] == 'failed'
        ? 'failed'
        : ((r['judgement'] as Map?)?['verdict'] as String? ?? 'incorrect');
    final unstable = qs
        .where(
          (id) => c.runs.map((r) => r.rows[id]!['score']).toSet().length > 1,
        )
        .length;

    double? assistantCost = 0.0;
    double? judgeCost = 0.0;
    double? rejudgeCost = 0.0;
    double? legacyTotalCost = 0.0;
    var unknownAssistant = 0, unknownJudge = 0;
    var correct = 0;
    final latencies = <int>[];
    for (final r in c.runs) {
      final coversAllRows =
          r.rows.length == qs.length && qs.every(r.rows.containsKey);
      final allHaveAssistant = qs.every(
        (id) => r.rows[id]!['assistant_cost_usd'] is num,
      );
      final allHaveJudge = qs.every(
        (id) => r.rows[id]!['judge_cost_usd'] is num,
      );
      final allHaveTotal = qs.every((id) => r.rows[id]!['cost_usd'] is num);
      if (allHaveAssistant && assistantCost != null) {
        for (final id in qs) {
          assistantCost =
              assistantCost! +
              (r.rows[id]!['assistant_cost_usd']! as num).toDouble();
        }
      } else {
        assistantCost = null;
      }
      if (allHaveJudge && judgeCost != null) {
        for (final id in qs) {
          judgeCost =
              judgeCost! + (r.rows[id]!['judge_cost_usd']! as num).toDouble();
        }
      } else {
        judgeCost = null;
      }
      // Rejudge charges live per row: every attempt under rejudge_attempts,
      // or the last success under rejudged. One unknown price makes the
      // total unknown.
      for (final id in qs) {
        if (rejudgeCost == null) break;
        final cost = r.rejudgeCost(id);
        rejudgeCost = cost == null ? null : rejudgeCost + cost;
      }
      for (final id in qs) {
        unknownAssistant += r.unknownCharges(id, 'assistant');
        unknownJudge += r.unknownCharges(id, 'judge');
      }
      // Combined cost fallback: require cost on every selected row, else use
      // the run's total spend only when the selection covers all of the
      // report's rows (any split), else unavailable.
      if (legacyTotalCost != null) {
        if (allHaveTotal) {
          for (final id in qs) {
            legacyTotalCost =
                legacyTotalCost! + (r.rows[id]!['cost_usd']! as num).toDouble();
          }
        } else if (coversAllRows && r.totalSpend != null) {
          legacyTotalCost = legacyTotalCost + r.totalSpend!;
        } else {
          legacyTotalCost = null;
        }
      }
      for (final id in qs) {
        final row = r.rows[id]!;
        if (verdict(row) == 'correct') correct++;
        if (row['model_latency_ms'] case final int ms) latencies.add(ms);
      }
    }
    latencies.sort();
    String pct(double p) => latencies.isEmpty
        ? 'n/a'
        : '${(latencies[((latencies.length - 1) * p).round()] / 1000).toStringAsFixed(1)} s';
    // A request that got no response may have been charged at an unknown
    // price, so a sum that includes one is only its known charges.
    String known(int unknown) => unknown == 0
        ? ''
        : ' (known charges; $unknown unanswered request${unknown == 1 ? '' : 's'})';
    final assistantCostCell = assistantCost != null
        ? (correct == 0
              ? 'no correct answers'
              : '\$${f(assistantCost / correct, 4)}${known(unknownAssistant)}')
        : legacyTotalCost != null
        ? (correct == 0
              ? 'no correct answers'
              : 'n/a (total: \$${f(legacyTotalCost / correct, 4)})')
        : 'n/a';
    final judgeCostCell = judgeCost == null
        ? 'n/a'
        : '\$${f(judgeCost / c.runs.length, 4)}'
              '${switch (rejudgeCost) {
                null => ' (+n/a rejudge)',
                > 0 => ' (+\$${f(rejudgeCost / c.runs.length, 4)} rejudge)',
                _ => '',
              }}'
              '${known(unknownJudge)}';
    out.writeln(
      '| ${c.label} | ${c.runs.length} | ${qs.length} | ${f(mean(perQuestion))} (${f(lo)}–${f(hi)}) '
      '| ${runMeans.map(f).join(', ')} | ${f(sd(runMeans))} '
      '| ${f(avg((r) => verdict(r) == 'correct'), 1)} / ${f(avg((r) => verdict(r) == 'partial'), 1)} / '
      '${f(avg((r) => verdict(r) == 'incorrect'), 1)} / ${f(avg((r) => verdict(r) == 'failed'), 1)} '
      '| $unstable of ${qs.length} | $assistantCostCell | $judgeCostCell | ${pct(0.5)} / ${pct(0.95)} |',
    );
  }

  if (baseline != null) {
    out
      ..writeln()
      ..writeln(
        'Paired difference against ${baseline.label} (positive = better than the baseline):',
      )
      ..writeln()
      ..writeln(
        '| Configuration | Shared questions | Mean difference (95% CI) | Better / same / worse questions |',
      )
      ..writeln('|---|---|---|---|');
    for (final c in configs) {
      if (c == baseline) continue;
      final shared =
          configIds[c]!
              .toSet()
              .intersection(configIds[baseline]!.toSet())
              .toList()
            ..sort();
      if (shared.isEmpty) {
        out.writeln('| ${c.label} | 0 | no shared questions | – |');
        continue;
      }
      final diffs = [
        for (final id in shared) c.score(id)! - baseline.score(id)!,
      ];
      final (lo, hi) = interval(diffs);
      out.writeln(
        '| ${c.label} | ${shared.length} | ${f(mean(diffs))} (${f(lo)} to ${f(hi)}) '
        '| ${diffs.where((d) => d > 0).length} / ${diffs.where((d) => d == 0).length} / ${diffs.where((d) => d < 0).length} |',
      );
    }
  }

  final categories = <String>{
    for (final c in configs)
      for (final id in configIds[c]!)
        c.runs.first.rows[id]!['category']! as String,
  }.toList()..sort();
  out
    ..writeln()
    ..writeln('Mean score by category:')
    ..writeln()
    ..writeln('| Category | ${configs.map((c) => c.label).join(' | ')} |')
    ..writeln('|---|${configs.map((_) => '---').join('|')}|');
  for (final cat in categories) {
    final cells = [
      for (final c in configs)
        () {
          final qs = configIds[c]!
              .where((id) => c.runs.first.rows[id]!['category'] == cat)
              .toList();
          return qs.isEmpty
              ? '–'
              : '${f(mean([for (final id in qs) c.score(id)!]), 2)} (n=${qs.length})';
        }(),
    ];
    out.writeln('| $cat | ${cells.join(' | ')} |');
  }
  outLog.write(out);
  return 0;
}
