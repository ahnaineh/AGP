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
  Duration timeout = openRouterAttemptTimeout,
}) => (body) async {
  final c = client ?? http.Client();
  try {
    final token = await access();
    if (body.contains(token)) throw OpenRouterFailure(credentialInRequest);
    final payload = chatToResponses(jsonDecode(body) as Map<String, dynamic>);
    final request =
        http.Request('POST', Uri.parse('$chatGptResource/responses'))
          ..followRedirects = false
          ..headers.addAll({
            'content-type': 'application/json',
            'authorization': 'Bearer $token',
            'accept': 'text/event-stream',
          })
          ..body = jsonEncode(payload);
    return await (() async {
      final response = await c.send(request);
      if (response.statusCode != 200) {
        await response.stream.listen(null).cancel();
        return (status: response.statusCode, body: '{}');
      }
      final data = await readChatGptPlanResponse(response.stream);
      if (jsonEncode(data).contains(token)) {
        return (
          status: 200,
          body: '{"credential_redacted":true,"usage":{"cost":0}}',
        );
      }
      final result = jsonEncode(
        responsesToChat(data, payload['model'] as String),
      );
      return (
        status: 200,
        body: result.contains(token)
            ? '{"credential_redacted":true,"usage":{"cost":0}}'
            : result,
      );
    })().timeout(timeout);
  } on RecoverableReplyFailure {
    return (status: 200, body: '{"recoverable_reply":true}');
  } on AgentFailure catch (error) {
    return switch (error.code) {
      'chatgpt_limit' => (status: 429, body: '{}'),
      'chatgpt_authorization' => (status: 403, body: '{}'),
      _ => (status: 422, body: '{}'),
    };
  } on FormatException {
    return (status: 422, body: '{}');
  } on TypeError {
    return (status: 422, body: '{}');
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
  final usage = data['usage'] as Map?;
  return completionBody(
    parts.where((p) => p.isText).map((p) => p.text).join(),
    finishReason: finish == FinishReason.length
        ? 'length'
        : calls.isEmpty
        ? 'stop'
        : 'tool_calls',
    calls: calls,
    continuation: items,
    input: usage?['input_tokens'] as num?,
    output: usage?['output_tokens'] as num?,
    cached: (usage?['input_tokens_details'] as Map?)?['cached_tokens'] as num?,
  );
}
