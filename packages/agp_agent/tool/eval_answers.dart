// Live answer evaluation of AssistantAgent on a plain-text benchmark.
//
//   OPENROUTER_API_KEY=... dart run tool/eval_answers.dart \
//     --benchmark ../../eval/benchmarks/qamar-pilot --split all \
//     --model anthropic/claude-haiku-5.5 --spend-cap 1 --output out.json
//
// Every run also writes OUT.cassette.jsonl.gz (header, per-question metadata
// and each model exchange, for replay) and OUT.traces.jsonl.gz (each
// question's full trajectory). Replay a recorded run offline, with no key, and
// check it reproduces strictly (requests, roles, question set, benchmark hash,
// and deterministic result fields, including the failure code and grader):
//
//   dart run tool/eval_answers.dart --benchmark ... --split all \
//     --replay out.json.cassette.jsonl.gz --output replay.json
//
// Strict replay needs a complete current-format cassette: a header with the
// benchmark hash, splits, cap and question list, a result record for every
// listed question, nothing recorded for unlisted questions, and a role on
// every exchange. Pass --reparse with --replay to deliberately re-derive
// results from an older cassette's saved responses with the current
// parser/validator and report which fields changed (without claiming exact
// reproduction). Every response is charged, errors included. Costs are null
// (shown as n/a) when a response did not report its price; a request that
// got no response is counted under unknown_charges, so the costs are known
// charges only. A subset replay reports only its own exchanges' spend.
//
// --system single-retrieval runs the simpler design: one host search with
// the question, then the model answers with no tools (using repair turns up to
// the model budget if a reply is malformed, truncated, or cites an unknown
// handle). --max-model-calls and --max-tool-calls vary the per-question
// budget. --now pins the date the assistant sees, so recordings replay on any
// day.
//
// --query-translation translates each search query with the agent's model
// into the archive's known languages, as the app does, and searches every
// wording. A benchmark's story.json `spoken_languages` are stored as each
// recording's configured languages. Translation calls are recorded under the
// role "translate" and count toward the assistant's cost.
//
// The agent gets the same budget the app uses (RequestBudget defaults).
// With --e5 DIR (the installed embedding-models directory) the benchmark is
// indexed with the native E5 model and search fuses its scores, as the app
// does; without it search is BM25 only. An LLM judge grades each answer
// against the question's required propositions, forbidden claims and
// abstention; it sees only the question, the labels and the answer. Failed
// runs count as incorrect. Grounding checks that the cited spans themselves
// (not the whole source) contain a gold evidence group.
import 'dart:convert';
import 'dart:io';

import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:agp_memory_embeddings/agp_memory_embeddings.dart';
import 'package:args/args.dart';
import 'package:genkit/genkit.dart';

import 'cassette.dart';
import 'eval_providers.dart';
import 'judge.dart';
import 'openrouter_model.dart';
import 'query_translation.dart';

Future<void> main(List<String> args) async => exit(await runEvalAnswers(args));

Future<int> runEvalAnswers(
  List<String> args, {
  ChatTransport? liveTransport,
  ChatTransport? judgeTransport,
  StringSink? outSink,
  StringSink? errSink,
  Map<String, String>? environment,
}) async {
  final outLog = outSink ?? stdout;
  final errLog = errSink ?? stderr;
  final env = environment ?? Platform.environment;
  final parser = ArgParser()
    ..addOption('benchmark', mandatory: true)
    ..addOption('output', mandatory: true)
    ..addOption('split', allowed: ['test', 'dev', 'all'], defaultsTo: 'test')
    ..addOption('model')
    ..addOption('judge-model')
    ..addOption('spend-cap', defaultsTo: '1')
    ..addOption('only')
    ..addOption('e5')
    ..addOption(
      'system',
      allowed: ['agent', 'single-retrieval'],
      defaultsTo: 'agent',
    )
    ..addOption('max-model-calls', defaultsTo: '24')
    ..addOption('max-tool-calls', defaultsTo: '120')
    // Single retrieval only: the character cap on the one search result.
    // The default matches the app (7,000); raise it to give the baseline
    // more passages, e.g. for a budget-matched comparison.
    ..addOption('single-result-chars', defaultsTo: '7000')
    ..addOption('now', defaultsTo: '2026-12-01T09:00:00Z')
    ..addOption('replay')
    ..addFlag('reparse', negatable: false)
    ..addFlag('query-translation', negatable: false);
  addEvalProviderOptions(parser, judge: true);
  final ArgResults o;
  try {
    o = parser.parse(args);
  } on FormatException {
    if (await malformedEvalArgsContainCredential(args, env)) {
      errLog.writeln('A command argument contains a provider credential.');
      return 65;
    }
    errLog.writeln('Invalid arguments for eval_answers.dart.');
    return 64;
  }
  final replayPath = o.option('replay');
  final reparse = o.flag('reparse');
  late final EvalProviders providers;
  try {
    providers = EvalProviders(
      o,
      environment: env,
      args: args,
      judging: true,
      liveOverride: liveTransport,
      judgeOverride: judgeTransport,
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
  final _ReplaySpec? replay;
  try {
    await providers.prepare(offline: replayPath != null);
    replay = replayPath == null
        ? null
        : _loadReplaySpec(replayPath, errLog, credentials.contains);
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
  if (reparse && replayPath == null) {
    errLog.writeln('--reparse requires --replay CASSETTE.');
    return 64;
  }
  final legacy =
      replay != null && replay.cassette.header?.harnessVersion == null;
  final provider = providers.provider, judgeProvider = providers.judge;
  if (replay != null) {
    final problems = providers.replayProblems(replay.cassette.header);
    if (problems.isNotEmpty) {
      errLog.writeln(problems.join('\n'));
      return 1;
    }
  }
  late final String modelId, judgeId;
  try {
    modelId = modelFor(provider, o.option('model'));
    judgeId = modelFor(
      judgeProvider,
      o.option('judge-model') ??
          switch (judgeProvider) {
            EvalProvider.openrouter => openRouterJudgeModel,
            EvalProvider.claudeCode => claudeCodeJudgeModel,
            EvalProvider.chatgpt => provider == judgeProvider ? modelId : null,
          },
    );
  } on FormatException catch (error) {
    errLog.writeln(error.message);
    return 64;
  }
  final live = replay == null ? providers.transport(provider) : null;
  final liveJudge = replay == null
      ? providers.transport(judgeProvider, grading: true)
      : null;
  final system = o.option('system')!;
  final translating = o.flag('query-translation');
  final now = DateTime.parse(o.option('now')!).toUtc();
  final maxModelCalls = int.parse(o.option('max-model-calls')!);
  final maxToolCalls = int.parse(o.option('max-tool-calls')!);
  final singleResultChars = int.parse(o.option('single-result-chars')!);
  if (singleResultChars < 1) {
    errLog.writeln('--single-result-chars must be positive.');
    return 64;
  }
  // The agent always uses the app's cap; only single retrieval can change it.
  final resultChars = system == 'single-retrieval' ? singleResultChars : 7000;
  final out = File(o.option('output')!);
  if (out.existsSync()) {
    errLog.writeln('Refusing to overwrite ${out.path}');
    return 73;
  }
  out.parent.createSync(recursive: true);
  final files = RunFiles(out.path);
  final divergences = <String>[];
  final reparseChanges = <Map<String, Object?>>[];
  final ledger = SpendLedger(
    // A replay spends nothing, but refuses calls exactly where the recorded
    // run hit its own cap, so it uses that run's cap, not --spend-cap.
    capUsd: replay == null
        ? double.parse(o.option('spend-cap')!)
        : replay.capUsd,
    journalPath: '${out.path}.journal.jsonl',
    stopOnUnknownCharge:
        replay?.cassette.header?.stopsOnUnknownCharge ??
        (provider.metered || judgeProvider.metered),
    tokenReporting: providers.tokenReporting,
    listPrice: providers.listPrice ?? replay?.cassette.header?.listPrice,
  );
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
  final split = o.option('split')!;
  final splits = split == 'all' ? {'dev', 'test'} : {split};
  final only = o
      .option('only')
      ?.split(',')
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toSet();
  final selectedQuestions = [
    for (final q in benchmark.questions)
      if (splits.contains(q.split) && (only == null || only.contains(q.id))) q,
  ];
  final selectedIds = {for (final q in selectedQuestions) q.id};
  if (only != null && only.isEmpty) {
    errLog.writeln('--only must name at least one question id.');
    return 64;
  }
  if (only != null) {
    final unknown = only.difference(selectedIds).toList()..sort();
    if (unknown.isNotEmpty) {
      if (replay == null) {
        errLog.writeln(
          'Unknown --only question id(s) for split "$split": ${unknown.join(', ')}',
        );
        return 64;
      }
      for (final id in unknown) {
        divergences.add(
          'MissingQuestion($id: requested by --only, absent from benchmark split "$split")',
        );
      }
    }
  }
  if (selectedQuestions.isEmpty) {
    // Nothing to run is never a reproduction.
    errLog.writeln('No benchmark question selected for split "$split".');
    return 64;
  }
  if (replay != null) {
    if (!reparse) divergences.addAll(strictFormatProblems(replay.cassette));
    final recordedIdSet = replay.questionIds.toSet();
    final Set<String> expectedIds;
    if (only != null) {
      expectedIds = only;
    } else if (split == 'all') {
      expectedIds = recordedIdSet;
    } else {
      if (replay.splits != null && !replay.splits!.contains(split)) {
        divergences.add(
          'SplitMismatch(requested "$split", recorded splits: ${replay.splits!.join(', ')})',
        );
      }
      final hasSplitInfo = replay.questionIds.every(
        (id) => replay!.expectedQuestions[id]?.split != null,
      );
      expectedIds = hasSplitInfo
          ? {
              for (final id in replay.questionIds)
                if (replay.expectedQuestions[id]?.split == split) id,
            }
          : recordedIdSet;
    }
    final missing = expectedIds.difference(selectedIds).toList()..sort();
    for (final id in missing) {
      divergences.add(
        'MissingQuestion($id: present in recording, absent from benchmark selection)',
      );
    }
    final extra = selectedIds.difference(recordedIdSet).toList()..sort();
    for (final id in extra) {
      divergences.add(
        'ExtraQuestion($id: present in benchmark selection, absent from recording)',
      );
    }
    final recordedChars = replay.cassette.header?.singleResultChars ?? 7000;
    if (recordedChars != resultChars) {
      divergences.add(
        'ConfigMismatch(single_result_chars: recorded $recordedChars, got $resultChars)',
      );
    }
    if (!reparse &&
        replay.benchmarkHash != null &&
        replay.benchmarkHash != benchmark.hash) {
      divergences.add(
        'BenchmarkHashMismatch(expected ${replay.benchmarkHash}, got ${benchmark.hash})',
      );
    }
  }

  final store = await benchmark.materialize();
  final targets = translationTargets(await store.archiveLanguages());
  SemanticScores? semantic;
  OnnxE5EmbeddingEncoder? encoder;
  if (o.option('e5') case final dir?) {
    final e5 = encoder = await OnnxE5EmbeddingEncoder.open(Directory(dir));
    for (;;) {
      final coverage = await buildEmbeddingBatch(store, 'e5', e5);
      if (coverage.complete) break;
    }
    await store.activateEmbeddingGeneration('e5');
    semantic = (query) async => store.semanticChunkScores(
      await e5.encodeQuery(
        query.length > 240 ? query.substring(0, 240) : query,
      ),
    );
  }
  final rows = <Map<String, Object?>>[];
  Future<Future<void Function()> Function()> answerQuestion(
    BenchmarkQuestion q,
  ) async {
    final expected = replay?.expectedQuestions[q.id];
    if (replay != null && expected?.startingSpentUsd != null) {
      // Restore the recorded spend for the cap only (this question's
      // charges then add in recorded order); the report's spend stays this
      // run's own exchanges.
      ledger.capSpentUsd = expected!.startingSpentUsd!;
    }
    final startingSpentUsd = expected?.startingSpentUsd ?? ledger.capSpentUsd;
    final watch = Stopwatch()..start();
    final tape = replay == null
        ? QuestionTape.record(
            q.id,
            live!,
            containsCredential: credentials.contains,
            judge: liveJudge,
          )
        : QuestionTape.replay(
            q.id,
            replay.cassette.exchanges[q.id] ?? const [],
          );
    ModelRef<dynamic> modelForRole(Genkit ai, String id, String role) =>
        defineEvalModel(
          ai,
          id,
          role,
          role == 'judge' ? judgeProvider : provider,
          tape,
          ledger,
          replay: replay != null,
          legacyRequest: legacy,
        );
    final ai = Genkit(isDevEnv: false, promptDir: null);
    // A separate instance, so the translation model can share the agent's
    // model name while its exchanges are tagged "translate".
    final translationAi = Genkit(isDevEnv: false, promptDir: null);
    AssistantOutcome? outcome;
    AnswerRun? run;
    String? crash;
    try {
      final model = modelForRole(ai, modelId, 'agent');
      run = await AnswerRun.start(store, runId: 'eval-${q.id}');
      outcome =
          await AssistantAgent(
            ai: ai,
            model: model,
            clock: () => now,
            singleRetrieval: system == 'single-retrieval',
            maxToolResultCharacters: resultChars,
            capabilities: ModelCapabilities(
              modelName: model.name,
              locality: ModelLocality.remote,
              toolCalling: true,
              maxContextCharacters: 120000,
            ),
            semanticScores: semantic,
            queryTranslator: translating
                ? evalQueryTranslator(
                    translationAi,
                    modelForRole(translationAi, modelId, 'translate'),
                  )
                : null,
          ).answer(
            run: run,
            question: q.query,
            budget: RequestBudget(
              maxModelCalls: maxModelCalls,
              maxToolCalls: maxToolCalls,
            ),
            // The E5 encoder runs on this machine.
            allowedLocalities: {
              ModelLocality.remote,
              ModelLocality.sameMachine,
            },
          );
    } catch (e) {
      crash = '$e';
    } finally {
      await ai.shutdown();
      await translationAi.shutdown();
    }
    final answer = outcome?.answer;
    final cited = <String>[];
    // Each citation with the passage text the judge sees for it, so a
    // re-grade can check the evidence it is given.
    final citedPassages = <Map<String, Object?>>[];
    for (final ref in answer?.sources ?? const <SourceRef>[]) {
      final passage = await store.readCitedPassage(ref);
      if (passage != null) {
        cited.add(passage.text);
        citedPassages.add({'citation': ref.toJson(), 'text': passage.text});
      }
    }
    return () async {
      Map<String, Object?>? judgement;
      String? judgeError;
      var authorizationFailure = ledger.authorizationFailure;
      if (answer != null && authorizationFailure == null) {
        final judge = Genkit(isDevEnv: false, promptDir: null);
        try {
          judgement = await judgeAnswer(
            judge,
            modelForRole(judge, judgeId, 'judge'),
            q,
            answer.text,
            cited,
          );
        } catch (e) {
          judgeError = '$e';
          if (e is EvalAuthorizationFailure) authorizationFailure = e;
        } finally {
          await judge.shutdown();
        }
      }
      final grounded = answer != null && q.evidence.isNotEmpty
          ? firstSatisfiedRank(cited, q.evidence) != null
          : null;
      final verdict = judgement?['verdict'] as String?;
      // Null when any response lacked a reported cost. Requests that got no
      // response may also have been charged; they are counted, not priced.
      final agentExchanges = tape.exchanges.where(
        (e) => e.role == 'agent' || e.role == 'translate',
      );
      final judgeExchanges = tape.exchanges.where((e) => e.role == 'judge');
      final assistantCost = sumExchangeCosts(
        agentExchanges,
        metered: provider.metered,
      );
      final judgeCost = sumExchangeCosts(
        judgeExchanges,
        metered: judgeProvider.metered,
      );
      final unknownAssistant = unknownCharges(
        agentExchanges,
        metered: provider.metered,
      );
      final unknownJudge = unknownCharges(
        judgeExchanges,
        metered: judgeProvider.metered,
      );
      final grading = gradingFor(judgeId, provider: judgeProvider.flag);
      final citationsJson = answer?.sources.map((r) => r.toJson()).toList();
      final row = <String, Object?>{
        'id': q.id,
        'split': q.split,
        'category': q.category,
        'query': q.query,
        'status': answer == null ? 'failed' : 'answered',
        'failure': outcome?.failure ?? crash ?? authorizationFailure?.code,
        'answer': answer?.text,
        'answer_status': answer == null
            ? null
            : answerStatusName(answer.status),
        'citations': citationsJson,
        'limitations': answer?.limitations,
        'grounded_citations': grounded,
        'judgement': judgement,
        'judge_error': ?judgeError,
        'score': !legacy && (judgeError != null || authorizationFailure != null)
            ? null
            : scoreForVerdict(verdict),
        'grading': grading,
        'model_calls': outcome?.modelCalls,
        'tool_calls': outcome?.toolCalls,
        'encoding_calls': outcome?.encodingCalls,
        'translation_calls': outcome?.translationCalls,
        'recovered_errors': outcome?.recoveredErrors,
        'elapsed_ms': watch.elapsedMilliseconds,
        'model_latency_ms': agentExchanges.fold<int>(
          0,
          (sum, e) => sum + e.latencyMs,
        ),
        'starting_spent_usd': startingSpentUsd,
        'assistant_cost_usd': assistantCost,
        'judge_cost_usd': judgeCost,
        'cost_usd': assistantCost == null || judgeCost == null
            ? null
            : assistantCost + judgeCost,
        if (unknownAssistant + unknownJudge > 0)
          'unknown_charges': {
            if (unknownAssistant > 0) 'assistant': unknownAssistant,
            if (unknownJudge > 0) 'judge': unknownJudge,
          },
      };
      final rowDivergences = <String>[];
      try {
        tape.checkComplete();
      } on ReplayDivergence catch (e) {
        rowDivergences.add('$e');
      }
      if (replay != null) {
        if (expected == null) {
          if (!reparse && replay.questionIds.contains(q.id)) {
            rowDivergences.add(
              'ResultUnverifiable(${q.id}: no recorded result fields in cassette or sidecar report; use --reparse to re-derive)',
            );
          }
        } else {
          final changedFields = _diffResultFields(
            row,
            expected,
            // Recordings older than grading metadata have none to compare;
            // a strict replay still requires it.
            compareGrading: !reparse || expected.grading != null,
          );
          if (changedFields.isNotEmpty) {
            if (reparse) {
              reparseChanges.add({
                'id': q.id,
                'fields': changedFields,
                if (changedFields.contains('score')) ...{
                  'previous_score': expected.score,
                  'score': row['score'],
                },
                if (changedFields.contains('failure')) ...{
                  'previous_failure': expected.failure,
                  'failure': row['failure'],
                },
                if (changedFields.contains('judgement')) ...{
                  'previous_verdict': expected.judgement?['verdict'],
                  'verdict': judgement?['verdict'],
                },
              });
            } else {
              rowDivergences.add(
                'ResultMismatch(${q.id}: ${changedFields.join(', ')})',
              );
            }
          }
        }
      }
      return () {
        if (rowDivergences.isNotEmpty) {
          divergences.addAll(rowDivergences);
          row['replay_divergence'] = rowDivergences.join('; ');
        }
        rows.add(row);
        files
          ..add(tape, {
            'id': q.id,
            'split': q.split,
            'category': q.category,
            'query': q.query,
            'system': system,
            'outcome': outcome?.toMetadata(),
            'failure': row['failure'],
            'run_trace': run?.trace,
            'answer': answer?.text,
            'answer_status': row['answer_status'],
            'citations': row['citations'],
            'cited_text': cited,
            'cited_passages': citedPassages,
            'judgement': judgement,
            'score': row['score'],
            'grading': grading,
            ...tape.trace(),
          })
          ..addQuestion(
            RecordedQuestion(
              id: q.id,
              split: q.split,
              startingSpentUsd: startingSpentUsd,
              status: row['status'] as String?,
              failure: row['failure'] as String?,
              answer: row['answer'] as String?,
              answerStatus: row['answer_status'] as String?,
              citations: citationsJson,
              judgement: judgement,
              judgeError: judgeError,
              score: row['score'] as double?,
              groundedCitations: grounded,
              grading: grading,
            ),
          );
        outLog.writeln(
          '${q.id.padRight(4)} ${(judgeError != null ? 'judge_error' : verdict ?? row['status']).toString().padRight(10)}'
          ' ${ledger.progressLabel}  ${q.query}',
        );
      };
    };
  }

  // Answer one question at a time. Free CLI judges can overlap the next
  // answer, while paid judges keep the original spend check order.
  final pending = <Future<void Function()>>[];
  final concurrency = replay == null ? providers.judgeConcurrency : 1;
  try {
    for (final q in selectedQuestions) {
      if (ledger.authorizationFailure != null ||
          (replay == null && ledger.stopReason != null)) {
        break;
      }
      final finish = await answerQuestion(q);
      pending.add(finish());
      if (pending.length >= concurrency) {
        (await pending.removeAt(0))();
      }
    }
  } finally {
    for (final result in pending) {
      (await result)();
    }
    // Paid exchanges and metadata are kept even if the run stops early.
    files
      ..setHeader(
        CassetteHeader(
          harnessVersion: legacy ? null : currentHarnessVersion,
          benchmark: benchmark.id,
          benchmarkHash: benchmark.hash,
          splits: splits.toList()..sort(),
          capUsd: ledger.capUsd,
          questionIds: [for (final r in rows) r['id']! as String],
          stopsOnUnknownCharge: ledger.stopOnUnknownCharge,
          singleResultChars: resultChars == 7000 ? null : resultChars,
          provider: provider.flag,
          judgeProvider: judgeProvider.flag,
          listPrice: ledger.listPrice,
        ),
      )
      ..write();
    await encoder?.dispose();
    await store.close();
  }

  final report = {
    'benchmark': benchmark.id,
    'benchmark_hash': benchmark.hash,
    // The transcripts alone, so a re-grade can tell a label fix from a
    // corpus change.
    'corpus_hash': corpusHash(benchmark),
    'system':
        '${system == 'agent' ? 'assistant-agent' : 'single-retrieval'}/${provider.flag}/$modelId${semantic == null ? '' : '+e5'}${translating ? '+translation' : ''}',
    'judge_model': judgeId,
    'grading': gradingFor(judgeId, provider: judgeProvider.flag),
    'config': {
      'system': system,
      'model': modelId,
      'judge_model': judgeId,
      'provider': provider.flag,
      'judge_provider': judgeProvider.flag,
      'generation_controls': {
        'assistant': generationControls(provider),
        'judge': generationControls(judgeProvider),
      },
      if (judgeProvider == EvalProvider.claudeCode)
        'judge_concurrency': concurrency,
      if (ledger.listPrice case final price?)
        'list_price_per_mtok': [price.input, price.output],
      'e5': semantic != null,
      'query_translation': translating,
      if (translating) 'translation_targets': targets,
      'max_model_calls': maxModelCalls,
      'max_tool_calls': maxToolCalls,
      if (resultChars != 7000) 'single_result_chars': resultChars,
      'now': now.toIso8601String(),
      'replay_of': ?replayPath,
      if (reparse) 'reparse': true,
    },
    if (replay != null)
      'replay': {
        'mode': reparse ? 'reparse' : 'strict',
        'exact_reproduction': !reparse && divergences.isEmpty,
        'questions': rows.length,
        'diverged': divergences.length,
        'divergences': divergences,
        if (reparse) ...{
          'benchmark_hash_changed':
              replay.benchmarkHash != null &&
              replay.benchmarkHash != benchmark.hash,
          'changed_questions': reparseChanges.length,
          'changes': reparseChanges,
        },
      },
    'splits': splits.toList()..sort(),
    'question_ids': [for (final r in rows) r['id']! as String],
    'summary': summarizeRows(rows, legacyJudgeScores: legacy),
    'by_category': {
      for (final c in rows.map((r) => r['category'] as String).toSet())
        c: summarizeRows(
          rows.where((r) => r['category'] == c).toList(),
          legacyJudgeScores: legacy,
        ),
    },
    'spend': ledger.toJson(),
    if ((ledger.authorizationFailure ?? ledger.stopReason) case final stop?)
      'stop_reason': '$stop',
    'questions': rows,
  };
  out.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(report));
  outLog.writeln(
    const JsonEncoder.withIndent(
      '  ',
    ).convert({'summary': report['summary'], 'spend': ledger.toJson()}),
  );
  if (reparse && reparseChanges.isNotEmpty) {
    outLog.writeln(
      'Reparse changed ${reparseChanges.length} question(s); see replay.changes in ${out.path}.',
    );
  }
  // A replay that did not reproduce the recording is a failed check; the
  // report above still records which questions diverged and why.
  if (ledger.authorizationFailure case final failure?) {
    errLog.writeln('$failure. Partial results saved to ${out.path}.');
    return evalAuthorizationExitCode;
  }
  if (divergences.isNotEmpty) {
    errLog.writeln(
      'Replay diverged with ${divergences.length} issue(s); see the report.',
    );
    return 1;
  }
  if (ledger.stopReason case final stop? when replay == null) {
    errLog.writeln('$stop. Partial results saved to ${out.path}.');
    return 1;
  }
  final judgeErrors = (report['summary']! as Map)['judge_errors'] as int;
  if (!legacy && judgeErrors > 0) {
    errLog.writeln(
      'Judging incomplete: $judgeErrors question(s) have judge errors.',
    );
    return judgeErrorExitCode;
  }
  return 0;
}

List<String> _diffResultFields(
  Map<String, Object?> row,
  RecordedQuestion expected, {
  required bool compareGrading,
}) {
  final changed = <String>[];
  void check(String field, Object? actual, Object? exp) {
    if (!jsonDeepEquals(actual, exp)) changed.add(field);
  }

  check('status', row['status'], expected.status);
  check('failure', row['failure'], expected.failure);
  check('answer', row['answer'], expected.answer);
  check('citations', row['citations'], expected.citations);
  check('answer_status', row['answer_status'], expected.answerStatus);
  check('judgement', row['judgement'], expected.judgement);
  check('judge_error', row['judge_error'], expected.judgeError);
  check('score', row['score'], expected.score);
  check(
    'grounded_citations',
    row['grounded_citations'],
    expected.groundedCitations,
  );
  if (compareGrading) check('grading', row['grading'], expected.grading);
  return changed;
}

class _ReplaySpec {
  _ReplaySpec({
    required this.cassette,
    required this.capUsd,
    required this.questionIds,
    required this.expectedQuestions,
    this.benchmarkHash,
    this.splits,
  });
  final CassetteData cassette;
  final double capUsd;
  final String? benchmarkHash;
  final List<String>? splits;
  final List<String> questionIds;
  final Map<String, RecordedQuestion> expectedQuestions;
}

_ReplaySpec _loadReplaySpec(
  String cassettePath,
  StringSink errLog,
  bool Function(Object?) containsCredential,
) {
  final cassette = readCassetteData(
    File(cassettePath),
    containsCredential: containsCredential,
  );
  Map<String, Object?>? sidecar;
  const suffix = '.cassette.jsonl.gz';
  final reportFile = File(
    cassettePath.endsWith(suffix)
        ? cassettePath.substring(0, cassettePath.length - suffix.length)
        : cassettePath,
  );
  if (reportFile.existsSync()) {
    try {
      sidecar =
          jsonDecode(reportFile.readAsStringSync()) as Map<String, Object?>;
    } on Object {
      sidecar = null;
    }
    if (containsCredential(sidecar)) {
      throw OpenRouterFailure(credentialInRequest);
    }
  }
  final expected = <String, RecordedQuestion>{};
  final sidecarIds = <String>[];
  if (sidecar != null && sidecar['questions'] is List) {
    var cumulativeSpent = 0.0;
    for (final raw in (sidecar['questions']! as List)) {
      if (raw is! Map) continue;
      final r = raw.cast<String, Object?>();
      final id = r['id'] as String?;
      if (id == null) continue;
      sidecarIds.add(id);
      final recordedStart = (r['starting_spent_usd'] as num?)?.toDouble();
      expected[id] = RecordedQuestion.fromJson({
        ...r,
        'starting_spent_usd': recordedStart ?? cumulativeSpent,
      });
      cumulativeSpent += (r['cost_usd'] as num?)?.toDouble() ?? 0.0;
    }
  }
  // Cassette question records take precedence over sidecar rows.
  expected.addAll(cassette.questions);

  final header = cassette.header;
  final capUsd =
      header?.capUsd ??
      (((sidecar?['spend'] as Map?)?['cap_usd'] as num?)?.toDouble());
  if (capUsd == null) {
    errLog.writeln(
      'No spend cap in cassette header or ${reportFile.path}; replaying without a spend cap.',
    );
  }
  final questionIds =
      header?.questionIds ??
      (sidecarIds.isNotEmpty
          ? sidecarIds
          : cassette.questions.isNotEmpty
          ? cassette.questions.keys.toList()
          : cassette.exchanges.keys.toList());
  return _ReplaySpec(
    cassette: cassette,
    capUsd: capUsd ?? 1e9,
    benchmarkHash:
        header?.benchmarkHash ?? sidecar?['benchmark_hash'] as String?,
    splits: header?.splits ?? (sidecar?['splits'] as List?)?.cast<String>(),
    questionIds: questionIds,
    expectedQuestions: expected,
  );
}
