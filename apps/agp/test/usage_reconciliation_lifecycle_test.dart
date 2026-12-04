import 'dart:async';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_provider_profiles.dart';
import 'package:agp/desktop_usage.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'desktop_provider_profiles_test.dart' show ControlledKeyring;

class _HeldLookup extends http.BaseClient {
  final started = Completer<void>();
  final released = Completer<void>();
  bool aborted = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    await request.finalize().drain<void>();
    if (request.method == 'POST') {
      return http.StreamedResponse(
        Stream.value('{"id":"gen-held-lookup","error":{"code":408}}'.codeUnits),
        408,
      );
    }
    started.complete();
    if (request case http.Abortable(:final abortTrigger?)) {
      await Future.any([
        abortTrigger.then((_) => aborted = true),
        released.future,
      ]);
    } else {
      await released.future;
    }
    return http.StreamedResponse(const Stream.empty(), 499);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const saved = 'fixture-remembered-for-usage';
  const other = 'fixture-user-entered-key';
  const id = 'gen-which-connection';
  late Directory dir;
  late ControlledKeyring ring;
  late DesktopController app;
  late String profile;
  UsageTotals totals() =>
      app.usage.report(from: DateTime(2020), through: DateTime(2040)).total;
  String kind(http.Request r) => r.headers['authorization'] == 'Bearer $saved'
      ? 'remembered'
      : r.headers['authorization'] == 'Bearer $other'
      ? 'replacement'
      : 'other';
  http.Response timedOut() =>
      http.Response('{"id":"$id","error":{"code":408}}', 408);
  http.Response available() =>
      http.Response('{"data":{"total_cost":0.047}}', 200);
  setUp(() async {
    dir = Directory.systemTemp.createTempSync();
    ring = ControlledKeyring();
    app = await DesktopController.open(dir, providerKeyring: ring);
    await app.saveProviderProfile(
      name: 'Router',
      provider: LiveProvider.openrouter,
      model: '',
      keyChange: ProfileKeyChange.remember,
      key: saved,
      authorizeForSession: true,
    );
    profile = app.providerProfiles.single.id;
    await app.assignProviderRole(ProviderRole.chat, (
      connectionId: profile,
      model: 'openai/gpt-5-mini',
      upstream: 'openai',
    ));
  });
  tearDown(() async {
    await app.close();
    dir.deleteSync(recursive: true);
  });

  test('a session override with a remembered connection looks up its own generation', () async {
    await app.disconnectConnection(profile);
    await app.authorizeConnection(profile, sessionKey: other);
    final trace = <String>[];
    await app.ask(
      'Hello',
      client: MockClient((r) async {
        final who = kind(r);
        trace.add('${r.method} $who');
        if (r.method == 'POST') return timedOut();
        return who == 'replacement'
            ? available()
            : http.Response('{"error":{"code":404}}', 404);
      }),
    );
    await Future<void>.delayed(const Duration(milliseconds: 150));
    final t = totals();
    expect(trace, ['POST replacement', 'GET replacement']);
    expect(t.cost, .047);
  });

  test(
    'rotation leaves an existing receipt on the exact dispatch key',
    () async {
      final first = Completer<void>();
      final trace = <String>[];
      await app.ask(
        'Hello',
        client: MockClient((r) async {
          final who = kind(r);
          trace.add('${r.method} $who');
          if (r.method == 'POST') return timedOut();
          if (!first.isCompleted) {
            first.complete();
            return http.Response('{}', 429, headers: {'retry-after': '1'});
          }
          return who == 'remembered' ? available() : http.Response('{}', 403);
        }),
      );
      await first.future.timeout(const Duration(seconds: 3));
      await app.saveProviderProfile(
        id: profile,
        name: 'Router',
        provider: LiveProvider.openrouter,
        model: '',
        keyChange: ProfileKeyChange.remember,
        key: other,
        authorizeForSession: false,
      );
      await Future<void>.delayed(const Duration(milliseconds: 1350));
      final t = totals();
      expect(trace, ['POST remembered', 'GET remembered', 'GET remembered']);
      expect(t.cost, .047);
    },
  );

  test(
    'deleting a connection during backoff abandons its receipt immediately',
    () async {
      final first = Completer<void>();
      var gets = 0;
      final client = MockClient((r) async {
        if (r.method == 'POST') return timedOut();
        gets++;
        if (!first.isCompleted) first.complete();
        return http.Response('{}', 429, headers: {'retry-after': '1'});
      });
      addTearDown(client.close);
      await app.ask('Hello', client: client);
      await first.future.timeout(const Duration(seconds: 3));
      await app.assignProviderRole(ProviderRole.chat, null);
      await app.deleteProviderProfile(profile);
      expect(totals().unknownCosts, 1);
      expect(totals().pendingCosts, 0);
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      expect(gets, 1);
    },
  );
  test('deleting a connection aborts its in-flight lookup', () async {
    final client = _HeldLookup();
    addTearDown(() {
      client.released.complete();
      client.close();
    });
    await app.ask('Hello', client: client);
    await client.started.future.timeout(const Duration(seconds: 2));
    await app.assignProviderRole(ProviderRole.chat, null);
    await app.deleteProviderProfile(profile);
    expect(totals().unknownCosts, 1);
    expect(client.aborted, isTrue);
  });
}
