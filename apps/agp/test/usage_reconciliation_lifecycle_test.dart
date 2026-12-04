import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_provider_profiles.dart';
import 'package:agp/desktop_usage.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqlite3/sqlite3.dart';

import 'desktop_provider_profiles_test.dart' show ControlledKeyring;

const firstKey = 'gate-fixture-original-openrouter';
const secondKey = 'gate-fixture-unrelated-openrouter';
const gen = 'gen-round4-controller-receipt';
http.Response failedInference() => http.Response(
  jsonEncode({
    'id': gen,
    'error': {'code': 422},
  }),
  422,
);
http.Response delayedReceipt(String seconds) =>
    http.Response('{}', 429, headers: {'retry-after': seconds});
http.Response billed() => http.Response('{"data":{"total_cost":0.047}}', 200);

Future<void> waitFor(bool Function() condition) async {
  final clock = Stopwatch()..start();
  while (!condition() && clock.elapsed < const Duration(seconds: 4)) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(
    condition(),
    isTrue,
    reason: 'Timed out waiting for the scripted state',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DesktopController app;
  late Directory directory;
  late ControlledKeyring ring;
  late String a, b;
  final waits = <int>[];
  setUp(() async {
    waits.clear();
    directory = Directory.systemTemp.createTempSync('r4-saved-');
    ring = ControlledKeyring();
    app = await DesktopController.open(directory, providerKeyring: ring);
    for (final (label, key) in [('A', firstKey), ('B', secondKey)]) {
      await app.saveProviderProfile(
        name: label,
        provider: LiveProvider.openrouter,
        model: '',
        keyChange: ProfileKeyChange.remember,
        key: key,
        authorizeForSession: true,
      );
    }
    a = app.providerProfiles.firstWhere((p) => p.name == 'A').id;
    b = app.providerProfiles.firstWhere((p) => p.name == 'B').id;
    await app.assignProviderRole(ProviderRole.chat, (
      connectionId: a,
      model: 'openai/gpt-5-mini',
      upstream: 'openai',
    ));
  });
  tearDown(() async {
    await app.close();
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });
  UsageTotals total() =>
      app.usage.report(from: DateTime(2020), through: DateTime(2040)).total;
  Future<void> ask(MockClient transport) async {
    await app.ask('Hello', client: transport);
    expect(total().requests, 1);
    expect(total().failures, 1);
  }

  Future<void> reopen() async {
    await app.close();
    app = await DesktopController.open(directory, providerKeyring: ring);
  }

  Future<void> leavePending() async {
    await ask(
      MockClient((request) async {
        if (request.method == 'POST') return failedInference();
        expect(request.headers['authorization'], 'Bearer $firstKey');
        return delayedReceipt('3600');
      }),
    );
    expect(total().pendingCosts, 1);
  }

  int? scheduledAttempt() {
    final db = sqlite3.open('${directory.path}/${DesktopUsage.fileName}');
    try {
      return db
              .select(
                "SELECT next_attempt_at FROM provider_usage WHERE state = 'reconciling'",
              )
              .single['next_attempt_at']
          as int?;
    } finally {
      db.close();
    }
  }

  Future<void> reopenAfterCooldown() async {
    await app.close();
    final db = sqlite3.open('${directory.path}/${DesktopUsage.fileName}');
    try {
      // Advance the eligibility of the fixture without waiting an hour.
      db.execute(
        "UPDATE provider_usage SET next_attempt_at = 0 WHERE state = 'reconciling'",
      );
    } finally {
      db.close();
    }
    app = await DesktopController.open(directory, providerKeyring: ring);
  }

  test(
    'deleting a saved connection during backoff stops new authenticated GETs',
    () async {
      final calls = <String?>[];
      await ask(
        MockClient((r) async {
          if (r.method == 'POST') return failedInference();
          calls.add(r.headers['authorization']);
          return delayedReceipt('1');
        }),
      );
      await waitFor(() => calls.isNotEmpty);
      expect(calls, ['Bearer $firstKey']);
      await app.assignProviderRole(ProviderRole.chat, (
        connectionId: b,
        model: 'openai/gpt-5-mini',
        upstream: 'openai',
      ));
      await app.deleteProviderProfile(a);
      expect(total().unknownCosts, 1);
      expect(total().pendingCosts, 0);
      expect(ring.items.containsValue(firstKey), false);
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      expect(calls, ['Bearer $firstKey']);
    },
  );

  test('deleting a saved connection before startup does not substitute another key', () async {
    await leavePending();
    await app.assignProviderRole(ProviderRole.chat, (
      connectionId: b,
      model: 'openai/gpt-5-mini',
      upstream: 'openai',
    ));
    await app.deleteProviderProfile(a);
    var gets = 0;
    await http.runWithClient(
      () async {
        await reopen();
        expect(total().unknownCosts, 1);
        expect(gets, 0);
      },
      () => MockClient((_) async {
        gets++;
        return billed();
      }),
    );
  });

  test('Retry-After 3600 survives restart without an early lookup', () async {
    final dispatched = DateTime.now().millisecondsSinceEpoch;
    await ask(
      MockClient((r) async {
        if (r.method == 'POST') return failedInference();
        waits.add(DateTime.now().millisecondsSinceEpoch);
        return delayedReceipt('3600');
      }),
    );
    await waitFor(() => waits.isNotEmpty);
    await waitFor(() => (scheduledAttempt() ?? 0) - dispatched >= 3600000);
    final original = scheduledAttempt();
    await http.runWithClient(
      () async {
        await reopen();
        await Future<void>.delayed(const Duration(milliseconds: 120));
        expect(total().pendingCosts, 1);
        expect(scheduledAttempt(), original);
        expect(waits, hasLength(1));
        await reopenAfterCooldown();
        await waitFor(() => total().pendingCosts == 0);
        expect(total().cost, .047);
      },
      () => MockClient((r) async {
        expect(r.headers['authorization'], 'Bearer $firstKey');
        waits.add(DateTime.now().millisecondsSinceEpoch);
        return billed();
      }),
    );
  });

  test(
    'a temporarily locked keyring does not discard the only pending receipt',
    () async {
      await leavePending();
      var gets = 0;
      await http.runWithClient(
        () async {
          ring.readProblem = KeyringProblem.locked;
          await reopenAfterCooldown();
          await waitFor(() => (scheduledAttempt() ?? 0) > 0);
          expect(total().pendingCosts, 1);
          expect(total().unknownCosts, 0);
          expect(gets, 0);
          ring.readProblem = null;
          await reopenAfterCooldown();
          await waitFor(() => total().pendingCosts == 0);
          expect(total().cost, .047);
          expect(gets, 1);
        },
        () => MockClient((_) async {
          gets++;
          return billed();
        }),
      );
    },
  );
}
