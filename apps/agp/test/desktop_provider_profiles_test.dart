import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_provider_profiles.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class ControlledKeyring implements ProviderKeyring {
  final items = <String, String>{};
  final lockedSlots = <String>{};
  KeyringProblem? readProblem, writeProblem, removeProblem;
  int reads = 0;
  Completer<void>? readGate, writeGate;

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
    await writeGate?.future;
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

  test('composer and meeting speech routes persist independently', () async {
    await save(provider: LiveProvider.speechmatics, model: 'standard');
    final id = desktop.providerProfiles.single.id;
    final meeting = (connectionId: id, model: 'standard', upstream: null);
    final dictation = (connectionId: id, model: 'enhanced', upstream: null);
    await desktop.assignProviderRole(ProviderRole.transcription, meeting);
    await desktop.assignProviderRole(ProviderRole.dictation, dictation);
    await reopen();
    expect(desktop.providerRoute(ProviderRole.transcription), meeting);
    expect(desktop.providerRoute(ProviderRole.dictation), dictation);
    await desktop.assignProviderRole(ProviderRole.dictation, null);
    expect(desktop.providerRoute(ProviderRole.dictation), isNull);
    expect(desktop.providerRoute(ProviderRole.transcription), meeting);
  });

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

  test('profiles persist, remembered keys reconnect, session keys and unrouted consent do not', () async {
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

    // No chat route was assigned, so chat stays unconfigured, but the
    // keyring connection is back without an unlock step.
    expect(desktop.configuration, isNull);
    expect(desktop.connectedProfileId, isNull);
    expect(desktop.backgroundSynthesisEnabled, isFalse);
    expect(desktop.connectionAuthorized(remembered), isTrue);
    expect(desktop.connectionAuthorized(session), isFalse);
    expect(keyring.reads, 2);
    expect(desktop.providerProfiles.map((p) => p.id), [remembered, session]);
    expect(desktop.providerProfiles.map((p) => p.remembersKey), [true, false]);
    await desktop.connectProviderProfile(remembered);
    expect(desktop.backgroundSynthesisEnabled, isFalse);
    expect(keyring.reads, 3);

    // Release the Windows byte-range lock before scanning every saved file.
    await desktop.close();
    for (final file in workspace.listSync().whereType<File>()) {
      final contents = latin1.decode(await file.readAsBytes());
      expect(contents, isNot(contains('synthetic-key-')), reason: file.path);
    }
  });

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

    // A key that cannot be stored works for this run only.
    keyring.writeProblem = KeyringProblem.unavailable;
    await desktop.authorizeConnection(id, key: 'different-account-key');
    expect(desktop.backgroundSynthesisWaiting, isTrue);
    keyring.writeProblem = null;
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

  test('disconnecting turns off background synthesis after restart', () async {
    await save(keyChange: ProfileKeyChange.remember, key: 'synthetic-bg-key');
    final id = desktop.providerProfiles.single.id;
    await desktop.authorizeConnection(id);
    await desktop.assignProviderRole(ProviderRole.chat, (
      connectionId: id,
      model: 'offline-model',
      upstream: null,
    ));
    consent();
    await desktop.waitForBackgroundSynthesis();
    await desktop.disconnectConnection(id);
    expect(desktop.backgroundSynthesisEnabled, isFalse);

    final reads = keyring.reads;
    await reopen();
    expect(keyring.reads, reads);
    expect(desktop.connectionAuthorized(id), isFalse);
    expect(desktop.backgroundSynthesisEnabled, isFalse);
  });

  test(
    'synthesis restore does not read a key the user left disconnected',
    () async {
      await save(keyChange: ProfileKeyChange.remember, key: 'synthetic-bg-key');
      final id = desktop.providerProfiles.single.id;
      await desktop.authorizeConnection(id);
      await desktop.assignProviderRole(ProviderRole.chat, (
        connectionId: id,
        model: 'offline-model',
        upstream: null,
      ));
      consent();
      await desktop.waitForBackgroundSynthesis();
      await desktop.close();
      // A connection that is enrolled but not set to reconnect, such as one
      // saved before connections were remembered.
      final file = File('${workspace.path}/provider-profiles-v1.json');
      final data =
          jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      for (final profile in data['profiles'] as List) {
        (profile as Map)['connected'] = false;
      }
      await file.writeAsString(jsonEncode(data));

      final reads = keyring.reads;
      desktop = await DesktopController.open(
        workspace,
        providerKeyring: keyring,
      );
      expect(keyring.reads, reads);
      expect(desktop.connectionAuthorized(id), isFalse);
      expect(desktop.configuration, isNull);
      expect(desktop.backgroundSynthesisWaiting, isTrue);
    },
  );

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
      // Keys are always kept; removing the connection is how a key goes.
      await desktop.deleteProviderProfile(saved);
      expect(desktop.configuration, isNull);
      expect(desktop.providerProfiles, isEmpty);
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

  ProviderRoute chatRoute(String id, [String model = 'offline-model']) =>
      (connectionId: id, model: model, upstream: null);

  Future<String> connectedChat({String key = 'synthetic-chat-key'}) async {
    await desktop.saveProviderProfile(
      name: 'Synthetic chat',
      provider: LiveProvider.openai,
      model: 'offline-model',
      keyChange: ProfileKeyChange.remember,
      key: key,
      authorizeForSession: true,
    );
    final id = desktop.providerProfiles.last.id;
    await desktop.assignProviderRole(ProviderRole.chat, chatRoute(id));
    return id;
  }

  group('remembered connections', () {
    test('a key edit keeps a directly connected chat active', () async {
      await save(keyChange: ProfileKeyChange.remember, key: 'fixture-old-key');
      final id = desktop.providerProfiles.single.id;
      await desktop.connectProviderProfile(id);
      final previous = desktop.configuration!;

      await save(
        id: id,
        keyChange: ProfileKeyChange.remember,
        key: 'fixture-new-key',
      );

      expect(desktop.connectedProfileId, id);
      expect(desktop.configuration?.modelId, previous.modelId);
      expect(
        desktop.configuration?.credential,
        same(desktop.connectionCredential(id)),
      );
      expect(
        desktop.configuration?.credential,
        isNot(same(previous.credential)),
      );
    });

    test('a rejected OpenRouter key leaves a retryable turn and an edit applies immediately', () async {
      const model = 'aion-labs/aion-3.5';
      const oldKey = 'fixture-rejected-openrouter-key';
      const newKey = 'fixture-replacement-openrouter-key';
      await desktop.saveProviderProfile(
        name: 'Fixture OpenRouter',
        provider: LiveProvider.openrouter,
        model: model,
        keyChange: ProfileKeyChange.remember,
        key: oldKey,
        authorizeForSession: true,
      );
      final id = desktop.providerProfiles.single.id;
      await desktop.assignProviderRole(ProviderRole.chat, (
        connectionId: id,
        model: model,
        upstream: 'fixture',
      ));

      final authorizations = <String?>[];
      final client = MockClient((request) async {
        expect(request.method, 'POST');
        expect(request.url.path, '/api/v1/chat/completions');
        final authorization = request.headers['authorization'];
        authorizations.add(authorization);
        return authorization == 'Bearer $newKey'
            ? http.Response(
                jsonEncode({
                  'model': model,
                  'choices': [
                    {
                      'finish_reason': 'stop',
                      'message': {
                        'role': 'assistant',
                        'content':
                            '{"answer":"The room is booked.","citations":[]}',
                      },
                    },
                  ],
                }),
                200,
              )
            : http.Response(
                '{"error":{"message":"User not found.","code":401}}',
                401,
              );
      });
      addTearDown(client.close);
      final watch = Stopwatch()..start();
      await desktop.ask('Is the room booked?', client: client);
      watch.stop();
      stdout.writeln(
        'Mocked Send through persisted failure: ${watch.elapsedMicroseconds / 1000000} s',
      );
      expect(authorizations, ['Bearer $oldKey']);
      final failed = desktop.turns.single;
      expect(failed.status, RunStatus.failed);
      expect(failed.reason, 'provider_auth');
      expect(
        failed.failureDescription,
        'The provider rejected the API key. Check it in Settings → AI models.',
      );
      expect(failed.answer, isNull);
      expect(failed.encodedAnswer, isEmpty);
      expect(desktop.canRetry(failed.runId), isTrue);

      await desktop.saveProviderProfile(
        id: id,
        name: 'Fixture OpenRouter',
        provider: LiveProvider.openrouter,
        model: model,
        keyChange: ProfileKeyChange.remember,
        key: newKey,
      );
      expect(desktop.connectionAuthorized(id), isTrue);
      await desktop.retry(failed.runId, client: client);
      expect(authorizations, ['Bearer $oldKey', 'Bearer $newKey']);
      expect(
        desktop.turns.single.status,
        RunStatus.succeeded,
        reason: desktop.turns.single.reason,
      );
      expect(desktop.turns.single.answer?['text'], 'The room is booked.');
      expect(keyring.items.values, [newKey]);
    });

    test('a refused OpenRouter chat shows the short provider message', () async {
      const key = 'synthetic-router-refusal-key';
      const baseMessage =
          "The provider refused this request for this key or model. Check the model's access and your account's limits or guardrails in Settings → AI models.";
      desktop.configure(
        SessionProvider(
          LiveProvider.openrouter,
          'fixture/chat',
          key,
          upstream: 'fixture',
        ),
      );
      var requests = 0;
      final client = MockClient((request) async {
        requests++;
        return http.Response(
          jsonEncode({
            'error': {
              'message': 'Workspace guardrail blocked this request for $key.',
              'metadata': {'raw': 'Private metadata'},
            },
          }),
          403,
        );
      });
      addTearDown(client.close);
      await desktop.ask('Check the room booking.', client: client);
      expect(requests, 1);
      final turn = desktop.turns.single;
      expect(turn.status, RunStatus.failed);
      expect(turn.reason, 'provider_forbidden');
      expect(
        turn.failureDescription,
        '$baseMessage Workspace guardrail blocked this request for [redacted].',
      );
      await desktop.refresh();
      expect(desktop.turns.single.failureDescription, turn.failureDescription);
      await reopen();
      expect(desktop.turns.single.failureDescription, baseMessage);
    });

    test('a saved key reconnects at startup without an unlock step', () async {
      final id = await connectedChat();
      expect(desktop.configuration, isNotNull);
      expect(keyring.reads, 0);

      await reopen();
      expect(desktop.connectionAuthorized(id), isTrue);
      expect(desktop.configuration?.routeLabel, contains('offline-model'));
      expect(desktop.connectionRestoreError(id), isNull);
      expect(keyring.reads, 1);
    });

    test('disconnecting stays off after restart', () async {
      final id = await connectedChat();
      await desktop.disconnectConnection(id);
      expect(desktop.configuration, isNull);

      await reopen();
      expect(desktop.connectionAuthorized(id), isFalse);
      expect(desktop.configuration, isNull);
      expect(keyring.reads, 0);

      await desktop.authorizeConnection(id);
      await reopen();
      expect(desktop.connectionAuthorized(id), isTrue);
    });

    test('a locked keyring at startup asks to reconnect', () async {
      final id = await connectedChat();
      keyring.readProblem = KeyringProblem.locked;
      await reopen();
      expect(desktop.connectionAuthorized(id), isFalse);
      expect(desktop.connectionRestoreError(id), contains('locked'));

      keyring.readProblem = null;
      await desktop.authorizeConnection(id);
      expect(desktop.connectionAuthorized(id), isTrue);
      expect(desktop.connectionRestoreError(id), isNull);
      expect(desktop.configuration, isNotNull);
    });

    test('a typed key is always saved to the keyring', () async {
      await save(name: 'Typed key');
      final id = desktop.providerProfiles.single.id;
      await desktop.authorizeConnection(id, key: 'synthetic-typed-key');
      expect(keyring.items.values, ['synthetic-typed-key']);
      expect(desktop.providerProfiles.single.remembersKey, isTrue);
      expect(desktop.connectionNotice(id), isNull);
      await reopen();
      expect(desktop.connectionAuthorized(id), isTrue);
    });

    test(
      'without a keyring a typed key lasts until close, with a reason',
      () async {
        await save(name: 'Typed key');
        final id = desktop.providerProfiles.single.id;
        keyring.writeProblem = KeyringProblem.unavailable;
        await desktop.authorizeConnection(id, key: 'synthetic-typed-key');
        expect(desktop.connectionAuthorized(id), isTrue);
        expect(desktop.connectionNotice(id), contains('only until Duo closes'));
        expect(keyring.items, isEmpty);
        await reopen();
        expect(desktop.connectionAuthorized(id), isFalse);
      },
    );

    test(
      'a new connection falls back to this run when no keyring exists',
      () async {
        keyring.writeProblem = KeyringProblem.unavailable;
        await desktop.saveProviderProfile(
          name: 'No keyring',
          provider: LiveProvider.openai,
          model: 'offline-model',
          keyChange: ProfileKeyChange.remember,
          key: 'synthetic-unstored',
          authorizeForSession: true,
        );
        final id = desktop.providerProfiles.single.id;
        expect(desktop.connectionAuthorized(id), isTrue);
        expect(desktop.connectionNotice(id), contains('keyring'));
        expect(desktop.providerProfiles.single.remembersKey, isFalse);
        await reopen();
        expect(desktop.providerProfiles.single.id, id);
        expect(desktop.connectionAuthorized(id), isFalse);
      },
    );
  });

  group('personal memory sharing', () {
    test('survives restart for the same chat model and key', () async {
      await connectedChat();
      desktop.setPersonalMemoryEnabled(true);
      await reopen();
      expect(desktop.personalMemoryEnabled, isTrue);
    });

    test('turning it off stays off after restart', () async {
      await connectedChat();
      desktop.setPersonalMemoryEnabled(true);
      desktop.setPersonalMemoryEnabled(false);
      await reopen();
      expect(desktop.personalMemoryEnabled, isFalse);
    });

    test('waits while disconnected and resumes for the same key', () async {
      final id = await connectedChat();
      desktop.setPersonalMemoryEnabled(true);
      keyring.readProblem = KeyringProblem.locked;
      await reopen();
      expect(desktop.personalMemoryEnabled, isFalse);
      keyring.readProblem = null;
      await desktop.authorizeConnection(id);
      expect(desktop.personalMemoryEnabled, isTrue);
    });

    test('a chat route change or a different key resets it', () async {
      final id = await connectedChat();
      desktop.setPersonalMemoryEnabled(true);
      await desktop.setConnectionModels(id, [
        (id: 'offline-model', upstream: null, capability: ModelCapability.chat),
        (id: 'next-model', upstream: null, capability: ModelCapability.chat),
      ]);
      await desktop.assignProviderRole(
        ProviderRole.chat,
        chatRoute(id, 'next-model'),
      );
      expect(desktop.personalMemoryEnabled, isFalse);
      await desktop.assignProviderRole(ProviderRole.chat, chatRoute(id));
      await reopen();
      expect(desktop.personalMemoryEnabled, isFalse);

      desktop.setPersonalMemoryEnabled(true);
      await desktop.authorizeConnection(id, key: 'synthetic-other-key');
      expect(desktop.personalMemoryEnabled, isFalse);
      await desktop.authorizeConnection(id);
      expect(desktop.personalMemoryEnabled, isFalse);
    });
  });

  group('note suggestion consent', () {
    test('survives restart for the same model route', () async {
      await connectedChat();
      desktop.noteSuggestions.consent(true);
      desktop.noteSuggestions.automaticConsent(true);
      await reopen();
      expect(desktop.noteSuggestions.enabled, isTrue);
      expect(desktop.noteSuggestions.automaticEnabled, isTrue);
    });

    test('turning it off stays off after restart', () async {
      await connectedChat();
      desktop.noteSuggestions.consent(true);
      desktop.noteSuggestions.automaticConsent(true);
      desktop.noteSuggestions.automaticConsent(false);
      await reopen();
      expect(desktop.noteSuggestions.enabled, isTrue);
      expect(desktop.noteSuggestions.automaticEnabled, isFalse);
      desktop.noteSuggestions.consent(false);
      await reopen();
      expect(desktop.noteSuggestions.enabled, isFalse);
    });

    test('a route change resets it', () async {
      final id = await connectedChat();
      desktop.noteSuggestions.consent(true);
      await desktop.assignProviderRole(ProviderRole.memory, chatRoute(id));
      expect(desktop.noteSuggestions.enabled, isFalse);
      await reopen();
      expect(desktop.noteSuggestions.enabled, isFalse);
    });

    test('keys on the note suggestion model when one is assigned', () async {
      final id = await connectedChat();
      await desktop.assignProviderRole(
        ProviderRole.noteSuggestions,
        chatRoute(id),
      );
      desktop.noteSuggestions.consent(true);
      await reopen();
      expect(desktop.noteSuggestions.enabled, isTrue);

      // A memory model change does not move the assigned note route.
      await desktop.assignProviderRole(ProviderRole.memory, chatRoute(id));
      expect(desktop.noteSuggestions.enabled, isTrue);

      await desktop.assignProviderRole(ProviderRole.noteSuggestions, null);
      await desktop.assignProviderRole(
        ProviderRole.noteSuggestions,
        chatRoute(id),
      );
      expect(desktop.noteSuggestions.enabled, isFalse);
      await reopen();
      expect(desktop.noteSuggestions.enabled, isFalse);
    });
  });

  group('learning from chat', () {
    test('its consent comes back with personal memory sharing', () async {
      await connectedChat();
      desktop.setPersonalMemoryEnabled(true);
      expect(desktop.personalMemoryLearner.active, isTrue);
      await reopen();
      expect(desktop.personalMemoryLearner.active, isTrue);
      desktop.setPersonalMemoryEnabled(false);
      await reopen();
      expect(desktop.personalMemoryLearner.active, isFalse);
    });

    test('a different memory model key resets sharing', () async {
      final chat = await connectedChat();
      await desktop.saveProviderProfile(
        name: 'Synthetic memory',
        provider: LiveProvider.openai,
        model: 'offline-model',
        keyChange: ProfileKeyChange.remember,
        key: 'synthetic-memory-key',
        authorizeForSession: true,
      );
      final memory = desktop.providerProfiles.last.id;
      await desktop.assignProviderRole(ProviderRole.memory, chatRoute(memory));
      desktop.setPersonalMemoryEnabled(true);
      await reopen();
      expect(desktop.personalMemoryEnabled, isTrue);

      await desktop.authorizeConnection(memory, key: 'synthetic-other-memory');
      expect(desktop.personalMemoryEnabled, isFalse);
      await desktop.authorizeConnection(chat);
      await reopen();
      expect(desktop.personalMemoryEnabled, isFalse);
    });
  });
}
