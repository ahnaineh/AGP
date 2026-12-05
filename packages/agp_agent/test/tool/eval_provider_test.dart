import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:agp_agent/src/live_provider.dart' show messageForContextBudget;
import 'package:agp_memory/agp_memory.dart';
import 'package:crypto/crypto.dart';
import 'package:genkit/genkit.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pointycastle/export.dart';
import 'package:test/test.dart';

import '../../tool/cassette.dart';
import '../../tool/chatgpt_login.dart';
import '../../tool/chatgpt_model.dart';
import '../../tool/claude_code_model.dart';
import '../../tool/judge.dart';
import '../../tool/openrouter_model.dart';

const _model = 'gpt-fixture';
const _token = 'fake-access-for-tests';
String _base64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

String _jwkInteger(BigInt n) {
  final hex = n.toRadixString(16).padLeft((n.bitLength + 7) ~/ 8 * 2, '0');
  return _base64([
    for (var i = 0; i < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ]);
}

const _tool = 'agp_search';
const _output = [
  {'type': 'reasoning', 'encrypted_content': 'encrypted-fixture'},
  {
    'type': 'message',
    'role': 'assistant',
    'status': 'completed',
    'phase': 'commentary',
    'content': [
      {'type': 'output_text', 'text': 'I will search.'},
    ],
  },
  {
    'type': 'function_call',
    'status': 'completed',
    'call_id': 'call_one',
    'namespace': 'duo',
    'name': _tool,
    'arguments': '{"query":"prices"}',
  },
];

Map<String, Object?> _responses(List<Object?> output) => {
  'status': 'completed',
  'model': '$_model-2026-01-01',
  'output': output,
  'usage': {
    'input_tokens': 120,
    'output_tokens': 30,
    'input_tokens_details': {'cached_tokens': 40},
  },
};

String _sse(String type, Map<String, Object?> response) =>
    'data: ${jsonEncode({'type': type, 'response': response})}\n\n';

const _reply = '''
```json
{"propositions": [true], "forbidden_violated": [], "abstained": false,
 "verdict": "correct", "notes": "Matches the fee."}
```
''';

void main() {
  test(
    'Responses SSE translates both ways and retains tool continuation',
    () async {
      final bodies = <Map<String, dynamic>>[];
      final client = MockClient((request) async {
        expect(request.url.toString(), '$chatGptResource/responses');
        expect(request.method, 'POST');
        expect(request.followRedirects, isFalse);
        expect(request.headers['authorization'], 'Bearer $_token');
        expect(request.headers['accept'], 'text/event-stream');
        expect(request.body, isNot(contains(_token)));
        bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
        final terminal = bodies.length == 1
            ? _responses(_output)
            : _responses([
                {
                  'type': 'message',
                  'role': 'assistant',
                  'status': 'completed',
                  'phase': 'final_answer',
                  'content': [
                    {'type': 'output_text', 'text': 'Two dollars.'},
                  ],
                },
              ]);
        return http.Response(_sse('response.completed', terminal), 200);
      });
      final tools = [
        {
          'type': 'function',
          'function': {
            'name': _tool,
            'description': 'Find passages',
            'parameters': {'type': 'object'},
          },
        },
      ];
      final messages = <Object?>[
        {'role': 'system', 'content': 'Follow the rubric.'},
        {'role': 'user', 'content': 'How much is the fee?'},
      ];
      final transport = chatGptTransport(() async => _token, client: client);
      final chat = {'model': _model, 'messages': messages, 'tools': tools};
      final first = await transport(jsonEncode(chat));
      expect(first.status, 200);
      final decoded = jsonDecode(first.body) as Map;
      final choice = (decoded['choices'] as List).single as Map;
      final assistant = choice['message'] as Map;
      expect(choice['finish_reason'], 'tool_calls');
      expect(assistant['content'], isEmpty);
      expect(assistant['tool_calls'], [
        {
          'type': 'function',
          'id': 'call_one',
          'function': {'name': _tool, 'arguments': '{"query":"prices"}'},
        },
      ]);
      expect(decoded['usage'], {
        'cost': 0,
        'prompt_tokens': 120,
        'completion_tokens': 30,
        'prompt_tokens_details': {'cached_tokens': 40},
      });
      expect(bodies.single, {
        'model': _model,
        'stream': true,
        'store': false,
        'include': ['reasoning.encrypted_content'],
        'input': [
          {'role': 'developer', 'content': 'Follow the rubric.'},
          messages.last,
        ],
        'tools': [
          {
            'type': 'namespace',
            'name': 'duo',
            'description': 'Meeting assistant tools',
            'tools': [
              {
                'type': 'function',
                'name': _tool,
                'description': 'Find passages',
                'parameters': {'type': 'object'},
                'strict': false,
              },
            ],
          },
        ],
      });
      messages.addAll([
        assistant,
        {'role': 'tool', 'tool_call_id': 'call_one', 'content': '{"fee":2}'},
      ]);
      final second = await transport(jsonEncode(chat));
      expect(second.body, contains('Two dollars.'));
      expect((bodies.last['input'] as List).skip(2), [
        ..._output,
        {
          'type': 'function_call_output',
          'call_id': 'call_one',
          'output': '{"fee":2}',
        },
      ]);
      assistant.remove(responsesOutputKey);
      expect((chatToResponses(chat)['input'] as List)[3], {
        'type': 'function_call',
        'call_id': 'call_one',
        'name': _tool,
        'arguments': '{"query":"prices"}',
      });
    },
  );

  test(
    'the evaluator budgets the complete Responses continuation once',
    () async {
      final toolCall = Map<String, Object?>.of(_output.last)
        ..['arguments'] = jsonEncode({'query': 'long search query ' * 4000});
      final items = [..._output.take(2), toolCall];
      final reply = responsesToChat(_responses(items), _model);
      final ai = Genkit(isDevEnv: false, promptDir: null);
      addTearDown(ai.shutdown);
      final model = defineOpenRouterModel(
        ai,
        modelId: _model,
        provider: EvalProvider.chatgpt,
        ledger: SpendLedger(capUsd: 1),
        transport: (_) async => (status: 200, body: jsonEncode(reply)),
      );
      final message = (await ai.generate<Object?, dynamic>(
        model: model,
        prompt: 'Test',
        returnToolRequests: true,
      )).message!;
      expect(jsonEncode(message.toJson()).length, greaterThan(120000));
      expect(jsonEncode(messageForContextBudget(message)), jsonEncode(items));
    },
  );

  for (final cached in <int?>[null, 0]) {
    test('ChatGPT reports cached usage $cached distinctly', () async {
      final response =
          _responses([
              {
                'type': 'message',
                'role': 'assistant',
                'status': 'completed',
                'content': [
                  {'type': 'output_text', 'text': 'Two dollars.'},
                ],
              },
            ])
            ..['usage'] = {
              'input_tokens': 120,
              'output_tokens': 30,
              if (cached != null)
                'input_tokens_details': {'cached_tokens': cached},
            };
      final client = MockClient(
        (_) async => http.Response(_sse('response.completed', response), 200),
      );
      addTearDown(client.close);
      final ai = Genkit(isDevEnv: false, promptDir: null);
      addTearDown(ai.shutdown);
      final ledger = SpendLedger(
        capUsd: 1,
        tokenReporting: true,
        listPrice: (input: 2, output: 5),
      );
      final model = defineOpenRouterModel(
        ai,
        modelId: _model,
        provider: EvalProvider.chatgpt,
        transport: chatGptTransport(() async => _token, client: client),
        ledger: ledger,
      );
      final reply = await ai.generate<Object?, dynamic>(
        model: model,
        prompt: 'Test',
      );
      expect(reply.text, 'Two dollars.');
      final totals = ledger.toJson();
      expect(totals['tokens_by_provider'], {
        'chatgpt': {
          'input_tokens': 120,
          'output_tokens': 30,
          'cached_tokens': cached,
        },
      });
      expect(
        totals['token_totals_are_lower_bounds'],
        cached == null ? true : null,
      );
      expect(totals, isNot(contains('estimated_list_price_is_lower_bound')));
    });
  }

  test(
    'a completed ChatGPT refusal preserves usage in the ledger and tape',
    () async {
      final refusal = _responses([
        {
          'type': 'message',
          'role': 'assistant',
          'status': 'completed',
          'content': [
            {'type': 'refusal', 'refusal': 'I cannot answer that.'},
          ],
        },
      ]);
      final client = MockClient(
        (_) async => http.Response(_sse('response.completed', refusal), 200),
      );
      addTearDown(client.close);
      final ai = Genkit(isDevEnv: false, promptDir: null);
      addTearDown(ai.shutdown);
      final tape = QuestionTape.record(
        'q1',
        chatGptTransport(() async => _token, client: client),
      );
      final ledger = SpendLedger(capUsd: 1, tokenReporting: true);
      final model = defineOpenRouterModel(
        ai,
        modelId: _model,
        provider: EvalProvider.chatgpt,
        transport: tape.transport,
        ledger: ledger,
      );
      final reply = await ai.generate<Object?, dynamic>(
        model: model,
        prompt: 'Test',
      );
      expect(reply.cause, isNotNull);
      expect(tape.exchanges.single.status, 422);
      expect(
        jsonDecode(tape.exchanges.single.body!)['usage'],
        completionUsage(120, 30, 40),
      );
      expect(ledger.toJson()['tokens_by_provider'], {
        'chatgpt': {
          'input_tokens': 120,
          'output_tokens': 30,
          'cached_tokens': 40,
        },
      });
      expect(ledger.usageMissing, 0);
    },
  );

  test(
    'missing usage is unknown and an incomplete retry preserves known usage',
    () async {
      final requests = <Map<String, dynamic>>[];
      final client = MockClient((request) async {
        requests.add(jsonDecode(request.body) as Map<String, dynamic>);
        if (requests.length == 1) {
          return http.Response(
            _sse('response.incomplete', {
              'status': 'incomplete',
              'incomplete_details': {'reason': 'fixture'},
              'usage': {'input_tokens': 20, 'output_tokens': 7},
            }),
            200,
          );
        }
        final completed = _responses([
          {
            'type': 'message',
            'role': 'assistant',
            'status': 'completed',
            'phase': 'final_answer',
            'content': [
              {'type': 'output_text', 'text': 'Two dollars.'},
            ],
          },
        ])..remove('usage');
        return http.Response(_sse('response.completed', completed), 200);
      });
      final ai = Genkit(isDevEnv: false, promptDir: null);
      addTearDown(ai.shutdown);
      final tape = QuestionTape.record(
        'q1',
        chatGptTransport(() async => _token, client: client),
      );
      final ledger = SpendLedger(
        capUsd: 1,
        tokenReporting: true,
        listPrice: (input: 2, output: 5),
      );
      final model = defineOpenRouterModel(
        ai,
        modelId: _model,
        provider: EvalProvider.chatgpt,
        transport: tape.transport,
        ledger: ledger,
      );
      final first = await ai.generate<Object?, dynamic>(
        model: model,
        prompt: 'Test',
      );
      expect(first.cause, isNotNull);
      final retry = await ai.generate<Object?, dynamic>(
        model: model,
        prompt: 'Retry',
      );
      expect(retry.text, 'Two dollars.');
      expect(ledger.toJson(), containsPair('usage_missing', 1));
      expect(
        ledger.toJson(),
        containsPair('token_totals_are_lower_bounds', true),
      );
      expect(
        ledger.toJson(),
        containsPair('estimated_list_price_is_lower_bound', true),
      );
      expect(ledger.estimatedListPriceUsd, closeTo(0.000075, 1e-12));
      expect(ledger.promptTokens, 20);
      expect(ledger.completionTokens, 7);
      expect(
        jsonDecode(tape.exchanges.last.body!) as Map,
        isNot(contains('usage')),
      );
      expect(tape.exchanges.first.generationControls, {
        'max_output_tokens': null,
        'temperature': null,
      });
      expect(requests, everyElement(isNot(contains('temperature'))));
      expect(requests, everyElement(isNot(contains('max_output_tokens'))));
    },
  );

  test(
    'HTTP and SSE 429s retry then report a plan limit with zero spend',
    () async {
      var attempts = 0;
      final client = MockClient((_) async {
        attempts++;
        return attempts.isOdd
            ? http.Response('upstream error with $_token', 429)
            : http.Response(
                _sse('response.failed', {
                  'error': {
                    'code': 'subscription_sharing_usage_limit_exceeded',
                  },
                }),
                200,
              );
      });
      final tape = QuestionTape.record(
        'q1',
        chatGptTransport(() async => _token, client: client),
      );
      final ledger = SpendLedger(capUsd: 0, tokenReporting: true);
      final ai = Genkit(isDevEnv: false, promptDir: null);
      addTearDown(ai.shutdown);
      final delayed = <int>[];
      final model = defineOpenRouterModel(
        ai,
        modelId: _model,
        transport: tape.transport,
        ledger: ledger,
        provider: EvalProvider.chatgpt,
        questionLimits: tape.limits,
        backoff: (attempt) {
          delayed.add(attempt);
          return Duration.zero;
        },
      );
      final response = await ai.generate<Object?, dynamic>(
        model: model,
        prompt: 'Test',
      );
      expect(response.cause.toString(), 'ChatGPT usage limit reached');
      expect(attempts, 3);
      expect(delayed, [0, 1]);
      expect(tape.exchanges.map((e) => e.status), [429, 429, 429]);
      expect(tape.exchanges.map((e) => e.body), everyElement('{}'));
      expect(ledger.stopReason.toString(), 'ChatGPT usage limit reached');
      expect(ledger.knownSpentUsd, 0);
      expect(ledger.capSpentUsd, 0);
      expect(ledger.unknownCharges, 0);
      await ai.generate<Object?, dynamic>(model: model, prompt: 'Try again');
      expect(attempts, 3);
    },
  );

  test(
    'Claude Code reads judge text from JSON and passes the prompt on stdin',
    () async {
      final transport = claudeCodeTransport(
        run: (args, prompt) async {
          expect(args, [
            '-p',
            '--model',
            'claude-sonnet-5-5',
            '--output-format',
            'json',
            '--tools',
            '',
            '--disable-slash-commands',
            '--strict-mcp-config',
            '--mcp-config',
            '{"mcpServers":{}}',
            '--setting-sources',
            '',
            '--safe-mode',
            '--no-session-persistence',
          ]);
          expect(prompt, contains('Transcript passages the answer cited'));
          expect(prompt, contains('The fee is two dollars.'));
          expect(args, isNot(contains(prompt)));
          return (
            exitCode: 0,
            out: jsonEncode({
              'type': 'result',
              'subtype': 'success',
              'is_error': false,
              'result': _reply,
              'usage': {
                'input_tokens': 80,
                'cache_read_input_tokens': 20,
                'output_tokens': 16,
              },
            }),
            err: '',
          );
        },
      );
      final tape = QuestionTape.record('q1', transport);
      final ledger = SpendLedger(capUsd: 0, tokenReporting: true);
      final ai = Genkit(isDevEnv: false, promptDir: null);
      addTearDown(ai.shutdown);
      final model = defineOpenRouterModel(
        ai,
        modelId: 'claude-sonnet-5-5',
        transport: tape.transportFor('judge'),
        ledger: ledger,
        provider: EvalProvider.claudeCode,
      );
      final question = BenchmarkQuestion(
        id: 'q1',
        query: 'What is the fee?',
        split: 'test',
        category: 'fact',
        requiredPropositions: const ['The fee is two dollars.'],
        evidence: const [],
      );
      final grade = await judgeAnswer(ai, model, question, 'Two dollars.', []);
      expect(grade['verdict'], 'correct');
      final usage =
          ((tape.trace()['calls'] as List).single as Map)['usage'] as Map;
      expect(usage['prompt_tokens'], 100);
      expect((usage['prompt_tokens_details'] as Map)['cached_tokens'], 20);
    },
  );

  test(
    'Claude Code classifies limits and auth failures without exposing CLI output',
    () async {
      final body = jsonEncode({
        'model': 'claude-sonnet-5-5',
        'messages': [
          {'role': 'user', 'content': 'Judge'},
        ],
      });
      for (final result in [
        (exitCode: 1, out: '', err: 'Too many requests: HTTP 429'),
        (
          exitCode: 0,
          out: '{"is_error":true,"result":"You\'ve hit your limit"}',
          err: '',
        ),
      ]) {
        expect(
          (await claudeCodeTransport(run: (_, _) async => result)(body)).status,
          429,
        );
      }
      for (final result in [
        (exitCode: 1, out: '', err: 'HTTP 401: please log in'),
        (
          exitCode: 0,
          out: '{"is_error":true,"result":"Not logged in · Please run /login"}',
          err: '',
        ),
      ]) {
        expect(await claudeCodeTransport(run: (_, _) async => result)(body), (
          status: 401,
          body: '{}',
        ));
      }
      final malformed = await claudeCodeTransport(
        run: (_, _) async =>
            (exitCode: 0, out: 'secret malformed output', err: ''),
      )(body);
      expect(malformed.status, 422);
      expect(malformed.body, isNot(contains('secret')));
      final missing = await claudeCodeTransport(
        run: (_, _) async => throw const ProcessException('claude', []),
      )(body);
      expect(missing.status, 422);
      expect(missing.body, contains('Could not run'));
    },
  );

  test('ChatGPT login restricts session mode and rotates tokens once', () async {
    // The build TMPDIR can be on a filesystem that lacks Unix mode bits.
    final dir = await Directory('/tmp').createTemp('duo-eval-session-test-');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/nested/session.json');
    String? nonce, challenge;
    var refreshCalls = 0;
    var validSignature = false;
    var scope = 'openid';
    final rsa =
        (RSAKeyGenerator()..init(
              ParametersWithRandom(
                RSAKeyGeneratorParameters(BigInt.from(65537), 2048, 24),
                FortunaRandom()..seed(
                  KeyParameter(Uint8List.fromList(List.generate(32, (i) => i))),
                ),
              ),
            ))
            .generateKeyPair();
    final client = MockClient((request) async {
      expect(request.followRedirects, isFalse);
      if (request.url.path == '/.well-known/jwks.json') {
        expect(request.url.origin, 'https://auth.openai.com');
        return http.Response(
          jsonEncode({
            'keys': [
              {
                'kid': 'fixture',
                'kty': 'RSA',
                'n': _jwkInteger(rsa.publicKey.modulus!),
                'e': _jwkInteger(rsa.publicKey.exponent!),
              },
            ],
          }),
          200,
        );
      }
      if (request.url.path.endsWith('/models')) {
        expect(request.headers['authorization'], 'Bearer rotated-access');
        return http.Response(
          '{"models":[{"slug":"gpt-fixture","visibility":"list"},'
          '{"slug":"hidden","visibility":"hidden"}]}',
          200,
        );
      }
      expect(
        request.url.toString(),
        'https://auth.openai.com/api/accounts/oauth/token',
      );
      final fields = request.bodyFields;
      expect(fields['client_id'], 'registered-fixture');
      expect(fields['resource'], chatGptResource);
      if (fields['grant_type'] == 'refresh_token') {
        refreshCalls++;
        expect(fields['refresh_token'], 'first-refresh');
        return http.Response(
          jsonEncode({
            'token_type': 'Bearer',
            'access_token': 'rotated-access',
            'refresh_token': 'rotated-refresh',
            'expires_in': 3600,
          }),
          200,
        );
      }
      expect(fields['grant_type'], 'authorization_code');
      expect(fields['code'], 'example-code');
      final digest = sha256.convert(ascii.encode(fields['code_verifier']!));
      expect(base64Url.encode(digest.bytes).replaceAll('=', ''), challenge);
      final header = _base64(
        utf8.encode(jsonEncode({'alg': 'RS256', 'kid': 'fixture'})),
      );
      final claims = _base64(
        utf8.encode(
          jsonEncode({
            'iss': 'https://auth.openai.com',
            'sub': 'test-user',
            'aud': 'registered-fixture',
            'nonce': nonce,
            'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
          }),
        ),
      );
      final signer = Signer('SHA-256/RSA')
        ..init(true, PrivateKeyParameter<RSAPrivateKey>(rsa.privateKey));
      final signature =
          (signer.generateSignature(
                    Uint8List.fromList(ascii.encode('$header.$claims')),
                  )
                  as RSASignature)
              .bytes;
      if (!validSignature) signature[0] ^= 1;
      return http.Response(
        jsonEncode({
          'token_type': 'bearer',
          'access_token': 'first-access',
          'refresh_token': 'first-refresh',
          'expires_in': 20,
          'scope': scope,
          'id_token': '$header.$claims.${_base64(signature)}',
        }),
        200,
      );
    });
    addTearDown(client.close);
    final session = ChatGptSession(file.path, client: client);
    Future<void>? callback;
    void browser(Uri url) {
      final params = url.queryParameters;
      expect(url.host, 'auth.openai.com');
      expect(params['client_id'], 'dynamic_agent_client');
      expect(
        params['scope'],
        'openid profile email offline_access resource.invoke chatgpt.tokens.use.direct',
      );
      expect(params['code_challenge_method'], 'S256');
      expect(params['ext_agent_host_id'], startsWith('urn:uuid:'));
      nonce = params['nonce'];
      challenge = params['code_challenge'];
      final redirect = Uri.parse(params['redirect_uri']!);
      expect(redirect.host, '127.0.0.1');
      callback = (() async {
        final httpClient = HttpClient();
        try {
          for (final state in ['incorrect', params['state']!]) {
            final req = await httpClient.getUrl(
              redirect.replace(
                queryParameters: {
                  'state': state,
                  'client_id': 'registered-fixture',
                  'code': 'example-code',
                },
              ),
            );
            final response = await req.close();
            expect(response.statusCode, state == 'incorrect' ? 400 : 200);
            await response.drain<void>();
          }
        } finally {
          httpClient.close(force: true);
        }
      })();
    }

    await expectLater(
      session.signIn(browser),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('Enable ChatGPT plan usage'),
        ),
      ),
    );
    await callback;
    expect(await file.exists(), isFalse);
    scope = 'openid chatgpt.tokens.use.direct';
    await expectLater(
      session.signIn(browser),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('identity could not be verified'),
        ),
      ),
    );
    await callback;
    expect(await file.exists(), isFalse);
    validSignature = true;
    await session.signIn(browser);
    await callback;
    expect((await file.stat()).mode & 0x1ff, 0x180);
    expect(
      (jsonDecode(await file.readAsString()) as Map)['refresh_token'],
      'first-refresh',
    );
    final secondSession = ChatGptSession(file.path, client: client);
    expect(
      await Future.wait([
        session.access(),
        session.access(),
        secondSession.access(),
      ]),
      everyElement('rotated-access'),
    );
    expect(refreshCalls, 1);
    expect((await file.stat()).mode & 0x1ff, 0x180);
    expect(
      (jsonDecode(await file.readAsString()) as Map)['refresh_token'],
      'rotated-refresh',
    );
    expect(await session.models(), ['gpt-fixture']);
    expect(refreshCalls, 1);
    expect((await Process.run('chmod', ['644', file.path])).exitCode, 0);
    await expectLater(session.validate(), throwsA(isA<FormatException>()));
  }, skip: Platform.isWindows);

  test('refuses a Git worktree session path before starting OAuth', () async {
    final dir = await Directory.systemTemp.createTemp('duo-eval-repo-test-');
    addTearDown(() => dir.delete(recursive: true));
    final repo = await Directory('${dir.path}/repo').create();
    await File('${repo.path}/.git').writeAsString('gitdir: elsewhere');
    final alias = Link('${dir.path}/alias');
    await alias.create(repo.path);
    for (final root in [repo.path, alias.path]) {
      final session = ChatGptSession('$root/missing/session.json');
      await expectLater(
        session.signIn((_) => fail('Sign-in URL printed')),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('outside the Git repo'),
          ),
        ),
      );
      expect(await Directory('$root/missing').exists(), isFalse);
    }
  }, skip: Platform.isWindows);
}
