// Compares answer-evaluation runs, with repeat runs per configuration.
//
//   dart run tool/compare_runs.dart --split test \
//     --run agent=a1.json,a2.json,a3.json \
//     --run single=s1.json,s2.json,s3.json --baseline single
//
// For each configuration: the mean score of each run, the mean over runs with
// a 95% bootstrap interval (questions resampled, each question's score
// averaged over that configuration's runs), outcome counts, cost per correct
// answer (all attempts' cost, failed ones included) and model latency. Each
// configuration is compared with the baseline on the questions both answered,
// as a paired difference with a bootstrap interval. "Unstable" counts the
// questions whose score differs between repeat runs of one configuration.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:args/args.dart';

class Run {
  Run(this.path, Map<String, Object?> json)
    : cost = ((json['spend'] as Map?)?['spent_usd'] as num?)?.toDouble() ?? 0,
      rows = {
        for (final r
            in (json['questions']! as List).cast<Map<String, Object?>>())
          r['id']! as String: r.cast<String, Object?>(),
      };
  final String path;
  final double cost;
  final Map<String, Map<String, Object?>> rows;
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

void main(List<String> args) {
  final parser = ArgParser()
    ..addMultiOption('run', splitCommas: false)
    ..addOption('split', allowed: ['dev', 'test', 'all'], defaultsTo: 'test')
    ..addOption('baseline')
    ..addOption('samples', defaultsTo: '10000')
    ..addOption('seed', defaultsTo: '503');
  final o = parser.parse(args);
  final configs = <Config>[
    for (final spec in o.multiOption('run'))
      () {
        final i = spec.indexOf('=');
        if (i < 1) {
          throw FormatException('Use --run label=a.json,b.json: $spec');
        }
        return Config(spec.substring(0, i), [
          for (final p in spec.substring(i + 1).split(','))
            Run(
              p,
              jsonDecode(File(p).readAsStringSync()) as Map<String, Object?>,
            ),
        ]);
      }(),
  ];
  if (configs.isEmpty) {
    stderr.writeln(parser.usage);
    exit(64);
  }
  final split = o.option('split')!;
  final samples = int.parse(o.option('samples')!);
  final random = Random(int.parse(o.option('seed')!));

  bool inSplit(Map<String, Object?> r) => split == 'all' || r['split'] == split;
  List<String> ids(Config c) => [
    for (final e in c.runs.first.rows.entries)
      if (inSplit(e.value) && c.runs.every((r) => r.rows.containsKey(e.key)))
        e.key,
  ]..sort();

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
    )
    ..writeln()
    ..writeln(
      '| Configuration | Runs | Questions | Mean score (95% CI) | Run means | Run-to-run SD | Correct / partial / incorrect / failed (avg per run) | Unstable questions | Cost per correct | Model latency p50 / p95 |',
    )
    ..writeln('|---|---|---|---|---|---|---|---|---|---|');
  for (final c in configs) {
    if (ids(c).isEmpty) {
      stderr.writeln(
        '${c.label}: no question is in split "$split" and in every run of it.',
      );
      exit(65);
    }
  }
  for (final c in configs) {
    final qs = ids(c);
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
    // Cost per run: per-question costs when the report has them, else the
    // run's total spend (only when the comparison covers all its rows).
    double? cost = 0.0;
    var correct = 0;
    final latencies = <int>[];
    for (final r in c.runs) {
      final hasRowCost = r.rows.values.any((row) => row['cost_usd'] != null);
      if (!hasRowCost) {
        // A run's total spend covers all its rows, so it is the cost of
        // the compared questions only when they are exactly those rows.
        final covers =
            split == 'all' &&
            r.rows.length == qs.length &&
            qs.every(r.rows.containsKey);
        cost = covers && cost != null ? cost + r.cost : null;
      }
      for (final id in qs) {
        final row = r.rows[id]!;
        if (hasRowCost && cost != null) {
          cost += (row['cost_usd'] as num?)?.toDouble() ?? 0;
        }
        if (verdict(row) == 'correct') correct++;
        if (row['model_latency_ms'] case final int ms) latencies.add(ms);
      }
    }
    latencies.sort();
    String pct(double p) => latencies.isEmpty
        ? 'n/a'
        : '${(latencies[((latencies.length - 1) * p).round()] / 1000).toStringAsFixed(1)} s';
    final costCell = cost == null
        ? 'n/a (an older report has no per-question cost)'
        : correct == 0
        ? 'no correct answers'
        : '\$${f(cost / correct, 4)}';
    out.writeln(
      '| ${c.label} | ${c.runs.length} | ${qs.length} | ${f(mean(perQuestion))} (${f(lo)}–${f(hi)}) '
      '| ${runMeans.map(f).join(', ')} | ${f(sd(runMeans))} '
      '| ${f(avg((r) => verdict(r) == 'correct'), 1)} / ${f(avg((r) => verdict(r) == 'partial'), 1)} / '
      '${f(avg((r) => verdict(r) == 'incorrect'), 1)} / ${f(avg((r) => verdict(r) == 'failed'), 1)} '
      '| $unstable of ${qs.length} | $costCell | ${pct(0.5)} / ${pct(0.95)} |',
    );
  }

  final baseline = o.option('baseline') == null
      ? null
      : configs.where((c) => c.label == o.option('baseline')).firstOrNull ??
            (() {
              stderr.writeln(
                'Unknown --baseline ${o.option('baseline')}; labels: '
                '${configs.map((c) => c.label).join(', ')}.',
              );
              exit(64);
            })();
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
      final shared = ids(c).toSet().intersection(ids(baseline).toSet()).toList()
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
      for (final id in ids(c)) c.runs.first.rows[id]!['category']! as String,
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
          final qs = ids(
            c,
          ).where((id) => c.runs.first.rows[id]!['category'] == cat).toList();
          return qs.isEmpty
              ? '–'
              : '${f(mean([for (final id in qs) c.score(id)!]), 2)} (n=${qs.length})';
        }(),
    ];
    out.writeln('| $cat | ${cells.join(' | ')} |');
  }
  stdout.write(out);
}
