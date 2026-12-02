import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:genkit/genkit.dart';
import 'package:http/http.dart' as http;

/// Shared spend ledger for every OpenRouter model in a process. Requests are
/// refused once [capUsd] of provider-reported cost has been spent.
class SpendLedger {
  SpendLedger({required this.capUsd, this.journalPath});
  final double capUsd;
  final String? journalPath;

  /// Provider-reported cost of this process's own responses.
  double spentUsd = 0;

  /// Spend restored from a recording so a replay refuses calls exactly where
  /// the recorded run hit its cap. It counts toward the cap, never toward
  /// [spentUsd].
  double restoredUsd = 0;

  /// 200 responses without a reported cost. While any exist, the true spend
  /// is unknown.
  int unpricedResponses = 0;
  int requests = 0, promptTokens = 0, completionTokens = 0;

  /// The spend the cap is checked against.
  double get capSpentUsd => restoredUsd + spentUsd;

  /// [spentUsd], or null when some response had no reported cost.
  double? get knownSpentUsd => unpricedResponses > 0 ? null : spentUsd;

  /// [knownSpentUsd] for display: dollars, or `n/a` when unknown.
  String get spentLabel => switch (knownSpentUsd) {
    final v? => '\$${v.toStringAsFixed(3)}',
    null => 'n/a',
  };

  void _record(Map<String, Object?> event) {
    if (journalPath == null) return;
    File(journalPath!).writeAsStringSync(
      '${jsonEncode(event)}\n',
      mode: FileMode.append,
      flush: true,
    );
  }

  Map<String, Object?> toJson() => {
    'spent_usd': knownSpentUsd,
    if (unpricedResponses > 0) ...{
      'priced_spent_usd': spentUsd,
      'unpriced_responses': unpricedResponses,
    },
    if (restoredUsd.abs() > 1e-9) 'restored_spent_usd': restoredUsd,
    'requests': requests,
    'prompt_tokens': promptTokens,
    'completion_tokens': completionTokens,
    'cap_usd': capUsd,
  };
}

/// One HTTP exchange with the chat completions endpoint. Throws
/// [TimeoutException] when the request times out.
typedef ChatTransport =
    Future<({int status, String body})> Function(String requestBody);

/// The live OpenRouter endpoint. The key is held in memory only.
ChatTransport openRouterTransport(
  String apiKey, {
  http.Client? client,
  Duration timeout = const Duration(seconds: 120),
}) => (body) async {
  final owned = client == null;
  final c = client ?? http.Client();
  try {
    final response = await c
        .post(
          Uri.parse('https://openrouter.ai/api/v1/chat/completions'),
          headers: {
            'authorization': 'Bearer $apiKey',
            'content-type': 'application/json',
            'x-title': 'agp-eval',
          },
          body: body,
        )
        .timeout(timeout);
    return (status: response.statusCode, body: response.body);
  } finally {
    if (owned) c.close();
  }
};

class OpenRouterFailure implements Exception {
  OpenRouterFailure(this.code, [this.detail]);
  final String code;
  final String? detail;
  @override
  String toString() =>
      'OpenRouterFailure($code${detail == null ? '' : ': $detail'})';
}

/// Genkit model backed by OpenRouter's OpenAI-compatible Chat Completions API.
/// The key is held in memory only and never logged.
ModelRef<dynamic> defineOpenRouterModel(
  Genkit ai, {
  required String modelId,
  required ChatTransport transport,
  required SpendLedger ledger,
  int maxOutputTokens = 4096,
  int retries = 2,
  Duration Function(int attempt) backoff = _backoff,
}) {
  return ai.defineModel(
    name: 'openrouter/$modelId',
    fn: (request, ctx) async {
      final body = jsonEncode({
        'model': modelId,
        'messages': _messages(request.messages),
        if (request.tools?.isNotEmpty == true)
          'tools': [
            for (final t in request.tools!)
              {
                'type': 'function',
                'function': {
                  'name': t.name,
                  'description': t.description,
                  'parameters':
                      t.inputSchema ??
                      <String, Object?>{
                        'type': 'object',
                        'properties': <String, Object?>{},
                      },
                },
              },
          ],
        'max_tokens': maxOutputTokens,
        'temperature': 0,
        'usage': {'include': true},
      });
      {
        for (var attempt = 0; ; attempt++) {
          // Checked before every paid attempt, retries included.
          if (ledger.capSpentUsd >= ledger.capUsd) {
            throw OpenRouterFailure(
              'spend_cap',
              '${ledger.capSpentUsd} >= ${ledger.capUsd}',
            );
          }
          ledger.requests++;
          final ({int status, String body}) response;
          try {
            response = await transport(body);
          } on TimeoutException {
            ledger._record({'event': 'timeout', 'model': modelId});
            if (attempt < retries) continue;
            throw OpenRouterFailure('timeout');
          }
          if (response.status == 429 || response.status >= 500) {
            ledger._record({
              'event': 'http_${response.status}',
              'model': modelId,
            });
            if (attempt < retries) {
              await Future<void>.delayed(backoff(attempt));
              continue;
            }
          }
          if (response.status != 200) {
            throw OpenRouterFailure(
              'http_${response.status}',
              response.body.length > 300
                  ? response.body.substring(0, 300)
                  : response.body,
            );
          }
          final data = jsonDecode(response.body) as Map<String, dynamic>;
          if (data['error'] != null) {
            ledger._record({'event': 'provider_error', 'model': modelId});
            if (attempt < retries) continue;
            throw OpenRouterFailure('provider_error', '${data['error']}');
          }
          final usage = data['usage'] as Map<String, dynamic>?;
          final reportedCost = (usage?['cost'] as num?)?.toDouble();
          if (reportedCost == null) ledger.unpricedResponses++;
          final cost = reportedCost ?? 0;
          final prompt = (usage?['prompt_tokens'] as num?)?.toInt() ?? 0;
          final completion =
              (usage?['completion_tokens'] as num?)?.toInt() ?? 0;
          ledger
            ..spentUsd += cost
            ..promptTokens += prompt
            ..completionTokens += completion;
          ledger._record({
            'event': 'ok',
            'model': modelId,
            'prompt_tokens': prompt,
            'completion_tokens': completion,
            'cost_usd': reportedCost,
            'spent_usd': ledger.knownSpentUsd,
          });
          final choice =
              (data['choices'] as List).first as Map<String, dynamic>;
          final message = choice['message'] as Map<String, dynamic>;
          final parts = <Part>[];
          final content = message['content'];
          if (content is String && content.trim().isNotEmpty) {
            parts.add(TextPart(text: content));
          }
          for (final call in (message['tool_calls'] as List? ?? const [])) {
            final fn = (call as Map)['function'] as Map;
            Object? args;
            try {
              final raw = fn['arguments'];
              args = raw is String
                  ? (raw.trim().isEmpty ? {} : jsonDecode(raw))
                  : raw;
            } on FormatException {
              args = {'_unparseable_arguments': fn['arguments']};
            }
            parts.add(
              ToolRequestPart(
                toolRequest: ToolRequest(
                  name: fn['name'] as String,
                  ref: call['id'] as String?,
                  input: args,
                ),
              ),
            );
          }
          if (parts.isEmpty) {
            // Some providers return an empty turn; retry once before failing.
            if (attempt < retries) continue;
            throw OpenRouterFailure('empty_response');
          }
          return ModelResponse(
            finishReason: switch (choice['finish_reason']) {
              'length' => FinishReason.length,
              _ => FinishReason.stop,
            },
            message: Message(role: Role.model, content: parts),
            usage: GenerationUsage(
              inputTokens: prompt,
              outputTokens: completion,
            ),
          );
        }
      }
    },
  );
}

Duration _backoff(int attempt) => Duration(seconds: 2 << attempt);

List<Map<String, Object?>> _messages(List<Message> messages) {
  final out = <Map<String, Object?>>[];
  for (final m in messages) {
    final text = m.content.where((p) => p.isText).map((p) => p.text).join();
    switch (m.role) {
      case Role.system:
        out.add({'role': 'system', 'content': text});
      case Role.user:
        out.add({'role': 'user', 'content': text});
      case Role.model:
        final calls = [
          for (final p in m.content)
            if (p.isToolRequest)
              {
                'id': p.toolRequest!.ref ?? p.toolRequest!.name,
                'type': 'function',
                'function': {
                  'name': p.toolRequest!.name,
                  'arguments': jsonEncode(p.toolRequest!.input ?? {}),
                },
              },
        ];
        out.add({
          'role': 'assistant',
          'content': text.isEmpty ? null : text,
          if (calls.isNotEmpty) 'tool_calls': calls,
        });
      case Role.tool:
        for (final p in m.content) {
          if (!p.isToolResponse) continue;
          final r = p.toolResponse!;
          out.add({
            'role': 'tool',
            'tool_call_id': r.ref ?? r.name,
            'content': jsonEncode(r.output),
          });
        }
      default:
        out.add({'role': 'user', 'content': text});
    }
  }
  return out;
}
