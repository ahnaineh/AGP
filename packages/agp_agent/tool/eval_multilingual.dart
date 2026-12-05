import 'dart:convert';
import 'dart:io';

import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:agp_memory_embeddings/agp_memory_embeddings.dart';
import 'package:args/args.dart';
import 'package:genkit/genkit.dart';

import 'arabic_search.dart';
import 'cassette.dart';
import 'dev_translations.dart';
import 'eval_providers.dart';
import 'judge.dart' show benchmarkHasCredential, loadEvalBenchmark;
import 'openrouter_model.dart';
import 'query_translation.dart';

/// Runs matched retrieval conditions on one frozen split. Set
/// AGP_E5_TEST_INSTALL to the same local bundle root as the native tests.
///
/// --query-translation adds conditions that search each question together
/// with its translations into the archive's languages, made by the app's
/// query translator with --model on the selected provider. Every
/// translation call is recorded in OUTPUT.cassette.jsonl.gz; pass --replay
/// with that cassette to rerun offline with no key. Each meeting's
/// story.json `spoken_languages` are its recording's configured languages.
Future<void> main(List<String> args) async =>
    exit(await runEvalMultilingual(args));

Future<int> runEvalMultilingual(
  List<String> args, {
  Map<String, String>? environment,
  StringSink? outSink,
  StringSink? errSink,
  ChatTransport? liveTransport,
}) async {
  final env = environment ?? Platform.environment;
  final outLog = outSink ?? stdout;
  final errLog = errSink ?? stderr;
  final parser = ArgParser()
    ..addFlag('english-baseline', negatable: false)
    ..addOption('split', allowed: ['dev', 'test'], defaultsTo: 'test')
    ..addOption(
      'dev-translations',
      help: 'Path to a cross-lingual dev translation JSON file',
    )
    ..addFlag('query-translation', negatable: false)
    ..addOption('model')
    ..addOption(
      'only',
      help: 'Translate only these comma-separated question IDs',
    )
    ..addOption('spend-cap', defaultsTo: '0.5')
    ..addOption(
      'output',
      help: 'Also write the report here; required with --query-translation',
    )
    ..addOption('replay', help: 'Translation cassette to replay offline');
  addEvalProviderOptions(parser);
  final model = env['AGP_E5_TEST_INSTALL'];
  late ArgResults options;
  late final EvalProviders providers;
  try {
    options = parser.parse(args);
  } on FormatException {
    if (await malformedEvalArgsContainCredential(args, env)) {
      errLog.writeln('A command argument contains a provider credential.');
      return 65;
    }
    errLog.writeln('Invalid arguments for eval_multilingual.dart.');
    return 64;
  }
  try {
    providers = EvalProviders(
      options,
      environment: env,
      args: args,
      liveOverride: liveTransport,
    );
    await providers.prepare(offline: true);
  } on OpenRouterFailure {
    errLog.writeln('A command argument contains a provider credential.');
    return 65;
  } on FormatException catch (error) {
    if (await malformedEvalArgsContainCredential(args, env)) {
      errLog.writeln('A command argument contains a provider credential.');
      return 65;
    }
    errLog.writeln(error.message);
    return 78;
  } on FileSystemException {
    errLog.writeln('Could not read the ChatGPT session.');
    return 78;
  }
  try {
    if (options.rest.length != 1) {
      throw const FormatException('Expected one benchmark directory');
    }
    if (options.option('dev-translations') != null &&
        (model == null || model.isEmpty)) {
      throw const FormatException(
        '--dev-translations requires AGP_E5_TEST_INSTALL',
      );
    }
    final translating = options.flag('query-translation');
    if (translating && options.option('output') == null) {
      throw const FormatException('--query-translation requires --output');
    }
    if (!translating && options.option('replay') != null) {
      throw const FormatException('--replay requires --query-translation');
    }
    if (options.option('output') case final out? when File(out).existsSync()) {
      throw FormatException('Refusing to overwrite $out');
    }
    if (options.option('output') case final out?) {
      File(out).parent.createSync(recursive: true);
    }
  } on FormatException catch (error) {
    errLog
      ..writeln(error.message)
      ..writeln(
        'Usage: dart run tool/eval_multilingual.dart BENCHMARK [options]',
      )
      ..writeln(parser.usage);
    return 64;
  }

  final Benchmark benchmark;
  try {
    benchmark = await loadEvalBenchmark(
      Directory(options.rest.single),
      providers.credentials.contains,
    );
  } on OpenRouterFailure {
    errLog.writeln('The benchmark contains a provider credential.');
    return 65;
  }
  final splits = {options.option('split')!};
  final defaultLanguage = options.flag('english-baseline') ? 'en' : null;
  final translationPath = options.option('dev-translations');
  if (translationPath != null) {
    final raw = await File(translationPath).readAsString();
    if (providers.credentials.contains(raw) ||
        providers.credentials.contains(jsonDecode(raw))) {
      errLog.writeln(
        'The dev translation input contains a provider credential.',
      );
      return 65;
    }
  }
  final translations = translationPath == null
      ? null
      : await loadDevTranslations(benchmark, File(translationPath));
  final reports = <Map<String, Object?>>[];
  final standard = await benchmark.materialize();
  QueryTranslationRun? queryTranslation;
  if (options.flag('query-translation')) {
    try {
      queryTranslation = await translateQuestions(
        benchmark,
        splits,
        targets: translationTargets(await standard.archiveLanguages()),
        modelId: options.option('model'),
        provider: providers.provider,
        sessionPath: providers.sessionPath,
        listPrice: providers.listPrice,
        only: options.option('only')?.split(',').map((s) => s.trim()).toSet(),
        capUsd: double.parse(options.option('spend-cap')!),
        output: options.option('output')!,
        replay: options.option('replay'),
        environment: env,
        args: args,
        liveTransport: liveTransport,
        providerSetup: providers,
      );
    } on OpenRouterFailure {
      errLog.writeln('A translation input contains a provider credential.');
      await standard.close();
      return 65;
    } on FormatException catch (error) {
      errLog.writeln(error.message);
      await standard.close();
      return 78;
    } on FileSystemException {
      errLog.writeln('Could not read the ChatGPT session or replay input.');
      await standard.close();
      return 78;
    }
  }
  Map<String, Object?>? diagnostic;
  IndexCoverage? coverage;
  String? profile;
  try {
    reports.add(
      await evaluateRetrieval(
        benchmark,
        standard,
        adapter: lexicalAdapter,
        adapterId: 'bm25',
        splits: splits,
        defaultLanguage: defaultLanguage,
      ),
    );
    if (queryTranslation != null && queryTranslation.translatedIds.isNotEmpty) {
      reports.add(
        await evaluateRetrieval(
          benchmark,
          standard,
          adapter: queryTranslation.adapter(),
          adapterId: 'bm25+translation',
          splits: splits,
          only: queryTranslation.translatedIds,
          defaultLanguage: defaultLanguage,
        ),
      );
    }
    final normalized = await materializeArabicBenchmark(benchmark);
    try {
      reports.add(
        await evaluateRetrieval(
          benchmark,
          normalized,
          adapter: normalizedArabicAdapter,
          adapterId: 'bm25-arabic',
          splits: splits,
          defaultLanguage: defaultLanguage,
        ),
      );
    } finally {
      await normalized.close();
    }

    if (model != null) {
      final encoder = await OnnxE5EmbeddingEncoder.open(Directory(model));
      try {
        profile = encoder.profile.id;
        coverage = await _index(benchmark, standard, encoder);
        final vectors = <String, Map<(String, int, int), double>>{};
        Future<Map<(String, int, int), double>> scores(String query) async {
          if (vectors[query] case final cached?) return cached;
          final result = await standard.semanticChunkScores(
            await encoder.encodeQuery(query),
          );
          if (result == null || result.isEmpty) {
            throw StateError('Active E5 index returned no scores');
          }
          return vectors[query] = result;
        }

        Future<List<ChunkPassage>> e5Search(
          BenchmarkQuestion q,
          AnswerRun run,
          String query,
          int k,
        ) async => (await run.search(
          ChunkSearchRequest(
            query: query,
            meetingIds: q.meetingIds,
            limit: k,
            includeLexical: false,
            vectorScores: await scores(query),
          ),
        )).passages;

        reports.add(
          await evaluateRetrieval(
            benchmark,
            standard,
            adapter: (q, run, k) => e5Search(q, run, q.query, k),
            adapterId: 'e5',
            splits: splits,
            defaultLanguage: defaultLanguage,
          ),
        );
        reports.add(
          await evaluateRetrieval(
            benchmark,
            standard,
            adapter: semanticAdapter(scores),
            adapterId: 'hybrid',
            splits: splits,
            defaultLanguage: defaultLanguage,
          ),
        );
        if (queryTranslation != null &&
            queryTranslation.translatedIds.isNotEmpty) {
          reports
            ..add(
              await evaluateRetrieval(
                benchmark,
                standard,
                adapter: queryTranslation.adapter(
                  scores: scores,
                  lexical: false,
                ),
                adapterId: 'e5+translation',
                splits: splits,
                only: queryTranslation.translatedIds,
                defaultLanguage: defaultLanguage,
              ),
            )
            ..add(
              await evaluateRetrieval(
                benchmark,
                standard,
                adapter: queryTranslation.adapter(scores: scores),
                adapterId: 'hybrid+translation',
                splits: splits,
                only: queryTranslation.translatedIds,
                defaultLanguage: defaultLanguage,
              ),
            );
        }
        if (translations != null) {
          diagnostic = await evaluateDevTranslations(
            benchmark,
            standard,
            translations,
            e5Search,
          );
        }
      } finally {
        await encoder.dispose();
      }
    }
  } finally {
    await standard.close();
  }
  final report = const JsonEncoder.withIndent('  ').convert({
    'benchmark': benchmark.id,
    'benchmark_hash': benchmark.hash,
    'embedding_profile': profile,
    'embedding_coverage': coverage?.toJson(),
    if (model == null)
      'skipped': {
        for (final condition in ['e5', 'hybrid'])
          condition: 'AGP_E5_TEST_INSTALL was not set',
      },
    if (queryTranslation != null)
      'translation_partial': queryTranslation.partial,
    'conditions': reports,
    if (diagnostic != null)
      'diagnostics': {'dev_query_translation': diagnostic},
    if (queryTranslation != null)
      'query_translation': queryTranslation.toJson(),
  });
  outLog.writeln(report);
  if (options.option('output') case final out?) {
    File(out).writeAsStringSync(report);
  }
  if (queryTranslation?.details['stop_reason'] case final String stop
      when options.option('replay') == null ||
          queryTranslation!.authorizationFailed) {
    errLog.writeln(
      '$stop. Partial results saved to ${options.option('output')}.',
    );
    return queryTranslation!.authorizationFailed
        ? evalAuthorizationExitCode
        : 1;
  }
  if (queryTranslation?.divergences.isNotEmpty ?? false) {
    errLog.writeln(queryTranslation!.divergences.join('\n'));
    errLog.writeln('Replay diverged; see query_translation.replay.');
    return 1;
  }
  return 0;
}

/// Each selected question's search wordings, from one recorded translation
/// call per question.
class QueryTranslationRun {
  QueryTranslationRun(
    this.wordings,
    this.rows,
    this.details,
    this.divergences, {
    required this.eligibleIds,
    this.authorizationFailed = false,
  });
  final Map<String, List<String>> wordings;
  final List<Map<String, Object?>> rows;
  final Map<String, Object?> details;
  final List<String> divergences;
  final Set<String> eligibleIds;
  final bool authorizationFailed;

  late final translatedIds = {
    for (final row in rows)
      if (row['status'] == 'ok') row['id']! as String,
  };
  bool get partial => translatedIds.length != eligibleIds.length;

  /// Translated wordings the encoder refused, per question: dropped, as the
  /// agent drops them, while the search goes on with the others.
  final dropped = <String, Map<int, String>>{};

  /// Searches each question with all its wordings, as the agent does. The
  /// original query is never dropped: its encoding failure still fails.
  RetrievalAdapter adapter({
    Future<Map<(String, int, int), double>> Function(String query)? scores,
    bool lexical = true,
  }) => (q, run, k) async {
    final all = wordings[q.id] ?? [q.query];
    final alternatives = <QueryVariant>[];
    for (final (i, wording) in all.indexed.skip(1)) {
      try {
        alternatives.add(
          QueryVariant(wording, vectorScores: await scores?.call(wording)),
        );
      } on Object catch (error) {
        (dropped[q.id] ??= {})[i] = error.runtimeType.toString();
      }
    }
    return (await run.search(
      ChunkSearchRequest(
        query: all.first,
        meetingIds: q.meetingIds,
        limit: k,
        includeLexical: lexical,
        vectorScores: await scores?.call(all.first),
        alternatives: alternatives,
      ),
    )).passages;
  };

  Map<String, Object?> toJson() => {
    ...details,
    'partial': partial,
    'translated_question_ids': translatedIds.toList(),
    'untranslated_question_ids': eligibleIds.difference(translatedIds).toList(),
    'summary': {
      for (final status in rows.map((r) => r['status']).toSet())
        '$status': rows.where((r) => r['status'] == status).length,
    },
    'questions': [
      for (final row in rows)
        {
          ...row,
          if (dropped[row['id']] case final wordings?)
            'dropped_wordings': [
              for (final MapEntry(:key, :value)
                  in (wordings.entries.toList()
                    ..sort((a, b) => a.key.compareTo(b.key))))
                {'wording': key, 'reason': value},
            ],
        },
    ],
  };
}

/// Translates every answerable question of [splits] once, recording (or,
/// with [replay], replaying) each call. A failed call leaves the question
/// with its original wording, as in the app.
Future<QueryTranslationRun> translateQuestions(
  Benchmark benchmark,
  Set<String> splits, {
  required List<String> targets,
  required String? modelId,
  required double capUsd,
  EvalProvider provider = EvalProvider.openrouter,
  String? sessionPath,
  ListPrice? listPrice,
  Set<String>? only,
  required String output,
  String? replay,
  required Map<String, String> environment,
  required List<String> args,
  ChatTransport? liveTransport,
  EvalProviders? providerSetup,
}) async {
  final providers =
      providerSetup ??
      EvalProviders.configured(
        provider: provider,
        environment: environment,
        args: args,
        sessionPath: sessionPath,
        listPrice: listPrice,
        liveOverride: liveTransport,
      );
  final credentials = providers.credentials;
  final eligible = {
    for (final q in benchmark.questions)
      if (splits.contains(q.split) && !q.expectAbstain) q.id,
  };
  await providers.prepare(offline: replay != null || targets.isEmpty);
  if (benchmarkHasCredential(benchmark, credentials.contains)) {
    throw OpenRouterFailure(credentialInRequest);
  }
  final cassette = replay == null
      ? null
      : readCassetteData(
          File(replay),
          containsCredential: credentials.contains,
        );
  final legacy = cassette != null && cassette.header?.harnessVersion == null;
  // Before any provider call, so a paid response always has somewhere to go.
  File(output).parent.createSync(recursive: true);
  final headerMismatch = cassette == null
      ? const <String>[]
      : (cassette.header ?? CassetteHeader()).providerProblems(provider);
  if (headerMismatch.isNotEmpty) {
    return QueryTranslationRun(
      {},
      [],
      {'provider': provider.flag},
      headerMismatch,
      eligibleIds: eligible,
    );
  }
  final selectedModel = modelFor(provider, modelId);
  // With no target nothing is sent, so no key or session is needed.
  final live = cassette == null && targets.isNotEmpty
      ? providers.transport(provider)
      : null;
  final questions = [
    for (final q in benchmark.questions)
      if (splits.contains(q.split) &&
          !q.expectAbstain &&
          (only == null || only.contains(q.id)))
        q,
  ];
  if (only != null &&
      (only.isEmpty || !only.every((id) => questions.any((q) => q.id == id)))) {
    throw const FormatException(
      '--only must select answerable questions in the requested split.',
    );
  }
  final header = cassette?.header;
  final sortedSplits = splits.toList()..sort();
  final questionIds = [for (final q in questions) q.id];
  final divergences = <String>[
    if (cassette != null) ...[
      if (header?.benchmarkHash != benchmark.hash)
        'BenchmarkHashMismatch(expected ${header?.benchmarkHash}, '
            'got ${benchmark.hash})',
      // Checked even when nothing was recorded: a cassette from another
      // split or question set is not a replay of this run.
      if (!jsonDeepEquals(header?.splits, sortedSplits))
        'SplitMismatch(recorded ${header?.splits}, requested $sortedSplits)',
      if (!jsonDeepEquals(header?.questionIds, questionIds))
        'QuestionMismatch(recorded ${header?.questionIds?.length} '
            'question(s), selected ${questionIds.length})',
    ],
  ];
  final ledger = SpendLedger(
    capUsd: cassette?.header?.capUsd ?? capUsd,
    journalPath: '$output.journal.jsonl',
    stopOnUnknownCharge: provider.metered,
    tokenReporting: !provider.metered,
    listPrice: listPrice ?? header?.listPrice,
  );
  final files = RunFiles(output);
  final wordings = <String, List<String>>{};
  final rows = <Map<String, Object?>>[];
  final selected = {for (final q in questions) q.id};
  for (final id in cassette?.exchanges.keys ?? const <String>[]) {
    if (!selected.contains(id)) {
      divergences.add('UnselectedQuestion($id: recorded, not selected)');
    }
  }
  for (final q in questions) {
    final tape = cassette == null
        ? QuestionTape.record(
            q.id,
            // Without a target no request is sent, and no key was read.
            live ?? (_) => throw StateError('No translation target'),
            containsCredential: credentials.contains,
          )
        : QuestionTape.replay(q.id, cassette.exchanges[q.id] ?? const []);
    final ai = Genkit(isDevEnv: false, promptDir: null);
    String? failure;
    try {
      final model = defineEvalModel(
        ai,
        selectedModel,
        'translate',
        provider,
        tape,
        ledger,
        replay: cassette != null,
        legacyRequest: legacy,
      );
      if (targets.isEmpty) throw const AgentFailure('one_language');
      final texts = await evalQueryTranslator(
        ai,
        model,
      ).translate(q.query, targets);
      wordings[q.id] = searchWordings(q.query, texts, targets);
    } on AgentFailure catch (e) {
      failure =
          ledger.authorizationFailure?.code ??
          tape.limits[provider]?.toString() ??
          e.code;
      wordings[q.id] = [q.query];
    } finally {
      await ai.shutdown();
    }
    try {
      tape.checkComplete();
    } on ReplayDivergence catch (e) {
      divergences.add('$e');
    }
    rows.add({
      'id': q.id,
      'status': failure ?? 'ok',
      'wordings': wordings[q.id]!.length,
      'cost_usd': sumExchangeCosts(tape.exchanges, metered: provider.metered),
    });
    files.add(tape, {
      'id': q.id,
      'query': q.query,
      'wordings': wordings[q.id],
      'failure': failure,
      ...tape.trace(),
    });
    if (ledger.stopped && !legacy) break;
  }
  files
    ..setHeader(
      CassetteHeader(
        harnessVersion: legacy ? null : currentHarnessVersion,
        benchmark: benchmark.id,
        benchmarkHash: benchmark.hash,
        splits: sortedSplits,
        capUsd: ledger.capUsd,
        questionIds: legacy
            ? [for (final row in rows) row['id']! as String]
            : questionIds,
        provider: provider.flag,
        listPrice: ledger.listPrice,
        stopsOnUnknownCharge: ledger.stopOnUnknownCharge,
      ),
    )
    ..write();
  return QueryTranslationRun(
    wordings,
    rows,
    {
      'model': selectedModel,
      'provider': provider.flag,
      if (ledger.listPrice case final price?)
        'list_price_per_mtok': [price.input, price.output],
      'generation_controls': generationControls(provider),
      if ((ledger.authorizationFailure ?? ledger.stopReason) case final stop?)
        'stop_reason': '$stop',
      'targets': targets,
      'spend': ledger.toJson(),
      if (replay != null)
        'replay': {
          'of': replay,
          'exact_reproduction': divergences.isEmpty,
          'divergences': divergences,
        },
    },
    divergences,
    eligibleIds: eligible,
    authorizationFailed: ledger.authorizationFailure != null,
  );
}

Future<IndexCoverage> _index(
  Benchmark benchmark,
  MemoryStore store,
  OnnxE5EmbeddingEncoder encoder,
) async {
  const generation = 'offline-e5';
  IndexCoverage? previous;
  while (true) {
    // Use the production tokenizer, chunk plan, span writes and activation.
    final coverage = await buildEmbeddingBatch(store, generation, encoder);
    if (coverage.skipped != 0 ||
        coverage.eligible != benchmark.meetings.length) {
      throw StateError('Unexpected E5 source coverage: ${coverage.toJson()}');
    }
    if (coverage.complete) {
      await store.activateEmbeddingGeneration(generation);
      return coverage;
    }
    if (previous?.indexedChunks == coverage.indexedChunks &&
        previous?.plannedSources == coverage.plannedSources) {
      throw StateError('E5 indexing made no progress: ${coverage.toJson()}');
    }
    previous = coverage;
  }
}
