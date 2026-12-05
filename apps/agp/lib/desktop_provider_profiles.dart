import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:agp_agent/agp_agent.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'desktop_speech_provider.dart';
import 'desktop_chatgpt.dart';
import 'installed_agents.dart';

String providerName(LiveProvider provider) => switch (provider) {
  LiveProvider.openai => 'OpenAI · direct',
  LiveProvider.chatgpt => 'ChatGPT plan',
  LiveProvider.codex => 'Codex',
  LiveProvider.claudeCode => 'Claude Code',
  LiveProvider.antigravity => 'Antigravity',
  LiveProvider.pi => 'Pi',
  LiveProvider.gemini => 'Google Gemini · direct',
  LiveProvider.anthropic => 'Anthropic · direct',
  LiveProvider.openrouter => 'OpenRouter',
  LiveProvider.local => 'Ollama · on this computer',
  LiveProvider.openaiCompatible => 'OpenAI-compatible server',
  LiveProvider.speechmatics => 'Speechmatics',
  LiveProvider.deepgram => 'Deepgram',
  LiveProvider.tavily => 'Tavily · web search',
};

/// The credential in use belongs to this connection and is never serialized.
class SessionProvider {
  SessionProvider(
    LiveProvider provider,
    String modelId,
    String key, {
    String? upstream,
  }) : this.withCredential(
         modelId,
         ProviderCredential(provider, key),
         upstream: upstream,
       );

  SessionProvider.withCredential(
    this.modelId,
    this.credential, {
    this.upstream,
  }) {
    if (!validProviderModel(provider, modelId) ||
        (provider == LiveProvider.openrouter
            ? upstream == null || !validOpenRouterPin(upstream!)
            : upstream != null)) {
      throw const ProviderProfileException(
        'Choose a valid model and, for OpenRouter, one upstream.',
      );
    }
  }

  static bool validModelId(String model) =>
      validProviderModel(LiveProvider.openai, model);

  LiveProvider get provider => credential.provider;
  final String modelId;
  final String? upstream;
  final ProviderCredential credential;

  String get routeLabel =>
      '${providerName(provider)} / $modelId${upstream == null ? "" : " via $upstream"}';

  @override
  String toString() => 'SessionProvider(redacted)';
}

class ProviderProfile {
  const ProviderProfile._(
    this.id,
    this.name,
    this.provider,
    this.modelId,
    this._keyId, {
    this.models = const [],
    this.autoConnect = false,
    this.baseUrl,
  });

  final String id;
  final String name;
  final LiveProvider provider;
  final String modelId;
  final String? _keyId;
  final List<ConnectionModel> models;
  bool get remembersKey => _keyId != null;

  /// The API base of an OpenAI-compatible server, such as
  /// `http://127.0.0.1:1234/v1`.
  final String? baseUrl;

  /// Connects without a key: Ollama, or a server saved without one.
  bool get keyOptional =>
      provider == LiveProvider.local ||
      (provider == LiveProvider.openaiCompatible && _keyId == null);

  /// Reconnects at startup from the system keyring, or without a key for
  /// Ollama, until the user disconnects it.
  final bool autoConnect;

  Map<String, Object?> _toJson() => {
    'id': id,
    'name': name,
    'provider': provider.name,
    'model': modelId,
    'keyringId': _keyId,
    'connected': autoConnect,
    'baseUrl': ?baseUrl,
    'models': [
      for (final model in models)
        {
          'id': model.id,
          'upstream': model.upstream,
          'capability': model.capability.name,
        },
    ],
  };
}

enum ProviderRole {
  chat('Chat'),
  memory('Memory synthesis'),
  transcription('Transcription'),
  dictation('Composer dictation'),
  compaction('Chat compaction'),
  headsUp('Heads-up'),
  noteSuggestions('Note suggestions');

  const ProviderRole(this.label);
  final String label;

  bool get isSpeech => this == transcription || this == dictation;
  bool get inheritsChat => this != chat && !isSpeech;

  bool supports(LiveProvider provider) => provider.foregroundChat
      ? this == chat
      : isSpeech
      ? provider == LiveProvider.openrouter || provider.speechOnly
      : !provider.speechOnly;
}

enum ModelCapability {
  chat('Chat and memory'),
  text('Memory and other text work'),
  speech('Transcription');

  const ModelCapability(this.label);
  final String label;

  bool supports(ProviderRole role) => switch (this) {
    chat => !role.isSpeech,
    text => role != ProviderRole.chat && !role.isSpeech,
    speech => role.isSpeech,
  };
}

typedef ConnectionModel = ({
  String id,
  String? upstream,
  ModelCapability capability,
});

typedef ProviderRoute = ({String connectionId, String model, String? upstream});

/// Keys are always kept in the system keyring: keep the saved key, or
/// replace it with a new one.
enum ProfileKeyChange { keep, remember }

enum KeyringProblem { locked, unavailable, missing, writeUnconfirmed }

class ProviderProfileException implements Exception {
  const ProviderProfileException(this.message);
  final String message;

  @override
  String toString() => message;
}

class ProviderKeyringException extends ProviderProfileException {
  ProviderKeyringException(this.problem)
    : super(switch (problem) {
        KeyringProblem.locked => 'The system keyring is locked. Unlock it in your desktop keyring app, then connect again.',
        KeyringProblem.unavailable => 'The system keyring is unavailable. Check your desktop credential store, then connect again.',
        KeyringProblem.missing => 'The saved key is missing from the system keyring. Enter the key again.',
        KeyringProblem.writeUnconfirmed => 'The keyring could not confirm the write. Retry keyring cleanup to remove any copy it saved.',
      });

  final KeyringProblem problem;
}

/// Whether [slot] is a keyring slot the native keyring accepts: 32 lowercase
/// hex characters, the rule in windows/runner/provider_keyring.cpp and
/// linux/runner/provider_keyring.cc (which also allow a `transcription-`
/// prefix for speech profiles).
bool isProviderKeySlot(String slot) =>
    slot.length == 32 && slot.codeUnits.every(_isLowerHexDigit);

/// A fresh keyring slot that [isProviderKeySlot] accepts.
String newProviderKeySlot() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256),
  ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
}

abstract interface class ProviderKeyring {
  Future<String> read(String id);
  Future<void> write(String id, String key);
  Future<void> remove(String id);
}

class DesktopProviderKeyring implements ProviderKeyring {
  const DesktopProviderKeyring();

  static const _channel = MethodChannel('org.agp.notebook/provider_keyring');

  Future<T?> _invoke<T>(String method, String id, [String? key]) async {
    try {
      return await _channel.invokeMethod<T>(method, {'id': id, 'key': ?key});
    } on PlatformException catch (error) {
      // Only the fixed status code crosses into user-facing errors.
      throw ProviderKeyringException(switch (error.code) {
        'locked' => KeyringProblem.locked,
        'missing' => KeyringProblem.missing,
        'write_unconfirmed' => KeyringProblem.writeUnconfirmed,
        _ => KeyringProblem.unavailable,
      });
    } on MissingPluginException {
      throw ProviderKeyringException(KeyringProblem.unavailable);
    }
  }

  @override
  Future<String> read(String id) async =>
      await _invoke<String>('read', id) ??
      (throw ProviderKeyringException(KeyringProblem.missing));

  @override
  Future<void> write(String id, String key) => _invoke<void>('write', id, key);

  @override
  Future<void> remove(String id) => _invoke<void>('remove', id);
}

/// File access is serialized by the desktop workspace lock and controller.
/// Only opaque slot IDs and user-entered profile metadata are persisted.
class ProviderProfiles {
  ProviderProfiles(
    Directory workspace,
    this._keyring, {
    ChatGptAccounts? accounts,
  }) : plans = accounts ?? ChatGptAccounts(workspace),
       _file = File(p.join(workspace.path, 'provider-profiles-v1.json'));

  static bool _isProfileId(String id) =>
      id.length == 32 && id.codeUnits.every(_isLowerHexDigit);
  final File _file;
  final ProviderKeyring _keyring;
  final ChatGptAccounts plans;
  final _sessionVaultKeys = <String, String>{};

  Future<ChatGptAccount> planAccount(String id) async {
    final profile = find(id);
    if (profile.provider != LiveProvider.chatgpt) {
      throw const ProviderProfileException('Choose a ChatGPT connection.');
    }
    final slot = profile._keyId;
    return plans.account(
      id,
      () => slot != null
          ? _keyring.read(slot)
          : _sessionVaultKeys.putIfAbsent(id, newPlanVaultKey),
      durable: slot != null,
    );
  }

  Future<bool> signOutPlan(String id) async {
    try {
      return await (await planAccount(id)).signOut();
    } on Exception {
      // A saved session can still be discarded when its key cannot be read.
      final profile = find(id);
      if (profile.provider != LiveProvider.chatgpt) rethrow;
      await plans.remove(profile.id);
      return false;
    }
  }

  Future<String> addPlan() async {
    try {
      return (await save(
        name: 'ChatGPT',
        provider: LiveProvider.chatgpt,
        model: '',
        keyChange: ProfileKeyChange.remember,
        key: newPlanVaultKey(),
      )).id;
    } on ProviderKeyringException catch (e) {
      if (e.problem == KeyringProblem.writeUnconfirmed) rethrow;
      return (await save(
        name: 'ChatGPT',
        provider: LiveProvider.chatgpt,
        model: '',
        keyChange: ProfileKeyChange.keep,
        key: '',
      )).id;
    }
  }

  /// Publish the account catalog and its active route together. A removed
  /// entitlement clears the old selection; it cannot silently switch models.
  Future<void> setPlanCatalog(
    String id,
    List<String> models,
    String? email, {
    required bool activate,
  }) async {
    final previous = find(id);
    final routes = {..._routes};
    final selected = routes[ProviderRole.chat];
    if (selected == null || (activate && selected.connectionId != id)) {
      routes[ProviderRole.chat] = (
        connectionId: id,
        model: models.first,
        upstream: null,
      );
    } else if (selected.connectionId == id &&
        !models.contains(selected.model)) {
      routes.remove(ProviderRole.chat);
    }
    final suffix = id.substring(0, 8);
    final named = 'ChatGPT · ${email ?? ''} · $suffix';
    final name = email != null && _validName(named)
        ? named
        : 'ChatGPT · $suffix';
    final updated = ProviderProfile._(
      id,
      name,
      previous.provider,
      models.first,
      previous._keyId,
      models: List.unmodifiable([
        for (final model in models)
          (id: model, upstream: null, capability: ModelCapability.chat),
      ]),
      autoConnect: previous.remembersKey,
    );
    await _persist(
      [
        for (final item in _profiles)
          if (item.id == id) updated else item,
      ],
      _retiredKeys,
      routes: routes,
    );
  }

  List<ProviderProfile> _profiles = const [];
  Set<String> _retiredKeys = const {};
  String? loadError;
  Map<ProviderRole, ProviderRoute> _routes = const {};
  ProviderRoute? route(ProviderRole role) => _routes[role];

  List<ProviderProfile> get profiles => _profiles;
  bool get cleanupPending => _retiredKeys.isNotEmpty;
  Set<String> get credentialIds => {
    ..._retiredKeys,
    for (final profile in _profiles) ?profile._keyId,
  };

  Future<void> load() async {
    try {
      if (!await _file.exists()) return;
      var decoded = jsonDecode(await _file.readAsString());
      if (decoded case {'version': 1, 'profiles': final List<dynamic> rows}) {
        decoded = {
          'version': 2,
          'profiles': [
            for (final row in rows)
              {
                ...row as Map,
                'keyringId': row['keyringId'],
                'models': row['models'] ?? const <Object?>[],
              },
          ],
          'retiredKeyringIds':
              decoded['retiredKeyringIds'] ?? const <Object?>[],
          'roles': const <String, Object?>{},
        };
      }
      if (decoded case {
        'version': 2,
        'profiles': List<dynamic> rows,
        'retiredKeyringIds': List<dynamic> retired,
        'roles': Map<dynamic, dynamic> roles,
      }) {
        final ids = <String>{};
        final slots = <String>{};
        final loaded = <ProviderProfile>[];
        for (final row in rows) {
          if (row
              case {
                'id': String id,
                'name': String name,
                'provider': String provider,
                'model': String model,
                'keyringId': String? slot,
                'models': List<dynamic> models,
              }
              when _isProfileId(id) &&
                  ids.add(id) &&
                  _validName(name) &&
                  (model.isEmpty ||
                      validProviderModel(
                        LiveProvider.values.byName(provider),
                        model,
                      )) &&
                  (slot == null || (_isProfileId(slot) && slots.add(slot))) &&
                  _validServer(
                    LiveProvider.values.byName(provider),
                    row['baseUrl'],
                  )) {
            loaded.add(
              ProviderProfile._(
                id,
                name,
                LiveProvider.values.byName(provider),
                model,
                slot,
                models: List.unmodifiable([
                  for (final model in models)
                    (
                      id: model['id'] as String,
                      upstream: model['upstream'] as String?,
                      capability: ModelCapability.values.byName(
                        model['capability'] as String,
                      ),
                    ),
                ]),
                autoConnect: row['connected'] == true,
                baseUrl: row['baseUrl'] as String?,
              ),
            );
          } else {
            throw const FormatException();
          }
        }
        for (final slot in retired) {
          if (slot is! String || !_isProfileId(slot) || !slots.add(slot)) {
            throw const FormatException();
          }
        }
        final routes = <ProviderRole, ProviderRoute>{};
        for (final entry in roles.entries) {
          final role = ProviderRole.values.byName(entry.key as String);
          final row = entry.value as Map;
          final route = (
            connectionId: row['connection'] as String,
            model: row['model'] as String,
            upstream: row['upstream'] as String?,
          );
          _checkRoute(role, route, loaded);
          // assign() always lists a routed model on its connection.
          final profile = loaded.firstWhere((p) => p.id == route.connectionId);
          if (!profile.models.any(
            (model) =>
                model.id == route.model &&
                model.upstream == route.upstream &&
                model.capability.supports(role),
          )) {
            throw const FormatException();
          }
          routes[role] = route;
        }
        for (final profile in loaded) {
          for (final model in profile.models) {
            _checkModel(profile.provider, model);
          }
        }
        _routes = Map.unmodifiable(routes);
        _profiles = List.unmodifiable(loaded);
        _retiredKeys = Set.unmodifiable(retired.cast<String>());
        return;
      }
      throw const FormatException();
    } on Object {
      loadError = 'Saved connections could not be read, so changes cannot be saved. You can still use a chat key until Duo closes. Repair or move provider-profiles-v1.json to save connections again.';
    }
  }

  static String _newId() {
    final random = Random.secure();
    return List.generate(
      16,
      (_) => random.nextInt(256),
    ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  }

  /// Only OpenAI-compatible servers keep an address, and it must pass the
  /// http/https rule.
  static bool _validServer(LiveProvider provider, Object? url) {
    if (provider != LiveProvider.openaiCompatible) return url == null;
    if (url is! String) return false;
    try {
      return parseCompatibleServerUrl(url).toString() == url;
    } on AgentFailure {
      return false;
    }
  }

  static bool _validName(String name) =>
      name.isNotEmpty &&
      name.length <= 80 &&
      !name.codeUnits.any((code) => code <= 0x1f || code == 0x7f);

  ProviderProfile find(String id) =>
      _profiles.where((profile) => profile.id == id).firstOrNull ??
      (throw const ProviderProfileException(
        'This connection is no longer saved.',
      ));

  void _ensureWritable() {
    if (loadError case final message?) {
      throw ProviderProfileException(message);
    }
  }

  Future<void> _persist(
    List<ProviderProfile> profiles,
    Set<String> retiredKeys, {
    Map<ProviderRole, ProviderRoute>? routes,
  }) async {
    _ensureWritable();
    final temp = File('${_file.path}.tmp');
    try {
      await temp.writeAsString(
        jsonEncode({
          'version': 2,
          'roles': {
            for (final entry in (routes ?? _routes).entries)
              entry.key.name: {
                'connection': entry.value.connectionId,
                'model': entry.value.model,
                'upstream': entry.value.upstream,
              },
          },
          'profiles': profiles.map((profile) => profile._toJson()).toList(),
          'retiredKeyringIds': retiredKeys.toList(),
        }),
        flush: true,
      );
      await temp.rename(_file.path);
    } on FileSystemException {
      throw const ProviderProfileException(
        'Saved connections could not be updated. Check workspace permissions and disk space.',
      );
    }
    _profiles = List.unmodifiable(profiles);
    if (routes != null) _routes = Map.unmodifiable(routes);
    _retiredKeys = Set.unmodifiable(retiredKeys);
  }

  Future<ProviderCredential> authorize(String id, {String? sessionKey}) async {
    final profile = find(id);
    if (profile.provider.installed &&
        await InstalledAgents.find(profile.provider) == null) {
      throw const ProviderProfileException(
        'The saved agent executable is unavailable.',
      );
    }
    if (profile.provider == LiveProvider.openaiCompatible) {
      final slot = profile._keyId;
      return compatibleCredential(
        profile.baseUrl!,
        sessionKey ?? (slot == null ? '' : await _keyring.read(slot)),
      );
    }
    final slot = profile._keyId;
    if (profile.provider == LiveProvider.chatgpt) {
      return (await planAccount(id)).credential();
    }
    final key = profile.provider.keyless
        ? ''
        : sessionKey ??
              (slot == null
                  ? throw const ProviderProfileException('Enter the API key.')
                  : await _keyring.read(slot));
    return ProviderCredential(
      profile.provider,
      key,
      usageScope: profile.provider == LiveProvider.openrouter
          ? profile.id
          : null,
    );
  }

  void _checkRoute(
    ProviderRole role,
    ProviderRoute route,
    List<ProviderProfile> profiles,
  ) {
    final profile = profiles
        .where((p) => p.id == route.connectionId)
        .firstOrNull;
    if (profile == null ||
        !role.supports(profile.provider) ||
        !validProviderModel(profile.provider, route.model) ||
        (profile.provider == LiveProvider.chatgpt &&
            !profile.models.any((m) => m.id == route.model)) ||
        (profile.provider == LiveProvider.deepgram &&
            !SpeechProvider.deepgram.models.containsKey(route.model)) ||
        (profile.provider == LiveProvider.speechmatics &&
            !SpeechProvider.speechmatics.models.containsKey(route.model)) ||
        (profile.provider == LiveProvider.openrouter
            ? route.upstream == null || !validOpenRouterPin(route.upstream!)
            : route.upstream != null)) {
      throw const ProviderProfileException(
        'Choose a connection and model that support this role.',
      );
    }
  }

  ProviderProfile _withModels(
    ProviderProfile profile,
    Iterable<ConnectionModel> models,
  ) => ProviderProfile._(
    profile.id,
    profile.name,
    profile.provider,
    profile.modelId,
    profile._keyId,
    models: List.unmodifiable(models),
    autoConnect: profile.autoConnect,
    baseUrl: profile.baseUrl,
  );

  void _checkModel(LiveProvider provider, ConnectionModel model) {
    final role = switch (model.capability) {
      ModelCapability.chat => ProviderRole.chat,
      ModelCapability.text => ProviderRole.memory,
      ModelCapability.speech => ProviderRole.transcription,
    };
    final profile = ProviderProfile._(
      'model',
      'model',
      provider,
      '',
      null,
      models: [model],
    );
    _checkRoute(
      role,
      (connectionId: profile.id, model: model.id, upstream: model.upstream),
      [profile],
    );
  }

  Future<void> setModels(String id, List<ConnectionModel> models) async {
    final profile = find(id);
    if (profile.provider == LiveProvider.chatgpt) {
      throw const ProviderProfileException(
        'ChatGPT provides this account’s eligible models.',
      );
    }
    for (final model in models) {
      _checkModel(profile.provider, model);
    }
    for (final entry in _routes.entries.where(
      (entry) => entry.value.connectionId == id,
    )) {
      if (!models.any(
        (model) =>
            model.id == entry.value.model &&
            model.upstream == entry.value.upstream &&
            model.capability.supports(entry.key),
      )) {
        throw const ProviderProfileException(
          'Unassign the model from its roles before removing it.',
        );
      }
    }
    await _persist([
      for (final item in _profiles)
        if (item.id == id) _withModels(item, models.toSet()) else item,
    ], _retiredKeys);
  }

  /// Persists whether this connection reconnects at the next startup.
  Future<void> setAutoConnect(String id, bool value) async {
    final profile = find(id);
    if (profile.autoConnect == value) return;
    await _persist([
      for (final item in _profiles)
        if (item.id == id)
          ProviderProfile._(
            item.id,
            item.name,
            item.provider,
            item.modelId,
            item._keyId,
            models: item.models,
            autoConnect: value,
            baseUrl: item.baseUrl,
          )
        else
          item,
    ], _retiredKeys);
  }

  Future<void> assign(ProviderRole role, ProviderRoute? route) async {
    final routes = {..._routes};
    if (route == null) {
      routes.remove(role);
    } else {
      _checkRoute(role, route, _profiles);
      routes[role] = route;
    }
    final profiles = [..._profiles];
    if (route != null) {
      final index = profiles.indexWhere(
        (profile) => profile.id == route.connectionId,
      );
      final profile = profiles[index];
      if (!profile.models.any(
        (model) =>
            model.id == route.model &&
            model.upstream == route.upstream &&
            model.capability.supports(role),
      )) {
        profiles[index] = _withModels(profile, [
          ...profile.models,
          (
            id: route.model,
            upstream: route.upstream,
            capability: role.isSpeech
                ? ModelCapability.speech
                : ModelCapability.chat,
          ),
        ]);
      }
    }
    await _persist(profiles, _retiredKeys, routes: routes);
  }

  Future<({String id, bool retiredKey})> save({
    String? id,
    required String name,
    required LiveProvider provider,
    required String model,
    required ProfileKeyChange keyChange,
    required String key,
    String? baseUrl,
  }) async {
    _ensureWritable();
    if (!_validName(name) ||
        (model.isNotEmpty && !validProviderModel(provider, model))) {
      throw const ProviderProfileException(
        'Enter a connection name of up to 80 characters. Any model ID must match the selected service.',
      );
    }
    final previous = id == null ? null : find(id);
    final previousSlot = previous?._keyId;
    final server = provider == LiveProvider.openaiCompatible
        ? compatibleCredential(
            baseUrl ?? previous?.baseUrl ?? '',
            '',
          ).compatibleServer.toString()
        : null;
    // A saved key belongs to the server it was entered for.
    if (keyChange == ProfileKeyChange.keep &&
        previousSlot != null &&
        previous!.provider == provider &&
        previous.baseUrl != server) {
      throw const ProviderProfileException(
        'Enter the API key again when you change the server address.',
      );
    }
    if (previous != null &&
        previous.provider != provider &&
        _routes.values.any((route) => route.connectionId == id)) {
      throw const ProviderProfileException(
        'Remove this connection from its roles before changing its provider.',
      );
    }
    if (keyChange == ProfileKeyChange.keep &&
        previousSlot != null &&
        previous!.provider != provider) {
      throw const ProviderProfileException(
        'Supply a new key or forget the saved key when changing providers.',
      );
    }

    var slot = keyChange == ProfileKeyChange.keep ? previousSlot : null;
    if (keyChange == ProfileKeyChange.remember) {
      if (server != null) {
        compatibleCredential(server, key);
      } else if (provider != LiveProvider.chatgpt) {
        ProviderCredential(provider, key);
      }
      if (provider.keyless) {
        throw const ProviderProfileException(
          'This connection manages its own sign-in.',
        );
      }
      slot = _newId();
      // Record the new slot before writing it. A process exit or an uncertain
      // OS response leaves a cleanup reference and the previous profile intact.
      await _persist(_profiles, {..._retiredKeys, slot});
      try {
        await _keyring.write(slot, key);
      } on ProviderKeyringException catch (error) {
        if (error.problem != KeyringProblem.writeUnconfirmed) {
          // The native write returned before submitting an item to the service.
          await _persist(_profiles, {..._retiredKeys}..remove(slot));
        }
        rethrow;
      }
    }
    final updated = ProviderProfile._(
      id ?? _newId(),
      name,
      provider,
      model,
      slot,
      models:
          (previous?.provider == provider ? previous?.models : null) ??
          [
            if (model.isNotEmpty && provider != LiveProvider.openrouter)
              (
                id: model,
                upstream: null,
                capability: provider.speechOnly
                    ? ModelCapability.speech
                    : ModelCapability.chat,
              ),
          ],
      // A forgotten or replaced key stops automatic reconnection until the
      // user connects again.
      autoConnect:
          previous != null &&
          previous.autoConnect &&
          previous.provider == provider &&
          (provider.keyless ||
              (provider == LiveProvider.openaiCompatible && slot == null) ||
              (slot != null && slot == previousSlot)),
      baseUrl: server,
    );
    await _persist(
      [
        for (final profile in _profiles)
          if (profile.id == id) updated else profile,
        if (id == null) updated,
      ],
      {..._retiredKeys}
        ..remove(slot)
        ..addAll([
          if (previousSlot != null && previousSlot != slot) previousSlot,
        ]),
    );
    return (
      id: updated.id,
      retiredKey: previousSlot != null && previousSlot != slot,
    );
  }

  Future<bool> delete(String id) async {
    final profile = find(id);
    await _persist(
      _profiles.where((entry) => entry.id != id).toList(),
      {..._retiredKeys, ?profile._keyId},
      routes: {
        for (final entry in _routes.entries)
          if (entry.value.connectionId != id) entry.key: entry.value,
      },
    );
    if (profile.provider == LiveProvider.chatgpt) {
      _sessionVaultKeys.remove(id);
      await plans.remove(id);
    }
    return profile.remembersKey;
  }

  Future<void> cleanUp() async {
    ProviderKeyringException? firstFailure;
    for (final slot in _retiredKeys.toList()) {
      try {
        await _keyring.remove(slot);
      } on ProviderKeyringException catch (error) {
        firstFailure ??= error;
        continue;
      }
      await _persist(_profiles, {..._retiredKeys}..remove(slot));
    }
    if (firstFailure != null) throw firstFailure;
  }
}

/// A credential for an OpenAI-compatible server, with the address rules
/// explained in plain words.
ProviderCredential compatibleCredential(String baseUrl, String key) {
  try {
    return ProviderCredential.compatible(baseUrl, key);
  } on AgentFailure catch (error) {
    throw ProviderProfileException(compatibleServerMessage(error.code));
  }
}

String compatibleServerMessage(String code) => switch (code) {
  'compatible_url_https_required' => 'Use https for a server on the internet. Plain http works only on this computer or a private network address, such as 192.168.x.x.',
  'compatible_url_invalid' =>
    'Enter the server address, such as http://127.0.0.1:1234/v1.',
  _ => 'Check the API key. It cannot contain spaces.',
};

bool _isLowerHexDigit(int code) =>
    (code >= 0x30 && code <= 0x39) || (code >= 0x61 && code <= 0x66);
