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
    capUsd: double.parse(o.option('spend-cap')!),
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
      ModelRef<dynamic> openRouter(Genkit ai, String id) => backoff == null
          ? defineOpenRouterModel(
              ai,
              modelId: id,
              transport: tape.transport,
              ledger: ledger,
            )
          : defineOpenRouterModel(
              ai,
              modelId: id,
              transport: tape.transport,
              ledger: ledger,
              backoff: backoff,
            );
      final ai = Genkit(isDevEnv: false, promptDir: null);
      AssistantOutcome? outcome;
      AnswerRun? run;
      String? crash;
      try {
        final model = openRouter(ai, modelId);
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
          judgement = await _judge(
            judge,
            openRouter(judge, judgeId),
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
            .where((e) => _isModel(e, modelId))
            .fold<int>(0, (sum, e) => sum + e.latencyMs),
        'cost_usd': tape.exchanges.fold<double>(0, (sum, e) => sum + _cost(e)),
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
    await encoder?.dispose();
    await store.close();
  }
  Map<String, Object?> summary(List<Map<String, Object?>> rs) {
    int count(String v) =>
        rs.where((r) => (r['judgement'] as Map?)?['verdict'] == v).length;
    final g = rs.where((r) => r['grounded_citations'] != null).toList();
    return {
      'questions': rs.length,
      'mean_score': rs.isEmpty
          ? 0
          : rs.map((r) => r['score'] as double).reduce((a, b) => a + b) /
                rs.length,
      'correct': count('correct'),
      'partial': count('partial'),
      'incorrect': count('incorrect'),
      'failed_runs': rs.where((r) => r['status'] == 'failed').length,
      'judge_errors': rs.where((r) => r.containsKey('judge_error')).length,
      // Proof that semantic search ran: E5 query encodings across answers.
      'encoding_calls': rs.fold<int>(
        0,
        (sum, r) => sum + ((r['encoding_calls'] as int?) ?? 0),
      ),
      'grounded_citation_rate': g.isEmpty
          ? null
          : g.where((r) => r['grounded_citations'] == true).length / g.length,
      // Model time from the recorded exchanges (replays report the original).
      'model_latency_ms_p50': _percentile(rs, 'model_latency_ms', 0.5),
      'model_latency_ms_p95': _percentile(rs, 'model_latency_ms', 0.95),
      'cost_usd': _sum(rs, 'cost_usd'),
      // Every attempt's cost, failed and partial ones included.
      'cost_usd_per_correct': count('correct') == 0
          ? null
          : _sum(rs, 'cost_usd') / count('correct'),
    };
  }

  files.write();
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
    'summary': summary(rows),
    'by_category': {
      for (final c in rows.map((r) => r['category'] as String).toSet())
        c: summary(rows.where((r) => r['category'] == c).toList()),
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
  exit(0);
}

double _sum(List<Map<String, Object?>> rs, String key) =>
    rs.fold<double>(0, (sum, r) => sum + ((r[key] as num?) ?? 0));

int? _percentile(List<Map<String, Object?>> rs, String key, double p) {
  final values = [for (final r in rs) ?(r[key] as int?)]..sort();
  if (values.isEmpty) return null;
  return values[((values.length - 1) * p).round()];
}

bool _isModel(Exchange e, String modelId) =>
    e.request != null && e.request!.contains('"model":${jsonEncode(modelId)}');

double _cost(Exchange e) {
  if (e.status != 200 || e.body == null) return 0;
  final usage = (jsonDecode(e.body!) as Map)['usage'] as Map?;
  return (usage?['cost'] as num?)?.toDouble() ?? 0;
}

Future<Map<String, Object?>> _judge(
  Genkit ai,
  ModelRef<dynamic> model,
  BenchmarkQuestion q,
  String answer,
  List<String> cited,
) async {
  String numbered(List<String> items) => items.isEmpty
      ? '(none)'
      : [for (final (i, s) in items.indexed) '${i + 1}. $s'].join('\n');
  final prompt =
      '''
You grade answers from a meeting-memory assistant. Be strict and literal.

Question: ${q.query}
${q.expectAbstain ? 'Expected behaviour: the records do NOT contain this answer. A correct answer says it cannot find / the records do not say, without inventing facts.' : ''}
Required propositions (each must be clearly stated or directly implied by the answer):
${numbered(q.requiredPropositions)}
Forbidden claims (the answer must not assert these):
${numbered(q.forbiddenClaims)}

Answer to grade:
"""
$answer
"""

Transcript passages the answer cited (a fact stated here is supported, not invented; use them only to check for invention, never to fill in a missing proposition):
${cited.isEmpty ? '(none)' : [for (final c in cited) '"""\n$c\n"""'].join('\n')}

Reply with ONLY this JSON object:
{"propositions": [true|false per required proposition], "forbidden_violated": [true|false per forbidden claim], "abstained": true|false, "verdict": "correct"|"partial"|"incorrect", "notes": "one sentence"}
Verdict rules: "correct" = every required proposition satisfied and no forbidden claim asserted. "partial" = some but not all required propositions, and no forbidden claim. "incorrect" = otherwise, including any forbidden claim, an invented answer to an abstention question, or a refusal when the answer was required.''';
  final response = await ai.generate<Object?, dynamic>(
    model: model,
    messages: [
      Message(
        role: Role.user,
        content: [TextPart(text: prompt)],
      ),
    ],
  );
  final raw = response.text;
  final start = raw.indexOf('{'), end = raw.lastIndexOf('}');
  if (start < 0 || end <= start) {
    throw const FormatException('Judge returned no JSON');
  }
  final j = Map<String, Object?>.from(
    jsonDecode(raw.substring(start, end + 1)) as Map,
  );
  if (!{'correct', 'partial', 'incorrect'}.contains(j['verdict'])) {
    throw const FormatException('Judge returned an invalid verdict');
  }
  return j;
}
