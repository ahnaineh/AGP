import 'dart:io';

import 'package:agp/desktop_usage.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:genkit/genkit.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  const generationId = 'gen-session-receipt';
  final fixtureStart = DateTime.now().toUtc();
  late DateTime clock;
  late Directory workspace;
  late DesktopUsage ledger;
  late RequestJournal journal;

  setUp(() {
    clock = fixtureStart;
    workspace = Directory.systemTemp.createTempSync();
    ledger = DesktopUsage(workspace, now: () => clock);
    journal = RequestJournal.create('${workspace.path}/journal');
  });
  tearDown(() {
    ledger.dispose();
    journal.close();
    workspace.deleteSync(recursive: true);
  });

  Row saved() {
    final db = sqlite3.open('${workspace.path}/${DesktopUsage.fileName}');
    try {
      return db.select('SELECT * FROM provider_usage').single;
    } finally {
      db.close();
    }
  }

  Future<void> dispatch(
    http.Response Function() lookup, {
    String? scope,
  }) async {
    final client = MockClient((r) async {
      if (r.method == 'POST') {
        return http.Response('{"id":"$generationId"}', 408);
      }
      return lookup();
    });
    addTearDown(client.close);
    final registration = LiveModelRegistration(
      ai: Genkit(),
      provider: LiveProvider.openrouter,
      credential: ProviderCredential(
        LiveProvider.openrouter,
        'fixture-session-key-receipt',
        usageScope: scope,
      ),
      journal: journal,
      modelName: 'openai/gpt-5-mini',
      upstream: 'openai',
      client: client,
      beginUsage: ledger.begin,
    );
    await expectLater(
      registration.generate(ModelRequest(messages: [])),
      throwsA(isA<AgentFailure>()),
    );
    await Future<void>.delayed(const Duration(milliseconds: 80));
  }

  test('a settled session-only receipt drops its raw generation ID', () async {
    await dispatch(() => http.Response('{"data":{"total_cost":0.047}}', 200));
    for (final file in workspace.listSync().whereType<File>()) {
      expect(
        String.fromCharCodes(file.readAsBytesSync()),
        isNot(contains(generationId)),
      );
    }
    ledger.dispose();
    ledger = DesktopUsage(workspace, now: () => clock);
    final total = ledger.report(from: clock, through: clock).total;
    expect(total.cost, .047);
    expect(saved()['generation_id'], isNull);
  });

  test('a missing generation ends pending without a retry', () async {
    var gets = 0;
    await dispatch(() {
      gets++;
      return http.Response('{}', 404);
    });
    final total = ledger.report(from: clock, through: clock).total;
    expect(total.unknownCosts, 1);
    expect(total.pendingCosts, 0);
    expect(gets, 1);
  });

  test(
    'a pending generation expires after 24 hours without another lookup',
    () async {
      final credential = ProviderCredential(
        LiveProvider.openrouter,
        'fixture-session-key-receipt',
        usageScope: 'saved-connection',
      );
      await ledger.resumePendingOpenRouter((_) async => credential);
      await dispatch(
        () => http.Response('{}', 429, headers: {'retry-after': '3600'}),
        scope: 'saved-connection',
      );
      final dispatched = clock;
      expect(
        ledger.report(from: dispatched, through: clock).total.pendingCosts,
        1,
      );

      ledger.dispose();
      clock = clock.add(const Duration(hours: 24));
      ledger = DesktopUsage(workspace, now: () => clock);
      var gets = 0;
      final client = MockClient((_) async {
        gets++;
        return http.Response('{"data":{"total_cost":0.047}}', 200);
      });
      addTearDown(client.close);
      await ledger.resumePendingOpenRouter(
        (_) async => credential,
        transport: client,
      );
      final total = ledger.report(from: dispatched, through: clock).total;
      expect(total.pendingCosts, 0);
      expect(total.unknownCosts, 1);
      expect(gets, 0);
    },
  );

  for (final (label, header, delay) in [
    ('numeric', '86400', const Duration(hours: 1)),
    (
      'HTTP date',
      HttpDate.format(fixtureStart.add(const Duration(days: 2))),
      const Duration(hours: 1),
    ),
    (
      'overflowing',
      '9999999999999999999999999999999999999999',
      const Duration(milliseconds: 250),
    ),
    ('invalid', 'not a date', const Duration(milliseconds: 250)),
  ]) {
    test('$label Retry-After is clamped or falls back to backoff', () async {
      await dispatch(
        () => http.Response('{}', 429, headers: {'retry-after': header}),
      );
      final next =
          saved().entries
                  .where((cell) => cell.key == 'next_attempt_at')
                  .firstOrNull
                  ?.value
              as int?;
      expect(next, clock.add(delay).millisecondsSinceEpoch);
    });
  }
}
