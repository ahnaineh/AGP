import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:agp_agent/agp_agent.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'desktop_speech_provider.dart';

String providerName(LiveProvider provider) => switch (provider) {
  LiveProvider.openai => 'OpenAI · direct',
  LiveProvider.gemini => 'Google Gemini · direct',
  LiveProvider.anthropic => 'Anthropic · direct',
  LiveProvider.openrouter => 'OpenRouter',
  LiveProvider.local => 'Ollama · on this computer',
  LiveProvider.speechmatics => 'Speechmatics',
  LiveProvider.deepgram => 'Deepgram',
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
    this.legacySpeech = false,
  });

  final String id;
  final String name;
  final LiveProvider provider;
  final String modelId;
  final String? _keyId;
  final List<ConnectionModel> models;
  final bool legacySpeech;
  bool get remembersKey => _keyId != null;

  Map<String, Object?> _toJson() => {
    'id': id,
    'name': name,
    'provider': provider.name,
    'model': modelId,
    'keyringId': _keyId,
    'models': [
      for (final model in models)
        {
          'id': model.id,
          'upstream': model.upstream,
          'capability': model.capability.name,
        },
    ],
    if (legacySpeech) 'legacySpeech': true,
  };
}

enum ProviderRole {
  chat('Chat'),
  memory('Memory synthesis'),
  transcription('Transcription'),
  compaction('Chat compaction'),
  headsUp('Heads-up');

  const ProviderRole(this.label);
  final String label;

  bool get inheritsChat => this != chat && this != transcription;

  bool supports(LiveProvider provider) => this == transcription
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
    chat => role != ProviderRole.transcription,
    text => role != ProviderRole.chat && role != ProviderRole.transcription,
    speech => role == ProviderRole.transcription,
  };
}

typedef ConnectionModel = ({
  String id,
  String? upstream,
  ModelCapability capability,
});
typedef LegacySpeechConnection = ({
  LiveProvider provider,
  String model,
  String? keyringId,
  bool selected,
});

typedef ProviderRoute = ({String connectionId, String model, String? upstream});

enum ProfileKeyChange { keep, remember, forget }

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
        KeyringProblem.locked => 'The system keyring is locked. Unlock it in your desktop keyring app and retry, or use a session-only key.',
        KeyringProblem.unavailable => 'The system keyring is unavailable. Check that Secret Service and a default keyring are set up, or use a session-only key.',
        KeyringProblem.missing => 'The remembered key is missing. Edit this connection to replace it, or use a session-only key.',
        KeyringProblem.writeUnconfirmed => 'The keyring could not confirm the write. Retry keyring cleanup to remove any copy it saved.',
      });

  final KeyringProblem problem;
}

abstract interface class ProviderKeyring {
  Future<String> read(String id);
  Future<void> write(String id, String key);
  Future<void> remove(String id);
}

class LinuxProviderKeyring implements ProviderKeyring {
  const LinuxProviderKeyring();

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
  ProviderProfiles(Directory workspace, this._keyring)
    : _file = File(p.join(workspace.path, 'provider-profiles-v1.json'));

  static bool _isSpeechSlot(String slot) {
    const prefix = 'transcription-';
    return slot.startsWith(prefix) &&
        _isProfileId(slot.substring(prefix.length));
  }

  static bool _validSlot(String slot) =>
      _isProfileId(slot) || _isSpeechSlot(slot);

  static bool _isProfileId(String id) =>
      id.length == 32 && id.codeUnits.every(_isLowerHexDigit);
  final File _file;
  final ProviderKeyring _keyring;
  List<ProviderProfile> _profiles = const [];
  Set<String> _retiredKeys = const {};
  String? loadError;
  Map<ProviderRole, ProviderRoute> _routes = const {};
  ProviderRoute? route(ProviderRole role) => _routes[role];

  List<ProviderProfile> get profiles => _profiles;
  bool get cleanupPending => _retiredKeys.isNotEmpty;

  Future<void> load() async {
    try {
      if (!await _file.exists()) return;
      final decoded = jsonDecode(await _file.readAsString());
      if (decoded
          case {
            'version': final int version,
            'profiles': List<dynamic> rows,
            'retiredKeyringIds': List<dynamic> retired,
          }
          when version == 1 || version == 2) {
        final ids = <String>{};
        final slots = <String>{};
        final legacyModelIds = <String>{};
        final loaded = <ProviderProfile>[];
        for (final row in rows) {
          if (row
              case {
                'id': String id,
                'name': String name,
                'provider': String provider,
                'model': String model,
                'keyringId': String? slot,
              }
              when _isProfileId(id) &&
                  ids.add(id) &&
                  _validName(name) &&
                  (version == 2 && model.isEmpty ||
                      validProviderModel(
                        LiveProvider.values.byName(provider),
                        model,
                      )) &&
                  (slot == null || (_validSlot(slot) && slots.add(slot)))) {
            if (row['models'] == null) legacyModelIds.add(id);
            loaded.add(
              ProviderProfile._(
                id,
                name,
                LiveProvider.values.byName(provider),
                model,
                slot,
                legacySpeech: row['legacySpeech'] == true,
                models: [
                  for (final model in (row['models'] as List? ?? const []))
                    (
                      id: model['id'] as String,
                      upstream: model['upstream'] as String?,
                      capability: ModelCapability.values.byName(
                        model['capability'] as String,
                      ),
                    ),
                ],
              ),
            );
          } else {
            throw const FormatException();
          }
        }
        for (final slot in retired) {
          if (slot is! String || !_validSlot(slot) || !slots.add(slot)) {
            throw const FormatException();
          }
        }
        final routes = <ProviderRole, ProviderRoute>{};
        if (version == 2) {
          for (final entry in (decoded['roles'] as Map).entries) {
            final role = ProviderRole.values.byName(entry.key as String);
            final row = entry.value as Map;
            final route = (
              connectionId: row['connection'] as String,
              model: row['model'] as String,
              upstream: row['upstream'] as String?,
            );
            _checkRoute(role, route, loaded);
            routes[role] = route;
          }
        }
        final migrated = [
          for (final profile in loaded)
            _withModels(profile, {
              ...profile.models,
              if (legacyModelIds.contains(profile.id) &&
                  profile.modelId.isNotEmpty &&
                  profile.provider != LiveProvider.openrouter)
                (
                  id: profile.modelId,
                  upstream: null,
                  capability: profile.provider.speechOnly
                      ? ModelCapability.speech
                      : ModelCapability.chat,
                ),
              for (final entry in routes.entries)
                if (entry.value.connectionId == profile.id &&
                    !profile.models.any(
                      (model) =>
                          model.id == entry.value.model &&
                          model.upstream == entry.value.upstream &&
                          model.capability.supports(entry.key),
                    ))
                  (
                    id: entry.value.model,
                    upstream: entry.value.upstream,
                    capability: entry.key == ProviderRole.transcription
                        ? ModelCapability.speech
                        : ModelCapability.chat,
                  ),
            }),
        ];
        for (final profile in migrated) {
          for (final model in profile.models) {
            _checkModel(profile.provider, model);
          }
        }
        _routes = Map.unmodifiable(routes);
        _profiles = List.unmodifiable(migrated);
        _retiredKeys = Set.unmodifiable(retired.cast<String>());
        return;
      }
      throw const FormatException();
    } on Object {
      loadError = 'Saved connections could not be read. You can still use chat for this session.';
    }
  }

  static String _newId() {
    final random = Random.secure();
    return List.generate(
      16,
      (_) => random.nextInt(256),
    ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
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
    final slot = profile._keyId;
    final key = profile.provider == LiveProvider.local
        ? ''
        : sessionKey ??
              (slot == null
                  ? throw const ProviderProfileException(
                      'Enter a session-only key.',
                    )
                  : await _keyring.read(slot));
    return ProviderCredential(profile.provider, key);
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
    legacySpeech: profile.legacySpeech,
    models: List.unmodifiable(models),
  );

  void _checkModel(LiveProvider provider, ConnectionModel model) {
    final role = switch (model.capability) {
      ModelCapability.chat => ProviderRole.chat,
      ModelCapability.text => ProviderRole.memory,
      ModelCapability.speech => ProviderRole.transcription,
    };
    final profile = ProviderProfile._('model', 'model', provider, '', null);
    _checkRoute(
      role,
      (connectionId: profile.id, model: model.id, upstream: model.upstream),
      [profile],
    );
  }

  Future<void> setModels(String id, List<ConnectionModel> models) async {
    final profile = find(id);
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

  /// Claim existing Secret Service slots by reference. No key is read, copied
  /// or made usable until the user unlocks the migrated connection.
  Future<void> importLegacySpeech(List<LegacySpeechConnection> legacy) async {
    if (legacy.isEmpty) return;
    final profiles = [..._profiles];
    final routes = {..._routes};
    for (final entry in legacy) {
      if (entry.keyringId case final slot? when !_isSpeechSlot(slot)) {
        throw const FormatException();
      }
      final existing = profiles
          .where((item) => item.provider == entry.provider && item.legacySpeech)
          .firstOrNull;
      if (existing != null) continue;
      final id = _newId();
      profiles.add(
        ProviderProfile._(
          id,
          providerName(entry.provider),
          entry.provider,
          '',
          entry.keyringId,
          legacySpeech: true,
          models: [
            (
              id: entry.model,
              upstream: null,
              capability: ModelCapability.speech,
            ),
          ],
        ),
      );
      if (entry.selected) {
        routes.putIfAbsent(
          ProviderRole.transcription,
          () => (connectionId: id, model: entry.model, upstream: null),
        );
      }
    }
    if (profiles.length != _profiles.length) {
      await _persist(profiles, _retiredKeys, routes: routes);
    }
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
            capability: role == ProviderRole.transcription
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
      ProviderCredential(provider, key);
      if (provider == LiveProvider.local) {
        throw const ProviderProfileException('Ollama does not use an API key.');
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
      legacySpeech:
          previous?.provider == provider && (previous?.legacySpeech ?? false),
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

bool _isLowerHexDigit(int code) =>
    (code >= 0x30 && code <= 0x39) || (code >= 0x61 && code <= 0x66);
