import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp_agent/agp_agent.dart'
    show AgentFailure, ProviderCredential, RecoverableReplyFailure;
import 'package:agp_agent/src/live_provider.dart'
    show chatGptContinuationItems, chatGptContinuationMetadata;
import 'package:genkit/genkit.dart';
import 'package:http/http.dart' as http;

enum EvalProvider {
  openrouter('openrouter'),
  chatgpt('chatgpt'),
  claudeCode('claude-code');

  const EvalProvider(this.flag);
  final String flag;
  bool get metered => this == openrouter;
}

class EvalUsageLimit extends AgentFailure {
  const EvalUsageLimit(this.provider) : super('eval_usage_limit');
  final EvalProvider provider;

  @override
  String toString() => switch (provider) {
    EvalProvider.chatgpt => 'ChatGPT usage limit reached',
    EvalProvider.claudeCode => 'Claude Code usage limit reached',
    EvalProvider.openrouter => 'OpenRouter usage limit reached',
  };
}

typedef ListPrice = ({double input, double output});

const responsesOutputKey = 'responses_output';
const evalMaxOutputTokens = 4096;
const evalAuthorizationExitCode = 77;

Map<String, Object?> generationControls(
  EvalProvider provider, {
  int maxOutputTokens = evalMaxOutputTokens,
}) => switch (provider) {
  EvalProvider.openrouter => {'max_tokens': maxOutputTokens, 'temperature': 0},
  // Sign in with ChatGPT rejects both client-side fields on the plan route.
  EvalProvider.chatgpt => {'max_output_tokens': null, 'temperature': null},
  EvalProvider.claudeCode => {},
};

class EvalAuthorizationFailure extends AgentFailure {
  const EvalAuthorizationFailure(this.provider)
    : super(
        provider == EvalProvider.chatgpt
            ? 'chatgpt_authorization'
            : 'provider_auth',
      );

  final EvalProvider provider;

  @override
  String toString() => switch (provider) {
    EvalProvider.chatgpt =>
      'ChatGPT authorization failed. Sign in again with chatgpt_login.dart',
    EvalProvider.claudeCode =>
      'Claude Code authorization failed. Sign in again with claude /login',
    EvalProvider.openrouter =>
      'OpenRouter authorization failed. Check OPENROUTER_API_KEY',
  };
}

typedef EvalTokenUsage = ({int? input, int? output, int? cached});

EvalTokenUsage readEvalTokenUsage(Object? usage) => (
  input: switch (usage) {
    {'prompt_tokens': final num n} => n.toInt(),
    _ => null,
  },
  output: switch (usage) {
    {'completion_tokens': final num n} => n.toInt(),
    _ => null,
  },
  cached: switch (usage) {
    {'prompt_tokens_details': {'cached_tokens': final num n}} => n.toInt(),
    _ => null,
  },
);

Map<String, Object?> completionUsage(num? input, num? output, num? cached) => {
  'cost': 0,
  'prompt_tokens': input,
  'completion_tokens': output,
  'prompt_tokens_details': {'cached_tokens': cached},
};

Map<String, Object?> completionBody(
  String text, {
  String finishReason = 'stop',
  List<Object?> calls = const [],
  List<Object?>? continuation,
  num? input,
  num? output,
  num? cached,
}) => {
  'choices': [
    {
      'finish_reason': finishReason,
      'message': {
        'role': 'assistant',
        'content': text,
        if (calls.isNotEmpty) 'tool_calls': calls,
        responsesOutputKey: ?continuation,
      },
    },
  ],
  if (input != null || output != null || cached != null)
    'usage': completionUsage(input, output, cached),
};

/// Shared spend ledger for every OpenRouter model in a process. Requests are
/// refused once [capUsd] of provider-reported cost has been spent.
class SpendLedger {
  SpendLedger({
    required this.capUsd,
    this.journalPath,
    this.stopOnUnknownCharge = true,
    this.listPrice,
    this.tokenReporting = false,
  });
  final double capUsd;
  final String? journalPath;
  final ListPrice? listPrice;
  final bool tokenReporting;
  EvalUsageLimit? stopReason;
  EvalAuthorizationFailure? authorizationFailure;
  bool get stopped => authorizationFailure != null || stopReason != null;
  final _missingUsage = <EvalProvider, int>{};
  var _cachedUsageMissing = false;
  int get usageMissing => _missingUsage.values.fold(0, (sum, n) => sum + n);
  final _usage = <EvalProvider, ({int input, int output, int? cached})>{};

  void _addUsage(EvalProvider provider, EvalTokenUsage usage) {
    final (input: input, output: output, cached: cached) = usage;
    if (input == null || output == null) {
      _missingUsage.update(provider, (n) => n + 1, ifAbsent: () => 1);
    }
    if (cached == null) _cachedUsageMissing = true;
    promptTokens += input ?? 0;
    completionTokens += output ?? 0;
    final total = _usage[provider] ?? (input: 0, output: 0, cached: null);
    _usage[provider] = (
      input: total.input + (input ?? 0),
      output: total.output + (output ?? 0),
      cached: cached == null ? total.cached : (total.cached ?? 0) + cached,
    );
  }

  double? get estimatedListPriceUsd {
    final price = listPrice;
    final usage = _usage[EvalProvider.chatgpt];
    if (price == null || usage == null) return null;
    return (usage.input * price.input + usage.output * price.output) / 1e6;
  }

  String get progressLabel {
    if (!tokenReporting) return spentLabel;
    final tokens =
        '${usageMissing > 0 ? 'At least ' : ''}'
        '$promptTokens in / $completionTokens out tokens';
    return _usage.containsKey(EvalProvider.openrouter)
        ? '$tokens, OpenRouter $spentLabel'
        : tokens;
  }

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
    if (usageMissing > 0) 'usage_missing': usageMissing,
    if (usageMissing > 0 || (tokenReporting && _cachedUsageMissing))
      'token_totals_are_lower_bounds': true,
    'prompt_tokens': promptTokens,
    'completion_tokens': completionTokens,
    'cap_usd': capUsd,
    if (tokenReporting)
      'tokens_by_provider': {
        for (final MapEntry(:key, :value) in _usage.entries)
          key.flag: {
            'input_tokens': value.input,
            'output_tokens': value.output,
            'cached_tokens': value.cached,
            'usage_missing': ?_missingUsage[key],
          },
      },
    if (estimatedListPriceUsd case final estimate?) ...{
      'estimated_list_price_usd': estimate,
      if (usageMissing > 0) 'estimated_list_price_is_lower_bound': true,
    },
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

/// Genkit model backed by a chat-completions-shaped transport. The OpenRouter
/// request and metering are kept compatible with the original recordings.
ModelRef<dynamic> defineOpenRouterModel(
  Genkit ai, {
  required String modelId,
  required ChatTransport transport,
  required SpendLedger ledger,
  EvalProvider provider = EvalProvider.openrouter,
  Map<EvalProvider, EvalUsageLimit>? questionLimits,
  int maxOutputTokens = evalMaxOutputTokens,
  bool legacyRequest = false,
  int? Function()? exchangeLatencyMs,
  int retries = 2,
  Duration Function(int attempt)? backoff,
}) {
  return ai.defineModel(
    name: '${provider.flag}/$modelId',
    fn: (request, ctx) async {
      if (questionLimits?[provider] case final stop?) throw stop;
      final body = jsonEncode({
        'model': modelId,
        'messages': _messages(
          request.messages,
          provider == EvalProvider.chatgpt,
        ),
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
        if (legacyRequest || provider.metered) ...{
          ...generationControls(
            EvalProvider.openrouter,
            maxOutputTokens: maxOutputTokens,
          ),
          'usage': {'include': true},
        } else
          'generation_controls': generationControls(provider),
      });
      {
        for (var attempt = 0; ; attempt++) {
          if (ledger.authorizationFailure case final stop?) throw stop;
          // Checked before every paid attempt, retries included.
          if (provider.metered && ledger.capSpentMicros >= ledger.capMicros) {
            throw OpenRouterFailure(
              'spend_cap',
              '${ledger.capSpentUsd} >= ${ledger.capUsd} (each unpriced or '
                  'unanswered request counts as '
                  '\$${SpendLedger.unknownChargeUsd})',
            );
          }
          final watch = Stopwatch()..start();
          int latencyMs() =>
              exchangeLatencyMs?.call() ?? watch.elapsedMilliseconds;
          void missingUsage() =>
              ledger._addUsage(provider, readEvalTokenUsage(null));
          ledger.requests++;
          final ({int status, String body}) response;
          try {
            response = await transport(body);
          } on OpenRouterFailure catch (e) {
            if (e.code == credentialInRequest) {
              ledger.requests--;
            } else {
              missingUsage();
              if (provider.metered) {
                ledger.unknownCharges++;
                ledger._unboundedCharge();
              }
            }
            rethrow;
          } on TimeoutException {
            missingUsage();
            if (provider.metered) {
              ledger.unknownCharges++;
              ledger._unboundedCharge();
            }
            ledger._record({
              'event': 'timeout',
              'usage_missing': true,
              'model': modelId,
              if (!provider.metered) 'provider': provider.flag,
              'latency_ms': latencyMs(),
            });
            if (attempt < retries) continue;
            throw OpenRouterFailure('timeout');
          } on Object {
            missingUsage();
            if (provider.metered) {
              ledger.unknownCharges++;
              ledger._unboundedCharge();
            }
            rethrow;
          }
          // Every response is charged before it is read or retried, so the
          // cap check above also counts billed errors.
          final reportedCost = provider.metered
              ? responseCost(response.status, response.body)
              : 0.0;
          ledger.charge(reportedCost);
          Map<String, dynamic>? data;
          try {
            if (jsonDecode(response.body)
                case final Map<String, dynamic> json) {
              data = json;
            }
          } on FormatException {
            // Keep HTTP status handling independent of the response shape.
          }
          final usage = readEvalTokenUsage(data?['usage']);
          ledger._addUsage(provider, usage);
          final (input: prompt, output: completion, cached: cached) = usage;
          final usageEvent = {
            'prompt_tokens': prompt,
            'completion_tokens': completion,
            if (!provider.metered) 'cached_tokens': cached,
            if (prompt == null || completion == null) 'usage_missing': true,
            'latency_ms': latencyMs(),
          };
          if (response.status == 401 ||
              (provider == EvalProvider.chatgpt && response.status == 403)) {
            ledger._record({
              'event': 'http_${response.status}',
              'model': modelId,
              'provider': provider.flag,
              'cost_usd': reportedCost,
              ...usageEvent,
            });
            throw ledger.authorizationFailure ??= EvalAuthorizationFailure(
              provider,
            );
          }
          if (isCredentialRedacted(response.body)) {
            ledger._record({
              'event': credentialRedacted,
              'http_status': response.status,
              'cost_usd': reportedCost,
              ...usageEvent,
            });
            throw OpenRouterFailure(credentialRedacted);
          }
          if (response.status == 429 || response.status >= 500) {
            ledger._record({
              'event': 'http_${response.status}',
              'model': modelId,
              'cost_usd': reportedCost,
              if (!provider.metered) 'provider': provider.flag,
              ...usageEvent,
            });
            if (attempt < retries) {
              await Future<void>.delayed((backoff ?? _backoff)(attempt));
              continue;
            }
          }
          if (!provider.metered && response.status == 429) {
            final stop = EvalUsageLimit(provider);
            questionLimits?[provider] = stop;
            ledger.stopReason ??= stop;
            throw stop;
          }
          if (response.status != 200) {
            if (response.status < 500 && response.status != 429) {
              ledger._record({
                'event': 'http_${response.status}',
                'model': modelId,
                'provider': provider.flag,
                'cost_usd': reportedCost,
                ...usageEvent,
              });
            }
            throw OpenRouterFailure(
              'http_${response.status}',
              response.body.length > 300
                  ? response.body.substring(0, 300)
                  : response.body,
            );
          }
          final reply =
              data ?? jsonDecode(response.body) as Map<String, dynamic>;
          if (reply['error'] != null) {
            ledger._record({
              'event': 'provider_error',
              'model': modelId,
              'cost_usd': reportedCost,
              ...usageEvent,
            });
            if (attempt < retries) continue;
            throw OpenRouterFailure('provider_error', '${reply['error']}');
          }
          final recoverable =
              provider == EvalProvider.chatgpt &&
              reply['recoverable_reply'] == true;
          ledger._record({
            'event': recoverable ? 'incomplete' : 'ok',
            'model': modelId,
            'cost_usd': reportedCost,
            'spent_usd': ledger.knownSpentUsd,
            if (!provider.metered) 'provider': provider.flag,
            ...usageEvent,
          });
          if (recoverable) throw const RecoverableReplyFailure();
          final choice =
              (reply['choices'] as List).first as Map<String, dynamic>;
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
            message: Message(
              role: Role.model,
              content: parts,
              metadata:
                  provider == EvalProvider.chatgpt &&
                      message[responsesOutputKey] is List
                  ? (legacyRequest
                        ? {responsesOutputKey: message[responsesOutputKey]}
                        : chatGptContinuationMetadata(
                            modelId,
                            message[responsesOutputKey] as List<dynamic>,
                          ))
                  : null,
            ),
            usage: GenerationUsage(
              inputTokens: prompt,
              outputTokens: completion,
              cachedContentTokens: cached,
            ),
          );
        }
      }
    },
  );
}

Duration _backoff(int attempt) => Duration(seconds: 2 << attempt);

List<Map<String, Object?>> _messages(
  List<Message> messages,
  bool continuation,
) {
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
          if ((chatGptContinuationItems(m) ?? m.metadata?[responsesOutputKey])
              case final List<Object?> items when continuation)
            responsesOutputKey: items,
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
