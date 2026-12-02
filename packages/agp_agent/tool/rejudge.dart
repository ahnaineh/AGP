// Re-grades chosen questions of a finished run against the benchmark's
// current labels, without re-running the assistant. Use it after a label fix
// so every run is graded with the same labels.
//
//   OPENROUTER_API_KEY=... dart run tool/rejudge.dart \
//     --benchmark ../../eval/benchmarks/larkspur --report run.json \
//     --only t003,t007 --spend-cap 0.2 --output run.rejudged.json
//
// Pass --replay CASSETTE to re-grade offline from recorded rejudge judge
// exchanges without an API key.
//
// The judge sees exactly what it saw before (question, labels, the saved
// answer and the cited passages from the run's traces); only the labels can
// differ. Each selected question's trace is validated against the report row
// (id, answer, citations) before calling the judge, and grounded_citations is
// recomputed against the benchmark's current evidence groups. Each re-graded
// row keeps its previous verdict and rejudge judge cost under "rejudged".
// The judge's exchanges are recorded to OUTPUT.cassette.jsonl.gz.
import 'dart:convert';
import 'dart:io';

import 'package:agp_memory/agp_memory.dart';
import 'package:args/args.dart';
import 'package:genkit/genkit.dart';

import 'cassette.dart';
import 'judge.dart';
import 'openrouter_model.dart';

Future<void> main(List<String> args) async => exit(await runRejudge(args));

Future<int> runRejudge(
  List<String> args, {
  ChatTransport? liveTransport,
  StringSink? outSink,
  StringSink? errSink,
  Map<String, String>? environment,
}) async {
  final outLog = outSink ?? stdout;
  final errLog = errSink ?? stderr;
  final env = environment ?? Platform.environment;
  final parser = ArgParser()
    ..addOption('benchmark', mandatory: true)
    ..addOption('report', mandatory: true)
    ..addOption('traces')
    ..addOption('only', mandatory: true)
    ..addOption('spend-cap', defaultsTo: '0.5')
    ..addOption('output', mandatory: true)
    ..addOption('replay');
  final ArgResults o;
  try {
    o = parser.parse(args);
  } on FormatException catch (e) {
    errLog.writeln(e.message);
    return 64;
  }
  final replayPath = o.option('replay');
  final replay = replayPath == null ? null : readCassetteData(File(replayPath));
  final key = env['OPENROUTER_API_KEY'];
  if (replay == null &&
      liveTransport == null &&
      (key == null || key.trim().isEmpty)) {
    errLog.writeln('Set OPENROUTER_API_KEY, or pass --replay CASSETTE.');
    return 78;
  }
  final out = File(o.option('output')!);
  if (out.existsSync()) {
    errLog.writeln('Refusing to overwrite ${out.path}');
    return 73;
  }
  final only = o
      .option('only')!
      .split(',')
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toSet();
  if (only.isEmpty) {
    errLog.writeln('--only must name at least one question id.');
    return 64;
  }
  final reportPath = o.option('report')!;
  final report =
      jsonDecode(File(reportPath).readAsStringSync()) as Map<String, Object?>;
  final rows = (report['questions']! as List)
      .map((e) => Map<String, Object?>.from(e as Map))
      .toList();
  final rowsById = {for (final r in rows) r['id']! as String: r};
  final benchmark = await Benchmark.load(Directory(o.option('benchmark')!));
  final questions = {for (final q in benchmark.questions) q.id: q};

  // Validate every --only id against both the report and the benchmark up front.
  final missingFromReport = only.difference(rowsById.keys.toSet()).toList()
    ..sort();
  if (missingFromReport.isNotEmpty) {
    errLog.writeln(
      'Unknown --only question id(s) not in report $reportPath: '
      '${missingFromReport.join(', ')}',
    );
    return 64;
  }
  final missingFromBenchmark = only.difference(questions.keys.toSet()).toList()
    ..sort();
  if (missingFromBenchmark.isNotEmpty) {
    errLog.writeln(
      'Unknown --only question id(s) not in benchmark ${benchmark.id}: '
      '${missingFromBenchmark.join(', ')}',
    );
    return 64;
  }

  final tracesFile = File(o.option('traces') ?? '$reportPath.traces.jsonl.gz');
  if (!tracesFile.existsSync()) {
    errLog.writeln('Missing traces file: ${tracesFile.path}');
    return 65;
  }
  final cited = <String, List<String>>{};
  final traces = <String, Map<String, Object?>>{};
  for (final line in const LineSplitter().convert(
    utf8.decode(gzip.decode(tracesFile.readAsBytesSync())),
  )) {
    if (line.trim().isEmpty) continue;
    final t = Map<String, Object?>.from(jsonDecode(line) as Map);
    final tid = t['id'] as String?;
    if (tid == null) {
      errLog.writeln('Trace line in ${tracesFile.path} has no "id".');
      return 65;
    }
    traces[tid] = t;
    cited[tid] = (t['cited_text'] as List? ?? const []).cast<String>();
  }

  // Validate each selected question's trace before making any judge call.
  for (final id in only.toList()..sort()) {
    final row = rowsById[id]!;
    final trace = traces[id];
    if (trace == null) {
      errLog.writeln('Missing trace for $id in ${tracesFile.path}.');
      return 65;
    }
    if (trace['id'] != id) {
      errLog.writeln('Trace id mismatch for $id: found ${trace['id']}.');
      return 65;
    }
    if (trace['answer'] != row['answer']) {
      errLog.writeln(
        'Trace answer mismatch for $id: trace answer does not match report row.',
      );
      return 65;
    }
    if (!jsonDeepEquals(trace['citations'], row['citations'])) {
      errLog.writeln(
        'Trace citations mismatch for $id: trace citations do not match report row.',
      );
      return 65;
    }
  }

  // Before any paid call, so the results always have somewhere to go.
  out.parent.createSync(recursive: true);
  final judgeId = report['judge_model']! as String;
  final capUsd = replay != null
      ? (replay.header?.capUsd ?? 1e9)
      : double.parse(o.option('spend-cap')!);
  final ledger = SpendLedger(
    capUsd: capUsd,
    journalPath: '${out.path}.journal.jsonl',
  );
  final live = replay == null
      ? (liveTransport ?? openRouterTransport(key!))
      : null;
  final files = RunFiles(out.path);
  final regraded = <String>[];
  final errors = <String, String>{};
  for (final row in rows) {
    final id = row['id']! as String;
    if (!only.contains(id)) continue;
    final q = questions[id]!;
    final answer = row['answer'] as String?;
    if (answer == null) {
      outLog.writeln('$id has no answer (failed run); it stays incorrect.');
      continue;
    }
    final grounded = q.evidence.isNotEmpty
        ? firstSatisfiedRank(cited[id] ?? const [], q.evidence) != null
        : null;
    final tape = replay == null
        ? QuestionTape.record(id, live!)
        : QuestionTape.replay(id, replay.exchanges[id] ?? const []);
    final ai = Genkit(isDevEnv: false, promptDir: null);
    var succeeded = false;
    String? error;
    try {
      final model = replay == null
          ? defineOpenRouterModel(
              ai,
              modelId: judgeId,
              transport: tape.transportFor('judge'),
              ledger: ledger,
            )
          : defineOpenRouterModel(
              ai,
              modelId: judgeId,
              transport: tape.transportFor('judge'),
              ledger: ledger,
              backoff: (_) => Duration.zero,
            );
      final judgement = await judgeAnswer(
        ai,
        model,
        q,
        answer,
        cited[id] ?? const [],
      );
      tape.checkComplete();
      final judgeCost = tape.exchanges.fold<double>(
        0,
        (sum, e) => sum + exchangeCost(e),
      );
      final before = row['judgement'] as Map?;
      row
        ..['rejudged'] = {
          'previous_verdict': before?['verdict'],
          'previous_score': row['score'],
          'previous_grounded_citations': row['grounded_citations'],
          'benchmark_hash': benchmark.hash,
          'judge_cost_usd': judgeCost,
        }
        ..remove('judge_error')
        ..['grounded_citations'] = grounded
        ..['judgement'] = judgement
        ..['score'] = scoreForVerdict(judgement['verdict'] as String?);
      regraded.add(id);
      succeeded = true;
      outLog.writeln(
        '$id ${before?['verdict']} -> ${judgement['verdict']}  \$${ledger.spentUsd.toStringAsFixed(3)}',
      );
    } on Object catch (e) {
      // Keep the previous judgement and go on, so judge calls already paid
      // for are not lost.
      error = '$e';
      errors[id] = error;
      outLog.writeln('$id kept its previous verdict: $e');
    } finally {
      await ai.shutdown();
    }
    files.addExchanges(tape);
    traces[id] = {
      ...?traces[id],
      // Each re-grade keeps its judge calls; earlier ones stay in the list.
      'rejudge_calls': [
        ...((traces[id]?['rejudge_calls'] as List?) ?? const []),
        {
          ...tape.trace(),
          'benchmark_hash': benchmark.hash,
          'succeeded': succeeded,
          'error': ?error,
        },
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
        'grounded_citations': row['grounded_citations'],
        'judgement': row['judgement'],
        'score': row['score'],
      });
    }
  }
  files
    ..setHeader(
      CassetteHeader(
        benchmark: benchmark.id,
        benchmarkHash: benchmark.hash,
        capUsd: ledger.capUsd,
        questionIds: only.toList()..sort(),
      ),
    )
    ..write();
  final previousRejudged = report['rejudged'] as Map?;
  final originalHash =
      previousRejudged?['original_benchmark_hash'] ?? report['benchmark_hash'];
  report
    ..['questions'] = rows
    ..['rejudged'] = {
      'from': reportPath,
      // Rows not listed in "questions" keep the original labels' grading.
      'original_benchmark_hash': originalHash,
      'benchmark_hash': benchmark.hash,
      'questions': regraded..sort(),
      'replay_of': ?replayPath,
      if (errors.isNotEmpty) 'errors': errors,
      'judge_spend': ledger.toJson(),
    }
    ..['summary'] = summarizeRows(rows)
    ..['by_category'] = {
      for (final c in rows.map((r) => r['category']! as String).toSet())
        c: summarizeRows(rows.where((r) => r['category'] == c).toList()),
    };
  out.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(report));
  outLog.writeln(jsonEncode(report['summary']));
  if (errors.isNotEmpty) {
    errLog.writeln(
      'Rejudge failed on ${errors.length} question(s): ${(errors.keys.toList()..sort()).join(', ')}',
    );
    return 1;
  }
  return 0;
}
