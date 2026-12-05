part of 'desktop_usage.dart';

// Standard USD rates verified 2026-12-03. See docs/design/platform/provider-usage.md.
// Fixed prices for exact model IDs. Never infer a rate from a model family.
const _textRates = <(LiveProvider, String), (double, double, double?, double)>{
  // Input, cache read, cache write, output per million tokens.
  (LiveProvider.openai, 'gpt-6.2-astra'): (8, 0.40, null, 40),
  (LiveProvider.openai, 'gpt-6.2-sol'): (2, 0.10, null, 10),
  (LiveProvider.openai, 'gpt-6.1-sol'): (2, 0.10, null, 10),
  (LiveProvider.openai, 'gpt-6.1-terra'): (1, 0.05, null, 5),
  (LiveProvider.openai, 'gpt-5-mini'): (0.25, 0.025, null, 2),
  (LiveProvider.openai, 'gpt-5-mini-2025-08-07'): (0.25, 0.025, null, 2),
  (LiveProvider.anthropic, 'claude-sonnet-4-6'): (3, 0.30, 3.75, 15),
  (LiveProvider.gemini, 'gemini-2.5-flash'): (0.30, 0.03, null, 2.50),
  (LiveProvider.gemini, 'gemini-2.5-flash-lite'): (0.10, 0.01, null, 0.40),
};

/// Tavily pay-as-you-go: USD 0.008 per credit (docs.tavily.com, Credits &
/// Pricing, checked 2026-12-05). Monthly plans cost less per credit, so the
/// ledger marks it as an estimate.
const tavilyUsdPerCredit = 0.008;

double? speechUsdPerMinute(
  LiveProvider provider,
  String model, {
  required bool live,
  required bool multilingual,
}) => switch ((provider, model, live, multilingual)) {
  (LiveProvider.deepgram, 'nova-3', false, false) => 0.0043,
  (LiveProvider.deepgram, 'nova-3', false, true) => 0.0052,
  // Published regular rates plus streaming diarization.
  (LiveProvider.deepgram, 'nova-3', true, false) => 0.0077 + 0.0020,
  (LiveProvider.deepgram, 'nova-3', true, true) => 0.0092 + 0.0020,
  (LiveProvider.speechmatics, 'enhanced', false, _) => 0.50 / 60,
  (LiveProvider.speechmatics, 'enhanced', true, _) => 0.54 / 60,
  (LiveProvider.speechmatics, 'standard', _, _) => 0.30 / 60,
  _ => null,
};

typedef _Cost = ({
  double? total,
  double? savings,
  bool estimated,
  List<double?> types,
});

_Cost _calculateCost(
  LiveProvider provider,
  String model,
  ProviderUsage usage, {
  required bool billable,
  required bool validCache,
  required DateTime occurredAt,
  double? audioSeconds,
  double? audioUsdPerMinute,
}) {
  const noTypes = <double?>[null, null, null, null];
  if (!billable) {
    return (total: 0, savings: null, estimated: false, types: noTypes);
  }
  if (usage.cost case final cost?) {
    return (
      total: cost,
      savings: usage.cacheSavings,
      estimated: false,
      types: noTypes,
    );
  }
  if (provider == LiveProvider.local) {
    return (total: 0, savings: 0, estimated: false, types: noTypes);
  }
  if (provider == LiveProvider.tavily) {
    final credits = usage.searchCredits;
    return (
      total: credits == null ? null : credits * tavilyUsdPerCredit,
      savings: null,
      estimated: credits != null,
      types: noTypes,
    );
  }
  if (audioSeconds != null && audioSeconds > 0 && audioUsdPerMinute != null) {
    return (
      total: audioSeconds / 60 * audioUsdPerMinute,
      savings: null,
      estimated: true,
      types: noTypes,
    );
  }
  final rates = (provider, model) == (LiveProvider.gemini, 'gemini-3.8-flash')
      ? (occurredAt.toUtc().isBefore(DateTime.utc(2027))
            ? (0.75, 0.075, null, 3.75)
            : (1.50, 0.15, null, 7.50))
      : _textRates[(provider, model)];
  final input = usage.inputTokens;
  final output = usage.outputTokens;
  final read = usage.cacheReadTokens ?? 0;
  final write = usage.cacheWriteTokens ?? 0;
  if (rates == null ||
      input == null ||
      output == null ||
      !validCache ||
      (write > 0 && rates.$3 == null)) {
    return (
      total: null,
      savings: usage.cacheSavings,
      estimated: false,
      types: noTypes,
    );
  }
  final (inputRate, readRate, writeRate, outputRate) = rates;
  final types = [
    (input - read - write) * inputRate / 1000000,
    read * readRate / 1000000,
    write * (writeRate ?? 0) / 1000000,
    output * outputRate / 1000000,
  ];
  return (
    total: types.reduce((a, b) => a + b),
    savings: (read + write) * inputRate / 1000000 - types[1] - types[2],
    estimated: true,
    types: types,
  );
}
