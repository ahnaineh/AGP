import 'dart:async';
import 'dart:io';

import 'package:agp/desktop_openrouter.dart';
import 'package:agp/desktop_provider_profiles.dart';
import 'package:agp/desktop_speech_provider.dart';
import 'package:agp/desktop_usage.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Edge cases reported in issue #108.
void main() {
  const key = 'fixture-shared-router-key';
  final credential = ProviderCredential(
    LiveProvider.openrouter,
    key,
    usageScope: 'connection-a',
  );
  late DesktopUsage ledger;
  late Directory dir;

  void open(WidgetTester tester) {
    final start = tester.binding.clock.now();
    dir = Directory.systemTemp.createTempSync('agp-usage-edges-');
    ledger = DesktopUsage(
      dir,
      now: () => DateTime(2026, 12, 4),
      elapsed: () => tester.binding.clock.now().difference(start),
    );
  }

  void close() {
    ledger.dispose();
    dir.deleteSync(recursive: true);
  }

  void dispatch(
    String id,
    http.Client client, {
    ProviderCredential? through,
    ProviderUsage usage = const ProviderUsage(),
    bool success = false,
    bool lookup = true,
    bool successfulBody = false,
  }) {
    ledger.begin(
      LiveProvider.openrouter,
      'openai/gpt-5-mini',
      UsageFeature.chat,
    )!(
      success,
      usage.withOpenRouterReceipt(
        through ?? credential,
        id,
        lookup: lookup,
        successfulBody: successfulBody,
        transport: client,
      ),
    );
  }

  UsageTotals total() =>
      ledger.report(from: DateTime(2020), through: DateTime(2040)).total;

  testWidgets('a 429 without Retry-After backs off every pending receipt', (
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
          ? http.Response('{}', 429)
          : http.Response('{"data":{"total_cost":0.047}}', 200);
    });
    addTearDown(client.close);
    for (var i = 0; i < 64; i++) {
      dispatch('gen-no-header-$i', client);
    }
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump(const Duration(milliseconds: 240));
    expect(gets, 1);
    expect(total().pendingCosts, 64);
    for (var i = 0; i < 200; i++) {
      await tester.pump(const Duration(milliseconds: 5));
    }
    expect(gets, 65);
    expect(peak, 1);
    expect(total().cost, closeTo(64 * .047, 1e-9));
  });

  testWidgets(
    'deleting one of two connections on a key keeps the other duplicate',
    (tester) async {
      open(tester);
      addTearDown(close);
      final viaA = <String>[], viaB = <String>[];
      final clientA = MockClient((r) async {
        viaA.add(r.url.queryParameters['id']!);
        return http.Response('{"data":{"total_cost":0.047}}', 200);
      });
      final clientB = MockClient((r) async {
        viaB.add(r.url.queryParameters['id']!);
        return http.Response('{"data":{"total_cost":0.047}}', 200);
      });
      addTearDown(clientA.close);
      addTearDown(clientB.close);
      final b = ProviderCredential(
        LiveProvider.openrouter,
        key,
        usageScope: 'connection-b',
      );
      dispatch('gen-shared-key', clientA);
      dispatch(
        'gen-shared-key',
        clientB,
        through: b,
        usage: const ProviderUsage(cost: .02),
      );
      ledger.connectionDeleted('connection-a');
      expect(total().pendingCosts, 1);
      expect(total().unknownCosts, 0);
      expect(total().cost, .02);

      await tester.pump(const Duration(seconds: 1));
      expect(viaA, isEmpty);
      expect(viaB, ['gen-shared-key']);
      expect(total().pendingCosts, 0);
      expect(total().cost, .047);
    },
  );

  testWidgets('a later 408 duplicate never reopens a confirmed charge', (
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
    dispatch(
      'gen-confirmed',
      client,
      usage: const ProviderUsage(cost: .047),
      success: true,
      lookup: false,
      successfulBody: true,
    );
    dispatch('gen-confirmed', client);
    expect(total().pendingCosts, 0);
    expect(total().approximateCost, isFalse);
    await tester.pump(const Duration(minutes: 2));
    expect(gets, 0);
    ledger.connectionDeleted('connection-a');
    expect(total().cost, .047);

    ledger.dispose();
    ledger = DesktopUsage(dir);
    expect(total().cost, .047);
    expect(total().unknownCosts, 0);
  });

  testWidgets('deleted connection IDs are not retained once idle', (
    tester,
  ) async {
    open(tester);
    addTearDown(close);
    final client = MockClient((_) async => http.Response('{}', 404));
    addTearDown(client.close);
    for (var i = 0; i < 100; i++) {
      ledger.connectionDeleted('deleted-$i');
    }
    expect(ledger.retainedDeletedConnections, 0);

    // A request that was in flight still discards its late completion.
    final complete = ledger.begin(
      LiveProvider.openrouter,
      'openai/gpt-5-mini',
      UsageFeature.chat,
    )!;
    ledger.connectionDeleted('connection-a');
    expect(ledger.retainedDeletedConnections, 1);
    complete(
      false,
      const ProviderUsage().withOpenRouterReceipt(
        credential,
        'gen-after-delete',
        lookup: true,
        successfulBody: false,
        transport: client,
      ),
    );
    expect(total().pendingCosts, 0);
    expect(ledger.retainedDeletedConnections, 0);
  });

  for (final header in ['', 'not-a-generation']) {
    test(
      'a late body recovers the charge after a "$header" generation header',
      () async {
        final dir = Directory.systemTemp.createTempSync('agp-late-header-');
        final ledger = DesktopUsage(dir);
        final audio = File('${dir.path}/fixture.wav')
          ..writeAsBytesSync(List.filled(44, 0));
        addTearDown(() {
          ledger.dispose();
          dir.deleteSync(recursive: true);
        });
        final body = StreamController<List<int>>();
        final lookups = <String>[];
        final session = SessionProvider(
          LiveProvider.openrouter,
          'openai/whisper-large-v3',
          'local-only-audio-accounting-fixture',
          upstream: 'openai',
        );
        final client = MockClient.streaming((request, _) async {
          if (request.method == 'POST') {
            return http.StreamedResponse(
              body.stream,
              200,
              headers: {'x-generation-id': header},
            );
          }
          lookups.add(request.url.queryParameters['id']!);
          return http.StreamedResponse(
            Stream.value('{"data":{"total_cost":0.047}}'.codeUnits),
            200,
          );
        });
        await runZoned(
          () async {
            await expectLater(
              transcribeOpenRouter(
                session,
                audio,
                client: client,
                beginUsage: ledger.begin,
                audioSeconds: 5,
              ),
              throwsA(isA<SpeechFailure>()),
            );
            body
              ..add(
                '{"id":"gen-late-body","usage":{"cost":0.047},"text":"","words":[]}'
                    .codeUnits,
              )
              ..close();
            await Future<void>.delayed(const Duration(milliseconds: 100));
          },
          zoneSpecification: ZoneSpecification(
            createTimer: (zone, parent, self, duration, callback) =>
                parent.createTimer(
                  self,
                  duration == const Duration(minutes: 5)
                      ? const Duration(milliseconds: 30)
                      : duration,
                  callback,
                ),
          ),
        );
        final total = ledger
            .report(from: DateTime(2020), through: DateTime(2040))
            .total;
        expect(lookups, ['gen-late-body']);
        expect(total.pendingCosts, 0);
        expect(total.cost, .047);
      },
    );
  }
}
