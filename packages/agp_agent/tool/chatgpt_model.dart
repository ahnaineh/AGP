import 'dart:convert';

import 'package:agp_agent/agp_agent.dart'
    show AgentFailure, RecoverableReplyFailure;
import 'package:agp_agent/src/live_provider.dart'
    show chatGptResponsesBody, parseResponsesOutput, readChatGptPlanResponse;
import 'package:genkit/genkit.dart';
import 'package:http/http.dart' as http;

import 'chatgpt_login.dart' show chatGptResource;
import 'openrouter_model.dart';

ChatTransport chatGptTransport(
  Future<String> Function() access, {
  http.Client? client,
  bool Function(Object?)? containsCredential,
  Duration timeout = openRouterAttemptTimeout,
}) => (body) async {
  final c = client ?? http.Client();
  String? token;
  Object? responseUsage;
  String failureBody({bool recoverable = false}) => jsonEncode({
    if (recoverable) 'recoverable_reply': true,
    'usage': ?_responsesUsage(responseUsage),
  });
  bool sensitive(Object? value) =>
      containsCredential?.call(value) == true ||
      (value is String && token != null && value.contains(token));
  try {
    token = await access();
    final chat = jsonDecode(body) as Map<String, dynamic>;
    final payload = chatToResponses(chat);
    final encoded = jsonEncode(payload);
    if (sensitive(body) || sensitive(chat) || sensitive(encoded)) {
      throw OpenRouterFailure(credentialInRequest);
    }
    final request =
        http.Request('POST', Uri.parse('$chatGptResource/responses'))
          ..followRedirects = false
          ..headers.addAll({
            'content-type': 'application/json',
            'authorization': 'Bearer $token',
            'accept': 'text/event-stream',
          })
          ..body = encoded;
    return await (() async {
      final response = await c.send(request);
      if (response.statusCode != 200) {
        await response.stream.listen(null).cancel();
        return (status: response.statusCode, body: '{}');
      }
      final data = await readChatGptPlanResponse(
        response.stream,
        onTerminalUsage: (usage) => responseUsage = usage,
      );
      if (sensitive(data) || sensitive(jsonEncode(data))) {
        return (
          status: 200,
          body: jsonEncode({
            credentialRedacted: true,
            'usage': ?_responsesUsage(data['usage']),
          }),
        );
      }
      final result = jsonEncode(
        responsesToChat(data, payload['model'] as String),
      );
      return (
        status: 200,
        body: sensitive(result) ? '{"credential_redacted":true}' : result,
      );
    })().timeout(timeout);
  } on RecoverableReplyFailure {
    return (status: 200, body: failureBody(recoverable: true));
  } on AgentFailure catch (error) {
    return switch (error.code) {
      'chatgpt_limit' => (status: 429, body: failureBody()),
      'chatgpt_authorization' => (status: 403, body: failureBody()),
      _ => (status: 422, body: failureBody()),
    };
  } on FormatException {
    return (status: 422, body: failureBody());
  } on TypeError {
    return (status: 422, body: failureBody());
  } on http.ClientException {
    return (status: 503, body: '{}');
  } finally {
    if (client == null) c.close();
  }
};

Map<String, dynamic> chatToResponses(Map<String, dynamic> chat) {
  final items = <Map<String, dynamic>>[];
  for (final m in (chat['messages'] as List).cast<Map<String, dynamic>>()) {
    final role = m['role'];
    if (role == 'tool') {
      items.add({
        'type': 'function_call_output',
        'call_id': m['tool_call_id'],
        'output': m['content'],
      });
      continue;
    }
    // Keep the server's encrypted reasoning and message/function boundaries
    // when continuing an earlier turn. A plain chat history is also accepted.
    if (role == 'assistant' && m[responsesOutputKey] is List) {
      items.addAll(
        (m[responsesOutputKey] as List).cast<Map<String, dynamic>>(),
      );
      continue;
    }
    if (m['content'] case final String text) {
      items.add({
        'role': role == 'system' ? 'developer' : role,
        'content': text,
      });
    }
    for (final call in (m['tool_calls'] as List? ?? const [])) {
      final fn = (call as Map)['function'] as Map;
      items.add({
        'type': 'function_call',
        'call_id': call['id'],
        'name': fn['name'],
        'arguments': fn['arguments'],
      });
    }
  }
  return chatGptResponsesBody(
    chat['model'] as String,
    {
      'include': ['reasoning.encrypted_content'],
      'input': items,
    },
    [
      for (final tool in (chat['tools'] as List? ?? const []))
        {
          'type': 'function',
          ...(tool['function'] as Map).cast<String, dynamic>(),
          'strict': false,
        },
    ],
  );
}

Map<String, Object?> responsesToChat(Map<String, dynamic> data, String model) {
  final snapshot = RegExp(
    '^${RegExp.escape(model)}-[0-9]{4}-[0-9]{2}-[0-9]{2}\$',
  );
  final (finish, parts, items) = parseResponsesOutput(
    data,
    (actual) =>
        actual is String && (actual == model || snapshot.hasMatch(actual)),
  );
  final calls = [
    for (final item in items)
      if (item['type'] == 'function_call')
        {
          'type': 'function',
          'id': item['call_id'],
          'function': {'name': item['name'], 'arguments': item['arguments']},
        },
  ];
  return {
    ...completionBody(
      parts.where((p) => p.isText).map((p) => p.text).join(),
      finishReason: finish == FinishReason.length
          ? 'length'
          : calls.isEmpty
          ? 'stop'
          : 'tool_calls',
      calls: calls,
      continuation: items,
    ),
    'usage': ?_responsesUsage(data['usage']),
  };
}

Map<String, Object?>? _responsesUsage(Object? usage) {
  if (usage is! Map) return null;
  final input = usage['input_tokens'];
  final output = usage['output_tokens'];
  final cached = switch (usage['input_tokens_details']) {
    {'cached_tokens': final num n} => n,
    _ => null,
  };
  return completionUsage(
    input is num ? input : null,
    output is num ? output : null,
    cached,
  );
}
