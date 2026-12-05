import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp_agent/agp_agent.dart';
import 'package:genkit/genkit.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import '../../example/live_provider_demo.dart' show executeScenario;

Map<String, dynamic> openai(
  List<Object?> items, {
  String status = 'completed',
}) => {
  'model': 'gpt-6.1-terra',
  'status': status,
  'output': items,
  if (status == 'incomplete')
    'incomplete_details': {'reason': 'max_output_tokens'},
  'usage': {
    'input_tokens': 20,
    'output_tokens': 14,
    'total_tokens': 34,
    'output_tokens_details': {'reasoning_tokens': 9},
  },
};
Map<String, Object?> call(String name, Object? args, String id) => {
  'type': 'function_call',
  'status': 'completed',
  'name': name,
  'call_id': id,
  'arguments': jsonEncode(args),
};
Map<String, Object?> message(String text) => {
  'type': 'message',
  'role': 'assistant',
  'status': 'completed',
  'content': [
    {'type': 'output_text', 'text': text},
  ],
};
const reasoning = {
  'type': 'reasoning',
  'id': 'rs_1',
  'summary': <Object?>[],
  'encrypted_content': 'OPAQUE-PRIVATE',
};
const finalText =
    '{"text":"The launch is Friday.","evidence":[{"id":"source-1","revision":1}]}';

void main() {
  test('one generation lookup reports Retry-After to the scheduler', () async {
    final client = MockClient(
      (_) async => http.Response('{}', 429, headers: {'retry-after': '1'}),
    );
    addTearDown(client.close);
    final credential = ProviderCredential(
      LiveProvider.openrouter,
      'fixture-key-for-accounting',
    );
    final result = await credential.lookupOpenRouterGeneration(
      'gen-retry',
      transport: client,
    );
    expect(result.usage, isNull);
    expect(result.missing, isFalse);
    expect(result.retryAfter, const Duration(seconds: 1));
  });
  late Directory dir;
  late RequestJournal journal;
  late Genkit ai;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('agp-provider-');
    journal = RequestJournal.create('${dir.path}/journal');
    ai = Genkit(isDevEnv: false, promptDir: null);
  });
  tearDown(() async {
    journal.close();
    await ai.shutdown();
    dir.deleteSync(recursive: true);
  });
  LiveModelRegistration register(
    http.Client client, {
    LiveProvider provider = LiveProvider.openai,
    ProviderLimits limits = const ProviderLimits(),
  }) => LiveModelRegistration(
    ai: ai,
    provider: provider,
    credential: ProviderCredential(provider, 'TEST-SECRET'),
    journal: journal,
    modelName: provider == LiveProvider.openai
        ? 'gpt-6.1-terra'
        : 'gemini-3.8-flash',
    client: client,
    limits: limits,
  );

  final structured = ModelRequest(
    output: OutputConfig(
      format: 'json',
      constrained: true,
      schema: {'type': 'object', 'additionalProperties': false},
    ),
    messages: [
      Message(
        role: Role.user,
        content: [TextPart(text: 'Return an object.')],
      ),
    ],
  );

  test(
    'a provider rejecting the schema parameter gets a single safe retry',
    () async {
      var requests = 0;
      var checks = 0;
      final settled = <(int, int)>[];
      final client = MockClient((request) async {
        final wire = jsonDecode(request.body) as Map;
        expect(wire['store'], false);
        if (++requests == 1) {
          expect(wire['text']['format']['type'], 'json_schema');
          return http.Response(
            '{"error":{"message":"response_format is not supported"}}',
            400,
          );
        }
        expect(wire, isNot(contains('text')));
        final messages = wire['input'] as List;
        expect(messages.first['role'], 'system');
        expect(
          messages.first['content'],
          contains('"additionalProperties":false'),
        );
        expect(messages.last['content'], 'Return an object.');
        return http.Response(
          jsonEncode({
            ...openai([message('{}')]),
            'model': 'fixture-structured',
          }),
          200,
        );
      });
      addTearDown(client.close);
      final registration = LiveModelRegistration(
        ai: ai,
        provider: LiveProvider.openai,
        credential: ProviderCredential(LiveProvider.openai, 'TEST-SECRET'),
        journal: journal,
        modelName: 'fixture-structured',
        client: client,
        beforeDispatch: () async => checks++,
        reserveUsage: (_, _) async {},
        settleUsage: (attempt, tokens) async => settled.add((attempt, tokens)),
      );
      expect((await registration.generate(structured)).message!.text, '{}');
      expect((await registration.generate(structured)).message!.text, '{}');
      expect(requests, 3);
      expect(checks, 3);
      expect(settled, [(1, 0), (2, 34), (3, 34)]);
    },
  );

  test('an invalid schema is reported without retrying', () async {
    var requests = 0;
    final client = MockClient((request) async {
      requests++;
      expect(jsonDecode(request.body)['text']['format']['type'], 'json_schema');
      return http.Response(
        '{"error":{"message":"Invalid schema for response_format. The keyword is not supported."}}',
        400,
      );
    });
    addTearDown(client.close);
    final registration = register(client);
    await expectLater(
      registration.generate(structured),
      throwsA(isA<AgentFailure>()),
    );
    expect(requests, 1);
  });

  for (final status in [401, 403]) {
    test('OpenRouter HTTP $status fails without retrying', () async {
      var requests = 0;
      final message = status == 401
          ? 'User not found.'
          : 'Model unavailable to this key.';
      final client = MockClient((_) async {
        requests++;
        return http.Response(
          '{"error":{"message":"$message","code":$status}}',
          status,
        );
      });
      addTearDown(client.close);
      final registration = LiveModelRegistration(
        ai: ai,
        provider: LiveProvider.openrouter,
        credential: ProviderCredential(
          LiveProvider.openrouter,
          'fixture-invalid-router-key',
        ),
        journal: journal,
        modelName: 'aion-labs/aion-3.5',
        upstream: 'fixture',
        client: client,
      );
      await expectLater(
        registration.generate(structured),
        throwsA(
          isA<ProviderHttpFailure>()
              .having((e) => e.statusCode, 'statusCode', status)
              .having(
                (e) => e.code,
                'code',
                status == 401 ? 'provider_auth' : 'provider_forbidden',
              )
              .having(
                (e) => e.refusalMessage,
                'refusalMessage',
                status == 403 ? message : null,
              ),
        ),
      );
      expect(requests, 1);
    });
  }

  for (final status in [401, 403]) {
    test(
      'OpenRouter HTTP $status fails before its error body completes',
      () async {
        final body = StreamController<List<int>>();
        final client = MockClient.streaming((_, _) async {
          body.add(utf8.encode('{"error":{"message":'));
          return http.StreamedResponse(body.stream, status);
        });
        addTearDown(() {
          client.close();
          unawaited(body.close());
        });
        final registration = LiveModelRegistration(
          ai: ai,
          provider: LiveProvider.openrouter,
          credential: ProviderCredential(
            LiveProvider.openrouter,
            'fixture-invalid-router-key',
          ),
          journal: journal,
          modelName: 'aion-labs/aion-3.5',
          upstream: 'fixture',
          client: client,
          limits: const ProviderLimits(timeout: Duration(milliseconds: 300)),
        );
        await expectLater(
          registration.generate(structured).timeout(const Duration(seconds: 1)),
          throwsA(
            isA<ProviderHttpFailure>()
                .having(
                  (e) => e.code,
                  'code',
                  status == 401 ? 'provider_auth' : 'provider_forbidden',
                )
                .having((e) => e.refusalMessage, 'refusalMessage', isNull),
          ),
        );
        expect(registration.attemptedRequests, 1);
      },
    );
  }

  test('an OpenRouter 404 with a generation ID keeps its reservation', () async {
    var requests = 0;
    final client = MockClient((_) async {
      requests++;
      return http.Response(
        '{"error":{"message":"No endpoints found that can handle the requested parameters."}}',
        404,
        headers: {'x-generation-id': 'gen-fixture'},
      );
    });
    addTearDown(client.close);
    final registration = LiveModelRegistration(
      ai: ai,
      provider: LiveProvider.openrouter,
      credential: ProviderCredential(
        LiveProvider.openrouter,
        'offline-accounting-credential',
      ),
      journal: journal,
      modelName: 'example/structured-accounting',
      upstream: 'example-upstream',
      client: client,
    );
    await expectLater(
      registration.generate(structured),
      throwsA(isA<AgentFailure>()),
    );
    expect(requests, 1);
    expect(registration.reservedDollars, greaterThan(0));
    final rows = File(
      '${dir.path}/journal',
    ).readAsLinesSync().map(jsonDecode).toList();
    expect(rows.last['charge'], 'reserved_unknown');
  });

  test(
    'accounts once at dispatch even when the response is rejected',
    () async {
      final observed = <(LiveProvider, String, UsageFeature, bool, int?)>[];
      var success = true;
      final client = MockClient(
        (_) async => http.Response(
          jsonEncode(
            openai([message('done')], status: success ? 'completed' : 'failed'),
          ),
          200,
        ),
      );
      addTearDown(client.close);
      final registration = LiveModelRegistration(
        ai: ai,
        provider: LiveProvider.openai,
        credential: ProviderCredential(LiveProvider.openai, 'fixture-secret'),
        journal: journal,
        modelName: 'gpt-6.1-terra',
        client: client,
        beginUsage: (provider, model, feature, {audioUsdPerMinute}) =>
            (ok, usage, {audioSeconds}) =>
                observed.add((provider, model, feature, ok, usage.inputTokens)),
      );
      final request = ModelRequest(
        messages: [
          Message(
            role: Role.user,
            content: [TextPart(text: 'Fixture request')],
          ),
        ],
      );
      await registration.generate(request);
      success = false;
      await expectLater(
        registration.generate(request, feature: UsageFeature.translation),
        throwsA(isA<AgentFailure>()),
      );
      expect(observed, [
        (LiveProvider.openai, 'gpt-6.1-terra', UsageFeature.chat, true, 20),
        (
          LiveProvider.openai,
          'gpt-6.1-terra',
          UsageFeature.translation,
          false,
          20,
        ),
      ]);
    },
  );

  test(
    'an OpenRouter choice error with an inline zero and no ID stays approximate',
    () async {
      ProviderUsage? recorded;
      final client = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'model': 'offline/model',
            'choices': [
              {
                'index': 0,
                'finish_reason': 'error',
                'error': {'code': 502, 'message': 'Upstream failed'},
                'message': {'role': 'assistant', 'content': ''},
              },
            ],
            'usage': {'prompt_tokens': 12, 'completion_tokens': 0, 'cost': 0},
          }),
          200,
        ),
      );
      addTearDown(client.close);
      final registration = LiveModelRegistration(
        ai: ai,
        provider: LiveProvider.openrouter,
        credential: ProviderCredential(
          LiveProvider.openrouter,
          'sk-or-v1-offline-choice-error',
        ),
        journal: journal,
        modelName: 'offline/model',
        upstream: 'offline',
        client: client,
        beginUsage: (_, _, _, {audioUsdPerMinute}) =>
            (_, usage, {audioSeconds}) => recorded = usage,
      );
      await expectLater(
        registration.generate(ModelRequest(messages: [])),
        throwsA(isA<AgentFailure>()),
      );
      expect(recorded?.cost, 0);
      expect(recorded?.generation, isNull);
      expect(recorded?.unconfirmedCharge, isTrue);
    },
  );

  test('short OpenRouter keys fail configuration before admission', () {
    expect(
      () => ProviderCredential(LiveProvider.openrouter, 'messages'),
      throwsA(
        isA<AgentFailure>().having(
          (failure) => failure.code,
          'code',
          'provider_configuration',
        ),
      ),
    );
    expect(
      ProviderCredential(LiveProvider.openrouter, '01234567890123456789'),
      isA<ProviderCredential>(),
    );
  });

  test(
    'OpenRouter refuses a credential in request content before HTTP',
    () async {
      const key = 'sk-or-v1-offline-test-credential';
      var sends = 0;
      final client = MockClient((_) async {
        sends++;
        return http.Response('Unexpected request', 500);
      });
      addTearDown(client.close);
      final registration = LiveModelRegistration(
        ai: ai,
        provider: LiveProvider.openrouter,
        credential: ProviderCredential(LiveProvider.openrouter, key),
        journal: journal,
        modelName: 'offline/model',
        upstream: 'offline',
        client: client,
      );
      await expectLater(
        registration.generate(
          ModelRequest(
            messages: [
              Message(
                role: Role.user,
                content: [TextPart(text: 'A fixture contains $key.')],
              ),
            ],
          ),
        ),
        throwsA(
          isA<AgentFailure>().having(
            (e) => e.code,
            'code',
            'provider_credential_in_content',
          ),
        ),
      );
      expect(sends, 0);
      expect(File('${dir.path}/journal').readAsStringSync(), isEmpty);
    },
  );

  for (final validSnapshot in [true, false]) {
    test(
      'explicit model alias accepts only its dated snapshot: $validSnapshot',
      () async {
        final client = MockClient((request) async {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['model'], 'offline-openai');
          expect(body.containsKey('reasoning'), false);
          return http.Response(
            jsonEncode({
              ...openai([message('done')]),
              'model': validSnapshot
                  ? 'offline-openai-2026-11-01'
                  : 'foreign-model',
            }),
            200,
          );
        });
        final registration = LiveModelRegistration(
          ai: ai,
          provider: LiveProvider.openai,
          credential: ProviderCredential(LiveProvider.openai, 'TEST-SECRET'),
          journal: journal,
          modelName: 'offline-openai',
          client: client,
        );
        final result = registration.generate(ModelRequest(messages: []));
        if (validSnapshot) {
          expect((await result).message!.text, 'done');
        } else {
          await expectLater(result, throwsA(isA<AgentFailure>()));
        }
        client.close();
      },
    );
  }

  test('Responses can require a choice among offered tools', () async {
    final client = MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['tool_choice'], 'required');
      expect(
        (body['tools'] as List).map((Object? item) => (item! as Map)['name']),
        ['search', 'lookup'],
      );
      return http.Response(
        jsonEncode(
          openai([
            call('search', {'query': 'subject'}, 'call-1'),
          ]),
        ),
        200,
      );
    });
    addTearDown(client.close);
    final registration = register(client);
    expect(registration.capabilities.requiredToolChoice, isTrue);
    final response = await registration.generate(
      ModelRequest(
        messages: [],
        toolChoice: ToolChoice.required,
        tools: [
          ToolDefinition(name: 'search', description: 'Search passages'),
          ToolDefinition(name: 'lookup', description: 'Look up exact terms'),
        ],
      ),
    );
    expect(response.message!.toolRequests.single.name, 'search');
  });

  test(
    'Responses tool roundtrip retains encrypted reasoning and call IDs; usage not double counted',
    () async {
      var n = 0;
      final registration = register(
        MockClient((request) async {
          expect(request.url.toString(), 'https://api.openai.com/v1/responses');
          expect(request.headers['authorization'], 'Bearer TEST-SECRET');
          final body = jsonDecode(request.body) as Map;
          expect(body['store'], false);
          expect(body['max_output_tokens'], 2048);
          expect(body['service_tier'], 'default');
          expect(body.containsKey('reasoning'), false);
          expect(body['include'], ['reasoning.encrypted_content']);
          if (n++ == 0) {
            return http.Response(
              jsonEncode(
                openai([
                  reasoning,
                  call('read', {'id': 'a'}, 'call-1'),
                ]),
              ),
              200,
            );
          }
          final input = body['input'] as List;
          expect(input[1], reasoning);
          expect(input.last, {
            'type': 'function_call_output',
            'call_id': 'call-1',
            'output': '{"found":true}',
          });
          return http.Response(
            jsonEncode(
              openai([
                {...message('Checking the original.'), 'phase': 'commentary'},
                {...message('done'), 'phase': 'final_answer'},
              ]),
            ),
            200,
          );
        }),
      );
      final first = await registration.generate(
        ModelRequest(
          messages: [
            Message(
              role: Role.user,
              content: [TextPart(text: 'hello')],
            ),
          ],
        ),
      );
      expect(first.usage!.outputTokens, 14);
      expect(first.usage!.thoughtsTokens, 9);
      expect(first.usage!.totalTokens, 34);
      final second = await registration.generate(
        ModelRequest(
          messages: [
            Message(
              role: Role.user,
              content: [TextPart(text: 'hello')],
            ),
            first.message!,
            Message(
              role: Role.tool,
              content: [
                ToolResponsePart(
                  toolResponse: ToolResponse(
                    name: 'read',
                    ref: 'call-1',
                    output: {'found': true},
                  ),
                ),
              ],
            ),
          ],
        ),
      );
      expect(second.message!.text, 'done');
      final log = File('${dir.path}/journal').readAsStringSync();
      expect(log, isNot(contains('TEST-SECRET')));
      expect(log, isNot(contains('OPAQUE-PRIVATE')));
      expect(log, isNot(contains('hello')));
      expect(registration.attemptedRequests, 2);
    },
  );

  test(
    'Gemini signature, native call ID and thought-inclusive usage survive continuation',
    () async {
      var n = 0;
      final signed = {
        'functionCall': {
          'name': 'read',
          'args': {'id': 'a'},
          'id': 'native-1',
        },
        'thoughtSignature': 'SIGNED-OPAQUE',
      };
      final registration = register(
        MockClient((request) async {
          expect(request.url.host, 'generativelanguage.googleapis.com');
          expect(request.url.query, isEmpty);
          expect(request.headers['x-goog-api-key'], 'TEST-SECRET');
          final body = jsonDecode(request.body) as Map;
          if (n++ > 0) {
            expect(body['contents'][1]['parts'], [signed]);
            expect(
              body['contents'][2]['parts'][0]['functionResponse']['id'],
              'native-1',
            );
          }
          return http.Response(
            jsonEncode({
              'candidates': [
                {
                  'finishReason': 'STOP',
                  'content': {
                    'role': 'model',
                    'parts': n == 1
                        ? [signed]
                        : [
                            {'text': 'done'},
                          ],
                  },
                },
              ],
              'usageMetadata': {
                'promptTokenCount': 20,
                'candidatesTokenCount': 5,
                'thoughtsTokenCount': 9,
                'totalTokenCount': 34,
              },
            }),
            200,
          );
        }),
        provider: LiveProvider.gemini,
      );
      final user = Message(
        role: Role.user,
        content: [TextPart(text: 'hello')],
      );
      final first = await registration.generate(ModelRequest(messages: [user]));
      expect(first.usage!.outputTokens, 14);
      expect(first.usage!.totalTokens, 34);
      await registration.generate(
        ModelRequest(
          messages: [
            user,
            first.message!,
            Message(
              role: Role.tool,
              content: [
                ToolResponsePart(
                  toolResponse: ToolResponse(
                    name: 'read',
                    ref: 'native-1',
                    output: null,
                  ),
                ),
              ],
            ),
          ],
        ),
      );
      expect(
        File('${dir.path}/journal').readAsStringSync(),
        isNot(contains('SIGNED-OPAQUE')),
      );
    },
  );

  for (final (reason, code) in [
    ('API_KEY_INVALID', 'provider_auth'),
    ('OTHER_BAD_REQUEST', 'provider_http'),
  ]) {
    test('Gemini HTTP 400 with $reason returns $code', () async {
      final client = MockClient((request) async {
        expect(request.headers['x-goog-api-key'], 'TEST-SECRET');
        return http.Response(
          jsonEncode({
            'error': {
              'code': 400,
              'status': 'INVALID_ARGUMENT',
              'message': 'Invalid request.',
              'details': [
                {'@type': 'type.googleapis.com/google.rpc.LocalizedMessage'},
                {
                  '@type': 'type.googleapis.com/google.rpc.ErrorInfo',
                  'reason': reason,
                },
              ],
            },
          }),
          400,
        );
      });
      addTearDown(client.close);
      final registration = register(client, provider: LiveProvider.gemini);
      await expectLater(
        registration.generate(ModelRequest(messages: [])),
        throwsA(
          isA<ProviderHttpFailure>()
              .having((e) => e.statusCode, 'statusCode', 400)
              .having((e) => e.code, 'code', code),
        ),
      );
      expect(registration.attemptedRequests, 1);
    });
  }

  for (final entry in {
    401: 'provider_auth',
    403: 'provider_forbidden',
    429: 'provider_rate_limit',
    500: 'provider_http',
    302: 'provider_http',
  }.entries) {
    test(
      'HTTP ${entry.key} sanitized, no retries, unknown reservation retained',
      () async {
        var n = 0;
        final registration = register(
          MockClient((r) async {
            n++;
            final log = File('${dir.path}/journal').readAsStringSync();
            expect(log, contains('admission'));
            expect(log, contains('reserved_unknown'));
            return http.Response(
              'TEST-SECRET raw private provider body',
              entry.key,
            );
          }),
        );
        await expectLater(
          registration.generate(ModelRequest(messages: [])),
          throwsA(
            isA<AgentFailure>().having((e) => e.code, 'code', entry.value),
          ),
        );
        expect(n, 1);
        expect(registration.reservedDollars, greaterThan(0));
        final log = File('${dir.path}/journal').readAsStringSync();
        expect(log, isNot(contains('TEST-SECRET')));
        expect(log, isNot(contains('private')));
      },
    );
  }

  test(
    'reports inactive billing without retrying or exposing provider text',
    () async {
      var requests = 0;
      final registration = register(
        MockClient((_) async {
          requests++;
          return http.Response(
            '{"error":{"code":"billing_not_active","message":"PRIVATE DETAIL"}}',
            429,
          );
        }),
      );
      await expectLater(
        registration.generate(ModelRequest(messages: [])),
        throwsA(
          isA<AgentFailure>().having(
            (e) => e.code,
            'code',
            'provider_billing_not_active',
          ),
        ),
      );
      expect(requests, 1);
      expect(
        File('${dir.path}/journal').readAsStringSync(),
        isNot(contains('PRIVATE DETAIL')),
      );
    },
  );

  test('request and byte limits reject before further dispatch', () async {
    var n = 0;
    final registration = register(
      MockClient((r) async {
        n++;
        return http.Response(jsonEncode(openai([message('done')])), 200);
      }),
      limits: const ProviderLimits(maxRequests: 1),
    );
    await registration.generate(ModelRequest(messages: []));
    await expectLater(
      registration.generate(ModelRequest(messages: [])),
      throwsA(
        isA<AgentFailure>().having(
          (e) => e.code,
          'code',
          'provider_request_budget',
        ),
      ),
    );
    expect(n, 1);
    await expectLater(
      registration.generate(
        ModelRequest(
          messages: [
            Message(
              role: Role.user,
              content: [TextPart(text: 'x' * 60000)],
            ),
          ],
        ),
      ),
      throwsA(
        isA<AgentFailure>().having(
          (e) => e.code,
          'code',
          'provider_input_budget',
        ),
      ),
    );
    expect(n, 1);
  });

  test(
    'length is distinct from stop; abnormal status and parts fail closed',
    () async {
      final registration = register(
        MockClient(
          (r) async => http.Response(
            jsonEncode(openai([message('partial')], status: 'incomplete')),
            200,
          ),
        ),
      );
      expect(
        (await registration.generate(ModelRequest(messages: []))).finishReason,
        FinishReason.length,
      );
    },
  );
  test('undecodable tool arguments reach the tool loop as raw text', () async {
    // The model's mistake, not a transport failure: the assistant answers
    // invalid_arguments and lets the model call the tool again.
    final registration = register(
      MockClient(
        (r) async => http.Response(
          jsonEncode(
            openai([
              {...call('lookup', {}, 'call-1'), 'arguments': '{"q": "pe'},
            ]),
          ),
          200,
        ),
      ),
    );
    final response = await registration.generate(ModelRequest(messages: []));
    expect(response.message!.toolRequests.single.input, '{"q": "pe');
  });
  for (final arguments in ['[]', '42', 'null']) {
    test('tool arguments $arguments reach the tool loop as raw text', () async {
      // Valid JSON, but not an object: the same invalid_arguments path as
      // malformed JSON, not provider_unsupported_part.
      final registration = register(
        MockClient(
          (r) async => http.Response(
            jsonEncode(
              openai([
                {...call('lookup', {}, 'call-1'), 'arguments': arguments},
              ]),
            ),
            200,
          ),
        ),
      );
      final response = await registration.generate(ModelRequest(messages: []));
      expect(response.message!.toolRequests.single.input, arguments);
    });
  }
  test('Gemini MALFORMED_FUNCTION_CALL can be asked again', () async {
    final registration = register(
      MockClient(
        (r) async => http.Response(
          jsonEncode({
            'candidates': [
              {'finishReason': 'MALFORMED_FUNCTION_CALL'},
            ],
          }),
          200,
        ),
      ),
      provider: LiveProvider.gemini,
    );
    await expectLater(
      registration.generate(ModelRequest(messages: [])),
      throwsA(
        isA<RecoverableReplyFailure>().having(
          (e) => e.code,
          'code',
          'model_protocol',
        ),
      ),
    );
  });
  group('ChatGPT plan response.incomplete', () {
    LiveModelRegistration plan(
      Map<String, Object?> response,
    ) => LiveModelRegistration(
      ai: ai,
      provider: LiveProvider.chatgpt,
      credential: ProviderCredential.chatGpt(
        'registration',
        () async => 'PLAN-ACCESS',
      ),
      journal: journal,
      modelName: 'gpt-6.1-terra',
      client: MockClient(
        (r) async => http.Response(
          'data: ${jsonEncode({'type': 'response.incomplete', 'response': response})}\n\n',
          200,
          headers: {'content-type': 'text/event-stream'},
        ),
      ),
    );

    test('cut off by the output limit is a truncated reply', () async {
      final response = await plan(
        openai([
          {...message('{"answer":"Jon'), 'status': 'incomplete'},
        ], status: 'incomplete'),
      ).generate(ModelRequest(messages: []));
      expect(response.finishReason, FinishReason.length);
      expect(response.message!.text, '{"answer":"Jon');
    });

    test('incomplete for another reason can be asked again', () async {
      await expectLater(
        plan({
          ...openai([message('partial')], status: 'incomplete'),
          'incomplete_details': {'reason': 'content_filter'},
        }).generate(ModelRequest(messages: [])),
        throwsA(isA<RecoverableReplyFailure>()),
      );
    });

    test('a usage limit stays a usage limit', () async {
      await expectLater(
        plan({
          'status': 'incomplete',
          'error': {'code': 'usage_limit_reached'},
        }).generate(ModelRequest(messages: [])),
        throwsA(
          isA<AgentFailure>()
              .having((e) => e.code, 'code', 'chatgpt_limit')
              .having((e) => e, 'type', isNot(isA<RecoverableReplyFailure>())),
        ),
      );
    });
  });
  for (final padding in [100, 81000]) {
    test('ChatGPT budgets tool arguments with $padding spaces as sent', () async {
      final item = {
        ...call('agp_search', {'query': 'prices'}, 'call_one'),
        'arguments': '{${' ' * padding}"query":"prices"}',
      };
      final inputs = <Object?>[];
      final client = MockClient((request) async {
        inputs.add(jsonDecode(request.body)['input']);
        final output = inputs.length == 1 ? [item] : [message(finalText)];
        return http.Response(
          'data: ${jsonEncode({'type': 'response.completed', 'response': openai(output)})}\n\n',
          200,
          headers: {'content-type': 'text/event-stream'},
        );
      });
      addTearDown(client.close);
      final plan = LiveModelRegistration(
        ai: ai,
        provider: LiveProvider.chatgpt,
        credential: ProviderCredential.chatGpt(
          'registration',
          () async => 'PLAN-ACCESS',
        ),
        journal: journal,
        modelName: 'gpt-6.1-terra',
        client: client,
      );
      final first = await plan.generate(ModelRequest(messages: []));
      final continuation = first.message!;
      expect(continuation.content.single.toolRequest!.input, {
        'query': 'prices',
      });
      final followUp = plan.generate(
        ModelRequest(
          messages: [
            continuation,
            Message(
              role: Role.tool,
              content: [
                ToolResponsePart(
                  toolResponse: ToolResponse(
                    name: 'agp_search',
                    ref: 'call_one',
                    output: const {'fee': 2},
                  ),
                ),
              ],
            ),
          ],
        ),
      );
      final encodedBudget = jsonEncode(messageForContextBudget(continuation));
      expect(encodedBudget, jsonEncode([item]));
      if (padding > 80000) {
        expect(encodedBudget.length, greaterThan(80000));
        await expectLater(
          followUp,
          throwsA(
            isA<AgentFailure>().having(
              (e) => e.code,
              'code',
              'provider_input_budget',
            ),
          ),
        );
        expect(inputs, hasLength(1));
      } else {
        await followUp;
        final resent = (inputs.last as List).take(1).toList();
        expect(resent, [item]);
        expect(encodedBudget, jsonEncode(resent));
      }
    });
  }
  test(
    'unverified transport failure retains reservation without retry',
    () async {
      var sends = 0;
      final client = MockClient((_) async {
        sends++;
        throw http.ClientException('connection closed before response');
      });
      addTearDown(client.close);
      final registration = register(client);
      await expectLater(
        registration.generate(ModelRequest(messages: [])),
        throwsA(
          isA<AgentFailure>().having(
            (e) => e.code,
            'code',
            'provider_protocol_or_transport',
          ),
        ),
      );
      expect(sends, 1);
      final rows = (await File(
        '${dir.path}/journal',
      ).readAsLines()).map(jsonDecode).toList();
      expect(rows.map((row) => row['event']), ['admission', 'outcome']);
      expect(rows.last['charge'], 'reserved_unknown');
      expect(rows.last['usage'], isNull);
      expect(rows.last['transport'], {
        'client': 'injected',
        'phase': 'awaiting_client_response',
        'send_started_us': isA<int>(),
        'elapsed_us': isA<int>(),
        'error_kind': 'http_client',
      });
    },
  );
  test(
    'timeout aborts injected cooperative request and retains charge',
    () async {
      final client = _AbortingClient();
      final registration = register(
        client,
        limits: const ProviderLimits(timeout: Duration(milliseconds: 10)),
      );
      await expectLater(
        registration.generate(ModelRequest(messages: [])),
        throwsA(
          isA<AgentFailure>().having((e) => e.code, 'code', 'provider_timeout'),
        ),
      );
      await client.aborted.future;
      expect(registration.reservedDollars, greaterThan(0));
    },
  );
  for (final stopped in [true, false]) {
    test(
      'local inference retains known zero cost after ${stopped ? 'Stop' : 'timeout'}',
      () async {
        final client = _AbortingClient(sendBody: true);
        final cancel = CancellationController();
        ProviderUsage? recorded;
        final registration = LiveModelRegistration(
          ai: ai,
          provider: LiveProvider.local,
          credential: ProviderCredential(LiveProvider.local, ''),
          journal: journal,
          modelName: 'llama3.2',
          client: client,
          limits: ProviderLimits(
            timeout: Duration(milliseconds: stopped ? 10000 : 100),
          ),
          beginUsage: (_, _, _, {audioUsdPerMinute}) =>
              (_, usage, {audioSeconds}) => recorded = usage,
        );
        final result = expectLater(
          registration.generate(
            ModelRequest(messages: []),
            cancel: cancel.token,
          ),
          throwsA(
            isA<AgentFailure>().having(
              (error) => error.code,
              'code',
              stopped ? 'cancelled' : 'provider_timeout',
            ),
          ),
        );
        await client.bodySent.future;
        if (stopped) cancel.cancel();
        await result;
        expect(recorded, isNotNull);
        expect(recorded!.unconfirmedCharge, isFalse);
        expect(recorded!.reconciliation, isNull);
      },
    );
  }

  test(
    'truncated body retains unknown usage even with complete JSON',
    () async {
      final bytes = utf8.encode(
        jsonEncode(openai([message('private output')])),
      );
      final client = MockClient.streaming((request, body) async {
        await body.drain<void>();
        return http.StreamedResponse(() async* {
          yield bytes;
          throw http.ClientException(
            'private response framing error',
            request.url,
          );
        }(), 200);
      });
      addTearDown(client.close);
      final registration = register(client);
      await expectLater(
        registration.generate(ModelRequest(messages: [])),
        throwsA(
          isA<AgentFailure>().having(
            (e) => e.code,
            'code',
            'provider_protocol_or_transport',
          ),
        ),
      );
      expect(registration.attemptedRequests, 1);
      final log = File('${dir.path}/journal').readAsStringSync();
      expect(log, isNot(contains('private')));
      expect(log, isNot(contains('api.openai.com')));
      final rows = log.trim().split('\n').map(jsonDecode).toList();
      expect(rows.map((row) => row['event']), ['admission', 'outcome']);
      expect(rows.last['charge'], 'reserved_unknown');
      expect(rows.last['transport'], {
        'client': 'injected',
        'phase': 'reading_response_body',
        'send_started_us': isA<int>(),
        'headers_available_us': isA<int>(),
        'http_status': 200,
        'first_body_bytes_us': isA<int>(),
        'body_bytes_received': bytes.length,
        'elapsed_us': isA<int>(),
        'error_kind': 'http_client',
      });
    },
  );
  test(
    'a shared deadline crossed at the dispatch fence prevents admission',
    () async {
      var reachedFence = false;
      var dispatched = false;
      final client = MockClient((_) async {
        dispatched = true;
        return http.Response('unexpected', 500);
      });
      addTearDown(client.close);
      final registration = LiveModelRegistration(
        ai: ai,
        provider: LiveProvider.openai,
        credential: ProviderCredential(LiveProvider.openai, 'TEST-SECRET'),
        journal: journal,
        modelName: 'offline',
        client: client,
        deadline: DateTime.now().add(const Duration(milliseconds: 100)),
        beforeDispatch: () async {
          reachedFence = true;
          await Future<void>.delayed(const Duration(milliseconds: 150));
        },
      );
      await expectLater(
        registration.generate(ModelRequest(messages: [])),
        throwsA(isA<AgentFailure>().having((e) => e.code, 'code', 'deadline')),
      );
      expect(reachedFence, isTrue);
      expect(dispatched, isFalse);
      expect(registration.attemptedRequests, 0);
      expect(File('${dir.path}/journal').lengthSync(), 0);
    },
  );

  test('cancellation prevents subsequent requests', () async {
    final controller = CancellationController();
    final client = _AbortingClient();
    final registration = register(client);
    final pending = registration.generate(
      ModelRequest(messages: []),
      cancel: controller.token,
    );
    controller.cancel();
    await expectLater(
      pending,
      throwsA(isA<AgentFailure>().having((e) => e.code, 'code', 'cancelled')),
    );
    await client.aborted.future;
    await expectLater(
      registration.generate(
        ModelRequest(messages: []),
        cancel: controller.token,
      ),
      throwsA(isA<AgentFailure>()),
    );
    expect(registration.attemptedRequests, 1);
  });
  test(
    'exclusive journal and mismatched provider, invalid model and endpoint rejected',
    () {
      expect(
        () => RequestJournal.create('${dir.path}/journal'),
        throwsA(isA<FileSystemException>()),
      );
      for (final model in ['../model', 'model?key=secret', '']) {
        expect(
          () => LiveModelRegistration(
            ai: ai,
            provider: LiveProvider.openai,
            credential: ProviderCredential(LiveProvider.openai, 'TEST-SECRET'),
            journal: journal,
            modelName: model,
          ),
          throwsA(isA<AgentFailure>()),
        );
      }
      expect(
        () => LiveModelRegistration(
          ai: ai,
          provider: LiveProvider.openai,
          credential: ProviderCredential(LiveProvider.gemini, 'TEST-SECRET'),
          modelName: 'offline-test',
          journal: journal,
        ),
        throwsA(isA<AgentFailure>()),
      );
      expect(
        () => LiveModelRegistration(
          ai: ai,
          provider: LiveProvider.openai,
          credential: ProviderCredential(LiveProvider.openai, 'TEST-SECRET'),
          modelName: 'offline-test',
          journal: journal,
          endpoint: Uri.parse('https://example.org'),
        ),
        throwsA(isA<AgentFailure>()),
      );
    },
  );

  test(
    'input estimate ceiling rejects before admission; config cannot bypass caps',
    () async {
      var calls = 0;
      final registration = register(
        MockClient((r) async {
          calls++;
          return http.Response('{}', 200);
        }),
        limits: const ProviderLimits(maxInputTokens: 1),
      );
      await expectLater(
        registration.generate(ModelRequest(messages: [])),
        throwsA(
          isA<AgentFailure>().having(
            (e) => e.code,
            'code',
            'provider_input_budget',
          ),
        ),
      );
      await expectLater(
        registration.generate(
          ModelRequest(messages: [], config: {'maxOutputTokens': 999999}),
        ),
        throwsA(
          isA<AgentFailure>().having(
            (e) => e.code,
            'code',
            'provider_unsupported_request',
          ),
        ),
      );
      expect(calls, 0);
      expect(registration.attemptedRequests, 0);
      expect(File('${dir.path}/journal').readAsStringSync(), isEmpty);
    },
  );

  for (final kind in ['status', 'part', 'model']) {
    test(
      'OpenAI unsupported $kind fails closed and journals observed usage',
      () async {
        final data = openai([message('private')]);
        if (kind == 'status') data['status'] = 'failed';
        if (kind == 'part') {
          data['output'] = [
            {'type': 'computer_call'},
          ];
        }
        if (kind == 'model') data['model'] = 'gpt-other';
        final registration = register(
          MockClient((r) async => http.Response(jsonEncode(data), 200)),
        );
        await expectLater(
          registration.generate(ModelRequest(messages: [])),
          throwsA(isA<AgentFailure>()),
        );
        final log = File('${dir.path}/journal').readAsStringSync();
        expect(log, contains('usage_observed'));
        expect(log, contains('thoughtsTokens'));
        expect(log, isNot(contains('private')));
        expect(log, contains('reserved_unknown'));
      },
    );
  }

  for (final blocked in [false, true]) {
    test(
      'Gemini prompt feedback rejects only blocking reason: $blocked',
      () async {
        final registration = register(
          MockClient(
            (_) async => http.Response(
              jsonEncode({
                'promptFeedback': {
                  'safetyRatings': [
                    {
                      'category': 'HARM_CATEGORY_HARASSMENT',
                      'probability': 'NEGLIGIBLE',
                      'blocked': false,
                    },
                  ],
                  if (blocked) 'blockReason': 'SAFETY',
                },
                'candidates': [
                  {
                    'finishReason': 'STOP',
                    'content': {
                      'role': 'model',
                      'parts': [
                        {'text': 'hello'},
                      ],
                    },
                  },
                ],
              }),
              200,
            ),
          ),
          provider: LiveProvider.gemini,
        );
        final pending = registration.generate(ModelRequest(messages: []));
        if (blocked) {
          await expectLater(pending, throwsA(isA<AgentFailure>()));
        } else {
          expect((await pending).message!.text, 'hello');
        }
      },
    );
  }

  for (final reason in ['MAX_TOKENS', 'SAFETY']) {
    test('Gemini $reason cannot become a normal stop', () async {
      final registration = register(
        MockClient(
          (r) async => http.Response(
            jsonEncode({
              'candidates': [
                {
                  'finishReason': reason,
                  'content': {
                    'role': 'model',
                    'parts': [
                      {'text': 'partial'},
                    ],
                  },
                },
              ],
            }),
            200,
          ),
        ),
        provider: LiveProvider.gemini,
      );
      final pending = registration.generate(ModelRequest(messages: []));
      if (reason == 'MAX_TOKENS') {
        expect((await pending).finishReason, FinishReason.length);
      } else {
        await expectLater(pending, throwsA(isA<AgentFailure>()));
      }
    });
  }

  test(
    'cross-provider opaque metadata is rejected without admission',
    () async {
      final registration = register(
        MockClient((r) async => throw StateError('must not send')),
      );
      await expectLater(
        registration.generate(
          ModelRequest(
            messages: [
              Message(
                role: Role.model,
                content: [TextPart(text: 'text')],
                metadata: {
                  'agp_gemini_continuation': {
                    'model': 'gemini-3.8-flash',
                    'items': <Object?>[],
                  },
                },
              ),
            ],
          ),
        ),
        throwsA(
          isA<AgentFailure>().having(
            (e) => e.code,
            'code',
            'provider_context_mismatch',
          ),
        ),
      );
      expect(registration.attemptedRequests, 0);
    },
  );

  for (final provider in [LiveProvider.openai, LiveProvider.gemini]) {
    test(
      'offline assistant loop over ${provider.name}: read, cite, release',
      () async {
        var turn = 0;
        String? handle;
        final registration = register(
          MockClient((r) async {
            final body = jsonDecode(r.body) as Map;
            final results = provider == LiveProvider.openai
                ? (body['input'] as List)
                      .where((v) => v['type'] == 'function_call_output')
                      .map((v) => jsonDecode(v['output'] as String))
                      .toList()
                : (body['contents'] as List)
                      .expand((c) => c['parts'] as List)
                      .where((p) => p['functionResponse'] != null)
                      .map((p) => p['functionResponse']['response']['output'])
                      .toList();
            final output = <Object?>[reasoning];
            if (results.isEmpty) {
              output.add(
                call('agp_read_source', {
                  'source_id': 'source-1',
                }, 'call-${turn++}'),
              );
            } else {
              handle = (results.last as Map)['cite'] as String;
              output.add(
                message(
                  jsonEncode({
                    'answer': 'The launch is Friday.',
                    'status': 'answered',
                    'citations': [handle],
                  }),
                ),
              );
            }
            if (provider == LiveProvider.gemini) {
              final parts = output
                  .where((v) => (v as Map)['type'] != 'reasoning')
                  .map((v) {
                    final item = v as Map;
                    return item['type'] == 'function_call'
                        ? {
                            'functionCall': {
                              'name': item['name'],
                              'id': item['call_id'],
                              'args': jsonDecode(item['arguments'] as String),
                            },
                            'thoughtSignature': 'opaque-signature',
                          }
                        : {'text': item['content'][0]['text']};
                  })
                  .toList();
              return http.Response(
                jsonEncode({
                  'candidates': [
                    {
                      'finishReason': 'STOP',
                      'content': {'role': 'model', 'parts': parts},
                    },
                  ],
                }),
                200,
              );
            }
            return http.Response(jsonEncode(openai(output)), 200);
          }),
          provider: provider,
        );
        final result = await executeScenario(ai, registration);
        expect(result['passed'], true, reason: jsonEncode(result));
        expect(handle, 'S1');
        expect(registration.attemptedRequests, 2);
      },
    );
  }
}

class _AbortingClient extends http.BaseClient {
  _AbortingClient({this.sendBody = false});

  final bool sendBody;
  final bodySent = Completer<void>();
  final aborted = Completer<void>();
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (sendBody) {
      expect(await request.finalize().toBytes(), isNotEmpty);
      bodySent.complete();
    }
    await (request as http.Abortable).abortTrigger;
    aborted.complete();
    throw http.RequestAbortedException();
  }
}
