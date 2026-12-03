import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp_agent/agp_agent.dart' show ProviderCredential;
import 'package:genkit/genkit.dart';
import 'package:http/http.dart' as http;

/// Shared spend ledger for every OpenRouter model in a process. Requests are
/// refused once [capUsd] of provider-reported cost has been spent.
class SpendLedger {
  SpendLedger({
    required this.capUsd,
    this.journalPath,
    this.stopOnUnknownCharge = true,
  });
  final double capUsd;
  final String? journalPath;

  /// Whether a charge whose price is unknown (a response without a price, or
  /// a request sent without a response) counts against the cap as
  /// [unknownChargeUsd], a deliberately high bound for one request. One
  /// network timeout then costs some headroom instead of ending the run.
  /// Always on for live runs; a replay follows what the recording did
  /// (recordings made before this rule counted unknown charges as zero).
  final bool stopOnUnknownCharge;

  /// Cap charge for one request of unknown price. Larkspur requests cost at
  /// most about $0.02 (agent) and $0.01 (judge); this is several times that.
  static const unknownChargeUsd = 0.10;

  /// Known provider-reported cost of this process's own responses.
  double spentUsd = 0;

  /// The spend the cap is checked against, in whole micro-dollars so that
  /// sums are exact: every known charge, rounded up, added in the order it
  /// was made. A replay restores it to the recorded spend at the start of
  /// each question, so it refuses calls exactly where the recording did.
  int capSpentMicros = 0;

  int get capMicros => toMicros(capUsd);
  double get capSpentUsd => capSpentMicros / 1e6;
  set capSpentUsd(double usd) => capSpentMicros = toMicros(usd);

  /// [usd] in micro-dollars, rounded up (after removing float noise).
  static int toMicros(double usd) => ((usd * 1e9).round() / 1000).ceil();

  void _unboundedCharge() {
    if (stopOnUnknownCharge) capSpentMicros += toMicros(unknownChargeUsd);
  }

  /// Responses without a readable price. While any exist, the true spend is
  /// unknown.
  int unpricedResponses = 0;

  /// Requests that got no response (timeout or lost connection). The
  /// provider may have charged for them, at an unknown price.
  int unknownCharges = 0;
  int requests = 0, promptTokens = 0, completionTokens = 0;

  /// [spentUsd], or null when some response had no reported cost.
  double? get knownSpentUsd => unpricedResponses > 0 ? null : spentUsd;

  /// [knownSpentUsd] for display: dollars, or `n/a` when unknown.
  String get spentLabel => switch (knownSpentUsd) {
    final v? =>
      '\$${v.toStringAsFixed(3)}${unknownCharges > 0 ? ' (known charges)' : ''}',
    null => 'n/a',
  };

  /// Adds one response's charge; null when its price is unknown.
  void charge(double? cost) {
    if (cost == null) {
      unpricedResponses++;
      _unboundedCharge();
      return;
    }
    spentUsd += cost;
    capSpentMicros += toMicros(cost);
  }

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
    if (unknownCharges > 0) 'unknown_charges': unknownCharges,
    'requests': requests,
    'prompt_tokens': promptTokens,
    'completion_tokens': completionTokens,
    'cap_usd': capUsd,
  };
}

/// What the provider charged for one HTTP response: `usage.cost` from its
/// body, whatever the status. A 200 response without a readable price has an
/// unknown cost (null); an error status without one was not billed (0).
double? responseCost(int status, String body) {
  try {
    if (jsonDecode(body) case {'usage': {'cost': final num cost}}) {
      return cost.toDouble();
    }
  } on FormatException {
    // An unreadable body is priced like a body without a cost.
  }
  return status == 200 ? null : 0;
}

/// One HTTP exchange with the chat completions endpoint. Throws
/// [TimeoutException] when the request times out.
typedef ChatTransport =
    Future<({int status, String body})> Function(String requestBody);

const credentialInRequest = 'credential_in_request';
const credentialRedacted = 'credential_redacted';

bool isCredentialRedacted(String body) =>
    body.startsWith('{"credential_redacted":true');

/// How long one OpenRouter attempt may wait for a response.
const openRouterAttemptTimeout = Duration(seconds: 120);

/// The longest a [defineOpenRouterModel] call can take with the default
/// transport: every attempt timing out, plus the backoff between them.
Duration openRouterRetryBudget({
  Duration attemptTimeout = openRouterAttemptTimeout,
  int retries = 2,
}) {
  var total = attemptTimeout * (retries + 1);
  for (var attempt = 0; attempt < retries; attempt++) {
    total += _backoff(attempt);
  }
  return total;
}

/// The live OpenRouter endpoint. The key is held in memory only.
ChatTransport openRouterTransport(
  ProviderCredential credential, {
  http.Client? client,
  Duration timeout = openRouterAttemptTimeout,
}) => (body) async {
  final owned = client == null;
  final c = client ?? http.Client();
  try {
    final request =
        http.Request(
            'POST',
            Uri.parse('https://openrouter.ai/api/v1/chat/completions'),
          )
          ..headers.addAll({
            'content-type': 'application/json',
            'x-title': 'agp-eval',
          })
          ..body = body;
    credential.authorizeOpenRouter(request);
    final response = await c
        .send(request)
        .then(http.Response.fromStream)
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
          if (ledger.capSpentMicros >= ledger.capMicros) {
            throw OpenRouterFailure(
              'spend_cap',
              '${ledger.capSpentUsd} >= ${ledger.capUsd} (each unpriced or '
                  'unanswered request counts as '
                  '\$${SpendLedger.unknownChargeUsd})',
            );
          }
          ledger.requests++;
          final ({int status, String body}) response;
          try {
            response = await transport(body);
          } on OpenRouterFailure catch (e) {
            if (e.code == credentialInRequest) {
              ledger.requests--;
            } else {
              ledger.unknownCharges++;
              ledger._unboundedCharge();
            }
            rethrow;
          } on TimeoutException {
            ledger.unknownCharges++;
            ledger
              .._unboundedCharge()
              .._record({'event': 'timeout', 'model': modelId});
            if (attempt < retries) continue;
            throw OpenRouterFailure('timeout');
          } on Object {
            ledger.unknownCharges++;
            ledger._unboundedCharge();
            rethrow;
          }
          // Every response is charged before it is read or retried, so the
          // cap check above also counts billed errors.
          final reportedCost = responseCost(response.status, response.body);
          ledger.charge(reportedCost);
          if (isCredentialRedacted(response.body)) {
            ledger._record({
              'event': credentialRedacted,
              'http_status': response.status,
              'cost_usd': reportedCost,
            });
            throw OpenRouterFailure(credentialRedacted);
          }
          if (response.status == 429 || response.status >= 500) {
            ledger._record({
              'event': 'http_${response.status}',
              'model': modelId,
              'cost_usd': reportedCost,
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
            ledger._record({
              'event': 'provider_error',
              'model': modelId,
              'cost_usd': reportedCost,
            });
            if (attempt < retries) continue;
            throw OpenRouterFailure('provider_error', '${data['error']}');
          }
          final usage = data['usage'] as Map<String, dynamic>?;
          final prompt = (usage?['prompt_tokens'] as num?)?.toInt() ?? 0;
          final completion =
              (usage?['completion_tokens'] as num?)?.toInt() ?? 0;
          ledger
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
