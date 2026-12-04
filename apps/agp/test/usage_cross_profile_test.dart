import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_provider_profiles.dart';
import 'package:agp/desktop_usage.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'desktop_provider_profiles_test.dart' show ControlledKeyring;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'an ID reappears from the same account on a replacement connection',
    () async {
      final dir = Directory.systemTemp.createTempSync(),
          ring = ControlledKeyring();
      var app = await DesktopController.open(dir, providerKeyring: ring);
      const key = 'same-account-same-fixture-token';
      const gen = 'gen-returned-by-duplicate';
      try {
        for (final name in ['A', 'B']) {
          await app.saveProviderProfile(
            name: name,
            provider: LiveProvider.openrouter,
            model: '',
            keyChange: ProfileKeyChange.remember,
            key: key,
            authorizeForSession: true,
          );
        }
        final a = app.providerProfiles.first.id,
            b = app.providerProfiles.last.id;
        Future<void> route(String id) => app.assignProviderRole(
          ProviderRole.chat,
          (connectionId: id, model: 'openai/gpt-5-mini', upstream: 'openai'),
        );
        UsageTotals t() => app.usage
            .report(from: DateTime(2020), through: DateTime(2040))
            .total;
        await route(a);
        var firstGets = 0;
        await app.ask(
          'First attempt',
          client: MockClient((r) async {
            expect(r.headers['authorization'], 'Bearer $key');
            if (r.method == 'POST') {
              return http.Response(
                '{"id":"$gen","error":{"code":408},"usage":{"cost":0}}',
                408,
              );
            }
            firstGets++;
            return http.Response('{}', 429, headers: {'retry-after': '3600'});
          }),
        );
        await Future<void>.delayed(const Duration(milliseconds: 60));
        expect(firstGets, 1);
        await route(b);
        await app.deleteProviderProfile(a);
        expect(t().unknownCosts, 1);
        await app.close();
        app = await DesktopController.open(dir, providerKeyring: ring);
        await app.authorizeConnection(b);
        var gets = 0;
        final client = MockClient((r) async {
          expect(r.headers['authorization'], 'Bearer $key');
          if (r.method == 'POST') {
            return http.Response(
              '{"id":"$gen","error":{"code":408},"usage":{"cost":0.02}}',
              408,
            );
          }
          gets++;
          return http.Response('{"data":{"total_cost":0.047}}', 200);
        });
        await app.ask('Retry on replacement connection', client: client);
        await Future<void>.delayed(const Duration(milliseconds: 90));
        expect(gets, 1);
        final finalT = t();
        expect(finalT.requests, 2);
        expect(finalT.unknownCosts, 0);
        expect(finalT.cost, .047);
      } finally {
        await app.close();
        dir.deleteSync(recursive: true);
      }
    },
  );
}
