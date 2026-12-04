import 'dart:io';

import 'package:agp/desktop_usage.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:genkit/genkit.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('a fresh generation is initially missing and becomes queryable under the same key', () async {
    final dir = Directory.systemTemp.createTempSync();
    var usage = DesktopUsage(dir);
    final journal = RequestJournal.create('${dir.path}/journal');
    final elapsed = Stopwatch()..start();
    final times = <int>[];
    http.Response generation() => elapsed.elapsedMilliseconds < 450
        ? http.Response(
            '{"error":{"message":"Generation not found","code":404}}',
            404,
          )
        : http.Response('{"data":{"total_cost":0.047}}', 200);
    final client = MockClient((r) async {
      if (r.method == 'POST') {
        return http.Response(
          '{"id":"gen-propagation","error":{"code":408}}',
          408,
        );
      }
      times.add(elapsed.elapsedMilliseconds);
      return generation();
    });
    try {
      final reg = LiveModelRegistration(
        ai: Genkit(),
        provider: LiveProvider.openrouter,
        credential: ProviderCredential(
          LiveProvider.openrouter,
          'ephemeral-fixture-for-propagation',
        ),
        modelName: 'openai/gpt-5-mini',
        upstream: 'openai',
        client: client,
        beginUsage: usage.begin,
        journal: journal,
      );
      await expectLater(
        reg.generate(ModelRequest(messages: [])),
        throwsA(isA<AgentFailure>()),
      );
      await Future<void>.delayed(const Duration(milliseconds: 1850));
      usage.dispose();
      usage = DesktopUsage(dir);
      final t = usage
          .report(from: DateTime(2020), through: DateTime(2040))
          .total;
      expect(t.cost, .047);
      expect(times, hasLength(greaterThan(1)));
    } finally {
      client.close();
      journal.close();
      usage.dispose();
      dir.deleteSync(recursive: true);
    }
  });
}
