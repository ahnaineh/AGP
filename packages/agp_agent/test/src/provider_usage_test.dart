import 'dart:convert';
import 'dart:io';

import 'package:agp_agent/agp_agent.dart';
import 'package:test/test.dart';

void main() {
  const samples = [
    ('openai', LiveProvider.openai, (1200, 1024, null, 100, null, null)),
    ('gemini', LiveProvider.gemini, (3300, 2048, null, 50, null, null)),
    ('anthropic', LiveProvider.anthropic, (2175, 1500, 500, 53, null, null)),
    (
      'openrouter',
      LiveProvider.openrouter,
      (2500, 1024, 256, 150, 0.00125, null),
    ),
    ('ollama', LiveProvider.local, (280, null, null, 40, null, null)),
    (
      'deepgram',
      LiveProvider.deepgram,
      (null, null, null, null, null, 25.933313),
    ),
    (
      'speechmatics',
      LiveProvider.speechmatics,
      (null, null, null, null, null, 42.0),
    ),
    (
      'openrouter_audio',
      LiveProvider.openrouter,
      (83, null, null, 30, 0.000508, 9.2),
    ),
  ];
  for (final (fixture, provider, expected) in samples) {
    test('reads $fixture response accounting', () {
      final data =
          jsonDecode(
                File(
                  'test/fixtures/provider_usage/$fixture.json',
                ).readAsStringSync(),
              )
              as Map<String, dynamic>;
      final usage = ProviderUsage.fromResponse(provider, data);
      expect((
        usage.inputTokens,
        usage.cacheReadTokens,
        usage.cacheWriteTokens,
        usage.outputTokens,
        usage.cost,
        usage.audioSeconds,
      ), expected);
      if (fixture == 'openrouter') expect(usage.cacheSavings, 0.00005);
    });
  }

  test(
    'rate limit snapshots accept only numeric, provider-specific headers',
    () {
      final openai = ProviderUsage.fromResponse(
        LiveProvider.openai,
        const {},
        headers: const {
          'x-ratelimit-limit-requests': '300',
          'x-ratelimit-remaining-requests': '287',
          'x-ratelimit-limit-tokens': '200000',
          'x-ratelimit-remaining-tokens': 'malformed',
        },
      );
      expect(openai.rateLimits, (
        requests: 300,
        requestsRemaining: 287,
        tokens: 200000,
        tokensRemaining: null,
      ));
      final anthropic = ProviderUsage.fromResponse(
        LiveProvider.anthropic,
        const {},
        headers: const {
          'anthropic-ratelimit-tokens-limit': '40000',
          'anthropic-ratelimit-tokens-remaining': '30000',
        },
      );
      expect(anthropic.rateLimits?.tokensRemaining, 30000);
    },
  );
  for (final id in ['', 'not-a-generation', null]) {
    test('an unusable generation ID "$id" keeps the late receipt', () async {
      final credential = ProviderCredential(
        LiveProvider.openrouter,
        'fixture-late-receipt-key',
        usageScope: 'fixture-connection',
      );
      Future<ProviderUsage?> late() async => null;
      final usage = const ProviderUsage().withOpenRouterReceipt(
        credential,
        id,
        lookup: true,
        successfulBody: false,
        lateReceipt: late,
      );
      expect(usage.generation, isNull);
      expect(usage.unconfirmedCharge, isTrue);
      expect(usage.reconciliation, same(late));
      expect(usage.pendingConnectionId, 'fixture-connection');
    });
  }
}
