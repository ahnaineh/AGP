import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_agent_actions.dart';
import 'package:agp/desktop_usage.dart';
import 'package:agp/desktop_provider_profiles.dart'
    show
        KeyringProblem,
        ProviderKeyringException,
        isProviderKeySlot,
        newProviderKeySlot;
import 'package:agp/desktop_web_search.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

import 'desktop_provider_profiles_test.dart' show ControlledKeyring;

http.Client _tavily({int status = 200, double credits = 1}) =>
    MockClient((request) async {
      expect(request.headers['authorization'], 'Bearer tvly-test');
      return http.Response(
        jsonEncode({
          'results': [
            {'url': 'https://example.com/a', 'title': 'A', 'content': 'Body'},
          ],
          'usage': {'credits': credits},
        }),
        status,
      );
    });

/// The slot rule of windows/runner/provider_keyring.cpp (ValidSlot) and
/// linux/runner/provider_keyring.cc: an optional `transcription-` prefix,
/// then exactly 32 lowercase hex characters. Others fail as "unavailable".
bool _nativeSlot(String slot) {
  final hex = slot.startsWith('transcription-') ? slot.substring(14) : slot;
  return RegExp(r'^[0-9a-f]{32}$').hasMatch(hex);
}

class _NativeRulesKeyring extends ControlledKeyring {
  void _check(String id) {
    if (!_nativeSlot(id)) {
      throw ProviderKeyringException(KeyringProblem.unavailable);
    }
  }

  @override
  Future<String> read(String id) {
    _check(id);
    return super.read(id);
  }

  @override
  Future<void> write(String id, String key) {
    _check(id);
    return super.write(id, key);
  }

  @override
  Future<void> remove(String id) {
    _check(id);
    return super.remove(id);
  }
}

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('agp-web-'));
  tearDown(() => dir.delete(recursive: true));

  group('setting', () {
    test('defaults to Ask first and offers nothing without a key', () async {
      final search = DesktopWebSearch(dir, keyring: ControlledKeyring());
      expect(search.mode, WebSearchMode.ask);
      expect(search.hasKey, isFalse);
      expect(await search.accessFor(), isNull);
    });

    test('all three modes gate the chat tool', () async {
      final keyring = ControlledKeyring();
      final search = DesktopWebSearch(dir, keyring: keyring);
      await search.saveKey('tvly-test');
      expect(keyring.items.values, ['tvly-test']);

      expect((await search.accessFor())!.askFirst, isTrue);
      await search.setMode(WebSearchMode.allowed);
      expect((await search.accessFor())!.askFirst, isFalse);
      await search.setMode(WebSearchMode.disabled);
      expect(await search.accessFor(), isNull);
    });

    test('mode and key slot persist; the key never touches the file', () async {
      final keyring = ControlledKeyring();
      final first = DesktopWebSearch(dir, keyring: keyring);
      await first.saveKey(' tvly-test ');
      await first.setMode(WebSearchMode.allowed);
      final file = File(p.join(dir.path, DesktopWebSearch.fileName));
      expect(file.readAsStringSync(), isNot(contains('tvly-test')));

      final reopened = DesktopWebSearch(dir, keyring: keyring);
      expect(reopened.mode, WebSearchMode.allowed);
      expect(reopened.hasKey, isTrue);
      expect(webSearchKeySlots(dir), keyring.items.keys.toSet());

      await reopened.removeKey();
      expect(keyring.items, isEmpty);
      expect(await reopened.accessFor(), isNull);
    });

    test('the key persists in a keyring that enforces native slots', () async {
      expect(_nativeSlot(newProviderKeySlot()), isTrue);
      expect(isProviderKeySlot('web-search-${'a' * 24}'), isFalse);
      final keyring = _NativeRulesKeyring();
      final first = DesktopWebSearch(dir, keyring: keyring);
      await first.saveKey('tvly-test');
      expect(first.keyForSessionOnly, isFalse, reason: '${first.notice}');
      expect(keyring.items.keys.single, predicate<String>(_nativeSlot));

      final reopened = DesktopWebSearch(dir, keyring: keyring);
      expect(reopened.hasKey, isTrue);
      final access = await reopened.accessFor();
      expect(access, isNotNull);
      expect(reopened.notice, isNull);
    });

    test('a slot the keyring would reject is ignored on load', () async {
      File(p.join(dir.path, DesktopWebSearch.fileName)).writeAsStringSync(
        jsonEncode({'version': 1, 'mode': 'ask', 'slot': 'web-search-ab12'}),
      );
      final search = DesktopWebSearch(dir, keyring: _NativeRulesKeyring());
      expect(search.hasKey, isFalse);
      expect(webSearchKeySlots(dir), isEmpty);
    });

    test('a locked keyring keeps the key for this session only', () async {
      final keyring = ControlledKeyring()
        ..writeProblem = KeyringProblem.unavailable;
      final search = DesktopWebSearch(dir, keyring: keyring);
      await search.saveKey('tvly-test');
      expect(search.keyForSessionOnly, isTrue);
      expect(search.notice, contains('until Duo closes'));
      expect(await search.accessFor(), isNotNull);
    });

    test('rejects a pasted key with spaces', () async {
      final search = DesktopWebSearch(dir, keyring: ControlledKeyring());
      expect(() => search.saveKey('tvly one'), throwsFormatException);
    });
  });

  test('each search is a ledger row with credits and estimated cost', () async {
    final ledger = DesktopUsage(dir);
    addTearDown(ledger.close);
    final search = DesktopWebSearch(
      dir,
      keyring: ControlledKeyring(),
      client: _tavily(credits: 2),
    );
    await search.saveKey('tvly-test');
    final access = (await search.accessFor(ledger: ledger))!;
    final response = await access.provider.search('rates');
    expect(response.hits.single.url.host, 'example.com');

    final report = await ledger.reportAsync(
      from: DateTime.now().subtract(const Duration(days: 1)),
      through: DateTime.now().add(const Duration(days: 1)),
    );
    final tavily = report.providers[LiveProvider.tavily]!;
    expect(tavily.requests, 1);
    expect(tavily.searchCredits, 2);
    expect(tavily.knownSpend, closeTo(2 * tavilyUsdPerCredit, 1e-9));
    expect(report.features[UsageFeature.webSearch]!.requests, 1);
  });

  test('a rejected key is still a ledger row, with no cost', () async {
    final ledger = DesktopUsage(dir);
    addTearDown(ledger.close);
    final search = DesktopWebSearch(
      dir,
      keyring: ControlledKeyring(),
      client: _tavily(status: 401),
    );
    await search.saveKey('tvly-test');
    final access = (await search.accessFor(ledger: ledger))!;
    await expectLater(
      access.provider.search('rates'),
      throwsA(isA<WebSearchException>()),
    );
    final report = await ledger.reportAsync(
      from: DateTime.now().subtract(const Duration(days: 1)),
      through: DateTime.now().add(const Duration(days: 1)),
    );
    final tavily = report.providers[LiveProvider.tavily]!;
    expect(tavily.requests, 1);
    expect(tavily.searchCredits, 0);
    expect(tavily.knownSpend, 0);
  });

  group('approval', () {
    const search = AgentAction(
      tool: 'agp_web_search',
      title: 'Search the web',
      details: [('Query', 'public rate today')],
      ask: true,
    );

    test('Ask first waits for Approve even when actions auto-accept', () async {
      final actions = DesktopAgentActions(dir);
      addTearDown(actions.dispose);
      await actions.setMode(AgentActionMode.auto);
      var decided = false;
      final gate = actions.gateFor('r1')(search).then((v) => decided = v);
      await Future<void>.delayed(Duration.zero);
      final entry = actions.forRun('r1').single;
      expect(entry.state, AgentActionState.waiting);
      expect(decided, isFalse);
      actions.approve(entry);
      await gate;
      expect(decided, isTrue);
    });

    test('Deny stops the search', () async {
      final actions = DesktopAgentActions(dir);
      addTearDown(actions.dispose);
      final gate = actions.gateFor('r1')(search);
      actions.deny(actions.forRun('r1').single);
      expect(await gate, isFalse);
      expect(actions.forRun('r1').single.state, AgentActionState.denied);
    });

    test('Allowed runs at once even when actions ask', () async {
      final actions = DesktopAgentActions(dir);
      addTearDown(actions.dispose);
      expect(actions.mode, AgentActionMode.ask);
      const allowed = AgentAction(
        tool: 'agp_web_search',
        title: 'Search the web',
        ask: false,
      );
      expect(await actions.gateFor('r1')(allowed), isTrue);
      expect(actions.forRun('r1').single.state, AgentActionState.running);
    });
  });
}
