import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp_agent/agp_agent.dart';
import 'package:genkit/genkit.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

/// A small OpenAI-compatible server on 127.0.0.1, like LM Studio or
/// llama.cpp. Each test sets how it answers chat completions.
class FakeCompatibleServer {
  FakeCompatibleServer._(this._server) {
    _server.listen(_handle);
  }

  static Future<FakeCompatibleServer> start() async =>
      FakeCompatibleServer._(await HttpServer.bind('127.0.0.1', 0));

  final HttpServer _server;
  final requests =
      <({String path, String? auth, Map<String, dynamic>? body})>[];
  List<String> models = ['qwen3-8b', 'llama-3.2-3b'];

  /// Answers one chat completion request.
  FutureOr<void> Function(HttpResponse, Map<String, dynamic>) onChat =
      (response, _) => response.statusCode = 500;

  String get base => 'http://127.0.0.1:${_server.port}/v1';

  Future<void> _handle(HttpRequest request) async {
    final text = await utf8.decodeStream(request);
    final body = text.isEmpty ? null : jsonDecode(text) as Map<String, dynamic>;
    requests.add((
      path: request.uri.path,
      auth: request.headers.value('authorization'),
      body: body,
    ));
    final response = request.response;
    switch (request.uri.path) {
      case '/v1/models':
        response.headers.contentType = ContentType.json;
        response.write(
          jsonEncode({
            'object': 'list',
            'data': [
              for (final id in models) {'id': id, 'object': 'model'},
            ],
          }),
        );
      case '/v1/chat/completions':
        await onChat(response, body!);
      default:
        response.statusCode = 404;
    }
    await response.close();
  }

  Future<void> close() => _server.close(force: true);
}

/// Writes server-sent events, one chunk each, like a streaming server.
void stream(HttpResponse response, List<Object> chunks) {
  response.headers.contentType = ContentType('text', 'event-stream');
  for (final chunk in chunks) {
    response.write('data: ${jsonEncode(chunk)}\n\n');
  }
  response.write('data: [DONE]\n\n');
}

Map<String, Object?> delta(Map<String, Object?> delta, {String? finish}) => {
  'id': 'chatcmpl-1',
  'object': 'chat.completion.chunk',
  'model': 'qwen3-8b',
  'choices': [
    {'index': 0, 'delta': delta, 'finish_reason': finish},
  ],
};

void main() {
  group('server address', () {
    test('allows plain http only on this computer or a private network', () {
      for (final url in [
        'http://127.0.0.1:1234/v1',
        'http://localhost:8080/v1',
        'http://[::1]:8000/v1',
        'http://192.168.1.20:1234/v1',
        'http://10.0.0.5/v1',
        'http://172.20.1.1:8000/v1',
        'https://models.example.com/v1',
        'https://203.0.113.9/v1',
      ]) {
        expect(parseCompatibleServerUrl(url).toString(), url, reason: url);
      }
      for (final url in [
        'http://models.example.com/v1',
        'http://203.0.113.9:8000/v1',
        'http://172.32.0.1/v1',
        // A name might resolve anywhere, so it never counts as private.
        'http://my-gpu-box/v1',
      ]) {
        expect(
          () => parseCompatibleServerUrl(url),
          throwsA(
            isA<AgentFailure>().having(
              (e) => e.code,
              'code',
              'compatible_url_https_required',
            ),
          ),
          reason: url,
        );
      }
      for (final url in [
        '',
        'ftp://127.0.0.1/v1',
        'http://user:pass@127.0.0.1/v1',
        'http://127.0.0.1/v1?x=1',
      ]) {
        expect(
          () => parseCompatibleServerUrl(url),
          throwsA(isA<AgentFailure>()),
          reason: url,
        );
      }
    });

    test('consent proofs are bound to the server address', () {
      final local = ProviderCredential.compatible(
        'http://127.0.0.1:1234/v1',
        '',
      );
      final same = ProviderCredential.compatible(
        'http://127.0.0.1:1234/v1/',
        '',
      );
      final other = ProviderCredential.compatible(
        'http://192.168.1.20:1234/v1',
        '',
      );
      expect(
        local.backgroundSynthesisProof('nonce'),
        same.backgroundSynthesisProof('nonce'),
      );
      expect(
        local.backgroundSynthesisProof('nonce'),
        isNot(other.backgroundSynthesisProof('nonce')),
      );
      expect(
        ProviderCredential.compatible(
          'https://a.example.com/v1',
          'key',
        ).backgroundSynthesisProof('nonce'),
        isNot(
          ProviderCredential.compatible(
            'https://b.example.com/v1',
            'key',
          ).backgroundSynthesisProof('nonce'),
        ),
      );
    });

    test('keeps the API base of a pasted endpoint', () {
      expect(
        parseCompatibleServerUrl(
          ' http://127.0.0.1:1234/v1/chat/completions/ ',
        ).toString(),
        'http://127.0.0.1:1234/v1',
      );
      expect(
        parseCompatibleServerUrl('127.0.0.1:8080/v1').toString(),
        'http://127.0.0.1:8080/v1',
      );
    });

    test('a credential rejects plain http to the internet', () {
      expect(
        () => ProviderCredential.compatible('http://203.0.113.9/v1', ''),
        throwsA(isA<AgentFailure>()),
      );
      expect(
        () => ProviderCredential(LiveProvider.openaiCompatible, 'key'),
        throwsA(isA<AgentFailure>()),
      );
    });
  });

  group('fake server', () {
    late FakeCompatibleServer server;
    late Directory dir;
    late RequestJournal journal;
    late Genkit ai;

    setUp(() async {
      server = await FakeCompatibleServer.start();
      dir = Directory.systemTemp.createTempSync('agp-compatible-');
      journal = RequestJournal.create('${dir.path}/journal');
      ai = Genkit(isDevEnv: false, promptDir: null);
    });
    tearDown(() async {
      journal.close();
      await ai.shutdown();
      await server.close();
      dir.deleteSync(recursive: true);
    });

    LiveModelRegistration register(
      ProviderCredential credential,
      List<ProviderUsage> usage,
    ) => LiveModelRegistration(
      ai: ai,
      provider: LiveProvider.openaiCompatible,
      credential: credential,
      journal: journal,
      modelName: 'qwen3-8b',
      beginUsage: (_, _, _, {audioUsdPerMinute}) =>
          (_, value, {audioSeconds}) => usage.add(value),
    );

    ModelRequest ask(String text, {List<ToolDefinition>? tools}) =>
        ModelRequest(
          messages: [
            Message(
              role: Role.user,
              content: [TextPart(text: text)],
            ),
          ],
          tools: tools,
        );

    test('lists models and sends a key only when one is saved', () async {
      expect(
        await listCompatibleModels(
          ProviderCredential.compatible(server.base, ''),
        ),
        ['llama-3.2-3b', 'qwen3-8b'],
      );
      expect(server.requests.single.auth, isNull);
      await listCompatibleModels(
        ProviderCredential.compatible(server.base, 'lm-studio-key'),
      );
      expect(server.requests.last.auth, 'Bearer lm-studio-key');
    });

    test('streams an answer and costs nothing on this computer', () async {
      server.onChat = (response, body) => stream(response, [
        delta({'role': 'assistant', 'content': ''}),
        delta({'content': '<think>plan</think>Hello'}),
        delta({'content': ' there.'}, finish: 'stop'),
        {
          'id': 'chatcmpl-1',
          'choices': <Object>[],
          'usage': {
            'prompt_tokens': 12,
            'completion_tokens': 4,
            'total_tokens': 16,
          },
        },
      ]);
      final usage = <ProviderUsage>[];
      final registration = register(
        ProviderCredential.compatible(server.base, ''),
        usage,
      );
      expect(registration.capabilities.locality, ModelLocality.sameMachine);
      final response = await registration.generate(ask('Hi'));
      expect(response.text, 'Hello there.');
      final sent = server.requests.single.body!;
      expect(sent['model'], 'qwen3-8b');
      expect(sent['stream'], isTrue);
      expect(usage.single.inputTokens, 12);
      expect(usage.single.outputTokens, 4);
      expect(usage.single.cost, 0);
    });

    test('joins streamed tool calls split across chunks', () async {
      server.onChat = (response, body) => stream(response, [
        delta({
          'role': 'assistant',
          'tool_calls': [
            {
              'index': 0,
              'id': 'call_a',
              'type': 'function',
              'function': {'name': 'search', 'arguments': '{"que'},
            },
          ],
        }),
        delta({
          'tool_calls': [
            {
              'index': 0,
              'function': {'arguments': 'ry":"budget"}'},
            },
          ],
        }),
        delta({}, finish: 'tool_calls'),
      ]);
      final usage = <ProviderUsage>[];
      final response =
          await register(
            ProviderCredential.compatible(server.base, ''),
            usage,
          ).generate(
            ask(
              'Find the budget',
              tools: [
                ToolDefinition(name: 'search', description: 'Search passages'),
              ],
            ),
          );
      final call = response.message!.toolRequests.single;
      expect(call.name, 'search');
      expect(call.input, {'query': 'budget'});
      expect(server.requests.single.body!['tools'], hasLength(1));
      // The server sent no usage: tokens stay unknown, the cost is still 0.
      expect(usage.single.inputTokens, isNull);
      expect(usage.single.cost, 0);
    });

    // Malformed or wrong-shaped arguments go to the tool loop as the original
    // string, which answers invalid_arguments. The replay keeps that string.
    for (final arguments in ['{"query": "bud', '[]', '42', 'null']) {
      test('keeps tool arguments $arguments as the original text', () async {
        server.onChat = (response, body) {
          response.headers.contentType = ContentType.json;
          response.write(
            jsonEncode({
              'choices': [
                {
                  'finish_reason': 'tool_calls',
                  'message': {
                    'role': 'assistant',
                    'tool_calls': [
                      {
                        'id': 'call_a',
                        'type': 'function',
                        'function': {'name': 'search', 'arguments': arguments},
                      },
                    ],
                  },
                },
              ],
            }),
          );
        };
        final response = await register(
          ProviderCredential.compatible(server.base, ''),
          [],
        ).generate(ask('Find the budget'));
        final call = response.message!.toolRequests.single;
        expect(call.name, 'search');
        expect(call.input, arguments);
        expect(
          jsonEncode(response.message!.metadata),
          contains('"arguments":${jsonEncode(arguments)}'),
        );
      });
    }

    test('a server that ignores streaming still answers', () async {
      server.onChat = (response, body) {
        response.headers.contentType = ContentType.json;
        response.write(
          jsonEncode({
            'choices': [
              {
                'message': {'content': 'Plain JSON'},
                'finish_reason': 'stop',
              },
            ],
          }),
        );
      };
      final response = await register(
        ProviderCredential.compatible(server.base, ''),
        [],
      ).generate(ask('Hi'));
      expect(response.text, 'Plain JSON');
    });

    ModelRequest askJson() => ModelRequest(
      output: OutputConfig(
        constrained: true,
        format: 'json',
        schema: {
          'type': 'object',
          'properties': {
            'items': {'type': 'array'},
          },
          'required': ['items'],
        },
      ),
      messages: [
        Message(
          role: Role.user,
          content: [TextPart(text: 'Any changes?')],
        ),
      ],
    );

    test('sends a JSON schema to a server that supports one', () async {
      server.onChat = (response, body) => stream(response, [
        delta({'content': '{"items":[]}'}, finish: 'stop'),
      ]);
      final registration = register(
        ProviderCredential.compatible(server.base, ''),
        [],
      );
      expect(registration.capabilities.constrainedJson, isTrue);
      final response = await registration.generate(askJson());
      expect(jsonDecode(response.text), {'items': <Object?>[]});
      final format = server.requests.single.body!['response_format'] as Map;
      expect(format['type'], 'json_schema');
    });

    test('falls back to plain JSON when a server rejects the schema', () async {
      server.onChat = (response, body) {
        if (body.containsKey('response_format')) {
          response.statusCode = 500;
          response.headers.contentType = ContentType.json;
          response.write(
            jsonEncode({
              'error': {
                'message': 'response_format json_schema is not supported',
              },
            }),
          );
          return;
        }
        stream(response, [
          delta({'content': '{"items":[]}'}, finish: 'stop'),
        ]);
      };
      final usage = <ProviderUsage>[];
      final response = await register(
        ProviderCredential.compatible(server.base, ''),
        usage,
      ).generate(askJson());
      expect(jsonDecode(response.text), {'items': <Object?>[]});
      expect(server.requests, hasLength(2));
      final retry = server.requests.last.body!;
      expect(retry.containsKey('response_format'), isFalse);
      expect(
        (retry['messages'] as List).first['content'],
        startsWith('Return only JSON matching this schema.'),
      );
      // Both attempts are free on this computer.
      expect(usage.map((u) => u.cost), [0, 0]);
    });

    test('a stream cut off before it finishes is an error', () async {
      server.onChat = (response, body) {
        response.headers.contentType = ContentType('text', 'event-stream');
        response.write('data: ${jsonEncode(delta({'content': 'Hal'}))}\n\n');
      };
      await expectLater(
        register(
          ProviderCredential.compatible(server.base, ''),
          [],
        ).generate(ask('Hi')),
        throwsA(isA<AgentFailure>()),
      );
    });

    group('tool check', () {
      test('a model that calls the test tool can run Chat', () async {
        server.onChat = (response, body) {
          expect(body['tools'], hasLength(1));
          response.write(
            jsonEncode({
              'choices': [
                {
                  'finish_reason': 'tool_calls',
                  'message': {
                    'role': 'assistant',
                    'tool_calls': [
                      {
                        'id': 'call_1',
                        'type': 'function',
                        'function': {
                          'name': 'duo_ready',
                          'arguments': '{"ok":true}',
                        },
                      },
                    ],
                  },
                },
              ],
            }),
          );
        };
        expect(
          await checkCompatibleToolCalling(
            ProviderCredential.compatible(server.base, ''),
            'qwen3-8b',
          ),
          CompatibleToolCheck.supported,
        );
      });

      test('a model without tools answers in text', () async {
        server.onChat = (response, body) => response.write(
          jsonEncode({
            'choices': [
              {
                'finish_reason': 'stop',
                'message': {'role': 'assistant', 'content': 'ok: true'},
              },
            ],
          }),
        );
        expect(
          await checkCompatibleToolCalling(
            ProviderCredential.compatible(server.base, ''),
            'llama-3.2-3b',
          ),
          CompatibleToolCheck.textOnly,
        );
      });

      test('a server that rejects tools counts as text only', () async {
        server.onChat = (response, body) {
          response.statusCode = 400;
          response.write(
            jsonEncode({
              'error': {'message': 'This model does not support tools'},
            }),
          );
        };
        expect(
          await checkCompatibleToolCalling(
            ProviderCredential.compatible(server.base, ''),
            'llama-3.2-3b',
          ),
          CompatibleToolCheck.textOnly,
        );
      });

      test('reports a refused key and a missing model', () async {
        server.onChat = (response, body) => response.statusCode = 401;
        expect(
          await checkCompatibleToolCalling(
            ProviderCredential.compatible(server.base, 'wrong'),
            'qwen3-8b',
          ),
          CompatibleToolCheck.unauthorized,
        );
        server.onChat = (response, body) => response.statusCode = 404;
        expect(
          await checkCompatibleToolCalling(
            ProviderCredential.compatible(server.base, ''),
            'gone',
          ),
          CompatibleToolCheck.modelMissing,
        );
      });

      test('reports a server that is not running', () async {
        final base = server.base;
        await server.close();
        expect(
          await checkCompatibleToolCalling(
            ProviderCredential.compatible(base, ''),
            'qwen3-8b',
          ),
          CompatibleToolCheck.unreachable,
        );
      });
    });
  });

  test('a remote server keeps an unknown price', () async {
    final journalDir = Directory.systemTemp.createTempSync('agp-remote-');
    final journal = RequestJournal.create('${journalDir.path}/journal');
    final ai = Genkit(isDevEnv: false, promptDir: null);
    addTearDown(() async {
      journal.close();
      await ai.shutdown();
      journalDir.deleteSync(recursive: true);
    });
    final seen = <http.BaseRequest>[];
    final usage = <ProviderUsage>[];
    final registration = LiveModelRegistration(
      ai: ai,
      provider: LiveProvider.openaiCompatible,
      credential: ProviderCredential.compatible(
        'https://models.example.com/v1',
        'remote-key',
      ),
      journal: journal,
      modelName: 'org/model',
      client: MockClient((request) async {
        seen.add(request);
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'finish_reason': 'stop',
                'message': {'role': 'assistant', 'content': 'Remote'},
              },
            ],
            'usage': {'prompt_tokens': 5, 'completion_tokens': 2},
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
      beginUsage: (_, _, _, {audioUsdPerMinute}) =>
          (_, value, {audioSeconds}) => usage.add(value),
    );
    expect(registration.capabilities.locality, ModelLocality.remote);
    final response = await registration.generate(
      ModelRequest(
        messages: [
          Message(
            role: Role.user,
            content: [TextPart(text: 'Hi')],
          ),
        ],
      ),
    );
    expect(response.text, 'Remote');
    expect(
      seen.single.url.toString(),
      'https://models.example.com/v1/chat/completions',
    );
    expect(seen.single.headers['authorization'], 'Bearer remote-key');
    expect(usage.single.inputTokens, 5);
    expect(usage.single.totalTokens, isNull);
    expect(usage.single.cost, isNull);
  });
}
