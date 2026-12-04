import 'dart:io';

import 'package:agp/desktop_usage.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:genkit/genkit.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  testWidgets(
    'a fresh generation is initially missing and becomes queryable under the same key',
    (tester) async {
      const key = 'ephemeral-fixture-for-propagation';
      const firstRetry = Duration(milliseconds: 250);
      final occurredAt = DateTime.utc(2026, 12, 4);
      final clock = tester.binding.clock;
      final startedAt = clock.now();
      Duration elapsed() => clock.now().difference(startedAt);
      final dir = Directory.systemTemp.createTempSync();
      var usage = DesktopUsage(dir, now: () => occurredAt, elapsed: elapsed);
      final journal = RequestJournal.create('${dir.path}/journal');
      final lookups = <Duration>[];
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        if (request.method == 'POST') {
          return http.Response(
            '{"id":"gen-propagation","error":{"code":408}}',
            408,
          );
        }
        requests.add(request);
        lookups.add(elapsed());
        return lookups.length == 1
            ? http.Response(
                '{"error":{"message":"Generation not found","code":404}}',
                404,
              )
            : http.Response('{"data":{"total_cost":0.047}}', 200);
      });

      UsageTotals totals() =>
          usage.report(from: occurredAt, through: occurredAt).total;

      try {
        final registration = LiveModelRegistration(
          ai: Genkit(),
          provider: LiveProvider.openrouter,
          credential: ProviderCredential(LiveProvider.openrouter, key),
          modelName: 'openai/gpt-5-mini',
          upstream: 'openai',
          client: client,
          beginUsage: usage.begin,
          journal: journal,
        );
        await expectLater(
          registration.generate(ModelRequest(messages: [])),
          throwsA(
            isA<AgentFailure>().having(
              (failure) => failure.code,
              'code',
              'provider_http',
            ),
          ),
        );
        expect(totals().pendingCosts, 1);
        await tester.pump(Duration.zero);
        expect(lookups, [Duration.zero]);
        expect(totals().pendingCosts, 1);
        expect(totals().cost, isNull);

        await tester.pump(firstRetry - const Duration(milliseconds: 1));
        expect(lookups, [Duration.zero]);
        await tester.pump(const Duration(milliseconds: 1));
        expect(lookups, [Duration.zero, firstRetry]);
        for (final request in requests) {
          expect(request.url.path, '/api/v1/generation');
          expect(request.url.queryParameters, {'id': 'gen-propagation'});
          expect(request.headers['authorization'], 'Bearer $key');
        }
        expect(totals().pendingCosts, 0);
        expect(totals().cost, .047);

        usage.dispose();
        usage = DesktopUsage(dir);
        expect(totals().cost, .047);
      } finally {
        client.close();
        journal.close();
        usage.dispose();
        dir.deleteSync(recursive: true);
      }
    },
  );
}
