import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import '../../tool/cassette.dart' show readCassetteData;
import '../../tool/chatgpt_login.dart';
import '../../tool/chatgpt_model.dart';
import '../../tool/claude_code_model.dart';
import '../../tool/compare_runs.dart';
import '../../tool/eval_answers.dart';
import '../../tool/eval_multilingual.dart' show runEvalMultilingual;
import '../../tool/judge.dart';
import '../../tool/openrouter_model.dart';
import '../../tool/rejudge.dart';
import '../../tool/show_trace.dart';

String _completion(String content, {double cost = 0.01}) => jsonEncode({
  'choices': [
    {
      'message': {'role': 'assistant', 'content': content},
      'finish_reason': 'stop',
    },
  ],
  'usage': {'prompt_tokens': 20, 'completion_tokens': 10, 'cost': cost},
});

Directory _writeBenchmark(
  Directory root, {
  String name = 'bench',
  required List<Map<String, Object?>> questions,
  String transcript =
      'Alice: The delivery fee is two dollars flat. The backup fee is five euros.',
}) {
  final dir = Directory('${root.path}/$name')..createSync(recursive: true);
  Directory('${dir.path}/meetings').createSync(recursive: true);
  File('${dir.path}/meetings/m1.txt').writeAsStringSync('''
id: m1
title: Pricing Sync
started_at: 2026-11-01T10:00:00Z
---
$transcript
''');
  File(
    '${dir.path}/questions.json',
  ).writeAsStringSync(jsonEncode({'id': name, 'questions': questions}));
  return dir;
}

List<Map<String, Object?>> _defaultQuestions() => [
  {
    'id': 'd001',
    'split': 'dev',
    'category': 'fact',
    'query': 'What is the delivery fee?',
    'evidence': [
      ['two dollars flat'],
    ],
    'required_propositions': ['The delivery fee is two dollars flat.'],
    'forbidden_claims': ['The fee is ten dollars.'],
  },
  {
    'id': 't001',
    'split': 'test',
    'category': 'fact',
    'query': 'What is the backup fee?',
    'evidence': [
      ['five euros'],
    ],
    'required_propositions': ['The backup fee is five euros.'],
    'forbidden_claims': ['The backup fee is free.'],
  },
];

Future<File> _writeChatGptSession(
  String path, {
  required String access,
  required String refresh,
}) async {
  final file = File(path);
  await file.parent.create(recursive: true);
  await file.writeAsString(
    jsonEncode({
      'client_id': 'fixture',
      'sub': 'fixture',
      'host_id': 'fixture',
      'scope': 'chatgpt.tokens.use.direct',
      'expires': 0,
      'access_token': access,
      'refresh_token': refresh,
    }),
  );
  expect((await Process.run('chmod', ['600', path])).exitCode, 0);
  return file;
}

ChatTransport _fakeTransport({
  double assistantCost = 0.01,
  double judgeCost = 0.05,
  String Function(String prompt)? judgeReply,
}) => (body) async {
  final req = jsonDecode(body) as Map<String, dynamic>;
  final model = req['model'] as String;
  final messages = (req['messages'] as List).cast<Map<String, dynamic>>();
  if (model.contains('judge')) {
    final prompt = messages.last['content'] as String;
    final reply =
        judgeReply?.call(prompt) ??
        jsonEncode({
          'propositions': [true],
          'forbidden_violated': [false],
          'abstained': false,
          'verdict': 'correct',
          'notes': 'Matches required proposition.',
        });
    return (status: 200, body: _completion(reply, cost: judgeCost));
  }
  return (
    status: 200,
    body: _completion(
      jsonEncode({
        'answer': 'Two dollars flat and five euros.',
        'status': 'answered',
        'citations': ['S1'],
      }),
      cost: assistantCost,
    ),
  );
};

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('eval-test-'));
  tearDown(() => dir.delete(recursive: true));

  const key = 'sk-or-v1-offline-eval-cassette-canary';
  for (final status in [200, 401, 429]) {
    test('eval quarantines credential echoes from HTTP $status', () async {
      final benchmark = _writeBenchmark(dir, questions: _defaultQuestions());
      final output = '${dir.path}/credential.json';
      final logs = StringBuffer();
      final requests = <String>[];
      final exitCode = await runEvalAnswers(
        [
          '--benchmark',
          benchmark.path,
          '--output',
          output,
          '--model',
          'fixture/assistant',
          '--judge-model',
          'fixture/judge',
        ],
        environment: {'OPENROUTER_API_KEY': key},
        outSink: logs,
        errSink: logs,
        liveTransport: (body) async {
          requests.add(body);
          return (
            status: status,
            body: switch (status) {
              200 => _completion(
                '{"answer":"${key.replaceFirst('s', r's')}","citations":[]}',
                cost: 0.01,
              ),
              401 => 'Raw upstream error containing $key',
              _ => jsonEncode({
                'error': {'message': 'Retry later $key'},
                'usage': {
                  'prompt_tokens': 20,
                  'completion_tokens': 10,
                  'cost': 0.01,
                  'private_detail': key,
                },
              }),
            },
          );
        },
      );
      expect(
        exitCode,
        status == 401 ? evalAuthorizationExitCode : 0,
        reason: '$logs',
      );
      expect(
        requests,
        hasLength(1),
        reason: 'A blocked exchange never retries or reaches the judge.',
      );
      expect(requests.single, isNot(contains(key)));
      final cassette = readCassetteData(File('$output.cassette.jsonl.gz'));
      final exchange = cassette.exchanges['t001']!.single;
      expect(exchange.status, status);
      expect(exchange.role, 'agent');
      expect(jsonDecode(exchange.body!), {
        'credential_redacted': true,
        if (status != 401)
          'usage': {'prompt_tokens': 20, 'completion_tokens': 10, 'cost': 0.01},
      });
      expect(logs.toString(), isNot(contains(key)));
      for (final file in dir.listSync().whereType<File>()) {
        final bytes = file.readAsBytesSync();
        final decoded = utf8.decode(
          file.path.endsWith('.gz') ? gzip.decode(bytes) : bytes,
        );
        expect(decoded, isNot(contains(key)), reason: file.path);
      }
    });
  }

  test(
    'eval refuses a credential-bearing question before producing artifacts',
    () async {
      final questions = _defaultQuestions();
      questions.last['query'] = 'Can this request include $key?';
      final benchmark = _writeBenchmark(dir, questions: questions);
      final logs = StringBuffer();
      final exitCode = await runEvalAnswers(
        ['--benchmark', benchmark.path, '--output', '${dir.path}/blocked.json'],
        environment: {'OPENROUTER_API_KEY': key},
        outSink: logs,
        errSink: logs,
        liveTransport: (_) async =>
            fail('Credential-bearing benchmark was sent'),
      );
      expect(exitCode, 65);
      expect(logs.toString(), isNot(contains(key)));
      expect(dir.listSync().whereType<File>(), isEmpty);
    },
  );

  test(
    'both ChatGPT session tokens are screened by all three entry points',
    () async {
      const access = 'fake-access-canary-for-round-one';
      const refresh = 'fake-refresh-canary-for-round-one';
      final sessionDir = await Directory('/tmp').createTemp('eval-token-test-');
      addTearDown(() => sessionDir.delete(recursive: true));
      final session = await _writeChatGptSession(
        '${sessionDir.path}/session.json',
        access: access,
        refresh: refresh,
      );
      final clean = _writeBenchmark(dir, questions: _defaultQuestions());
      final backupReport = File('${dir.path}/input.json')
        ..writeAsStringSync('{"questions":[]}');
      final logs = StringBuffer();
      const models = ['--provider', 'chatgpt', '--model', 'gpt-fixture'];
      final sessionArgs = ['--chatgpt-session', session.path];
      final out = '${dir.path}/blocked.json';
      Future<({int status, String body})> blocked(String _) async =>
          fail('Credential-bearing input reached the provider');
      for (final token in [access, refresh]) {
        final questions = _defaultQuestions();
        questions.last['query'] = 'Does this include $token?';
        final unsafe = _writeBenchmark(
          dir,
          name: 'bad-${token == access}',
          questions: questions,
        );
        for (final benchmark in [clean.path, unsafe.path]) {
          final argLeak = benchmark == clean.path;
          final output = argLeak ? '$out-$token' : out;
          final outputArgs = ['--output', output, ...sessionArgs];
          expect(
            await runEvalAnswers(
              ['--benchmark', benchmark, ...outputArgs, ...models],
              liveTransport: blocked,
              environment: {},
              outSink: logs,
              errSink: logs,
            ),
            65,
          );
          expect(
            await runRejudge(
              [
                '--benchmark',
                benchmark,
                '--report',
                backupReport.path,
                '--only',
                't001',
                '--judge-provider',
                'chatgpt',
                ...outputArgs,
              ],
              liveTransport: blocked,
              environment: {},
              outSink: logs,
              errSink: logs,
            ),
            65,
          );
          expect(
            await runEvalMultilingual(
              [benchmark, ...outputArgs, ...models],
              liveTransport: blocked,
              environment: {},
              outSink: logs,
              errSink: logs,
            ),
            65,
          );
          expect(File(output).existsSync(), isFalse);
        }
        expect(
          await runEvalAnswers(
            [
              '--benchmark',
              clean.path,
              '--output',
              out,
              ...sessionArgs,
              '--$token',
            ],
            environment: {},
            outSink: logs,
            errSink: logs,
            liveTransport: blocked,
          ),
          65,
        );
        expect(
          await runEvalAnswers(
            [
              '--benchmark',
              clean.path,
              '--output',
              out,
              ...sessionArgs,
              ...models,
            ],
            environment: {},
            outSink: logs,
            errSink: logs,
            liveTransport: (_) async =>
                (status: 422, body: 'Provider echoed $token'),
          ),
          0,
        );
        for (final file in dir.listSync().whereType<File>().where(
          (f) => f.path.startsWith(out),
        )) {
          final bytes = file.readAsBytesSync();
          expect(
            utf8.decode(file.path.endsWith('.gz') ? gzip.decode(bytes) : bytes),
            isNot(contains(token)),
            reason: file.path,
          );
          file.deleteSync();
        }
      }
      expect(
        logs.toString(),
        allOf(isNot(contains(access)), isNot(contains(refresh))),
      );
    },
    skip: Platform.isWindows,
  );

  test('all three default OpenRouter routes screen the XDG session', () async {
    const access = 'fixture-xdg-access-token';
    const refresh = 'fixture-xdg-refresh-token';
    final sessionDir = await Directory('/tmp').createTemp('eval-xdg-session-');
    addTearDown(() => sessionDir.delete(recursive: true));
    final environment = {
      'XDG_CONFIG_HOME': sessionDir.path,
      'OPENROUTER_API_KEY': key,
    };
    await _writeChatGptSession(
      defaultChatGptSessionPath(environment),
      access: access,
      refresh: refresh,
    );
    final benchmark = _writeBenchmark(dir, questions: _defaultQuestions());
    final logs = StringBuffer();
    final output = '${dir.path}/blocked.json';
    Future<({int status, String body})> blocked(String _) async =>
        fail('Credential-bearing arguments reached a provider');
    for (final token in [access, refresh]) {
      final options = ['--output', output, '--only', token];
      expect(
        await runEvalAnswers(
          ['--benchmark', benchmark.path, ...options],
          environment: environment,
          liveTransport: blocked,
          outSink: logs,
          errSink: logs,
        ),
        65,
      );
      expect(
        await runRejudge(
          [
            '--benchmark',
            benchmark.path,
            '--report',
            '${dir.path}/report.json',
            ...options,
          ],
          environment: environment,
          liveTransport: blocked,
          outSink: logs,
          errSink: logs,
        ),
        65,
      );
      expect(
        await runEvalMultilingual(
          [benchmark.path, '--query-translation', ...options],
          environment: environment,
          liveTransport: blocked,
          outSink: logs,
          errSink: logs,
        ),
        65,
      );
    }
    expect('$logs', allOf(isNot(contains(access)), isNot(contains(refresh))));
    expect(dir.listSync().whereType<File>(), isEmpty);
  }, skip: Platform.isWindows);

  test('the eval stops before resending an 81k-character tool call', () async {
    final benchmark = _writeBenchmark(dir, questions: _defaultQuestions());
    final output = '${dir.path}/context-budget.json';
    var sends = 0;
    final client = MockClient((request) async {
      if (++sends > 1) fail('Oversized continuation was sent');
      return http.Response(
        'data: ${jsonEncode({
          'type': 'response.completed',
          'response': {
            'status': 'completed',
            'model': 'gpt-fixture',
            'output': [
              {'type': 'function_call', 'status': 'completed', 'call_id': 'call_one', 'name': 'agp_search', 'arguments': '{${' ' * 81000}"query":"fee"}'},
            ],
          },
        })}\n\n',
        200,
      );
    });
    addTearDown(client.close);
    final code = await runEvalAnswers(
      [
        '--benchmark',
        benchmark.path,
        '--output',
        output,
        '--provider',
        'chatgpt',
        '--model',
        'gpt-fixture',
      ],
      environment: const {},
      liveTransport: chatGptTransport(
        () async => 'fixture-access',
        client: client,
      ),
      judgeTransport: (_) async => fail('There is no answer to judge'),
      outSink: StringBuffer(),
      errSink: StringBuffer(),
    );
    expect(code, 0);
    expect(sends, 1);
    final report = jsonDecode(File(output).readAsStringSync()) as Map;
    expect((report['questions'] as List).single['failure'], 'context_budget');
  });

  test(
    'refresh rejection stops the eval and rejudge keeps the row ungraded',
    () async {
      final sessionDir = await Directory(
        '/tmp',
      ).createTemp('eval-rejected-session-');
      addTearDown(() => sessionDir.delete(recursive: true));
      final session = await _writeChatGptSession(
        '${sessionDir.path}/session.json',
        access: 'fixture-expired-access',
        refresh: 'fixture-rejected-refresh',
      );
      var refreshes = 0;
      final oauth = MockClient((request) async {
        refreshes++;
        expect(request.bodyFields['grant_type'], 'refresh_token');
        return http.Response('{"error":"invalid_grant"}', 400);
      });
      final responses = MockClient(
        (_) async => fail('Responses called after refresh rejection'),
      );
      addTearDown(oauth.close);
      addTearDown(responses.close);
      final benchmark = _writeBenchmark(dir, questions: _defaultQuestions());
      final output = '${dir.path}/refresh-rejected.json';
      final err = StringBuffer();
      final code = await runEvalAnswers(
        [
          '--benchmark',
          benchmark.path,
          '--output',
          output,
          '--split',
          'all',
          '--provider',
          'chatgpt',
          '--model',
          'gpt-fixture',
        ],
        environment: const {},
        liveTransport: chatGptTransport(
          ChatGptSession(session.path, client: oauth).access,
          client: responses,
        ),
        judgeTransport: (_) async => fail('There is no answer to judge'),
        outSink: StringBuffer(),
        errSink: err,
      );
      expect(code, evalAuthorizationExitCode);
      expect(refreshes, 1);
      expect('$err', contains('ChatGPT authorization failed'));
      final report = jsonDecode(File(output).readAsStringSync()) as Map;
      final row = (report['questions'] as List).single as Map;
      expect(row['answer'], isNull);
      expect(row['score'], isNull);
      expect(row['failure'], 'chatgpt_authorization');

      final regraded = '${dir.path}/incomplete-regrade.json';
      final rejudgeErr = StringBuffer();
      expect(
        await runRejudge(
          [
            '--benchmark',
            benchmark.path,
            '--report',
            output,
            '--only',
            row['id'] as String,
            '--output',
            regraded,
          ],
          environment: const {},
          liveTransport: (_) async => fail('There is no answer to regrade'),
          outSink: StringBuffer(),
          errSink: rejudgeErr,
        ),
        judgeErrorExitCode,
      );
      expect('$rejudgeErr', contains('Judging incomplete'));
      final regradedReport =
          jsonDecode(File(regraded).readAsStringSync()) as Map;
      expect((regradedReport['questions'] as List).single['score'], isNull);
    },
    skip: Platform.isWindows,
  );

  test(
    'a logged-out Claude judge stops the run with a partial report',
    () async {
      final benchmark = _writeBenchmark(dir, questions: _defaultQuestions());
      final output = '${dir.path}/judge-authorization.json';
      final err = StringBuffer();
      var answers = 0, judges = 0;
      expect(
        await runEvalAnswers(
          [
            '--benchmark',
            benchmark.path,
            '--output',
            output,
            '--split',
            'all',
            '--system',
            'single-retrieval',
            '--judge-provider',
            'claude-code',
            '--judge-concurrency',
            '1',
          ],
          environment: const {},
          liveTransport: (body) async {
            answers++;
            return _fakeTransport()(body);
          },
          judgeTransport: claudeCodeTransport(
            run: (_, _) async {
              judges++;
              return (exitCode: 1, out: '', err: 'HTTP 401: please log in');
            },
          ),
          outSink: StringBuffer(),
          errSink: err,
        ),
        evalAuthorizationExitCode,
      );
      expect(answers, 1);
      expect(judges, 1);
      expect('$err', contains('Claude Code authorization failed'));
      final report = jsonDecode(File(output).readAsStringSync()) as Map;
      final row = (report['questions'] as List).single as Map;
      expect(row['answer'], isNotNull);
      expect(row['score'], isNull);
    },
  );

  for (final (provider, status) in [
    ('chatgpt', 401),
    ('chatgpt', 403),
    ('openrouter', 401),
  ]) {
    test(
      '$provider HTTP $status stops before a second answer or judge request',
      () async {
        final benchmark = _writeBenchmark(dir, questions: _defaultQuestions());
        final output = '${dir.path}/authorization.json';
        final err = StringBuffer();
        var calls = 0;
        expect(
          await runEvalAnswers(
            [
              '--benchmark',
              benchmark.path,
              '--output',
              output,
              '--split',
              'all',
              '--provider',
              provider,
              '--model',
              if (provider == 'chatgpt') 'gpt-fixture' else 'test/model',
            ],
            liveTransport: (_) async {
              calls++;
              return (status: status, body: '{}');
            },
            environment: {},
            errSink: err,
            outSink: StringBuffer(),
          ),
          evalAuthorizationExitCode,
        );
        expect(calls, 1);
        expect(err.toString(), contains('authorization failed'));
        final report = jsonDecode(File(output).readAsStringSync()) as Map;
        expect(((report['questions'] as List).single as Map)['score'], isNull);
        expect((report['summary'] as Map)['mean_score'], isNull);
      },
    );
  }

  group('eval_answers record, strict replay, and reparse', () {
    test(
      'a ChatGPT usage limit saves the completed and failed questions',
      () async {
        final questions = _defaultQuestions();
        questions.add({
          ...questions.last,
          'id': 't002',
          'query': 'Do not start this question.',
        });
        final bench = _writeBenchmark(dir, questions: questions);
        final output = '${dir.path}/plan-limited.json';
        final errors = StringBuffer();
        var limited = 0;
        final fallback = _fakeTransport();
        final flags = [
          '--benchmark',
          bench.path,
          '--split',
          'all',
          '--system',
          'single-retrieval',
          '--provider',
          'chatgpt',
          '--model',
          'gpt-fixture',
          '--judge-model',
          'judge-fixture',
        ];
        expect(
          await runEvalAnswers(
            [...flags, '--output', output],
            liveTransport: (body) async {
              expect(body, isNot(contains('Do not start this question.')));
              if (body.contains('What is the backup fee?')) {
                limited++;
                return (status: 429, body: '{}');
              }
              return fallback(body);
            },
            environment: const {},
            outSink: StringBuffer(),
            errSink: errors,
          ),
          1,
        );
        expect(limited, 3);
        expect(
          '$errors',
          contains('ChatGPT usage limit reached. Partial results saved'),
        );
        final result = jsonDecode(File(output).readAsStringSync()) as Map;
        final rows = (result['questions'] as List).cast<Map<String, Object?>>();
        expect(rows.map((row) => row['id']), ['d001', 't001']);
        expect(rows.map((row) => row['status']), ['answered', 'failed']);
        expect(rows.first['score'], 1);
        expect((result['spend'] as Map)['spent_usd'], 0);
        final cassettePath = '$output.cassette.jsonl.gz';
        final tape = readCassetteData(File(cassettePath));
        expect(tape.header!.questionIds, ['d001', 't001']);
        expect(tape.exchanges['t001']!.map((call) => call.status), [
          429,
          429,
          429,
        ]);
        expect(
          await runEvalAnswers(
            [
              ...flags,
              '--only',
              'd001,t001',
              '--replay',
              cassettePath,
              '--output',
              '${dir.path}/limited-replay.json',
            ],
            environment: const {},
            liveTransport: (_) async => fail('The replay contacted a provider'),
            outSink: StringBuffer(),
            errSink: errors,
          ),
          0,
          reason: '$errors',
        );
      },
    );

    test(
      'ChatGPT answers and two Claude judges record and replay offline',
      () async {
        final bench = _writeBenchmark(dir, questions: _defaultQuestions());
        final recorded = '${dir.path}/plan.json';
        final err = StringBuffer();
        final releaseJudges = Completer<void>();
        var judges = 0;
        final judge = claudeCodeTransport(
          run: (args, prompt) async {
            expect(args[args.indexOf('--model') + 1], 'claude-sonnet-5-5');
            expect(prompt, contains('Transcript passages the answer cited'));
            if (++judges == 2) releaseJudges.complete();
            await releaseJudges.future.timeout(const Duration(seconds: 5));
            return (
              exitCode: 0,
              out: jsonEncode({
                'type': 'result',
                'subtype': 'success',
                'is_error': false,
                'result': jsonEncode({
                  'propositions': [true],
                  'forbidden_violated': [false],
                  'abstained': false,
                  'verdict': 'correct',
                  'notes': 'Matches the transcript.',
                }),
              }),
              err: '',
            );
          },
        );
        final args = [
          '--benchmark',
          bench.path,
          '--split',
          'all',
          '--system',
          'single-retrieval',
          '--provider',
          'chatgpt',
          '--judge-provider',
          'claude-code',
          '--model',
          'gpt-fixture',
          '--spend-cap',
          '0',
        ];
        expect(
          await runEvalAnswers(
            [...args, '--output', recorded, '--list-price-per-mtok', '2,3'],
            environment: const {},
            liveTransport: _fakeTransport(),
            judgeTransport: judge,
            outSink: StringBuffer(),
            errSink: err,
          ),
          0,
          reason: '$err',
        );
        expect(judges, 2);
        final cassettePath = '$recorded.cassette.jsonl.gz';
        final cassette = readCassetteData(File(cassettePath));
        expect(cassette.header!.provider, 'chatgpt');
        expect(cassette.header!.judgeProvider, 'claude-code');
        for (final exchanges in cassette.exchanges.values) {
          expect(exchanges.map((e) => e.role), ['agent', 'judge']);
          expect(exchanges.first.generationControls, {
            'max_output_tokens': null,
            'temperature': null,
          });
        }
        final report = jsonDecode(File(recorded).readAsStringSync()) as Map;
        expect((report['spend'] as Map)['spent_usd'], 0);
        expect(
          (report['spend'] as Map)['estimated_list_price_usd'],
          closeTo(.00014, 1e-12),
        );
        expect((report['config'] as Map)['judge_concurrency'], 2);
        expect((report['config'] as Map)['generation_controls'], {
          'assistant': {'max_output_tokens': null, 'temperature': null},
          'judge': <String, Object?>{},
        });

        Future<int> replay(
          String output,
          List<String> flags, {
          List<String>? runArgs,
        }) => runEvalAnswers(
          [
            ...(runArgs ?? args),
            '--output',
            output,
            '--replay',
            cassettePath,
            ...flags,
          ],
          environment: const {},
          liveTransport: (_) async => fail('Replay called a live provider'),
          judgeTransport: (_) async => fail('Replay called a judge process'),
          outSink: StringBuffer(),
          errSink: err,
        );
        final replayed = '${dir.path}/strict.json';
        expect(await replay(replayed, []), 0, reason: '$err');
        final strict = jsonDecode(File(replayed).readAsStringSync()) as Map;
        expect((strict['replay'] as Map)['exact_reproduction'], isTrue);
        expect(
          await replay('${dir.path}/reparsed.json', ['--reparse']),
          0,
          reason: '$err',
        );

        final wrongProvider = [...args]
          ..[args.indexOf('chatgpt')] = 'openrouter';
        expect(
          await replay('${dir.path}/wrong.json', [], runArgs: wrongProvider),
          1,
        );
        expect(
          '$err',
          contains(
            'ConfigMismatch(provider: recorded chatgpt, got openrouter)',
          ),
        );
        final wrongJudge = [...args]..[args.indexOf('claude-code')] = 'chatgpt';
        expect(
          await replay('${dir.path}/wrong-judge.json', [
            '--reparse',
          ], runArgs: wrongJudge),
          1,
        );
        expect(
          '$err',
          contains(
            'ConfigMismatch(judge_provider: recorded claude-code, got chatgpt)',
          ),
        );

        final rejudgeArgs = [
          '--benchmark',
          bench.path,
          '--report',
          recorded,
          '--only',
          't001',
          '--provider',
          'chatgpt',
          '--judge-provider',
          'claude-code',
        ];
        final regraded = '${dir.path}/regraded.json';
        expect(
          await runRejudge(
            [...rejudgeArgs, '--output', regraded],
            liveTransport: judge,
            environment: const {},
            outSink: StringBuffer(),
            errSink: err,
          ),
          0,
          reason: '$err',
        );
        expect(
          await runRejudge(
            [
              ...rejudgeArgs,
              '--output',
              '${dir.path}/regraded-replay.json',
              '--replay',
              '$regraded.cassette.jsonl.gz',
            ],
            liveTransport: (_) async => fail('Replay called a judge process'),
            environment: const {},
            outSink: StringBuffer(),
            errSink: err,
          ),
          0,
          reason: '$err',
        );
        expect(judges, 3);
      },
    );

    test(
      'records separated assistant/judge costs and passes strict replay',
      () async {
        final bench = _writeBenchmark(dir, questions: _defaultQuestions());
        final origOut = '${dir.path}/orig.json';
        final err = StringBuffer();
        final code = await runEvalAnswers(
          [
            '--benchmark',
            bench.path,
            '--split',
            'all',
            '--system',
            'single-retrieval',
            '--model',
            'test/assistant',
            '--judge-model',
            'test/judge',
            '--output',
            origOut,
          ],
          liveTransport: _fakeTransport(assistantCost: 0.01, judgeCost: 0.05),
          outSink: StringBuffer(),
          errSink: err,
        );
        expect(code, 0, reason: err.toString());
        final orig = jsonDecode(File(origOut).readAsStringSync()) as Map;
        final rows = (orig['questions'] as List).cast<Map<String, Object?>>();
        expect(rows, hasLength(2));
        for (final row in rows) {
          expect(row['assistant_cost_usd'], closeTo(0.01, 1e-9));
          expect(row['judge_cost_usd'], closeTo(0.05, 1e-9));
          expect(row['cost_usd'], closeTo(0.06, 1e-9));
          expect(row['grounded_citations'], isTrue);
        }
        final summary = orig['summary'] as Map;
        expect(summary['assistant_cost_usd'], closeTo(0.02, 1e-9));
        expect(summary['judge_cost_usd'], closeTo(0.10, 1e-9));
        expect(summary['assistant_cost_usd_per_correct'], closeTo(0.01, 1e-9));

        // Older cassettes omitted the provider fields.
        final legacy = File('${dir.path}/legacy.cassette.jsonl.gz');
        final lines = const LineSplitter().convert(
          utf8.decode(
            gzip.decode(File('$origOut.cassette.jsonl.gz').readAsBytesSync()),
          ),
        );
        final header = jsonDecode(lines.first) as Map
          ..remove('provider')
          ..remove('judge_provider');
        legacy.writeAsBytesSync(
          gzip.encode(
            utf8.encode([jsonEncode(header), ...lines.skip(1)].join('\n')),
          ),
        );
        // Strict replay exits 0 and certifies exact reproduction.
        final replayOut = '${dir.path}/replay.json';
        final replayErr = StringBuffer();
        final replayCode = await runEvalAnswers(
          [
            '--benchmark',
            bench.path,
            '--split',
            'all',
            '--system',
            'single-retrieval',
            '--model',
            'test/assistant',
            '--judge-model',
            'test/judge',
            '--replay',
            legacy.path,
            '--output',
            replayOut,
          ],
          outSink: StringBuffer(),
          errSink: replayErr,
        );
        expect(replayCode, 0, reason: replayErr.toString());
        final replayReport =
            jsonDecode(File(replayOut).readAsStringSync()) as Map;
        expect((replayReport['replay'] as Map)['mode'], 'strict');
        expect((replayReport['replay'] as Map)['exact_reproduction'], isTrue);
        expect((replayReport['replay'] as Map)['diverged'], 0);
      },
    );

    test(
      'strict replay fails (exit 1, report written) when a question is removed',
      () async {
        final bench = _writeBenchmark(dir, questions: _defaultQuestions());
        final origOut = '${dir.path}/orig.json';
        expect(
          await runEvalAnswers(
            [
              '--benchmark',
              bench.path,
              '--split',
              'all',
              '--system',
              'single-retrieval',
              '--model',
              'test/assistant',
              '--judge-model',
              'test/judge',
              '--output',
              origOut,
            ],
            liveTransport: _fakeTransport(),
            outSink: StringBuffer(),
            errSink: StringBuffer(),
          ),
          0,
        );

        final reducedBench = _writeBenchmark(
          dir,
          name: 'bench-reduced',
          questions: [_defaultQuestions().first],
        );
        final replayOut = '${dir.path}/replay-missing.json';
        final code = await runEvalAnswers(
          [
            '--benchmark',
            reducedBench.path,
            '--split',
            'all',
            '--system',
            'single-retrieval',
            '--model',
            'test/assistant',
            '--judge-model',
            'test/judge',
            '--replay',
            '$origOut.cassette.jsonl.gz',
            '--output',
            replayOut,
          ],
          outSink: StringBuffer(),
          errSink: StringBuffer(),
        );
        expect(code, 1);
        expect(File(replayOut).existsSync(), isTrue);
        final rep = jsonDecode(File(replayOut).readAsStringSync()) as Map;
        final divs = (rep['replay'] as Map)['divergences'] as List;
        expect(divs.any((d) => '$d'.contains('MissingQuestion(t001')), isTrue);
      },
    );

    test(
      'strict replay fails when gold evidence changes even if requests match',
      () async {
        final bench = _writeBenchmark(
          dir,
          questions: _defaultQuestions(),
          transcript:
              'Alice: The delivery fee is two dollars flat. The backup fee is five euros.\n\n'
              '${'Unrelated filler text. ' * 200}\n\n'
              'Bob: Later note mentions banana.',
        );
        final origOut = '${dir.path}/orig.json';
        expect(
          await runEvalAnswers(
            [
              '--benchmark',
              bench.path,
              '--split',
              'all',
              '--system',
              'single-retrieval',
              '--model',
              'test/assistant',
              '--judge-model',
              'test/judge',
              '--output',
              origOut,
            ],
            liveTransport: _fakeTransport(),
            outSink: StringBuffer(),
            errSink: StringBuffer(),
          ),
          0,
        );

        // Change gold evidence only (not prompt/propositions).
        final changedQuestions = _defaultQuestions();
        changedQuestions[0]['evidence'] = [
          ['banana'],
        ];
        final changedBench = _writeBenchmark(
          dir,
          name: 'bench-evidence',
          questions: changedQuestions,
          transcript:
              'Alice: The delivery fee is two dollars flat. The backup fee is five euros.\n\n'
              '${'Unrelated filler text. ' * 200}\n\n'
              'Bob: Later note mentions banana.',
        );
        final replayOut = '${dir.path}/replay-ev.json';
        final code = await runEvalAnswers(
          [
            '--benchmark',
            changedBench.path,
            '--split',
            'all',
            '--system',
            'single-retrieval',
            '--model',
            'test/assistant',
            '--judge-model',
            'test/judge',
            '--replay',
            '$origOut.cassette.jsonl.gz',
            '--output',
            replayOut,
          ],
          outSink: StringBuffer(),
          errSink: StringBuffer(),
        );
        expect(code, 1);
        final rep = jsonDecode(File(replayOut).readAsStringSync()) as Map;
        final divs = (rep['replay'] as Map)['divergences'] as List;
        expect(divs.any((d) => '$d'.contains('BenchmarkHashMismatch')), isTrue);
        expect(divs.any((d) => '$d'.contains('grounded_citations')), isTrue);
      },
    );

    test(
      'strict replay fails on result-field diff; --reparse succeeds and reports changed fields',
      () async {
        final bench = _writeBenchmark(dir, questions: _defaultQuestions());
        final origOut = '${dir.path}/orig.json';
        expect(
          await runEvalAnswers(
            [
              '--benchmark',
              bench.path,
              '--split',
              'all',
              '--system',
              'single-retrieval',
              '--model',
              'test/assistant',
              '--judge-model',
              'test/judge',
              '--output',
              origOut,
            ],
            liveTransport: _fakeTransport(),
            outSink: StringBuffer(),
            errSink: StringBuffer(),
          ),
          0,
        );

        // Simulate an older recording whose recorded judgement/score differed
        // from what the current parser/validator derives.
        final cassetteFile = File('$origOut.cassette.jsonl.gz');
        final lines = const LineSplitter().convert(
          utf8.decode(gzip.decode(cassetteFile.readAsBytesSync())),
        );
        final tampered = <String>[];
        for (final line in lines) {
          if (line.trim().isEmpty) continue;
          final j = jsonDecode(line) as Map<String, Object?>;
          if (j['type'] == 'question' && j['question'] == 'd001') {
            j['score'] = 0.5;
            j['judgement'] = {'verdict': 'partial'};
          }
          tampered.add(jsonEncode(j));
        }
        cassetteFile.writeAsBytesSync(
          gzip.encode(utf8.encode('${tampered.join('\n')}\n')),
        );

        // Strict replay must fail.
        final strictOut = '${dir.path}/strict.json';
        final strictCode = await runEvalAnswers(
          [
            '--benchmark',
            bench.path,
            '--split',
            'all',
            '--system',
            'single-retrieval',
            '--model',
            'test/assistant',
            '--judge-model',
            'test/judge',
            '--replay',
            cassetteFile.path,
            '--output',
            strictOut,
          ],
          outSink: StringBuffer(),
          errSink: StringBuffer(),
        );
        expect(strictCode, 1);
        final strictRep = jsonDecode(File(strictOut).readAsStringSync()) as Map;
        expect(
          ((strictRep['replay'] as Map)['divergences'] as List).any(
            (d) => '$d'.contains('ResultMismatch(d001'),
          ),
          isTrue,
        );

        // --reparse succeeds, reports changed fields, and does not claim exact reproduction.
        final reparseOut = '${dir.path}/reparse.json';
        final reparseCode = await runEvalAnswers(
          [
            '--benchmark',
            bench.path,
            '--split',
            'all',
            '--system',
            'single-retrieval',
            '--model',
            'test/assistant',
            '--judge-model',
            'test/judge',
            '--replay',
            cassetteFile.path,
            '--reparse',
            '--output',
            reparseOut,
          ],
          outSink: StringBuffer(),
          errSink: StringBuffer(),
        );
        expect(reparseCode, 0);
        final reparseRep =
            jsonDecode(File(reparseOut).readAsStringSync()) as Map;
        final replayMeta = reparseRep['replay'] as Map;
        expect(replayMeta['mode'], 'reparse');
        expect(replayMeta['exact_reproduction'], isFalse);
        expect(replayMeta['changed_questions'], 1);
        final change = (replayMeta['changes'] as List).single as Map;
        expect(change['id'], 'd001');
        expect(change['fields'], containsAll(['judgement', 'score']));
      },
    );

    test(
      'subset --only replay of a cap-limited recording restores starting spend',
      () async {
        final bench = _writeBenchmark(dir, questions: _defaultQuestions());
        final origOut = '${dir.path}/capped.json';
        // d001 spends 0.30 (agent) + 0.30 (judge) = 0.60 >= cap 0.50, so t001 hits spend_cap.
        expect(
          await runEvalAnswers(
            [
              '--benchmark',
              bench.path,
              '--split',
              'all',
              '--system',
              'single-retrieval',
              '--model',
              'test/assistant',
              '--judge-model',
              'test/judge',
              '--spend-cap',
              '0.5',
              '--output',
              origOut,
            ],
            liveTransport: _fakeTransport(assistantCost: 0.30, judgeCost: 0.30),
            outSink: StringBuffer(),
            errSink: StringBuffer(),
          ),
          0,
        );
        final orig = jsonDecode(File(origOut).readAsStringSync()) as Map;
        final t001 = ((orig['questions'] as List).cast<Map<String, Object?>>())
            .firstWhere((r) => r['id'] == 't001');
        expect(t001['status'], 'failed');
        expect(t001['starting_spent_usd'], closeTo(0.60, 1e-9));

        // Subset replay of t001 alone restores starting_spent_usd = 0.60 and reproduces the cap refusal.
        final subsetOut = '${dir.path}/subset.json';
        final err = StringBuffer();
        final subsetCode = await runEvalAnswers(
          [
            '--benchmark',
            bench.path,
            '--split',
            'all',
            '--only',
            't001',
            '--system',
            'single-retrieval',
            '--model',
            'test/assistant',
            '--judge-model',
            'test/judge',
            '--replay',
            '$origOut.cassette.jsonl.gz',
            '--output',
            subsetOut,
          ],
          outSink: StringBuffer(),
          errSink: err,
        );
        expect(subsetCode, 0, reason: err.toString());
        final sub = jsonDecode(File(subsetOut).readAsStringSync()) as Map;
        final subRow = (sub['questions'] as List).single as Map;
        expect(subRow['id'], 't001');
        expect(subRow['status'], 'failed');
        expect((sub['replay'] as Map)['diverged'], 0);
      },
    );
  });

  group('rejudge validation, grounded_citations, errors, and replay', () {
    Future<({Directory bench, String reportPath})> recordBase() async {
      final bench = _writeBenchmark(
        dir,
        questions: _defaultQuestions(),
        transcript:
            'Alice: The delivery fee is two dollars flat. The backup fee is five euros.\n\n'
            '${'Unrelated filler text. ' * 200}\n\n'
            'Bob: Later note mentions banana.',
      );
      final reportPath = '${dir.path}/base.json';
      expect(
        await runEvalAnswers(
          [
            '--benchmark',
            bench.path,
            '--split',
            'all',
            '--system',
            'single-retrieval',
            '--model',
            'test/assistant',
            '--judge-model',
            'test/judge',
            '--output',
            reportPath,
          ],
          liveTransport: _fakeTransport(assistantCost: 0.01, judgeCost: 0.05),
          outSink: StringBuffer(),
          errSink: StringBuffer(),
        ),
        0,
      );
      return (bench: bench, reportPath: reportPath);
    }

    test(
      'exits 64 when --only contains an id missing from report or benchmark',
      () async {
        final base = await recordBase();
        var calls = 0;
        final code = await runRejudge(
          [
            '--benchmark',
            base.bench.path,
            '--report',
            base.reportPath,
            '--only',
            'd001,nonexistent',
            '--output',
            '${dir.path}/bad-only.json',
          ],
          liveTransport: (_) async {
            calls++;
            throw StateError('must not call');
          },
          outSink: StringBuffer(),
          errSink: StringBuffer(),
        );
        expect(code, 64);
        expect(calls, 0);
      },
    );

    test(
      'refuses before calling judge when trace is missing or mismatched',
      () async {
        final base = await recordBase();
        var calls = 0;
        // Missing traces file.
        final missingCode = await runRejudge(
          [
            '--benchmark',
            base.bench.path,
            '--report',
            base.reportPath,
            '--traces',
            '${dir.path}/no-such.traces.jsonl.gz',
            '--only',
            'd001',
            '--output',
            '${dir.path}/out1.json',
          ],
          liveTransport: (_) async {
            calls++;
            throw StateError('must not call');
          },
          outSink: StringBuffer(),
          errSink: StringBuffer(),
        );
        expect(missingCode, isNot(0));
        expect(calls, 0);

        // Tampered trace answer.
        final origTraces = const LineSplitter().convert(
          utf8.decode(
            gzip.decode(
              File('${base.reportPath}.traces.jsonl.gz').readAsBytesSync(),
            ),
          ),
        );
        final badAnswerTrace = File('${dir.path}/bad-answer.traces.jsonl.gz');
        badAnswerTrace.writeAsBytesSync(
          gzip.encode(
            utf8.encode(
              '${origTraces.map((l) {
                final j = jsonDecode(l) as Map<String, Object?>;
                if (j['id'] == 'd001') j['answer'] = 'DIFFERENT ANSWER';
                return jsonEncode(j);
              }).join('\n')}\n',
            ),
          ),
        );
        final badAnswerCode = await runRejudge(
          [
            '--benchmark',
            base.bench.path,
            '--report',
            base.reportPath,
            '--traces',
            badAnswerTrace.path,
            '--only',
            'd001',
            '--output',
            '${dir.path}/out2.json',
          ],
          liveTransport: (_) async {
            calls++;
            throw StateError('must not call');
          },
          outSink: StringBuffer(),
          errSink: StringBuffer(),
        );
        expect(badAnswerCode, isNot(0));
        expect(calls, 0);

        // Tampered trace citations.
        final badCiteTrace = File('${dir.path}/bad-cite.traces.jsonl.gz');
        badCiteTrace.writeAsBytesSync(
          gzip.encode(
            utf8.encode(
              '${origTraces.map((l) {
                final j = jsonDecode(l) as Map<String, Object?>;
                if (j['id'] == 'd001') j['citations'] = const <Object?>[];
                return jsonEncode(j);
              }).join('\n')}\n',
            ),
          ),
        );
        final badCiteCode = await runRejudge(
          [
            '--benchmark',
            base.bench.path,
            '--report',
            base.reportPath,
            '--traces',
            badCiteTrace.path,
            '--only',
            'd001',
            '--output',
            '${dir.path}/out3.json',
          ],
          liveTransport: (_) async {
            calls++;
            throw StateError('must not call');
          },
          outSink: StringBuffer(),
          errSink: StringBuffer(),
        );
        expect(badCiteCode, isNot(0));
        expect(calls, 0);
      },
    );

    test(
      'recomputes grounded_citations, records rejudge cost under provenance, and supports offline replay',
      () async {
        final base = await recordBase();
        // Update evidence on d001 to a phrase not in the cited passage.
        final updatedQs = _defaultQuestions();
        updatedQs[0]['evidence'] = [
          ['banana'],
        ];
        final updatedBench = _writeBenchmark(
          dir,
          name: 'bench-updated',
          questions: updatedQs,
          transcript:
              'Alice: The delivery fee is two dollars flat. The backup fee is five euros.\n\n'
              '${'Unrelated filler text. ' * 200}\n\n'
              'Bob: Later note mentions banana.',
        );
        final rejOut = '${dir.path}/rejudged.json';
        final rejCode = await runRejudge(
          [
            '--benchmark',
            updatedBench.path,
            '--report',
            base.reportPath,
            '--only',
            'd001',
            '--output',
            rejOut,
          ],
          liveTransport: _fakeTransport(judgeCost: 0.03),
          outSink: StringBuffer(),
          errSink: StringBuffer(),
        );
        expect(rejCode, 0);
        final rep = jsonDecode(File(rejOut).readAsStringSync()) as Map;
        final d001 = ((rep['questions'] as List).cast<Map<String, Object?>>())
            .firstWhere((r) => r['id'] == 'd001');
        expect(d001['grounded_citations'], isFalse);
        // Original row costs stay intact; rejudge charge is under rejudged provenance.
        expect(d001['assistant_cost_usd'], closeTo(0.01, 1e-9));
        expect(d001['judge_cost_usd'], closeTo(0.05, 1e-9));
        expect(
          (d001['rejudged'] as Map)['judge_cost_usd'],
          closeTo(0.03, 1e-9),
        );
        expect(
          (d001['rejudged'] as Map)['previous_grounded_citations'],
          isTrue,
        );

        // Re-run rejudge offline using the recorded rejudge cassette.
        final replayRejOut = '${dir.path}/rejudged-replay.json';
        final replayErr = StringBuffer();
        final replayRejCode = await runRejudge(
          [
            '--benchmark',
            updatedBench.path,
            '--report',
            base.reportPath,
            '--only',
            'd001',
            '--replay',
            '$rejOut.cassette.jsonl.gz',
            '--output',
            replayRejOut,
          ],
          outSink: StringBuffer(),
          errSink: replayErr,
        );
        expect(replayRejCode, 0, reason: replayErr.toString());
        final replayRep =
            jsonDecode(File(replayRejOut).readAsStringSync()) as Map;
        final rd001 =
            ((replayRep['questions'] as List).cast<Map<String, Object?>>())
                .firstWhere((r) => r['id'] == 'd001');
        expect(rd001['grounded_citations'], isFalse);
        expect(
          (rd001['rejudged'] as Map)['judge_cost_usd'],
          closeTo(0.03, 1e-9),
        );

        // Verify show_trace renders rejudge_calls and identifies the verdict source.
        final traceLines = const LineSplitter().convert(
          utf8.decode(
            gzip.decode(File('$rejOut.traces.jsonl.gz').readAsBytesSync()),
          ),
        );
        final d001Trace = traceLines
            .map((l) => jsonDecode(l) as Map<String, Object?>)
            .firstWhere((t) => t['id'] == 'd001');
        final md = renderTrace(d001Trace);
        expect(md, contains('## Rejudge calls'));
        expect(md, contains('Rejudge #1'));
        expect(md, contains('Verdict source: rejudge #1'));
      },
    );

    test('preserves real spend-cap failure and writes partial results', () async {
      final base = await recordBase();
      final rejOut = '${dir.path}/partial-rejudge.json';
      // Cap 0.04 allows d001 (0.05 -> after d001 spent=0.05 >= 0.04), so t001 hits spend_cap.
      final code = await runRejudge(
        [
          '--benchmark',
          base.bench.path,
          '--report',
          base.reportPath,
          '--only',
          'd001,t001',
          '--spend-cap',
          '0.04',
          '--output',
          rejOut,
        ],
        liveTransport: _fakeTransport(judgeCost: 0.05),
        outSink: StringBuffer(),
        errSink: StringBuffer(),
      );
      expect(code, judgeErrorExitCode);
      expect(File(rejOut).existsSync(), isTrue);
      final rep = jsonDecode(File(rejOut).readAsStringSync()) as Map;
      final rejudged = rep['rejudged'] as Map;
      expect(rejudged['questions'], ['d001']);
      final errors = rejudged['errors'] as Map;
      expect(errors['t001'], contains('OpenRouterFailure(spend_cap'));
      expect(errors['t001'], isNot(contains('Judge returned no JSON')));
    });
  });

  group('review fixes', () {
    const base = [
      '--split',
      'all',
      '--system',
      'single-retrieval',
      '--model',
      'test/assistant',
      '--judge-model',
      'test/judge',
    ];
    Future<({int code, Map<String, Object?>? report, String err})> run(
      Directory bench,
      String output,
      List<String> extra, {
      ChatTransport? live,
    }) async {
      final err = StringBuffer();
      final code = await runEvalAnswers(
        ['--benchmark', bench.path, ...base, ...extra, '--output', output],
        liveTransport: live,
        outSink: StringBuffer(),
        errSink: err,
      );
      final file = File(output);
      return (
        code: code,
        report: file.existsSync()
            ? jsonDecode(file.readAsStringSync()) as Map<String, Object?>
            : null,
        err: '$err',
      );
    }

    List<Map<String, Object?>> readLines(String path) => [
      for (final line in const LineSplitter().convert(
        utf8.decode(gzip.decode(File(path).readAsBytesSync())),
      ))
        if (line.trim().isNotEmpty) jsonDecode(line) as Map<String, Object?>,
    ];
    void writeLines(String path, List<Map<String, Object?>> lines) =>
        File(path).writeAsBytesSync(
          gzip.encode(utf8.encode('${lines.map(jsonEncode).join('\n')}\n')),
        );

    /// Records the default benchmark, rewrites its cassette with [edit], and
    /// replays it strictly.
    Future<Map<String, Object?>> tamperAndReplay(
      List<Map<String, Object?>> Function(List<Map<String, Object?>>) edit,
    ) async {
      final bench = _writeBenchmark(dir, questions: _defaultQuestions());
      final orig = '${dir.path}/orig.json';
      expect((await run(bench, orig, [], live: _fakeTransport())).code, 0);
      final cassette = '$orig.cassette.jsonl.gz';
      writeLines(cassette, edit(readLines(cassette)));
      final replay = await run(bench, '${dir.path}/replay.json', [
        '--replay',
        cassette,
      ]);
      expect(replay.code, 1, reason: 'strict replay must not pass');
      final meta = replay.report!['replay']! as Map;
      expect(meta['exact_reproduction'], isFalse);
      return replay.report!;
    }

    List<String> divergences(Map<String, Object?> report) => [
      for (final d in (report['replay']! as Map)['divergences'] as List) '$d',
    ];

    test(
      'strict replay rejects an exchange for an unlisted question',
      () async {
        final report = await tamperAndReplay(
          (lines) => [
            ...lines,
            {
              ...lines.firstWhere((l) => l['question'] == 'd001'),
              'question': 'x999',
            },
          ],
        );
        expect(
          divergences(report),
          contains(startsWith('UnlistedQuestion(x999')),
        );
      },
    );

    test('strict replay rejects a cassette without a benchmark hash', () async {
      final report = await tamperAndReplay(
        (lines) => [
          for (final l in lines)
            l['type'] == 'header' ? ({...l}..remove('benchmark_hash')) : l,
        ],
      );
      expect(divergences(report), contains('MissingMetadata(benchmark_hash)'));
    });

    test('strict replay rejects exchanges without a recorded role', () async {
      final report = await tamperAndReplay(
        (lines) => [
          for (final l in lines)
            l['role'] == 'judge' ? ({...l}..remove('role')) : l,
        ],
      );
      expect(divergences(report), contains(startsWith('LegacyFormat(2 ')));
    });

    test('an empty --only selection is rejected, not certified', () async {
      final bench = _writeBenchmark(dir, questions: _defaultQuestions());
      final orig = '${dir.path}/orig.json';
      expect((await run(bench, orig, [], live: _fakeTransport())).code, 0);
      final replay = await run(bench, '${dir.path}/empty.json', [
        '--only',
        ' , ',
        '--replay',
        '$orig.cassette.jsonl.gz',
      ]);
      expect(replay.code, 64);
      expect(replay.report, isNull);
    });

    test(
      'strict replay compares the recorded assistant failure code',
      () async {
        final bench = _writeBenchmark(dir, questions: _defaultQuestions());
        final orig = '${dir.path}/capped.json';
        // d001 spends 0.60 >= cap 0.50, so t001 fails without any exchange.
        expect(
          (await run(bench, orig, [
            '--spend-cap',
            '0.5',
          ], live: _fakeTransport(assistantCost: 0.3, judgeCost: 0.3))).code,
          0,
        );
        // A one-call tool budget fails t001 differently, still with no
        // exchange.
        final replay = await run(bench, '${dir.path}/budget.json', [
          '--only',
          't001',
          '--max-tool-calls',
          '1',
          '--replay',
          '$orig.cassette.jsonl.gz',
        ]);
        final row =
            (replay.report!['questions']! as List).single
                as Map<String, Object?>;
        expect(row['status'], 'failed');
        expect(replay.code, 1);
        expect(divergences(replay.report!), [
          contains('ResultMismatch(t001: failure'),
        ]);
      },
    );

    test(
      'judge parse errors are unscored, with a legacy replay denominator',
      () async {
        final bench = _writeBenchmark(dir, questions: _defaultQuestions());
        final orig = '${dir.path}/invalid-judge.json';
        final record = await run(
          bench,
          orig,
          [],
          live: _fakeTransport(
            judgeReply: (prompt) =>
                prompt.contains('Question: What is the backup fee?')
                ? 'Malformed grade'
                : '{"propositions":[true],"forbidden_violated":[false],'
                      '"abstained":false,"verdict":"correct","notes":"ok"}',
          ),
        );
        expect(record.code, judgeErrorExitCode);
        final summary = record.report!['summary'] as Map;
        expect(summary['mean_score'], 1.0);
        expect(summary['judge_errors'], 1);
        final rows = record.report!['questions'] as List;
        expect((rows.last as Map)['score'], isNull);
        final cassette = '$orig.cassette.jsonl.gz';
        final current = await run(bench, '${dir.path}/current.json', [
          '--replay',
          cassette,
        ]);
        expect(current.code, judgeErrorExitCode);
        expect(
          (current.report!['replay'] as Map)['exact_reproduction'],
          isTrue,
        );

        final lines = readLines(cassette);
        lines.first.remove('harness_version');
        lines.firstWhere(
          (r) => r['type'] == 'question' && r['question'] == 't001',
        )['score'] = 0.0;
        writeLines(cassette, lines);
        final legacy = await run(bench, '${dir.path}/legacy.json', [
          '--replay',
          cassette,
        ]);
        expect(legacy.code, 0);
        expect((legacy.report!['summary'] as Map)['mean_score'], 0.5);
        expect((legacy.report!['replay'] as Map)['exact_reproduction'], isTrue);
      },
    );

    test('replay journals use the duration saved in each exchange', () async {
      final bench = _writeBenchmark(dir, questions: _defaultQuestions());
      final orig = '${dir.path}/timing.json';
      expect((await run(bench, orig, [], live: _fakeTransport())).code, 0);
      final cassette = '$orig.cassette.jsonl.gz';
      final lines = readLines(cassette);
      final exchanges = lines.where((row) => row.containsKey('seq')).toList();
      for (final (i, row) in exchanges.indexed) {
        row['latency_ms'] = 1000 + i;
      }
      writeLines(cassette, lines);
      final output = '${dir.path}/timing-replay.json';
      expect((await run(bench, output, ['--replay', cassette])).code, 0);
      final journal = File(
        '$output.journal.jsonl',
      ).readAsLinesSync().map(jsonDecode);
      expect(journal.map((row) => (row as Map)['latency_ms']), [
        for (final row in exchanges) row['latency_ms'],
      ]);
    });

    test('a recorded judge transport error replays strictly', () async {
      final bench = _writeBenchmark(dir, questions: _defaultQuestions());
      final orig = '${dir.path}/socket.json';
      final fake = _fakeTransport();
      final recorded = await run(
        bench,
        orig,
        [],
        live: (body) async {
          if ((jsonDecode(body) as Map)['model'] == 'test/judge') {
            throw const SocketException('connection reset');
          }
          return fake(body);
        },
      );
      expect(recorded.code, judgeErrorExitCode);
      final rows = (recorded.report!['questions']! as List)
          .cast<Map<String, Object?>>();
      expect(rows.first['judge_error'], contains('SocketException'));
      final replay = await run(bench, '${dir.path}/socket-replay.json', [
        '--replay',
        '$orig.cassette.jsonl.gz',
      ]);
      expect(replay.code, judgeErrorExitCode, reason: replay.err);
      expect((replay.report!['replay']! as Map)['exact_reproduction'], isTrue);
    });

    test('a response without a reported cost makes costs unknown', () async {
      final bench = _writeBenchmark(dir, questions: _defaultQuestions());
      final orig = '${dir.path}/unpriced.json';
      final fake = _fakeTransport();
      final recorded = await run(
        bench,
        orig,
        // A cap of one unknown-charge bound: the first unpriced response
        // uses it up.
        ['--spend-cap', '0.1'],
        live: (body) async {
          final r = await fake(body);
          final data = jsonDecode(r.body) as Map<String, Object?>;
          if ((jsonDecode(body) as Map)['model'] == 'test/assistant') {
            (data['usage']! as Map).remove('cost');
          }
          return (status: r.status, body: jsonEncode(data));
        },
      );
      expect(recorded.code, judgeErrorExitCode);
      final report = recorded.report!;
      final rows = (report['questions']! as List).cast<Map<String, Object?>>();
      expect(rows.first['assistant_cost_usd'], isNull);
      expect(rows.first['cost_usd'], isNull);
      // The unpriced charge counts as the whole $0.10 cap, so nothing more
      // is sent.
      expect(rows.first['judge_error'], contains('spend_cap'));
      expect(rows.last['status'], 'failed');
      expect(rows.last['failure'], isNotNull);
      expect((report['summary']! as Map)['assistant_cost_usd'], isNull);
      expect((report['spend']! as Map)['spent_usd'], isNull);
      final compareError = StringBuffer();
      expect(
        runCompareRuns(
          ['--split', 'all', '--run', 'x=$orig'],
          outSink: StringBuffer(),
          errSink: compareError,
        ),
        65,
      );
      expect(
        compareError.toString(),
        contains('1 question(s) in split "all" have no score.'),
      );
    });

    test('a subset replay reports only its own spend', () async {
      final bench = _writeBenchmark(dir, questions: _defaultQuestions());
      final orig = '${dir.path}/capped.json';
      expect(
        (await run(bench, orig, [
          '--spend-cap',
          '0.5',
        ], live: _fakeTransport(assistantCost: 0.3, judgeCost: 0.3))).code,
        0,
      );
      final t001 = await run(bench, '${dir.path}/t001.json', [
        '--only',
        't001',
        '--replay',
        '$orig.cassette.jsonl.gz',
      ]);
      expect(t001.code, 0, reason: t001.err);
      final row =
          (t001.report!['questions']! as List).single as Map<String, Object?>;
      // The cap refusal still reproduces from the restored 0.60 ...
      expect(row['status'], 'failed');
      expect(row['starting_spent_usd'], closeTo(0.6, 1e-9));
      // ... but t001 itself spent nothing.
      expect((t001.report!['spend']! as Map)['spent_usd'], 0);
    });

    group('rejudge', () {
      Future<({Directory bench, String report})> recordBase() async {
        final bench = _writeBenchmark(dir, questions: _defaultQuestions());
        final report = '${dir.path}/base.json';
        expect((await run(bench, report, [], live: _fakeTransport())).code, 0);
        return (bench: bench, report: report);
      }

      Future<int> rejudge(
        Directory bench,
        String report,
        String output, {
        String? traces,
        ChatTransport? live,
      }) => runRejudge(
        [
          '--benchmark',
          bench.path,
          '--report',
          report,
          if (traces != null) ...['--traces', traces],
          '--only',
          'd001',
          '--output',
          output,
        ],
        liveTransport: live,
        outSink: StringBuffer(),
        errSink: StringBuffer(),
      );

      test('refuses a trace whose cited passage text was replaced', () async {
        final b = await recordBase();
        final traces = '${dir.path}/swapped.traces.jsonl.gz';
        writeLines(traces, [
          for (final t in readLines('${b.report}.traces.jsonl.gz'))
            if (t['id'] == 'd001')
              {
                ...t,
                'cited_text': ['The delivery fee is ten dollars.'],
                'cited_passages': [
                  {
                    'citation': (t['citations']! as List).single,
                    'text': 'The delivery fee is ten dollars.',
                  },
                ],
              }
            else
              t,
        ]);
        var calls = 0;
        final code = await rejudge(
          b.bench,
          b.report,
          '${dir.path}/swapped.json',
          traces: traces,
          live: (_) async {
            calls++;
            throw StateError('must not call');
          },
        );
        expect(code, 65);
        expect(calls, 0);
      });

      test('refuses a legacy trace whose cited text was replaced', () async {
        final b = await recordBase();
        final traces = '${dir.path}/legacy.traces.jsonl.gz';
        writeLines(traces, [
          for (final t in readLines('${b.report}.traces.jsonl.gz'))
            if (t['id'] == 'd001')
              ({
                ...t,
                'cited_text': ['The delivery fee is ten dollars.'],
              }..remove('cited_passages'))
            else
              t,
        ]);
        final code = await rejudge(
          b.bench,
          b.report,
          '${dir.path}/legacy.json',
          traces: traces,
          live: (_) async => throw StateError('must not call'),
        );
        expect(code, 65);
      });

      test(
        'refuses when the benchmark reuses the id for a new question',
        () async {
          final b = await recordBase();
          final changed = _defaultQuestions();
          changed[0]['query'] = 'What is the cancellation fee?';
          final bench = _writeBenchmark(
            dir,
            name: 'bench-new-query',
            questions: changed,
          );
          var calls = 0;
          final code = await rejudge(
            bench,
            b.report,
            '${dir.path}/new-query.json',
            live: (_) async {
              calls++;
              throw StateError('must not call');
            },
          );
          expect(code, 65);
          expect(calls, 0);
        },
      );

      test(
        'charges failed and repeated re-grades, and compare_runs sums them',
        () async {
          final b = await recordBase();
          // First re-grade: the reply fails validation but is still paid.
          final first = '${dir.path}/rejudge-1.json';
          expect(
            await rejudge(
              b.bench,
              b.report,
              first,
              live: _fakeTransport(
                judgeCost: 0.03,
                judgeReply: (_) => jsonEncode({'verdict': 'correct'}),
              ),
            ),
            judgeErrorExitCode,
          );
          // Second and third re-grades succeed.
          final second = '${dir.path}/rejudge-2.json';
          expect(
            await rejudge(
              b.bench,
              first,
              second,
              traces: '$first.traces.jsonl.gz',
              live: _fakeTransport(judgeCost: 0.02),
            ),
            0,
          );
          final third = '${dir.path}/rejudge-3.json';
          expect(
            await rejudge(
              b.bench,
              second,
              third,
              traces: '$second.traces.jsonl.gz',
              live: _fakeTransport(judgeCost: 0.01),
            ),
            0,
          );
          final report = jsonDecode(File(third).readAsStringSync()) as Map;
          final d001 = (report['questions'] as List)
              .cast<Map<String, Object?>>()
              .firstWhere((r) => r['id'] == 'd001');
          final attempts = (d001['rejudge_attempts']! as List)
              .cast<Map<String, Object?>>();
          expect(
            [for (final a in attempts) a['succeeded']],
            [false, true, true],
          );
          expect(
            [for (final a in attempts) a['judge_cost_usd']],
            [closeTo(0.03, 1e-9), closeTo(0.02, 1e-9), closeTo(0.01, 1e-9)],
          );
          final out = StringBuffer();
          expect(
            runCompareRuns(
              ['--split', 'all', '--run', 'x=$third'],
              outSink: out,
              errSink: StringBuffer(),
            ),
            0,
          );
          // Judge cost per run: 0.10 original + 0.06 across three re-grades.
          expect(out.toString(), contains(r'$0.1000 (+$0.0600 rejudge)'));
        },
      );

      Future<(int, Map<String, Object?>?, String)> rejudgeArgs(
        List<String> args, {
        ChatTransport? live,
      }) async {
        final err = StringBuffer();
        final code = await runRejudge(
          args,
          liveTransport: live,
          outSink: StringBuffer(),
          errSink: err,
        );
        final out = File(args[args.indexOf('--output') + 1]);
        return (
          code,
          out.existsSync()
              ? jsonDecode(out.readAsStringSync()) as Map<String, Object?>
              : null,
          '$err',
        );
      }

      Never mustNotCall(String _) => throw StateError('must not call');

      test('replaying a re-grade onto its own output counts it once', () async {
        final b = await recordBase();
        final first = '${dir.path}/once.json';
        expect(
          await rejudge(
            b.bench,
            b.report,
            first,
            live: _fakeTransport(judgeCost: 0.05),
          ),
          0,
        );
        final (code, report, err) = await rejudgeArgs([
          '--benchmark',
          b.bench.path,
          '--report',
          first,
          '--traces',
          '$first.traces.jsonl.gz',
          '--only',
          'd001',
          '--replay',
          '$first.cassette.jsonl.gz',
          '--output',
          '${dir.path}/twice.json',
        ]);
        expect(code, 0, reason: err);
        Map<String, Object?> d001(Map<String, Object?> r) =>
            (r['questions']! as List).cast<Map<String, Object?>>().firstWhere(
              (q) => q['id'] == 'd001',
            );
        final before = d001(
          jsonDecode(File(first).readAsStringSync()) as Map<String, Object?>,
        );
        final after = d001(report!);
        expect(after['rejudge_attempts'], before['rejudge_attempts']);
        expect(after['rejudged'], before['rejudged']);
        expect((after['rejudge_attempts']! as List), hasLength(1));
      });

      test('a subset rejudge replay refuses where the recording did', () async {
        final b = await recordBase();
        final capped = '${dir.path}/capped-rejudge.json';
        // d001's judge call spends the whole cap, so t001 is refused.
        final (code, _, _) = await rejudgeArgs([
          '--benchmark',
          b.bench.path,
          '--report',
          b.report,
          '--only',
          'd001,t001',
          '--spend-cap',
          '0.3',
          '--output',
          capped,
        ], live: _fakeTransport(judgeCost: 0.3));
        expect(code, judgeErrorExitCode);
        final (replayCode, replayed, _) = await rejudgeArgs([
          '--benchmark',
          b.bench.path,
          '--report',
          b.report,
          '--only',
          't001',
          '--replay',
          '$capped.cassette.jsonl.gz',
          '--output',
          '${dir.path}/capped-subset.json',
        ]);
        expect(replayCode, judgeErrorExitCode);
        final errors = (replayed!['rejudged']! as Map)['errors']! as Map;
        expect(errors['t001'], contains('spend_cap'));
      });

      test('refuses duplicate report rows or traces up front', () async {
        final b = await recordBase();
        final report =
            jsonDecode(File(b.report).readAsStringSync())
                as Map<String, Object?>;
        final rows = report['questions']! as List;
        final dupReport = '${dir.path}/dup.json';
        File(dupReport).writeAsStringSync(
          jsonEncode({
            ...report,
            'questions': [...rows, rows.first],
          }),
        );
        File(
          '${b.report}.traces.jsonl.gz',
        ).copySync('$dupReport.traces.jsonl.gz');
        var calls = 0;
        ChatTransport counting() => (_) async {
          calls++;
          throw StateError('must not call');
        };
        expect(
          await rejudge(
            b.bench,
            dupReport,
            '${dir.path}/dup-out.json',
            live: counting(),
          ),
          65,
        );
        final traces = readLines('${b.report}.traces.jsonl.gz');
        final dupTraces = '${dir.path}/dup.traces.jsonl.gz';
        writeLines(dupTraces, [...traces, traces.first]);
        expect(
          await rejudge(
            b.bench,
            b.report,
            '${dir.path}/dup-traces-out.json',
            traces: dupTraces,
            live: counting(),
          ),
          65,
        );
        expect(calls, 0);
      });

      test('refuses a changed corpus or a moved split', () async {
        final b = await recordBase();
        // Another meeting: the cited span is unchanged, the corpus is not.
        File('${b.bench.path}/meetings/m2.txt').writeAsStringSync('''
id: m2
title: Later Sync
started_at: 2026-11-08T10:00:00Z
---
Bob: The delivery fee is now three dollars.
''');
        final (corpusCode, _, corpusErr) = await rejudgeArgs([
          '--benchmark',
          b.bench.path,
          '--report',
          b.report,
          '--only',
          'd001',
          '--output',
          '${dir.path}/corpus.json',
        ], live: (body) async => mustNotCall(body));
        expect(corpusCode, 65);
        expect(corpusErr, contains('corpus differs'));

        final moved = _defaultQuestions();
        moved[0]['split'] = 'test';
        final bench = _writeBenchmark(dir, name: 'moved', questions: moved);
        final (splitCode, _, splitErr) = await rejudgeArgs([
          '--benchmark',
          bench.path,
          '--report',
          b.report,
          '--only',
          'd001',
          '--output',
          '${dir.path}/moved.json',
        ], live: (body) async => mustNotCall(body));
        expect(splitCode, 65);
        expect(splitErr, contains('Split mismatch'));
      });

      test('replaying an earlier re-grade restores its label hash', () async {
        final b = await recordBase();
        final labelsA =
            (jsonDecode(File(b.report).readAsStringSync())
                as Map)['benchmark_hash'];
        final a = '${dir.path}/labels-a.json';
        expect(await rejudge(b.bench, b.report, a, live: _fakeTransport()), 0);
        // New labels for the same corpus, query and split.
        final changed = _defaultQuestions();
        changed[0]['required_propositions'] = ['The fee is two dollars.'];
        final benchB = _writeBenchmark(
          dir,
          name: 'labels-b',
          questions: changed,
        );
        final bOut = '${dir.path}/labels-b.json';
        expect(
          await rejudge(
            benchB,
            a,
            bOut,
            traces: '$a.traces.jsonl.gz',
            live: _fakeTransport(),
          ),
          0,
        );
        final (code, report, err) = await rejudgeArgs([
          '--benchmark',
          b.bench.path,
          '--report',
          bOut,
          '--traces',
          '$bOut.traces.jsonl.gz',
          '--only',
          'd001',
          '--replay',
          '$a.cassette.jsonl.gz',
          '--output',
          '${dir.path}/labels-a-again.json',
        ]);
        expect(code, 0, reason: err);
        final d001 = (report!['questions']! as List)
            .cast<Map<String, Object?>>()
            .firstWhere((q) => q['id'] == 'd001');
        expect((d001['rejudged']! as Map)['benchmark_hash'], labelsA);
        expect(d001['rejudge_attempts'], hasLength(2));
      });

      test('records the grader on re-graded and original rows', () async {
        final b = await recordBase();
        final out = '${dir.path}/graded.json';
        expect(
          await rejudge(b.bench, b.report, out, live: _fakeTransport()),
          0,
        );
        final rows =
            ((jsonDecode(File(out).readAsStringSync()) as Map)['questions']
                    as List)
                .cast<Map<String, Object?>>();
        for (final row in rows) {
          expect(row['grading'], {
            'judge_model': 'test/judge',
            'rules_version': judgeRulesVersion,
          });
        }
      });
    });

    test('strict replay rejects duplicate results for one question', () async {
      final report = await tamperAndReplay(
        (lines) => [
          ...lines,
          lines.firstWhere(
            (l) => l['type'] == 'question' && l['question'] == 'd001',
          ),
        ],
      );
      expect(divergences(report), contains(startsWith('DuplicateRecord(d001')));
    });

    test('strict replay rejects exchanges not numbered from 0', () async {
      final report = await tamperAndReplay(
        (lines) => [
          for (final l in lines)
            l['question'] == 'd001' && l['seq'] is int
                ? {...l, 'seq': (l['seq']! as int) + 5}
                : l,
        ],
      );
      expect(
        divergences(report),
        contains(startsWith('ExchangeSequence(d001')),
      );
    });

    test('strict replay rejects a result without its starting spend', () async {
      final report = await tamperAndReplay(
        (lines) => [
          for (final l in lines)
            l['type'] == 'question' && l['question'] == 't001'
                ? ({...l}..remove('starting_spent_usd'))
                : l,
        ],
      );
      expect(
        divergences(report),
        contains('MissingMetadata(t001: starting_spent_usd)'),
      );
    });

    test(
      'a request with no response is recorded as an unknown charge',
      () async {
        final bench = _writeBenchmark(dir, questions: _defaultQuestions());
        final orig = '${dir.path}/lost.json';
        final fake = _fakeTransport();
        final recorded = await run(
          bench,
          orig,
          [],
          live: (body) async {
            final req = jsonDecode(body) as Map;
            if (req['model'] == 'test/assistant' &&
                jsonEncode(
                  req['messages'],
                ).contains('What is the backup fee?')) {
              throw http.ClientException('Connection closed before headers');
            }
            return fake(body);
          },
        );
        expect(recorded.code, 0, reason: recorded.err);
        final t001 = (recorded.report!['questions']! as List)
            .cast<Map<String, Object?>>()
            .firstWhere((r) => r['id'] == 't001');
        expect(t001['status'], 'failed');
        expect(t001['assistant_cost_usd'], 0);
        expect((t001['unknown_charges']! as Map)['assistant'], greaterThan(0));
        expect((recorded.report!['summary']! as Map)['unknown_charges'], {
          'assistant': (t001['unknown_charges']! as Map)['assistant'],
        });
        final replay = await run(bench, '${dir.path}/lost-replay.json', [
          '--replay',
          '$orig.cassette.jsonl.gz',
        ]);
        expect(replay.code, 0, reason: replay.err);
      },
    );

    test('a subset replay crosses the cap where the recording did', () async {
      // Costs whose float sums depend on the order they are added in.
      final questions = [
        ..._defaultQuestions(),
        {
          'id': 't002',
          'split': 'test',
          'category': 'fact',
          'query': 'Who mentioned the fee?',
          'evidence': [
            ['two dollars flat'],
          ],
          'required_propositions': ['Alice mentioned it.'],
          'forbidden_claims': ['Bob mentioned it.'],
        },
      ];
      final bench = _writeBenchmark(dir, questions: questions);
      const costs = {
        'What is the delivery fee?': (0.1, 0.1),
        'What is the backup fee?': (0.1, 0.2),
        'Who mentioned the fee?': (0.17, 0.1),
      };
      final fake = _fakeTransport();
      ChatTransport priced() => (body) async {
        final req = jsonDecode(body) as Map;
        final text = jsonEncode(req['messages']);
        final (assistant, judge) = costs.entries
            .firstWhere((e) => text.contains(e.key))
            .value;
        final r = await fake(body);
        final data = jsonDecode(r.body) as Map<String, Object?>;
        (data['usage']! as Map)['cost'] = req['model'] == 'test/judge'
            ? judge
            : assistant;
        return (status: r.status, body: jsonEncode(data));
      };
      final orig = '${dir.path}/float.json';
      // t002 starts at 0.5; its answer brings the spend to exactly the cap,
      // so its judge call is refused.
      expect(
        (await run(bench, orig, ['--spend-cap', '0.67'], live: priced())).code,
        judgeErrorExitCode,
      );
      final rows =
          (jsonDecode(File(orig).readAsStringSync()) as Map)['questions']
              as List;
      expect((rows.last as Map)['judge_error'], contains('spend_cap'));
      final subset = await run(bench, '${dir.path}/float-subset.json', [
        '--only',
        'd001,t002',
        '--replay',
        '$orig.cassette.jsonl.gz',
      ]);
      expect(
        subset.code,
        judgeErrorExitCode,
        reason: '${subset.report?['replay']}',
      );
    });

    test('benchmarks check out with LF even under core.autocrlf', () async {
      final root = Directory.current.parent.parent.path;
      for (final path in [
        'eval/benchmarks/larkspur/questions.json',
        'eval/benchmarks/larkspur/meetings/l01-leadership-staff-dvt-kickoff.txt',
      ]) {
        final r = await Process.run('git', [
          '-C',
          root,
          '-c',
          'core.autocrlf=true',
          'cat-file',
          '--filters',
          'HEAD:$path',
        ], stdoutEncoding: null);
        expect(r.exitCode, 0, reason: '${r.stderr}');
        expect((r.stdout as List<int>).contains(13), isFalse, reason: path);
      }
      // b55ff38 predates the attribute, so the recipe forces LF itself.
      expect(
        File(
          '$root/eval/results/2026-12-02-baselines/README.md',
        ).readAsStringSync(),
        contains('git -c core.autocrlf=false -c core.eol=lf archive b55ff38'),
      );
    });

    test('show_trace gives no verdict source when there is no verdict', () {
      final md = renderTrace({
        'id': 'd001',
        'calls': [
          {'seq': 0, 'role': 'agent', 'status': 200},
          {'seq': 1, 'role': 'judge', 'status': 200},
        ],
        'judgement': null,
      });
      expect(md, contains('Verdict source: none'));
    });

    test('show_trace does not credit a legacy re-grade with no outcome', () {
      final md = renderTrace({
        'id': 'd001',
        'calls': [
          {'seq': 0, 'role': 'agent', 'status': 200},
          {'seq': 1, 'role': 'judge', 'status': 200},
        ],
        'rejudge_calls': [
          {
            'calls': [
              {'seq': 0, 'role': 'judge', 'status': 200},
            ],
          },
        ],
        'judgement': {'verdict': 'correct'},
      });
      expect(md, contains('Verdict source: unknown'));
      expect(md, contains('outcome not recorded'));
      expect(md, isNot(contains('Verdict source: rejudge')));
    });
  });

  group('single-result-chars', () {
    // 30 alternating speaker turns that all match "delivery fee", each long
    // enough that 7,000 characters holds well under 15 of them.
    final transcript = [
      for (var i = 0; i < 30; i++)
        '${i.isEven ? 'Alice' : 'Bob'}: The delivery fee option $i '
            '${'was compared against the courier zones again. ' * 14}',
      'Alice: The delivery fee is two dollars flat. The backup fee is five euros.',
    ].join('\n');

    Future<(int, Map<String, Object?>, List<int>)> run(
      List<String> extra,
      String name, {
      String system = 'single-retrieval',
      String? replay,
    }) async {
      final bench = _writeBenchmark(
        dir,
        questions: _defaultQuestions(),
        transcript: transcript,
      );
      final out = '${dir.path}/$name.json';
      final passages = <int>[];
      final fake = _fakeTransport();
      final code = await runEvalAnswers(
        [
          '--benchmark',
          bench.path,
          '--split',
          'all',
          '--system',
          system,
          '--model',
          'test/assistant',
          '--judge-model',
          'test/judge',
          '--output',
          out,
          if (replay != null) ...['--replay', replay],
          ...extra,
        ],
        liveTransport: replay != null
            ? null
            : (body) {
                if (!body.contains('test/judge')) {
                  final handles = {
                    for (final m in RegExp(
                      r'cite\\*"\s*:\s*\\*"(S\d+)',
                    ).allMatches(body))
                      m[1],
                  };
                  passages.add(handles.length);
                }
                return fake(body);
              },
        outSink: StringBuffer(),
        errSink: StringBuffer(),
      );
      final file = File(out);
      return (
        code,
        file.existsSync()
            ? jsonDecode(file.readAsStringSync()) as Map<String, Object?>
            : <String, Object?>{},
        passages,
      );
    }

    test('a raised cap reaches the model and is recorded', () async {
      final (code, defaults, few) = await run([], 'default');
      expect(code, 0);
      expect(few, isNotEmpty);
      expect(few.every((n) => n > 0 && n < 15), isTrue, reason: '$few');
      expect(
        (defaults['config']! as Map).containsKey('single_result_chars'),
        isFalse,
      );
      final (raisedCode, raised, many) = await run([
        '--single-result-chars',
        '40000',
      ], 'raised');
      expect(raisedCode, 0);
      expect(many.every((n) => n == 15), isTrue, reason: '$many');
      expect((raised['config']! as Map)['single_result_chars'], 40000);
    });

    test('the agent ignores the option and records nothing', () async {
      final (code, report, _) = await run(
        ['--single-result-chars', '40000'],
        'agent',
        system: 'agent',
      );
      expect(code, 0);
      expect(
        (report['config']! as Map).containsKey('single_result_chars'),
        isFalse,
      );
    });

    test('replay without the recorded cap diverges', () async {
      final (code, _, _) = await run([
        '--single-result-chars',
        '40000',
      ], 'recorded');
      expect(code, 0);
      final cassette = '${dir.path}/recorded.json.cassette.jsonl.gz';
      final (sameCode, same, _) = await run(
        ['--single-result-chars', '40000'],
        'same',
        replay: cassette,
      );
      expect(sameCode, 0);
      expect((same['replay']! as Map)['exact_reproduction'], isTrue);
      final (diffCode, diff, _) = await run([], 'diff', replay: cassette);
      expect(diffCode, 1);
      expect(
        ((diff['replay']! as Map)['divergences']! as List).join(),
        contains('ConfigMismatch(single_result_chars'),
      );
    });

    test('rejects a non-positive cap', () async {
      final (code, _, _) = await run(['--single-result-chars', '0'], 'zero');
      expect(code, 64);
    });
  });
}
