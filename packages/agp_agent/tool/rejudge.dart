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
// differ. Before any judge call: report rows and traces must have unique
// ids, the benchmark corpus must be the one the report recorded
// (corpus_hash), and each selected question is checked: the trace matches the
// report row (id, answer, citations), the benchmark question has the query
// and split the run answered, and each cited passage's recorded text belongs
// to its citation and equals the span re-read from the benchmark transcripts.
// grounded_citations is recomputed against the benchmark's current evidence
// groups. Each re-graded row keeps its previous verdict under "rejudged" and
// its new grader under "grading"; every attempt's judge charge, failed ones
// included, accumulates under "rejudge_attempts" across repeated re-grades.
// Each attempt has an id, so replaying one the report already holds counts
// it once. The judge's exchanges, each attempt's id and its starting spend
// are recorded to OUTPUT.cassette.jsonl.gz.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:agp_memory/agp_memory.dart';
import 'package:args/args.dart';
import 'package:genkit/genkit.dart';

import 'cassette.dart';
import 'eval_providers.dart';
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
    ..addOption('replay')
    ..addOption('judge-model');
  addEvalProviderOptions(parser, judge: true);
  final ArgResults o;
  try {
    o = parser.parse(args);
  } on FormatException {
    if (await malformedEvalArgsContainCredential(args, env)) {
      errLog.writeln('A command argument contains a provider credential.');
      return 65;
    }
    errLog.writeln('Invalid arguments for rejudge.dart.');
    return 64;
  }
  final replayPath = o.option('replay');
  late final EvalProviders providers;
  try {
    providers = EvalProviders(
      o,
      environment: env,
      args: args,
      judging: true,
      liveOverride: liveTransport,
    );
  } on FormatException catch (error) {
    if (await malformedEvalArgsContainCredential(args, env)) {
      errLog.writeln('A command argument contains a provider credential.');
      return 65;
    }
    errLog.writeln(error.message);
    return 64;
  }
  final credentials = providers.credentials;
  final CassetteData? replay;
  try {
    await providers.prepare(answers: false, offline: replayPath != null);
    replay = replayPath == null
        ? null
        : readCassetteData(
            File(replayPath),
            containsCredential: credentials.contains,
          );
  } on OpenRouterFailure {
    errLog.writeln(
      'A command argument or replay input contains a provider credential.',
    );
    return 65;
  } on FormatException catch (error) {
    errLog.writeln(error.message);
    return 78;
  } on FileSystemException {
    errLog.writeln('Could not read the ChatGPT session or replay input.');
    return 78;
  }
  final legacy = replay != null && replay.header?.harnessVersion == null;
  final judgeProvider = providers.judge;
  if (replay != null) {
    final problems = providers.replayProblems(replay.header);
    if (problems.isNotEmpty) {
      errLog.writeln(problems.join('\n'));
      return 1;
    }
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
  final rawReport = File(reportPath).readAsStringSync();
  if (credentials.contains(rawReport)) {
    errLog.writeln('The input report contains a provider credential.');
    return 65;
  }
  final report = jsonDecode(rawReport) as Map<String, Object?>;
  if (credentials.contains(report)) {
    errLog.writeln('The input report contains a provider credential.');
    return 65;
  }
  final rows = (report['questions']! as List)
      .map((e) => Map<String, Object?>.from(e as Map))
      .toList();
  final rowsById = <String, Map<String, Object?>>{};
  final duplicateRows = <String>{
    for (final r in rows)
      if (rowsById.putIfAbsent(r['id']! as String, () => r) != r)
        r['id']! as String,
  };
  if (duplicateRows.isNotEmpty) {
    errLog.writeln(
      'Report $reportPath has more than one row for: '
      '${(duplicateRows.toList()..sort()).join(', ')}.',
    );
    return 65;
  }
  if (replay != null && replay.problems.isNotEmpty) {
    errLog.writeln('Cannot replay $replayPath: ${replay.problems.join('; ')}.');
    return 65;
  }
  final Benchmark benchmark;
  try {
    benchmark = await loadEvalBenchmark(
      Directory(o.option('benchmark')!),
      credentials.contains,
    );
  } on OpenRouterFailure {
    errLog.writeln('The benchmark contains a provider credential.');
    return 65;
  }
  final questions = {for (final q in benchmark.questions) q.id: q};
  // Only the labels may change: the corpus must be the one the run answered.
  final corpus = corpusHash(benchmark);
  if (report['corpus_hash'] != corpus) {
    errLog.writeln(
      report['corpus_hash'] == null
          ? 'Report $reportPath does not record its corpus; re-derive it '
                'with eval_answers --replay --reparse first.'
          : 'The benchmark corpus differs from the one report $reportPath '
                'was run on (${report['corpus_hash']}, now $corpus).',
    );
    return 65;
  }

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
    if (credentials.contains(line)) {
      errLog.writeln('An input trace contains a provider credential.');
      return 65;
    }
    final t = Map<String, Object?>.from(jsonDecode(line) as Map);
    if (credentials.contains(t)) {
      errLog.writeln('An input trace contains a provider credential.');
      return 65;
    }
    final tid = t['id'] as String?;
    if (tid == null) {
      errLog.writeln('Trace line in ${tracesFile.path} has no "id".');
      return 65;
    }
    if (traces.containsKey(tid)) {
      errLog.writeln('Traces ${tracesFile.path} have more than one $tid.');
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
    // The benchmark question must be the one the run answered, in the same
    // split.
    final query = questions[id]!.query;
    if (row['query'] != query ||
        (trace.containsKey('query') && trace['query'] != query)) {
      errLog.writeln(
        'Question mismatch for $id: the report answered "${row['query']}", '
        'but the benchmark asks "$query".',
      );
      return 65;
    }
    if (row['split'] != questions[id]!.split) {
      errLog.writeln(
        'Split mismatch for $id: the report ran it in "${row['split']}", '
        'but the benchmark puts it in "${questions[id]!.split}".',
      );
      return 65;
    }
  }

  // The judge must see the passages the answer cited: each recorded passage
  // text belongs to its citation and matches the benchmark transcript span.
  final store = await benchmark.materialize();
  try {
    for (final id in only.toList()..sort()) {
      final problem = await _checkCitedEvidence(
        store,
        traces[id]!,
        rowsById[id]!,
      );
      if (problem != null) {
        errLog.writeln('Cited evidence mismatch for $id: $problem');
        return 65;
      }
    }
  } finally {
    await store.close();
  }

  // Before any paid call, so the results always have somewhere to go.
  out.parent.createSync(recursive: true);
  final originalJudge = report['judge_model']! as String;
  late final String judgeId;
  try {
    judgeId = modelFor(
      judgeProvider,
      o.option('judge-model') ??
          (judgeProvider == EvalProvider.claudeCode
              ? claudeCodeJudgeModel
              : originalJudge),
    );
  } on FormatException catch (error) {
    errLog.writeln(error.message);
    return 64;
  }
  final capUsd = replay != null
      ? (replay.header?.capUsd ?? 1e9)
      : double.parse(o.option('spend-cap')!);
  final ledger = SpendLedger(
    capUsd: capUsd,
    journalPath: '${out.path}.journal.jsonl',
    stopOnUnknownCharge:
        replay?.header?.stopsOnUnknownCharge ?? judgeProvider.metered,
    tokenReporting: !judgeProvider.metered,
    listPrice: providers.listPrice ?? replay?.header?.listPrice,
  );
  final live = replay == null
      ? providers.transport(judgeProvider, grading: true, answers: false)
      : null;
  final files = RunFiles(out.path);
  final regraded = <String>[];
  final errors = <String, String>{};
  // Every row names its grader, so rows re-graded here never pass for rows
  // graded under the report's original rules.
  final reportGrading =
      (report['grading'] as Map?)?.cast<String, Object?>() ??
      {'judge_model': originalJudge, 'rules_version': null};
  for (final row in rows) {
    row['grading'] ??= reportGrading;
  }
  final attempted = <String>[];
  Future<void> grade(Map<String, Object?> row) async {
    final id = row['id']! as String;
    attempted.add(id);
    final q = questions[id]!;
    final answer = row['answer'] as String?;
    if (answer == null) {
      outLog.writeln('$id has no answer to regrade.');
      return;
    }
    final grounded = q.evidence.isNotEmpty
        ? firstSatisfiedRank(cited[id] ?? const [], q.evidence) != null
        : null;
    final recorded = replay?.exchanges[id] ?? const <Exchange>[];
    final tape = replay == null
        ? QuestionTape.record(
            id,
            live!,
            containsCredential: credentials.contains,
          )
        : QuestionTape.replay(id, recorded);
    // Each paid attempt has one identity: new for a live call, the recorded
    // one on replay (derived from the exchanges for older cassettes), so
    // replaying an attempt the report already holds never charges it twice.
    final attemptId = replay == null
        ? _newAttemptId()
        : replay.attempts[id]?.id ??
              requestHash(jsonEncode([for (final e in recorded) e.toJson()]));
    // The cap counts charges in recorded order, from where the recording
    // started this question.
    final recordedStart = replay?.attempts[id]?.startingSpentUsd;
    if (recordedStart != null) ledger.capSpentUsd = recordedStart;
    final startingSpentUsd = recordedStart ?? ledger.capSpentUsd;
    final ai = Genkit(isDevEnv: false, promptDir: null);
    var succeeded = false;
    String? error;
    // Paid attempts accumulate across failures and repeated re-grades. A row
    // re-graded before attempts were recorded keeps that earlier charge.
    final attempts = [
      ...?(row['rejudge_attempts'] as List?),
      if (row['rejudge_attempts'] == null)
        if (row['rejudged'] case final Map<String, Object?> earlier)
          {
            'benchmark_hash': earlier['benchmark_hash'],
            'judge_cost_usd': earlier['judge_cost_usd'],
            'succeeded': true,
          },
    ];
    final alreadyCounted = attempts.any(
      (a) => a is Map && a['id'] == attemptId,
    );
    try {
      final model = defineEvalModel(
        ai,
        judgeId,
        'judge',
        judgeProvider,
        tape,
        ledger,
        replay: replay != null,
        legacyRequest: legacy,
      );
      final judgement = await judgeAnswer(
        ai,
        model,
        q,
        answer,
        cited[id] ?? const [],
      );
      tape.checkComplete();
      final before = row['judgement'] as Map?;
      // The active grade's provenance always names the labels it was graded
      // with. Replaying the active attempt again keeps it unchanged; its
      // charge is counted once either way (rejudge_attempts below).
      final active = row['rejudged'] as Map?;
      if (!alreadyCounted || active?['benchmark_hash'] != benchmark.hash) {
        row['rejudged'] = {
          'previous_verdict': before?['verdict'],
          'previous_score': row['score'],
          'previous_grounded_citations': row['grounded_citations'],
          'previous_grading': row['grading'],
          'benchmark_hash': benchmark.hash,
          'judge_cost_usd': sumExchangeCosts(
            tape.exchanges,
            metered: judgeProvider.metered,
          ),
        };
      }
      row
        ..remove('judge_error')
        ..['grounded_citations'] = grounded
        ..['judgement'] = judgement
        ..['score'] = scoreForVerdict(judgement['verdict'] as String?)
        ..['grading'] = gradingFor(judgeId, provider: judgeProvider.flag);
      regraded.add(id);
      succeeded = true;
      outLog.writeln(
        '$id ${before?['verdict']} -> ${judgement['verdict']}  ${ledger.progressLabel}',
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
    final unknown = unknownCharges(
      tape.exchanges,
      metered: judgeProvider.metered,
    );
    row['rejudge_attempts'] = [
      ...attempts,
      if (!alreadyCounted)
        {
          'id': attemptId,
          'benchmark_hash': benchmark.hash,
          'grading': gradingFor(judgeId, provider: judgeProvider.flag),
          // Charged whether or not the reply passed validation.
          'judge_cost_usd': sumExchangeCosts(
            tape.exchanges,
            metered: judgeProvider.metered,
          ),
          if (unknown > 0) 'unknown_charges': unknown,
          'succeeded': succeeded,
          'error': ?error,
        },
    ];
    files
      ..addAttempt(
        RecordedAttempt(
          question: id,
          id: attemptId,
          startingSpentUsd: startingSpentUsd,
        ),
      )
      ..addExchanges(tape);
    final earlierCalls = (traces[id]?['rejudge_calls'] as List?) ?? const [];
    traces[id] = {
      ...?traces[id],
      // Each re-grade keeps its judge calls; earlier ones stay in the list.
      'rejudge_calls': [
        ...earlierCalls,
        if (!earlierCalls.any((c) => c is Map && c['attempt_id'] == attemptId))
          {
            'attempt_id': attemptId,
            ...tape.trace(),
            'benchmark_hash': benchmark.hash,
            'succeeded': succeeded,
            'error': ?error,
          },
      ],
    };
  }

  final selectedRows = rows.where((r) => only.contains(r['id'])).toList();
  final concurrency = replay == null ? providers.judgeConcurrency : 1;
  for (var i = 0; i < selectedRows.length; i += concurrency) {
    if (ledger.authorizationFailure != null ||
        (replay == null && ledger.stopReason != null)) {
      break;
    }
    await Future.wait(selectedRows.skip(i).take(concurrency).map(grade));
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
        'grading': row['grading'],
      });
    }
  }
  files
    ..setHeader(
      CassetteHeader(
        harnessVersion: legacy ? null : currentHarnessVersion,
        benchmark: benchmark.id,
        benchmarkHash: benchmark.hash,
        capUsd: ledger.capUsd,
        questionIds: attempted..sort(),
        stopsOnUnknownCharge: ledger.stopOnUnknownCharge,
        provider: providers.provider.flag,
        judgeProvider: judgeProvider.flag,
        listPrice: ledger.listPrice,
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
      'config': {
        'provider': providers.provider.flag,
        'judge_provider': judgeProvider.flag,
        'judge_model': judgeId,
        'generation_controls': generationControls(judgeProvider),
        if (judgeProvider == EvalProvider.claudeCode)
          'judge_concurrency': concurrency,
        if (ledger.listPrice case final price?)
          'list_price_per_mtok': [price.input, price.output],
      },
      if ((ledger.authorizationFailure ?? ledger.stopReason) case final stop?)
        'stop_reason': '$stop',
      // An earlier re-grade of the input report, kept with its spend.
      'previous': ?previousRejudged,
    }
    ..['summary'] = summarizeRows(rows, legacyJudgeScores: legacy)
    ..['by_category'] = {
      for (final c in rows.map((r) => r['category']! as String).toSet())
        c: summarizeRows(
          rows.where((r) => r['category'] == c).toList(),
          legacyJudgeScores: legacy,
        ),
    };
  out.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(report));
  outLog.writeln(jsonEncode(report['summary']));
  if (ledger.authorizationFailure case final failure?) {
    errLog.writeln('$failure. Partial results saved to ${out.path}.');
    return evalAuthorizationExitCode;
  }
  if (ledger.stopReason case final stop? when replay == null) {
    errLog.writeln('$stop. Partial results saved to ${out.path}.');
  }
  if (errors.isNotEmpty) {
    errLog.writeln(
      'Rejudge failed on ${errors.length} question(s): ${(errors.keys.toList()..sort()).join(', ')}',
    );
    return legacy ? 1 : judgeErrorExitCode;
  }
  if (!legacy &&
      rows.any(
        (row) => row['score'] == null || row.containsKey('judge_error'),
      )) {
    errLog.writeln(
      'Judging incomplete: the report still contains ungraded questions.',
    );
    return judgeErrorExitCode;
  }
  return 0;
}

String _newAttemptId() {
  final random = Random.secure();
  return [
    for (var i = 0; i < 16; i++)
      random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();
}

/// Why the passages [trace] gives the judge are not the ones [row] cites, or
/// null when they are. The text recorded for each citation must be the text
/// the judge is given, and must equal the span re-read from the benchmark's
/// transcripts.
Future<String?> _checkCitedEvidence(
  MemoryStore store,
  Map<String, Object?> trace,
  Map<String, Object?> row,
) async {
  final citations = (row['citations'] as List?) ?? const [];
  final citedText = (trace['cited_text'] as List?) ?? const [];
  final List<String> texts;
  if (trace['cited_passages'] case final List<Object?> pairs) {
    if (pairs.length != citations.length) {
      return 'trace records ${pairs.length} cited passage(s) for '
          '${citations.length} citation(s).';
    }
    texts = [];
    for (final (i, raw) in pairs.indexed) {
      final pair = raw is Map ? raw : const <String, Object?>{};
      if (!jsonDeepEquals(pair['citation'], citations[i])) {
        return 'cited passage ${i + 1} is recorded for a different citation.';
      }
      if (pair['text'] is! String) {
        return 'cited passage ${i + 1} has no text.';
      }
      texts.add(pair['text']! as String);
    }
    if (!jsonDeepEquals(texts, citedText)) {
      return 'cited_text differs from the passages recorded per citation.';
    }
  } else {
    // Traces older than cited_passages: cited_text follows citation order.
    if (citedText.length != citations.length) {
      return 'trace has ${citedText.length} cited passage(s) for '
          '${citations.length} citation(s).';
    }
    texts = [for (final t in citedText) '$t'];
  }
  for (final (i, raw) in citations.indexed) {
    final SourceRef ref;
    try {
      ref = SourceRef.fromJson(Map<String, dynamic>.from(raw as Map));
    } on Object {
      return 'citation ${i + 1} is not a source reference.';
    }
    final passage = await store.readCitedPassage(ref);
    if (passage == null) {
      return 'citation ${i + 1} cannot be re-read from the benchmark '
          'transcripts.';
    }
    if (passage.text != texts[i]) {
      return 'the text recorded for citation ${i + 1} differs from the '
          'benchmark transcript span.';
    }
  }
  return null;
}
