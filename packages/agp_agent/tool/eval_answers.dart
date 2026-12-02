// Live answer evaluation of AssistantAgent on a plain-text benchmark.
//
//   OPENROUTER_API_KEY=... dart run tool/eval_answers.dart \
//     --benchmark ../../eval/benchmarks/qamar-pilot --split all \
//     --model anthropic/claude-haiku-5.5 --spend-cap 1 --output out.json
//
// Every run also writes OUT.cassette.jsonl.gz (each model exchange, for
// replay) and OUT.traces.jsonl.gz (each question's full trajectory). Replay a
// recorded run offline, with no key, and check it reproduces exactly:
//
//   dart run tool/eval_answers.dart --benchmark ... --split all \
//     --replay out.json.cassette.jsonl.gz --output replay.json
//
// --system single-retrieval runs the simpler design: one host search with
// the question, one model call, same citation checks. --max-model-calls and
// --max-tool-calls vary the per-question budget. --now pins the date the
// assistant sees, so recordings replay on any day.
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
import 'judge.dart';
import 'openrouter_model.dart';

Future<void> main(List<String> args) async {
  final parser = ArgParser()
    ..addOption('benchmark', mandatory: true)
    ..addOption('output', mandatory: true)
    ..addOption('split', allowed: ['test', 'dev', 'all'], defaultsTo: 'test')
    ..addOption('model', defaultsTo: 'anthropic/claude-haiku-5.5')
    ..addOption('judge-model', defaultsTo: 'anthropic/claude-sonnet-5.5')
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
    ..addOption('now', defaultsTo: '2026-12-01T09:00:00Z')
    ..addOption('replay');
  final o = parser.parse(args);
  final replay = o.option('replay') == null
      ? null
      : readCassette(File(o.option('replay')!));
  final key = Platform.environment['OPENROUTER_API_KEY'];
  if (replay == null && (key == null || key.trim().isEmpty)) {
    stderr.writeln('Set OPENROUTER_API_KEY, or pass --replay CASSETTE.');
    exit(78);
  }
  final live = replay == null ? openRouterTransport(key!) : null;
  final system = o.option('system')!;
  final now = DateTime.parse(o.option('now')!).toUtc();
  final maxModelCalls = int.parse(o.option('max-model-calls')!);
  final maxToolCalls = int.parse(o.option('max-tool-calls')!);
  final out = File(o.option('output')!);
  if (out.existsSync()) {
    stderr.writeln('Refusing to overwrite ${out.path}');
    exit(73);
  }
  out.parent.createSync(recursive: true);
  final files = RunFiles(out.path);
  final divergences = <String>[];
  final ledger = SpendLedger(
    // A replay spends nothing, but refuses calls exactly where the recorded
    // run hit its own cap, so it uses that run's cap, not --spend-cap.
    capUsd: replay == null
        ? double.parse(o.option('spend-cap')!)
        : _recordedCap(o.option('replay')!),
    journalPath: '${out.path}.journal.jsonl',
  );
  final modelId = o.option('model')!, judgeId = o.option('judge-model')!;
  final benchmark = await Benchmark.load(Directory(o.option('benchmark')!));
  final split = o.option('split')!;
  final splits = split == 'all' ? {'dev', 'test'} : {split};
  final only = o.option('only')?.split(',').map((s) => s.trim()).toSet();
  final store = await benchmark.materialize();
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
  try {
    for (final q in benchmark.questions) {
      if (!splits.contains(q.split)) continue;
      if (only != null && !only.contains(q.id)) continue;
      final watch = Stopwatch()..start();
      final tape = replay == null
          ? QuestionTape.record(q.id, live!)
          : QuestionTape.replay(q.id, replay[q.id] ?? const []);
      final backoff = replay == null ? null : (int _) => Duration.zero;
      ModelRef<dynamic> openRouter(Genkit ai, String id, String role) =>
          backoff == null
          ? defineOpenRouterModel(
              ai,
              modelId: id,
              transport: tape.transportFor(role),
              ledger: ledger,
            )
          : defineOpenRouterModel(
              ai,
              modelId: id,
              transport: tape.transportFor(role),
              ledger: ledger,
              backoff: backoff,
            );
      final ai = Genkit(isDevEnv: false, promptDir: null);
      AssistantOutcome? outcome;
      AnswerRun? run;
      String? crash;
      try {
        final model = openRouter(ai, modelId, 'agent');
        run = await AnswerRun.start(store, runId: 'eval-${q.id}');
        outcome =
            await AssistantAgent(
              ai: ai,
              model: model,
              clock: () => now,
              singleRetrieval: system == 'single-retrieval',
              capabilities: ModelCapabilities(
                modelName: model.name,
                locality: ModelLocality.remote,
                toolCalling: true,
                maxContextCharacters: 120000,
              ),
              semanticScores: semantic,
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
      }
      final answer = outcome?.answer;
      final cited = <String>[];
      for (final ref in answer?.sources ?? const <SourceRef>[]) {
        final passage = await store.readCitedPassage(ref);
        if (passage != null) cited.add(passage.text);
      }
      Map<String, Object?>? judgement;
      String? judgeError;
      if (answer != null) {
        final judge = Genkit(isDevEnv: false, promptDir: null);
        try {
          judgement = await judgeAnswer(
            judge,
            openRouter(judge, judgeId, 'judge'),
            q,
            answer.text,
            cited,
          );
        } catch (e) {
          judgeError = '$e';
        } finally {
          await judge.shutdown();
        }
      }
      final grounded = answer != null && q.evidence.isNotEmpty
          ? firstSatisfiedRank(cited, q.evidence) != null
          : null;
      final verdict = judgement?['verdict'] as String?;
      final row = <String, Object?>{
        'id': q.id,
        'split': q.split,
        'category': q.category,
        'query': q.query,
        'status': answer == null ? 'failed' : 'answered',
        'failure': outcome?.failure ?? crash,
        'answer': answer?.text,
        'answer_status': answer == null
            ? null
            : answerStatusName(answer.status),
        'citations': answer?.sources.map((r) => r.toJson()).toList(),
        'limitations': answer?.limitations,
        'grounded_citations': grounded,
        'judgement': judgement,
        'judge_error': ?judgeError,
        'score': switch (verdict) {
          'correct' => 1.0,
          'partial' => 0.5,
          _ => 0.0,
        },
        'model_calls': outcome?.modelCalls,
        'tool_calls': outcome?.toolCalls,
        'encoding_calls': outcome?.encodingCalls,
        'recovered_errors': outcome?.recoveredErrors,
        'elapsed_ms': watch.elapsedMilliseconds,
        'model_latency_ms': tape.exchanges
            .where((e) => e.role == 'agent')
            .fold<int>(0, (sum, e) => sum + e.latencyMs),
        'cost_usd': tape.exchanges.fold<double>(
          0,
          (sum, e) => sum + exchangeCost(e),
        ),
      };
      String? divergence;
      try {
        tape.checkComplete();
      } on ReplayDivergence catch (e) {
        divergence = '$e';
      }
      if (divergence != null) {
        divergences.add(divergence);
        row['replay_divergence'] = divergence;
      }
      rows.add(row);
      files.add(tape, {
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
        'judgement': judgement,
        'score': row['score'],
        ...tape.trace(),
      });
      stdout.writeln(
        '${q.id.padRight(4)} ${(verdict ?? row['status']).toString().padRight(10)}'
        ' \$${ledger.spentUsd.toStringAsFixed(3)}  ${q.query}',
      );
    }
  } finally {
    // Paid exchanges are kept even if the run stops early.
    files.write();
    await encoder?.dispose();
    await store.close();
  }

  final report = {
    'benchmark': benchmark.id,
    'benchmark_hash': benchmark.hash,
    'system':
        '${system == 'agent' ? 'assistant-agent' : 'single-retrieval'}/openrouter/$modelId${semantic == null ? '' : '+e5'}',
    'judge_model': judgeId,
    'config': {
      'system': system,
      'model': modelId,
      'judge_model': judgeId,
      'e5': semantic != null,
      'max_model_calls': maxModelCalls,
      'max_tool_calls': maxToolCalls,
      'now': now.toIso8601String(),
      'replay_of': ?o.option('replay'),
    },
    if (replay != null)
      'replay': {
        'questions': rows.length,
        'diverged': divergences.length,
        'divergences': divergences,
      },
    'splits': splits.toList(),
    'summary': summarizeRows(rows),
    'by_category': {
      for (final c in rows.map((r) => r['category'] as String).toSet())
        c: summarizeRows(rows.where((r) => r['category'] == c).toList()),
    },
    'spend': ledger.toJson(),
    'questions': rows,
  };
  out.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(report));
  stdout.writeln(
    const JsonEncoder.withIndent(
      '  ',
    ).convert({'summary': report['summary'], 'spend': ledger.toJson()}),
  );
  // A replay that did not reproduce the recording is a failed check; the
  // report above still records which questions diverged and why.
  if (divergences.isNotEmpty) {
    stderr.writeln(
      'Replay diverged on ${divergences.length} question(s); see the report.',
    );
    exit(1);
  }
  exit(0);
}

/// The spend cap of the run a cassette recorded, from its report beside it
/// (`OUT.cassette.jsonl.gz` next to `OUT`). Without the report the replay
/// is uncapped.
double _recordedCap(String cassette) {
  const suffix = '.cassette.jsonl.gz';
  final report = File(
    cassette.endsWith(suffix)
        ? cassette.substring(0, cassette.length - suffix.length)
        : cassette,
  );
  try {
    final json = jsonDecode(report.readAsStringSync()) as Map;
    return ((json['spend'] as Map)['cap_usd'] as num).toDouble();
  } on Object {
    stderr.writeln(
      'No report beside ${report.path}; replaying without a spend cap.',
    );
    return 1e9;
  }
}
