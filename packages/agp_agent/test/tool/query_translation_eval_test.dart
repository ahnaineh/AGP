import 'dart:convert';
import 'dart:io';

import 'package:agp_agent/agp_agent.dart'
    show ModelLocality, translationTargets;
import 'package:agp_memory/agp_memory.dart';
import 'package:genkit/genkit.dart' show Genkit;
import 'package:test/test.dart';

import '../../tool/cassette.dart' show readCassetteData;
import '../../tool/eval_answers.dart';
import '../../tool/eval_multilingual.dart';
import '../../tool/openrouter_model.dart';
import '../../tool/query_translation.dart';

String _completion(String content, {double cost = 0.01}) => jsonEncode({
  'choices': [
    {
      'message': {'role': 'assistant', 'content': content},
      'finish_reason': 'stop',
    },
  ],
  'usage': {'prompt_tokens': 20, 'completion_tokens': 10, 'cost': cost},
});

const _translation =
    '{"translations":[{"language":"en","text":"delivery fee"},'
    '{"language":"fr","text":"frais de livraison"}]}';

/// Translation, judge and assistant replies, by request.
ChatTransport _transport({bool translationFails = false}) => (body) async {
  final req = jsonDecode(body) as Map<String, dynamic>;
  final messages = (req['messages'] as List).cast<Map<String, dynamic>>();
  if ('${messages.first['content']}'.contains('translate search queries')) {
    if (translationFails) return (status: 400, body: '{"error":"bad"}');
    return (status: 200, body: _completion(_translation, cost: 0.001));
  }
  if ((req['model'] as String).contains('judge')) {
    return (
      status: 200,
      body: _completion(
        jsonEncode({
          'propositions': [true],
          'forbidden_violated': <bool>[],
          'abstained': false,
          'verdict': 'correct',
          'notes': 'ok',
        }),
      ),
    );
  }
  return (
    status: 200,
    body: _completion(
      jsonEncode({
        'answer': 'Two dollars.',
        'status': 'answered',
        'citations': ['S1'],
      }),
    ),
  );
};

void main() {
  late Directory dir, bench;
  void story(Map<String, List<String>> spoken) =>
      File('${bench.path}/story.json').writeAsStringSync(
        jsonEncode({
          'meetings': [
            for (final e in spoken.entries)
              {'id': e.key, 'spoken_languages': e.value},
          ],
        }),
      );
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('translation-eval-');
    bench = Directory('${dir.path}/bench');
    Directory('${bench.path}/meetings').createSync(recursive: true);
    File('${bench.path}/meetings/m1.txt').writeAsStringSync('''
id: m1
title: Point tarifs
started_at: 2026-11-01T10:00:00Z
---
[00:00:05] Alice: Les frais de livraison sont de deux dollars.
''');
    File('${bench.path}/meetings/m2.txt').writeAsStringSync('''
id: m2
title: Crates
started_at: 2026-11-02T10:00:00Z
---
[00:00:05] Rami: The crates leave on Monday.
''');
    // The benchmark's own meeting metadata, as Cedar's story.json has it.
    story({
      'm1': ['fr'],
      'm2': ['en'],
    });
    File('${bench.path}/questions.json').writeAsStringSync(
      jsonEncode({
        'id': 'bench',
        'questions': [
          {
            'id': 'd001',
            'split': 'dev',
            'category': 'fact',
            'query': 'What is the delivery fee?',
            'evidence': [
              ['deux dollars'],
            ],
            'required_propositions': ['The fee is two dollars.'],
          },
        ],
      }),
    );
  });
  tearDown(() => dir.delete(recursive: true));

  List<String> answerArgs(String output, {String? replay}) => [
    '--benchmark',
    bench.path,
    '--split',
    'dev',
    '--system',
    'single-retrieval',
    '--model',
    'test/assistant',
    '--judge-model',
    'test/judge',
    '--query-translation',
    '--output',
    output,
    if (replay != null) ...['--replay', replay],
  ];

  test('eval_answers records translation calls and replays them', () async {
    final out = '${dir.path}/run.json';
    final err = StringBuffer();
    expect(
      await runEvalAnswers(
        answerArgs(out),
        liveTransport: _transport(),
        outSink: StringBuffer(),
        errSink: err,
      ),
      0,
      reason: '$err',
    );
    final report = jsonDecode(File(out).readAsStringSync()) as Map;
    expect((report['config'] as Map)['query_translation'], isTrue);
    expect((report['config'] as Map)['translation_targets'], ['en', 'fr']);
    final row = (report['questions'] as List).single as Map;
    expect(row['translation_calls'], 1);
    expect(row['grounded_citations'], isTrue);
    // The translation's cost is part of the assistant's.
    expect(row['assistant_cost_usd'], closeTo(0.011, 1e-9));
    final roles = readCassetteData(
      File('$out.cassette.jsonl.gz'),
    ).exchanges['d001']!.map((e) => e.role);
    expect(roles, ['translate', 'agent', 'judge']);

    final replayErr = StringBuffer();
    expect(
      await runEvalAnswers(
        answerArgs('${dir.path}/replay.json', replay: '$out.cassette.jsonl.gz'),
        outSink: StringBuffer(),
        errSink: replayErr,
      ),
      0,
      reason: '$replayErr',
    );

    // Replaying without the flag sends a different first request.
    final args = answerArgs(
      '${dir.path}/plain.json',
      replay: '$out.cassette.jsonl.gz',
    )..remove('--query-translation');
    expect(
      await runEvalAnswers(
        args,
        outSink: StringBuffer(),
        errSink: StringBuffer(),
      ),
      1,
    );
  });

  Future<QueryTranslationRun> translate(
    String output, {
    String? replay,
    bool fails = false,
    List<String> targets = const ['en', 'fr'],
  }) async => translateQuestions(
    await Benchmark.load(bench),
    {'dev'},
    targets: targets,
    modelId: 'test/assistant',
    capUsd: 1,
    output: output,
    replay: replay,
    environment: const {},
    args: const [],
    liveTransport: replay == null ? _transport(translationFails: fails) : null,
  );

  test('the Cedar runner translates, searches and replays offline', () async {
    final benchmark = await Benchmark.load(bench);
    final out = '${dir.path}/retrieval.json';
    final recorded = await translate(out);
    expect(recorded.wordings['d001'], [
      'What is the delivery fee?',
      'delivery fee',
      'frais de livraison',
    ]);
    expect(recorded.toJson()['summary'], {'ok': 1});
    final store = await benchmark.materialize();
    addTearDown(store.close);
    final plain = await evaluateRetrieval(
      benchmark,
      store,
      adapter: lexicalAdapter,
      adapterId: 'bm25',
      splits: {'dev'},
    );
    final translated = await evaluateRetrieval(
      benchmark,
      store,
      adapter: recorded.adapter(),
      adapterId: 'bm25+translation',
      splits: {'dev'},
    );
    expect((plain['summary'] as Map)['recall@10'], 0);
    expect((translated['summary'] as Map)['recall@10'], 1);

    final replayed = await translate(
      '${dir.path}/replay.json',
      replay: '$out.cassette.jsonl.gz',
    );
    expect(replayed.divergences, isEmpty);
    expect(replayed.wordings, recorded.wordings);
  });

  test(
    'quota interruption aggregates only translated questions, including on replay',
    () async {
      final questions = File('${bench.path}/questions.json');
      final data =
          jsonDecode(questions.readAsStringSync()) as Map<String, dynamic>;
      final rows = data['questions'] as List;
      final first = (rows.single as Map).cast<String, Object?>();
      rows.addAll([
        {...first, 'id': 'd002'},
        {...first, 'id': 'd003'},
      ]);
      questions.writeAsStringSync(jsonEncode(data));
      final out = '${dir.path}/partial.json';
      final args = [
        bench.path,
        '--split',
        'dev',
        '--query-translation',
        '--provider',
        'chatgpt',
        '--model',
        'gpt-fixture',
      ];
      var requests = 0;
      final err = StringBuffer();
      expect(
        await runEvalMultilingual(
          [...args, '--output', out],
          environment: {},
          liveTransport: (_) async => ++requests == 1
              ? (status: 200, body: _completion(_translation))
              : (status: 429, body: '{}'),
          outSink: StringBuffer(),
          errSink: err,
        ),
        1,
      );
      expect(err.toString(), contains('ChatGPT usage limit reached'));
      expect(
        requests,
        4,
        reason: 'one successful translation and three attempts on d002',
      );

      void check(String path) {
        final report = jsonDecode(File(path).readAsStringSync()) as Map;
        expect(report['translation_partial'], isTrue);
        final translation = report['query_translation'] as Map;
        expect(translation['translated_question_ids'], ['d001']);
        expect(translation['untranslated_question_ids'], ['d002', 'd003']);
        final conditions = (report['conditions'] as List)
            .cast<Map<String, dynamic>>();
        expect(
          (conditions.firstWhere((c) => c['adapter'] == 'bm25')['questions']
              as List),
          hasLength(3),
        );
        final translated = conditions.firstWhere(
          (c) => c['adapter'] == 'bm25+translation',
        );
        expect(((translated['questions'] as List).single as Map)['id'], 'd001');
      }

      check(out);
      final replay = '${dir.path}/partial-replay.json';
      expect(
        await runEvalMultilingual(
          [...args, '--output', replay, '--replay', '$out.cassette.jsonl.gz'],
          environment: {},
          outSink: StringBuffer(),
          errSink: StringBuffer(),
        ),
        0,
      );
      check(replay);
    },
  );

  test('a translation the encoder rejects is dropped, not fatal', () async {
    final benchmark = await Benchmark.load(bench);
    final recorded = await translate('${dir.path}/encode.json');
    final store = await benchmark.materialize();
    addTearDown(store.close);
    const original = 'What is the delivery fee?';
    final report = await evaluateRetrieval(
      benchmark,
      store,
      // E5 refuses the translated wordings, as for a 528-token translation.
      adapter: recorded.adapter(
        scores: (query) async => query == original
            ? <(String, int, int), double>{}
            : throw StateError('528 tokens exceeds the 512-token limit'),
      ),
      adapterId: 'hybrid+translation',
      splits: {'dev'},
    );
    // The French wording still searched by keyword is gone, so only the
    // original query's (empty) results remain.
    expect((report['summary'] as Map)['questions'], 1);
    final row = (recorded.toJson()['questions'] as List).single as Map;
    expect(row['dropped_wordings'], [
      {'wording': 1, 'reason': 'StateError'},
      {'wording': 2, 'reason': 'StateError'},
    ]);
    // The original query is never dropped.
    expect(
      () => evaluateRetrieval(
        benchmark,
        store,
        adapter: recorded.adapter(
          scores: (_) async => throw StateError('encoder down'),
        ),
        adapterId: 'hybrid+translation',
        splits: {'dev'},
      ),
      throwsStateError,
    );
  });

  test('a failed translation keeps the question as written', () async {
    final run = await translate('${dir.path}/failed.json', fails: true);
    expect(run.wordings['d001'], ['What is the delivery fee?']);
    expect(run.toJson()['summary'], {'translation_failed': 1});
  });

  test('the eval translator outwaits every OpenRouter attempt', () {
    final ai = Genkit(isDevEnv: false, promptDir: null);
    final translator = evalQueryTranslator(
      ai,
      ai.defineModel(name: 'unused', fn: (_, _) async => throw StateError('')),
    );
    expect(translator.timeout, greaterThan(openRouterRetryBudget()));
    expect(translator.locality, ModelLocality.remote);
  });

  test('replay checks split and questions even with no calls', () async {
    final out = '${dir.path}/none.json';
    await translate(out, targets: const []);
    final mismatch = await translateQuestions(
      await Benchmark.load(bench),
      {'test'},
      targets: const [],
      modelId: 'test/assistant',
      capUsd: 1,
      output: '${dir.path}/none-replay.json',
      replay: '$out.cassette.jsonl.gz',
      environment: const {},
      args: const [],
    );
    expect(mismatch.divergences, [
      startsWith('SplitMismatch('),
      startsWith('QuestionMismatch('),
    ]);
  });

  test('the output folder exists before the first provider call', () async {
    final out = '${dir.path}/new/nested/run.json';
    final run = await translate(out);
    expect(run.toJson()['summary'], {'ok': 1});
    expect(File('$out.cassette.jsonl.gz').existsSync(), isTrue);
  });

  test('no key is needed when there is nothing to translate', () async {
    final run = await translateQuestions(
      await Benchmark.load(bench),
      {'dev'},
      targets: const [],
      modelId: 'test/assistant',
      capUsd: 1,
      output: '${dir.path}/nokey.json',
      environment: const {},
      args: const [],
    );
    expect(run.toJson()['summary'], {'one_language': 1});
  });

  test('a single-language archive makes no translation call', () async {
    story({
      'm1': ['fr'],
      'm2': ['fr'],
    });
    final store = await (await Benchmark.load(bench)).materialize();
    addTearDown(store.close);
    final targets = translationTargets(await store.archiveLanguages());
    expect(targets, isEmpty);
    // Without metadata every passage is unknown: no targets either.
    File('${bench.path}/story.json').deleteSync();
    final unknown = await (await Benchmark.load(bench)).materialize();
    addTearDown(unknown.close);
    expect(await unknown.archiveLanguages(), isEmpty);
    final out = '${dir.path}/one.json';
    final run = await translate(out, targets: targets);
    expect(run.toJson()['summary'], {'one_language': 1});
    expect(readCassetteData(File('$out.cassette.jsonl.gz')).exchanges, isEmpty);
  });
}
