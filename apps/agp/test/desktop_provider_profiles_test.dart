import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_provider_profiles.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class ControlledKeyring implements ProviderKeyring {
  final items = <String, String>{};
  final lockedSlots = <String>{};
  KeyringProblem? readProblem, writeProblem, removeProblem;
  int reads = 0;
  Completer<void>? readGate;

  @override
  Future<String> read(String id) async {
    reads++;
    await readGate?.future;
    if (readProblem case final problem?) {
      throw ProviderKeyringException(problem);
    }
    return items[id] ??
        (throw ProviderKeyringException(KeyringProblem.missing));
  }

  @override
  Future<void> write(String id, String key) async {
    if (writeProblem != null &&
        writeProblem != KeyringProblem.writeUnconfirmed) {
      throw ProviderKeyringException(writeProblem!);
    }
    items[id] = key;
    if (writeProblem case final problem?) {
      throw ProviderKeyringException(problem);
    }
  }

  @override
  Future<void> remove(String id) async {
    if (lockedSlots.contains(id)) {
      throw ProviderKeyringException(KeyringProblem.locked);
    }
    if (removeProblem case final problem?) {
      throw ProviderKeyringException(problem);
    }
    items.remove(id);
  }
}

void main() {
  late Directory workspace;
  late ControlledKeyring keyring;
  late DesktopController desktop;

  setUp(() async {
    workspace = await Directory.systemTemp.createTemp('agp-profiles-test-');
    keyring = ControlledKeyring();
    desktop = await DesktopController.open(workspace, providerKeyring: keyring);
  });

  tearDown(() async {
    await desktop.close();
    await workspace.delete(recursive: true);
  });

  Future<void> reopen() async {
    await desktop.close();
    desktop = await DesktopController.open(workspace, providerKeyring: keyring);
  }

  Future<void> save({
    String? id,
    String name = 'Synthetic profile',
    LiveProvider provider = LiveProvider.openai,
    String model = 'offline-model',
    ProfileKeyChange keyChange = ProfileKeyChange.keep,
    String key = '',
  }) => desktop.saveProviderProfile(
    id: id,
    name: name,
    provider: provider,
    model: model,
    keyChange: keyChange,
    key: key,
  );

  Matcher problem(KeyringProblem code) =>
      isA<ProviderKeyringException>().having((e) => e.problem, 'problem', code);

  void consent() {
    desktop.enableBackgroundSynthesis(
      client: MockClient((_) async => fail('No provider request expected')),
    );
  }

  test(
    'stored profile names and keyring IDs keep their original character bounds',
    () async {
      final profilesFile = File('${workspace.path}/provider-profiles-v1.json');
      final id = '0a' * 16;
      final otherSlot = 'b9' * 16;
      Future<ProviderProfiles> load(
        String storedId,
        String name,
        String slot,
      ) async {
        await profilesFile.writeAsString(
          jsonEncode({
            'version': 2,
            'profiles': [
              {
                'id': storedId,
                'name': name,
                'provider': 'openai',
                'model': 'offline-model',
                'keyringId': slot,
                'models': <Object?>[],
              },
            ],
            'retiredKeyringIds': <String>[],
            'roles': <String, Object?>{},
          }),
        );
        final profiles = ProviderProfiles(workspace, keyring);
        await profiles.load();
        return profiles;
      }

      for (final (storedId, name, slot, valid) in [
        (id, 'Équipe', otherSlot, true),
        (id, 'Saved model', id, true),
        (id.toUpperCase(), 'Saved model', id, false),
        (id.substring(1), 'Saved model', id, false),
        (id, 'Saved\tmodel', id, false),
        (id, 'Saved\u007fmodel', id, false),
        (id, 'Saved model', '${otherSlot}a', false),
        (id, 'Saved model', otherSlot.toUpperCase(), false),
        (id, 'Saved model', 'transcription-$otherSlot', false),
      ]) {
        final profiles = await load(storedId, name, slot);
        expect(
          profiles.loadError,
          valid ? isNull : isNotNull,
          reason: '$storedId $slot',
        );
        if (valid) expect(profiles.profiles.single.name, name);
      }
    },
  );

  test(
    'a role routed to a model its connection does not list is refused',
    () async {
      final file = File('${workspace.path}/provider-profiles-v1.json');
      final id = '0a' * 16;
      Future<String?> loadWith(List<Object?> models) async {
        await file.writeAsString(
          jsonEncode({
            'version': 2,
            'profiles': [
              {
                'id': id,
                'name': 'Saved model',
                'provider': 'openai',
                'model': 'offline-model',
                'keyringId': null,
                'models': models,
              },
            ],
            'retiredKeyringIds': <String>[],
            'roles': {
              'chat': {
                'connection': id,
                'model': 'offline-model',
                'upstream': null,
              },
            },
          }),
        );
        final profiles = ProviderProfiles(workspace, keyring);
        await profiles.load();
        return profiles.loadError;
      }

      expect(
        await loadWith([
          {'id': 'offline-model', 'upstream': null, 'capability': 'chat'},
        ]),
        isNull,
      );
      expect(await loadWith(<Object?>[]), isNotNull);
    },
  );

  test(
    'profiles persist, session connection and consent reset on reopen',
    () async {
      await save(keyChange: ProfileKeyChange.remember, key: 'synthetic-key-a');
      final remembered = desktop.providerProfiles.single.id;
      await save(name: 'Offline Gemini', provider: LiveProvider.gemini);
      final session = desktop.providerProfiles.last.id;

      await desktop.connectProviderProfile(remembered);
      expect(desktop.configuration!.provider, LiveProvider.openai);
      consent();
      await desktop.connectProviderProfile(
        session,
        sessionKey: 'synthetic-key-b',
      );
      expect(desktop.configuration!.provider, LiveProvider.gemini);
      expect(desktop.connectedProfileId, session);
      expect(desktop.backgroundSynthesisEnabled, isFalse);
      consent();
      await reopen();

      expect(desktop.configuration, isNull);
      expect(desktop.connectedProfileId, isNull);
      expect(desktop.backgroundSynthesisEnabled, isFalse);
      expect(keyring.reads, 1);
      expect(desktop.providerProfiles.map((p) => p.id), [remembered, session]);
      expect(desktop.providerProfiles.map((p) => p.remembersKey), [
        true,
        false,
      ]);
      await desktop.connectProviderProfile(remembered);
      expect(desktop.backgroundSynthesisEnabled, isFalse);
      expect(keyring.reads, 2);

      // Release the Windows byte-range lock before scanning every saved file.
      await desktop.close();
      for (final file in workspace.listSync().whereType<File>()) {
        final contents = latin1.decode(await file.readAsBytes());
        expect(contents, isNot(contains('synthetic-key-')), reason: file.path);
      }
    },
  );

  test('background synthesis resumes on the enrolled route after restart and unlock', () async {
    await save(
      keyChange: ProfileKeyChange.remember,
      key: 'synthetic-enrolled-key',
    );
    final id = desktop.providerProfiles.single.id;
    final route = (
      connectionId: id,
      model: 'offline-model',
      upstream: null as String?,
    );
    await desktop.authorizeConnection(id);
    await desktop.assignProviderRole(ProviderRole.chat, route);
    consent();
    await desktop.waitForBackgroundSynthesis();

    keyring.readProblem = KeyringProblem.locked;
    await reopen();
    expect(desktop.backgroundSynthesisEnabled, isTrue);
    expect(desktop.backgroundSynthesisWaiting, isTrue);
    expect(desktop.configuration, isNull);

    await desktop.authorizeConnection(id, sessionKey: 'different-account-key');
    expect(desktop.backgroundSynthesisWaiting, isTrue);
    keyring.readProblem = null;
    await desktop.authorizeConnection(id);
    expect(desktop.backgroundSynthesisWaiting, isFalse);
    await desktop.waitForBackgroundSynthesis();

    await reopen();
    expect(desktop.backgroundSynthesisEnabled, isTrue);
    expect(desktop.backgroundSynthesisWaiting, isFalse);
    await desktop.waitForBackgroundSynthesis();
    await desktop.assignProviderRole(ProviderRole.chat, null);
    expect(desktop.backgroundSynthesisEnabled, isFalse);
    await reopen();
    expect(desktop.backgroundSynthesisEnabled, isFalse);
  });

  test(
    'an auth failure uses only the selected profile without retrying',
    () async {
      await save(keyChange: ProfileKeyChange.remember, key: 'synthetic-openai');
      final remembered = desktop.providerProfiles.single.id;
      await save(
        name: 'Gemini session profile',
        provider: LiveProvider.gemini,
        model: 'gemini-offline',
      );
      final session = desktop.providerProfiles.last.id;
      await desktop.connectProviderProfile(remembered);
      await desktop.connectProviderProfile(
        session,
        sessionKey: 'synthetic-gemini',
      );
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        requests.add(request);
        return http.Response('synthetic-gemini', 401);
      });
      addTearDown(client.close);
      await desktop.ask('Synthetic question', client: client);

      final request = requests.single;
      expect(request.url.host, 'generativelanguage.googleapis.com');
      expect(request.url.path, '/v1beta/models/gemini-offline:generateContent');
      expect(request.headers['x-goog-api-key'], 'synthetic-gemini');
      expect(request.headers['authorization'], isNull);
      expect(desktop.connectedProfileId, session);
      expect(desktop.turns.single.reason, 'provider_auth');
      expect(keyring.reads, 1);
      await desktop.close();
      for (final file in workspace.listSync().whereType<File>()) {
        final contents = latin1.decode(await file.readAsBytes());
        expect(
          contents,
          isNot(contains('synthetic-openai')),
          reason: file.path,
        );
        expect(
          contents,
          isNot(contains('synthetic-gemini')),
          reason: file.path,
        );
      }
    },
  );

  test(
    'locked, unavailable and missing keys permit a session override',
    () async {
      await save(keyChange: ProfileKeyChange.remember, key: 'synthetic-old');
      final saved = desktop.providerProfiles.single.id;
      desktop.configure(
        SessionProvider(LiveProvider.gemini, 'old-model', 'fixture'),
      );
      consent();

      for (final code in [KeyringProblem.locked, KeyringProblem.unavailable]) {
        keyring.readProblem = code;
        await expectLater(
          desktop.connectProviderProfile(saved),
          throwsA(problem(code)),
        );
        expect(desktop.configuration!.modelId, 'old-model');
        expect(desktop.backgroundSynthesisEnabled, isTrue);
      }
      keyring.readProblem = null;
      keyring.items.clear();
      await expectLater(
        desktop.connectProviderProfile(saved),
        throwsA(problem(KeyringProblem.missing)),
      );
      await desktop.connectProviderProfile(
        saved,
        sessionKey: 'synthetic-override',
      );
      expect(desktop.connectedProfileId, saved);
      expect(desktop.backgroundSynthesisEnabled, isFalse);
      expect(desktop.providerProfiles.single.remembersKey, isTrue);
      expect(keyring.reads, 3);
      expect(keyring.items, isEmpty);
    },
  );

  test(
    'active edits drop consent, and replacement retires the old slot',
    () async {
      await save(keyChange: ProfileKeyChange.remember, key: 'synthetic-old');
      final saved = desktop.providerProfiles.single.id;
      final oldSlot = keyring.items.keys.single;
      await desktop.connectProviderProfile(saved);
      consent();

      await save(id: saved, model: 'next-model');
      expect(desktop.configuration, isNull);
      expect(desktop.backgroundSynthesisEnabled, isFalse);
      expect(keyring.items.keys.single, oldSlot);
      await expectLater(
        save(id: saved, provider: LiveProvider.gemini),
        throwsA(isA<ProviderProfileException>()),
      );
      await save(
        id: saved,
        provider: LiveProvider.gemini,
        keyChange: ProfileKeyChange.remember,
        key: 'synthetic-new',
      );
      expect(keyring.items.containsKey(oldSlot), isFalse);
      expect(keyring.items.values.single, 'synthetic-new');
      await desktop.connectProviderProfile(saved);
      expect(desktop.configuration!.provider, LiveProvider.gemini);
      await save(
        id: saved,
        provider: LiveProvider.gemini,
        keyChange: ProfileKeyChange.forget,
      );
      expect(desktop.configuration, isNull);
      expect(desktop.providerProfiles.single.remembersKey, isFalse);
      expect(keyring.items, isEmpty);
    },
  );

  test(
    'failed write preserves the old profile, uncertain write is recoverable',
    () async {
      await save(keyChange: ProfileKeyChange.remember, key: 'synthetic-old');
      final saved = desktop.providerProfiles.single.id;
      final oldSlot = keyring.items.keys.single;
      keyring.writeProblem = KeyringProblem.locked;
      await expectLater(
        save(
          id: saved,
          model: 'new-model',
          keyChange: ProfileKeyChange.remember,
          key: 'synthetic-new',
        ),
        throwsA(problem(KeyringProblem.locked)),
      );
      expect(desktop.providerKeyringCleanupPending, isFalse);
      expect(keyring.items.keys.single, oldSlot);

      keyring.writeProblem = KeyringProblem.writeUnconfirmed;
      await expectLater(
        save(
          id: saved,
          model: 'new-model',
          keyChange: ProfileKeyChange.remember,
          key: 'synthetic-new',
        ),
        throwsA(problem(KeyringProblem.writeUnconfirmed)),
      );
      await reopen();
      expect(desktop.providerProfiles.single.modelId, 'offline-model');
      expect(desktop.providerKeyringCleanupPending, isTrue);
      await desktop.retryProviderKeyringCleanup();
      expect(desktop.providerKeyringCleanupPending, isFalse);
      expect(keyring.items.keys.single, oldSlot);
    },
  );

  test(
    'delete disconnects even if removal is locked and retries after restart',
    () async {
      await save(keyChange: ProfileKeyChange.remember, key: 'synthetic-old');
      final saved = desktop.providerProfiles.single.id;
      await desktop.connectProviderProfile(saved);
      consent();
      keyring.removeProblem = KeyringProblem.locked;
      await desktop.deleteProviderProfile(saved);
      expect(desktop.configuration, isNull);
      expect(desktop.backgroundSynthesisEnabled, isFalse);
      expect(desktop.providerProfiles, isEmpty);
      expect(desktop.providerKeyringCleanupError, contains('locked'));
      expect(keyring.items, hasLength(1));

      await reopen();
      expect(desktop.providerProfiles, isEmpty);
      expect(desktop.providerKeyringCleanupPending, isTrue);
      await expectLater(
        desktop.connectProviderProfile(saved),
        throwsA(isA<ProviderProfileException>()),
      );
      keyring.removeProblem = null;
      await desktop.retryProviderKeyringCleanup();
      expect(desktop.providerKeyringCleanupPending, isFalse);
      expect(keyring.items, isEmpty);
    },
  );

  test(
    'a locked retired slot does not block deleting another profile’s key',
    () async {
      await save(keyChange: ProfileKeyChange.remember, key: 'synthetic-old');
      final first = desktop.providerProfiles.single.id;
      final locked = keyring.items.keys.single;
      await save(
        name: 'Second synthetic profile',
        keyChange: ProfileKeyChange.remember,
        key: 'synthetic-next',
      );
      final second = desktop.providerProfiles.last.id;
      keyring.lockedSlots.add(locked);
      await desktop.deleteProviderProfile(first);
      await desktop.deleteProviderProfile(second);

      expect(desktop.providerProfiles, isEmpty);
      expect(desktop.providerKeyringCleanupPending, isTrue);
      expect(desktop.providerKeyringCleanupError, contains('locked'));
      expect(keyring.items.keys, [locked]);

      await reopen();
      keyring.lockedSlots.clear();
      await desktop.retryProviderKeyringCleanup();
      expect(desktop.providerKeyringCleanupPending, isFalse);
      expect(keyring.items, isEmpty);
    },
  );

  test(
    'pending keyring read fences provider actions and cannot reconnect on exit',
    () async {
      await save(keyChange: ProfileKeyChange.remember, key: 'synthetic-old');
      final saved = desktop.providerProfiles.single.id;
      keyring.readGate = Completer<void>();
      final connecting = desktop.connectProviderProfile(saved);
      expect(desktop.providerBusy, isTrue);
      await expectLater(
        desktop.deleteProviderProfile(saved),
        throwsA(isA<ProviderProfileException>()),
      );
      final closing = desktop.close();
      keyring.readGate!.complete();
      await connecting;
      await closing;
      expect(desktop.configuration, isNull);
    },
  );
}
