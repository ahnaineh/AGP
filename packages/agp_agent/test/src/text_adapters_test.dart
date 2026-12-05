import 'dart:convert';
import 'dart:io';

import 'package:agp_agent/agp_agent.dart';
import 'package:genkit/genkit.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

void main() {
  /// One reply from [provider] whose body is [wire].
  Future<ModelResponse> reply(LiveProvider provider, Object wire) async {
    final anthropic = provider == LiveProvider.anthropic;
    final directory = Directory.systemTemp.createTempSync('agp-text-args-');
    final journal = RequestJournal.create('${directory.path}/journal');
    final ai = Genkit(isDevEnv: false, promptDir: null);
    final client = MockClient(
      (_) async => http.Response(jsonEncode(wire), 200),
    );
    addTearDown(() async {
      client.close();
      journal.close();
      await ai.shutdown();
      directory.deleteSync(recursive: true);
    });
    final registration = LiveModelRegistration(
      ai: ai,
      provider: provider,
      credential: ProviderCredential(provider, anthropic ? 'SYNTHETIC' : ''),
      journal: journal,
      modelName: anthropic ? 'claude-fixture' : 'local:fixture',
      client: client,
    );
    return registration.generate(
      ModelRequest(
        messages: [
          Message(
            role: Role.user,
            content: [TextPart(text: 'Find Pear.')],
          ),
        ],
      ),
    );
  }

  // Malformed JSON, and JSON that is not an object, both reach the tool loop
  // as the original string, which answers invalid_arguments.
  for (final arguments in ['{"name": ', '[]', '42', 'null']) {
    test('Chat Completions keeps tool arguments $arguments as text', () async {
      final response = await reply(LiveProvider.local, {
        'model': 'local:fixture',
        'choices': [
          {
            'finish_reason': 'tool_calls',
            'message': {
              'role': 'assistant',
              'content': null,
              'tool_calls': [
                {
                  'type': 'function',
                  'id': 'call-1',
                  'function': {'name': 'lookup', 'arguments': arguments},
                },
              ],
            },
          },
        ],
      });
      expect(response.message!.toolRequests.single.input, arguments);
    });
  }

  // Anthropic's tool_use.input is a native object, replayed as one. A string
  // there is not a model mistake the tool loop can answer.
  for (final input in ['{"name": "Pear"}', '[]']) {
    test('Anthropic tool_use.input $input must be an object', () async {
      final pending = reply(LiveProvider.anthropic, {
        'type': 'message',
        'role': 'assistant',
        'model': 'claude-fixture',
        'stop_reason': 'tool_use',
        'content': [
          {
            'type': 'tool_use',
            'id': 'call-1',
            'name': 'lookup',
            'input': input,
          },
        ],
      });
      await expectLater(
        pending,
        throwsA(
          isA<AgentFailure>().having(
            (e) => e.code,
            'code',
            'provider_unsupported_part',
          ),
        ),
      );
    });
  }

  for (final provider in [LiveProvider.anthropic, LiveProvider.local]) {
    test(
      '${provider.name} sends tool results back to its own endpoint',
      () async {
        final anthropic = provider == LiveProvider.anthropic;
        final directory = Directory.systemTemp.createTempSync(
          'agp-text-fixture-',
        );
        final journal = RequestJournal.create('${directory.path}/journal');
        final ai = Genkit(isDevEnv: false, promptDir: null);
        addTearDown(() async {
          journal.close();
          await ai.shutdown();
          directory.deleteSync(recursive: true);
        });
        final model = anthropic ? 'claude-fixture' : 'local:fixture';
        final call = {
          'id': 'call-1',
          'name': 'lookup',
          'input': {'name': 'Pear'},
        };
        var requests = 0;
        final client = MockClient((request) async {
          expect(
            request.url.toString(),
            anthropic
                ? 'https://api.anthropic.com/v1/messages'
                : 'http://127.0.0.1:11434/v1/chat/completions',
          );
          expect(request.headers['authorization'], isNull);
          expect(
            request.headers['x-api-key'],
            anthropic ? 'SYNTHETIC' : isNull,
          );
          expect(
            request.headers['anthropic-version'],
            anthropic ? '2023-06-01' : isNull,
          );
          final body = jsonDecode(request.body) as Map;
          expect(body['model'], model);
          expect(body['provider'], isNull);
          final first = ++requests == 1;
          if (!first) {
            final messages = body['messages'] as List;
            final tool = messages.last as Map;
            if (anthropic) {
              expect(
                messages[messages.length - 2]['content'][0]['id'],
                'call-1',
              );
              expect(tool['role'], 'user');
              expect(tool['content'], [
                {
                  'type': 'tool_result',
                  'tool_use_id': 'call-1',
                  'content': '{"found":true}',
                },
              ]);
            } else {
              expect(
                messages[messages.length - 2]['tool_calls'][0]['id'],
                'call-1',
              );
              expect(tool, {
                'role': 'tool',
                'tool_call_id': 'call-1',
                'content': '{"found":true}',
              });
            }
          }
          final wire = anthropic
              ? {
                  'type': 'message',
                  'role': 'assistant',
                  'model': model,
                  'stop_reason': first ? 'tool_use' : 'end_turn',
                  'content': first
                      ? [
                          {'type': 'tool_use', ...call},
                        ]
                      : [
                          {'type': 'text', 'text': 'Found.'},
                        ],
                }
              : {
                  'model': model,
                  'choices': [
                    {
                      'finish_reason': first ? 'tool_calls' : 'stop',
                      'message': {
                        'role': 'assistant',
                        'content': first ? null : 'Found.',
                        if (first)
                          'tool_calls': [
                            {
                              'type': 'function',
                              'id': call['id'],
                              'function': {
                                'name': call['name'],
                                'arguments': jsonEncode(call['input']),
                              },
                            },
                          ],
                      },
                    },
                  ],
                };
          return http.Response(jsonEncode(wire), 200);
        });
        addTearDown(client.close);
        final registration = LiveModelRegistration(
          ai: ai,
          provider: provider,
          credential: ProviderCredential(
            provider,
            anthropic ? 'SYNTHETIC' : '',
          ),
          journal: journal,
          modelName: model,
          client: client,
        );
        expect(
          registration.capabilities.locality,
          anthropic ? ModelLocality.remote : ModelLocality.sameMachine,
        );
        final user = Message(
          role: Role.user,
          content: [TextPart(text: 'Find Pear.')],
        );
        final tools = [
          ToolDefinition(
            name: 'lookup',
            description: 'Read fixtures',
            inputSchema: {'type': 'object'},
          ),
        ];
        final first = await registration.generate(
          ModelRequest(messages: [user], tools: tools),
        );
        expect(first.message!.toolRequests.single.ref, 'call-1');
        final second = await registration.generate(
          ModelRequest(
            tools: tools,
            messages: [
              user,
              first.message!,
              Message(
                role: Role.tool,
                content: [
                  ToolResponsePart(
                    toolResponse: ToolResponse(
                      name: 'lookup',
                      ref: 'call-1',
                      output: {'found': true},
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
        expect(second.message!.text, 'Found.');
        expect(requests, 2);
      },
    );
  }
}
