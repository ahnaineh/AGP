import 'dart:async';
import 'dart:io';
import 'dart:convert';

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
  late DesktopController app;
  late Directory root;
  late ControlledKeyring keys;
  const key = 'round-four-openrouter-test-credential';
  setUp(() async {
    root = Directory.systemTemp.createTempSync('r4-provisional-');
    keys = ControlledKeyring();
    app = await DesktopController.open(root, providerKeyring: keys);
    await app.saveProviderProfile(
      name: 'A',
      provider: LiveProvider.openrouter,
      model: '',
      keyChange: ProfileKeyChange.remember,
      key: key,
      authorizeForSession: true,
    );
    await app.assignProviderRole(ProviderRole.chat, (
      connectionId: app.providerProfiles.single.id,
      model: 'openai/gpt-5-mini',
      upstream: 'openai',
    ));
  });
  tearDown(() async {
    await app.close();
    root.deleteSync(recursive: true);
  });
  UsageTotals total() =>
      app.usage.report(from: DateTime(2020), through: DateTime(2040)).total;
  http.Response provisional() => http.Response(
    '{"id":"gen-round4-provisional","error":{"code":408},"usage":{"cost":0}}',
    408,
  );
  http.Response finalAmount() => http.Response(
    '{"data":{"id":"gen-round4-provisional","total_cost":0.047}}',
    200,
  );

  for (final restart in [false, true]) {
    test(
      restart
          ? 'quit turns a provisional charge unknown with no lookup on startup'
          : 'a rejected response with inline zero is reconciled in session',
      () async {
        final first = Completer<void>(), answer = Completer<http.Response>();
        var newGets = 0;
        await app.ask(
          'Hello',
          client: MockClient((req) async {
            if (req.method == 'POST') return provisional();
            first.complete();
            return answer.future;
          }),
        );
        await first.future.timeout(const Duration(seconds: 1));
        final initial = total();
        expect(initial.pendingCosts, 1);
        expect(initial.cost, 0);
        expect(initial.approximateCost, isTrue);
        await http.runWithClient(
          () async {
            if (restart) {
              await app.close();
              app = await DesktopController.open(root, providerKeyring: keys);
            }
            answer.complete(finalAmount());
            await Future<void>.delayed(const Duration(milliseconds: 120));
            final result = total();
            expect(result.cost, restart ? null : .047);
            expect(result.pendingCosts, 0);
            expect(result.unknownCosts, restart ? 1 : 0);
            expect(result.approximateCost, restart);
            expect(newGets, 0);
          },
          () => MockClient((_) async {
            newGets++;
            return finalAmount();
          }),
        );
      },
    );
  }

  test('a later explicit charge on an already-seen generation supersedes an unconfirmed zero', () async {
    var posts = 0, gets = 0;
    final transport = MockClient((req) async {
      if (req.method == 'POST') {
        posts++;
        if (posts == 1) return provisional();
        return http.Response(
          jsonEncode({
            'model': 'openai/gpt-5-mini',
            'id': 'gen-round4-provisional',
            'choices': [
              {
                'finish_reason': 'stop',
                'message': {
                  'role': 'assistant',
                  'content': jsonEncode({
                    'answer': 'Recorded.',
                    'citations': <Object>[],
                  }),
                },
              },
            ],
            'usage': {'cost': .047, 'prompt_tokens': 8, 'completion_tokens': 3},
          }),
          200,
        );
      }
      return ++gets == 1 ? http.Response('{}', 403) : finalAmount();
    });
    await app.ask('First request', client: transport);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    await app.ask('Retry request', client: transport);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    final result = total();
    expect(result.requests, 2);
    expect(result.cost, .047);
  });
}
