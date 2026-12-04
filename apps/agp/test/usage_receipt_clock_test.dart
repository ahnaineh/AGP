import 'dart:io';

import 'package:agp/desktop_usage.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  final credential = ProviderCredential(
    LiveProvider.openrouter,
    'fixture-monotonic-key',
    usageScope: 'fixture-connection',
  );
  late DesktopUsage ledger;
  late Directory dir;
  late DateTime wall;

  void open(WidgetTester tester) {
    final start = tester.binding.clock.now();
    wall = DateTime(2026, 12, 4);
    dir = Directory.systemTemp.createTempSync();
    ledger = DesktopUsage(
      dir,
      now: () => wall,
      elapsed: () => tester.binding.clock.now().difference(start),
    );
  }

  void close() {
    ledger.dispose();
    dir.deleteSync(recursive: true);
  }

  void dispatch(String id, MockClient client) {
    ledger.begin(
      LiveProvider.openrouter,
      'openai/gpt-5-mini',
      UsageFeature.chat,
    )!(
      false,
      const ProviderUsage().withOpenRouterReceipt(
        credential,
        id,
        lookup: true,
        successfulBody: false,
        transport: client,
      ),
    );
  }

  UsageTotals total() =>
      ledger.report(from: DateTime(2020), through: DateTime(2040)).total;

  testWidgets('64 receipts share a one-hour connection cooldown', (
    tester,
  ) async {
    open(tester);
    addTearDown(close);
    var gets = 0, active = 0, peak = 0;
    final client = MockClient((_) async {
      active++;
      if (active > peak) peak = active;
      final first = ++gets == 1;
      await Future<void>.delayed(const Duration(milliseconds: 1));
      active--;
      return first
          ? http.Response('{}', 429, headers: {'retry-after': '3600'})
          : http.Response('{"data":{"total_cost":0.047}}', 200);
    });
    addTearDown(client.close);
    for (var i = 0; i < 64; i++) {
      dispatch('gen-shared-$i', client);
    }
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump(const Duration(minutes: 59, seconds: 59));
    expect(gets, 1);
    expect(total().pendingCosts, 64);
    await tester.pump(const Duration(seconds: 2));
    expect(gets, 65);
    expect(peak, 1);
    expect(total().cost, closeTo(64 * .047, 1e-9));
  });

  testWidgets(
    'wall-clock jumps do not change retry timing or discard a billed cost',
    (tester) async {
      open(tester);
      addTearDown(close);
      var gets = 0;
      final client = MockClient((_) async {
        if (++gets == 1) {
          wall = wall.subtract(const Duration(hours: 48));
          return http.Response('{}', 429, headers: {'retry-after': '1'});
        }
        wall = wall.add(const Duration(hours: 73));
        return http.Response('{"data":{"total_cost":0.047}}', 200);
      });
      addTearDown(client.close);
      dispatch('gen-wall-jump', client);
      await tester.pump(const Duration(milliseconds: 999));
      expect(gets, 1);
      await tester.pump(const Duration(milliseconds: 1));
      expect(gets, 2);
      expect(total().cost, .047);
    },
  );

  for (final status in [401, 403]) {
    testWidgets(
      '12 HTTP $status receipts send one lookup each without retries',
      (tester) async {
        open(tester);
        addTearDown(close);
        final ids = <String>[];
        final client = MockClient((request) async {
          ids.add(request.url.queryParameters['id']!);
          return http.Response('{}', status);
        });
        addTearDown(client.close);
        final expected = List.generate(12, (i) => 'gen-auth-$i');
        for (final id in expected) {
          dispatch(id, client);
        }

        await tester.pump(const Duration(hours: 1));
        expect(ids, unorderedEquals(expected));
        expect(total().pendingCosts, 0);
        expect(total().unknownCosts, 12);
        expect(total().cost, isNull);
      },
    );
  }

  testWidgets('404 only becomes final after 60 seconds since dispatch', (
    tester,
  ) async {
    open(tester);
    addTearDown(close);
    var gets = 0;
    final client = MockClient((_) async {
      gets++;
      return http.Response('{}', 404);
    });
    addTearDown(client.close);
    dispatch('gen-not-found-yet', client);
    await tester.pump(const Duration(seconds: 59, milliseconds: 999));
    expect(gets, greaterThan(1));
    expect(total().pendingCosts, 1);
    await tester.pump(const Duration(milliseconds: 1));
    expect(total().unknownCosts, 1);
    expect(total().pendingCosts, 0);
  });
}
