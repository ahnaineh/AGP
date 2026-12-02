// Re-grades chosen questions of a finished run against the benchmark's
// current labels, without re-running the assistant. Use it after a label fix
// so every run is graded with the same labels.
//
//   OPENROUTER_API_KEY=... dart run tool/rejudge.dart \
//     --benchmark ../../eval/benchmarks/larkspur --report run.json \
//     --only t003,t007 --spend-cap 0.2 --output run.rejudged.json
//
// The judge sees exactly what it saw before (question, labels, the saved
// answer and the cited passages from the run's traces); only the labels can
// differ. Each re-graded row keeps its previous verdict under "rejudged".
// The judge's exchanges are recorded to OUTPUT.cassette.jsonl.gz.
import 'dart:convert';
import 'dart:io';

import 'package:agp_memory/agp_memory.dart';
import 'package:args/args.dart';
import 'package:genkit/genkit.dart';

import 'cassette.dart';
import 'judge.dart';
import 'openrouter_model.dart';

Future<void> main(List<String> args) async {
  final o =
      (ArgParser()
            ..addOption('benchmark', mandatory: true)
            ..addOption('report', mandatory: true)
            ..addOption('traces')
            ..addOption('only', mandatory: true)
            ..addOption('spend-cap', defaultsTo: '0.5')
            ..addOption('output', mandatory: true))
          .parse(args);
  final key = Platform.environment['OPENROUTER_API_KEY'];
  if (key == null || key.trim().isEmpty) {
    stderr.writeln('Set OPENROUTER_API_KEY.');
    exit(78);
  }
  final out = File(o.option('output')!);
  if (out.existsSync()) {
    stderr.writeln('Refusing to overwrite ${out.path}');
    exit(73);
  }
  // Before any paid call, so the results always have somewhere to go.
  out.parent.createSync(recursive: true);
  final reportPath = o.option('report')!;
  final report =
      jsonDecode(File(reportPath).readAsStringSync()) as Map<String, Object?>;
  final tracesFile = File(o.option('traces') ?? '$reportPath.traces.jsonl.gz');
  final cited = <String, List<String>>{};
  final traces = <String, Map<String, Object?>>{};
  for (final line in const LineSplitter().convert(
    utf8.decode(gzip.decode(tracesFile.readAsBytesSync())),
  )) {
    if (line.trim().isEmpty) continue;
    final t = jsonDecode(line) as Map<String, Object?>;
    traces[t['id']! as String] = t;
    cited[t['id']! as String] = (t['cited_text'] as List? ?? const [])
        .cast<String>();
  }
  final benchmark = await Benchmark.load(Directory(o.option('benchmark')!));
  final questions = {for (final q in benchmark.questions) q.id: q};
  final judgeId = report['judge_model']! as String;
  final ledger = SpendLedger(
    capUsd: double.parse(o.option('spend-cap')!),
    journalPath: '${out.path}.journal.jsonl',
  );
  final live = openRouterTransport(key);
  final files = RunFiles(out.path);
  final rows = (report['questions']! as List).cast<Map<String, Object?>>();
  final only = o.option('only')!.split(',').map((s) => s.trim()).toSet();
  final regraded = <String>[];
  final errors = <String, String>{};
  for (final row in rows) {
    final id = row['id']! as String;
    if (!only.contains(id)) continue;
    final q =
        questions[id] ?? (throw StateError('$id is not in the benchmark'));
    final answer = row['answer'] as String?;
    if (answer == null) {
      stdout.writeln('$id has no answer (failed run); it stays incorrect.');
      continue;
    }
    final tape = QuestionTape.record(id, live);
    final ai = Genkit(isDevEnv: false, promptDir: null);
    try {
      final judgement = await judgeAnswer(
        ai,
        defineOpenRouterModel(
          ai,
          modelId: judgeId,
          transport: tape.transportFor('judge'),
          ledger: ledger,
        ),
        q,
        answer,
        cited[id] ?? const [],
      );
      final before = row['judgement'] as Map?;
      row
        ..['rejudged'] = {
          'previous_verdict': before?['verdict'],
          'previous_score': row['score'],
          'benchmark_hash': benchmark.hash,
        }
        ..remove('judge_error')
        ..['judgement'] = judgement
        ..['score'] = switch (judgement['verdict']) {
          'correct' => 1.0,
          'partial' => 0.5,
          _ => 0.0,
        };
      regraded.add(id);
      stdout.writeln(
        '$id ${before?['verdict']} -> ${judgement['verdict']}  \$${ledger.spentUsd.toStringAsFixed(3)}',
      );
    } on Object catch (e) {
      // Keep the previous judgement and go on, so judge calls already paid
      // for are not lost.
      errors[id] = '$e';
      stdout.writeln('$id kept its previous verdict: $e');
    } finally {
      await ai.shutdown();
    }
    files.addExchanges(tape);
    traces[id] = {
      ...?traces[id],
      // Each re-grade keeps its judge calls; earlier ones stay in the list.
      'rejudge_calls': [
        ...((traces[id]?['rejudge_calls'] as List?) ?? const []),
        tape.trace(),
      ],
    };
  }
  // Every row's trace, with its cited passages, so the output can be
  // re-graded again with the same evidence.
  for (final row in rows) {
    final id = row['id']! as String;
    if (traces[id] case final trace?) {
      files.addTrace({
        ...trace,
        'judgement': row['judgement'],
        'score': row['score'],
      });
    }
  }
  files.write();
  report
    ..['rejudged'] = {
      'from': reportPath,
      // Rows not listed in "questions" keep the original labels' grading.
      'original_benchmark_hash': report['benchmark_hash'],
      'benchmark_hash': benchmark.hash,
      'questions': regraded..sort(),
      if (errors.isNotEmpty) 'errors': errors,
      'judge_spend': ledger.toJson(),
    }
    ..['summary'] = summarizeRows(rows)
    ..['by_category'] = {
      for (final c in rows.map((r) => r['category']! as String).toSet())
        c: summarizeRows(rows.where((r) => r['category'] == c).toList()),
    };
  out.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(report));
  stdout.writeln(jsonEncode(report['summary']));
}
