part of 'live_provider.dart';

enum UsageFeature {
  chat,
  headsUp,
  summaries,
  translation,
  transcription,
  personalMemory,
  webSearch,
}

typedef OpenRouterGenerationResult = ({
  ProviderUsage? usage,
  bool missing,
  bool authorizationRejected,
  bool rateLimited,
  Duration? retryAfter,
});

enum OpenRouterCostAuthority {
  none,
  errorBody,
  successfulBody,
  generationEndpoint,
}

class OpenRouterUsageReceipt {
  OpenRouterUsageReceipt._(
    this.id,
    this.credential,
    this.lookup,
    this.authority,
    this.transport,
  );

  final String id;
  final ProviderCredential credential;
  String? get connectionId => credential.usageScope;
  final bool lookup;
  final OpenRouterCostAuthority authority;
  final http.Client? transport;
}

/// Only normalized accounting fields cross into the desktop usage store.
class ProviderUsage {
  const ProviderUsage({
    this.inputTokens,
    this.cacheReadTokens,
    this.cacheWriteTokens,
    this.outputTokens,
    this.totalTokens,
    this.cost,
    this.cacheSavings,
    this.audioSeconds,
    this.searchCredits,
    this.rateLimits,
    this.unconfirmedCharge = false,
    this.reconciliation,
    this.generation,
    this.pendingConnectionId,
  });

  /// Total input, including cache reads and writes.
  final int? inputTokens, cacheReadTokens, cacheWriteTokens, outputTokens;
  final int? totalTokens;
  final double? cost, cacheSavings, audioSeconds;

  /// Web search provider credits, priced by the desktop ledger.
  final double? searchCredits;
  final ProviderRateLimits? rateLimits;
  final bool unconfirmedCharge;
  final Future<ProviderUsage?> Function()? reconciliation;
  final OpenRouterUsageReceipt? generation;
  final String? pendingConnectionId;

  ProviderUsage withUnconfirmedCharge([
    Future<ProviderUsage?> Function()? lookup,
    String? connectionId,
  ]) => _withReceipt(
    unconfirmed: true,
    lookup: lookup,
    connectionId: connectionId,
  );

  ProviderUsage withOpenRouterReceipt(
    ProviderCredential credential,
    String? id, {
    required bool lookup,
    required bool successfulBody,
    http.Client? transport,
    Future<ProviderUsage?> Function()? lateReceipt,
  }) {
    if (id == null || !credential._validGenerationId(id)) {
      // A late body may still carry the ID that this response lacked.
      return lookup || lateReceipt != null
          ? withUnconfirmedCharge(lateReceipt, credential.usageScope)
          : this;
    }
    return _withReceipt(
      unconfirmed: lookup,
      lookup: lateReceipt,
      generation: OpenRouterUsageReceipt._(
        id,
        credential,
        lookup,
        cost == null
            ? OpenRouterCostAuthority.none
            : successfulBody
            ? OpenRouterCostAuthority.successfulBody
            : OpenRouterCostAuthority.errorBody,
        transport,
      ),
    );
  }

  ProviderUsage _withReceipt({
    required bool unconfirmed,
    OpenRouterUsageReceipt? generation,
    Future<ProviderUsage?> Function()? lookup,
    String? connectionId,
  }) => ProviderUsage(
    inputTokens: inputTokens,
    cacheReadTokens: cacheReadTokens,
    cacheWriteTokens: cacheWriteTokens,
    outputTokens: outputTokens,
    totalTokens: totalTokens,
    cost: cost,
    cacheSavings: cacheSavings,
    audioSeconds: audioSeconds,
    searchCredits: searchCredits,
    rateLimits: rateLimits,
    unconfirmedCharge: unconfirmed,
    reconciliation: lookup,
    generation: generation,
    pendingConnectionId: connectionId,
  );

  /// A self-hosted server costs nothing per request; any reported tokens stay.
  ProviderUsage _selfHosted() => ProviderUsage(
    inputTokens: inputTokens,
    cacheReadTokens: cacheReadTokens,
    cacheWriteTokens: cacheWriteTokens,
    outputTokens: outputTokens,
    totalTokens: totalTokens,
    cost: 0,
    cacheSavings: 0,
  );

  static final _generationId = RegExp(r'^gen-[A-Za-z0-9_-]+$');

  static bool _isGenerationId(String id) =>
      id.length <= 256 && _generationId.hasMatch(id);

  /// The `x-generation-id` header, or null when it is empty or unrecognised.
  static String? openRouterGenerationHeader(String? value) =>
      value != null && _isGenerationId(value) ? value : null;

  static String? openRouterGenerationId(Map<String, dynamic> response) {
    final error = response['error'];
    final metadata = error is Map ? error['metadata'] : null;
    for (final value in [
      response['id'],
      response['generation_id'],
      if (error is Map) ...[error['generation_id'], error['id']],
      if (metadata is Map) metadata['generation_id'],
    ]) {
      if (value is String && _isGenerationId(value)) return value;
    }
    return null;
  }

  /// Transport counters alone do not establish billed usage.
  bool get hasReportedUsage => cost != null || _hasNonzeroUsage;

  bool get _hasNonzeroUsage =>
      (cost ?? 0) > 0 ||
      (audioSeconds ?? 0) > 0 ||
      (totalTokens ?? 0) > 0 ||
      (inputTokens ?? 0) > 0 ||
      (outputTokens ?? 0) > 0 ||
      (cacheReadTokens ?? 0) > 0 ||
      (cacheWriteTokens ?? 0) > 0 ||
      (searchCredits ?? 0) > 0;

  factory ProviderUsage.fromResponse(
    LiveProvider provider,
    Map<String, dynamic> response, {
    Map<String, String> headers = const {},
  }) {
    // OpenAI-compatible servers report chat completions usage, when at all.
    if (provider == LiveProvider.openaiCompatible) {
      return ProviderUsage.fromResponse(LiveProvider.local, response);
    }
    final error = response['error'];
    final metadataError = error is Map ? error['metadata'] : null;
    final raw =
        response[provider == LiveProvider.gemini ? 'usageMetadata' : 'usage'] ??
        (error is Map ? error['usage'] : null) ??
        (metadataError is Map ? metadataError['usage'] : null);
    final usage = raw is Map ? raw : const <Object?, Object?>{};
    final details = switch (provider) {
      LiveProvider.openai ||
      LiveProvider.chatgpt => usage['input_tokens_details'],
      LiveProvider.openrouter ||
      LiveProvider.local => usage['prompt_tokens_details'],
      _ => null,
    };
    int? count(Object? value) => value is int && value >= 0 ? value : null;
    final reportedInput = count(switch (provider) {
      LiveProvider.openai ||
      LiveProvider.chatgpt ||
      LiveProvider.anthropic => usage['input_tokens'],
      LiveProvider.gemini => usage['promptTokenCount'],
      LiveProvider.openrouter =>
        usage['prompt_tokens'] ?? usage['input_tokens'],
      LiveProvider.local => usage['prompt_tokens'],
      _ => null,
    });
    final read = count(switch (provider) {
      LiveProvider.anthropic => usage['cache_read_input_tokens'],
      LiveProvider.gemini => usage['cachedContentTokenCount'],
      _ => details is Map ? details['cached_tokens'] : null,
    });
    final write = count(switch (provider) {
      LiveProvider.anthropic => usage['cache_creation_input_tokens'],
      _ => details is Map ? details['cache_write_tokens'] : null,
    });
    final input = reportedInput == null
        ? null
        : provider == LiveProvider.anthropic
        ? reportedInput + (read ?? 0) + (write ?? 0)
        : reportedInput +
              (provider == LiveProvider.gemini
                  ? count(usage['toolUsePromptTokenCount']) ?? 0
                  : 0);
    final visibleOutput = count(switch (provider) {
      LiveProvider.openai ||
      LiveProvider.chatgpt ||
      LiveProvider.anthropic => usage['output_tokens'],
      LiveProvider.gemini => usage['candidatesTokenCount'],
      LiveProvider.openrouter =>
        usage['completion_tokens'] ?? usage['output_tokens'],
      LiveProvider.local => usage['completion_tokens'],
      _ => null,
    });
    final thoughts = provider == LiveProvider.gemini
        ? count(usage['thoughtsTokenCount'])
        : null;
    final metadata = response['metadata'];
    final job = response['job'];
    return ProviderUsage(
      inputTokens: input,
      totalTokens: count(
        usage[provider == LiveProvider.gemini
            ? 'totalTokenCount'
            : 'total_tokens'],
      ),
      cacheReadTokens: read,
      cacheWriteTokens: write,
      outputTokens: visibleOutput == null && thoughts == null
          ? null
          : (visibleOutput ?? 0) + (thoughts ?? 0),
      cost: provider == LiveProvider.openrouter
          ? _usageNumber(usage['cost'])
          : null,
      cacheSavings: provider == LiveProvider.openrouter
          ? _usageNumber(
              usage['cache_discount'] ?? response['cache_discount'],
              signed: true,
            )
          : null,
      audioSeconds: _usageNumber(switch (provider) {
        LiveProvider.deepgram =>
          metadata is Map ? metadata['duration'] : response['duration'],
        LiveProvider.speechmatics => job is Map ? job['duration'] : null,
        LiveProvider.openrouter => usage['seconds'] ?? response['duration'],
        _ => null,
      }),
      rateLimits: _rateLimits(provider, headers),
    );
  }
}

double? _usageNumber(Object? value, {bool signed = false}) =>
    value is num && value.isFinite && (signed || value >= 0)
    ? value.toDouble()
    : null;

/// The host starts a row at dispatch and completes that same row at outcome.
typedef BeginProviderUsage =
    CompleteProviderUsage? Function(
      LiveProvider provider,
      String model,
      UsageFeature feature, {
      double? audioUsdPerMinute,
    });

typedef CompleteProviderUsage =
    void Function(bool success, ProviderUsage usage, {double? audioSeconds});

typedef ProviderRateLimits = ({
  int? requests,
  int? requestsRemaining,
  int? tokens,
  int? tokensRemaining,
});

ProviderRateLimits? _rateLimits(
  LiveProvider provider,
  Map<String, String> headers,
) {
  if (provider == LiveProvider.openai) {
    return _limitValues(
      headers,
      'x-ratelimit-limit-requests',
      'x-ratelimit-remaining-requests',
      'x-ratelimit-limit-tokens',
      'x-ratelimit-remaining-tokens',
    );
  }
  if (provider == LiveProvider.anthropic) {
    return _limitValues(
      headers,
      'anthropic-ratelimit-requests-limit',
      'anthropic-ratelimit-requests-remaining',
      'anthropic-ratelimit-tokens-limit',
      'anthropic-ratelimit-tokens-remaining',
    );
  }
  return null;
}

ProviderRateLimits? _limitValues(
  Map<String, String> headers,
  String requestLimit,
  String requestRemaining,
  String tokenLimit,
  String tokenRemaining,
) {
  int? read(String name) => int.tryParse(headers[name] ?? '');
  final requests = read(requestLimit);
  final tokens = read(tokenLimit);
  if (requests == null && tokens == null) return null;
  return (
    requests: requests,
    requestsRemaining: read(requestRemaining),
    tokens: tokens,
    tokensRemaining: read(tokenRemaining),
  );
}
