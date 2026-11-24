import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:agp_agent/agp_agent.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

String providerName(LiveProvider provider) => switch (provider) {
  LiveProvider.openai => 'OpenAI',
  LiveProvider.gemini => 'Gemini',
};

/// The credential in use belongs to this connection and is never serialized.
class SessionProvider {
  SessionProvider(this.provider, this.modelId, String key)
    : credential = ProviderCredential(provider, key) {
    if (!validModelId(modelId)) {
      throw ArgumentError('Enter a valid provider model ID.');
    }
    if (key.contains('\u0000')) {
      throw const AgentFailure('provider_credential');
    }
  }

  static bool validModelId(String model) =>
      RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$').hasMatch(model);

  final LiveProvider provider;
  final String modelId;
  final ProviderCredential credential;

  @override
  String toString() => 'SessionProvider(redacted)';
}

class ProviderProfile {
  const ProviderProfile._(
    this.id,
    this.name,
    this.provider,
    this.modelId,
    this._keyId,
  );

  final String id;
  final String name;
  final LiveProvider provider;
  final String modelId;
  final String? _keyId;
  bool get remembersKey => _keyId != null;

  Map<String, Object?> _toJson() => {
    'id': id,
    'name': name,
    'provider': provider.name,
    'model': modelId,
    'keyringId': _keyId,
  };
}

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
        KeyringProblem.missing => 'The remembered key is missing. Edit this profile to replace it, or use a session-only key.',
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

  static final _idPattern = RegExp(r'^[0-9a-f]{32}$');
  final File _file;
  final ProviderKeyring _keyring;
  List<ProviderProfile> _profiles = const [];
  Set<String> _retiredKeys = const {};
  String? loadError;

  List<ProviderProfile> get profiles => _profiles;
  bool get cleanupPending => _retiredKeys.isNotEmpty;

  Future<void> load() async {
    try {
      if (!await _file.exists()) return;
      final decoded = jsonDecode(await _file.readAsString());
      if (decoded case {
        'version': 1,
        'profiles': List<dynamic> rows,
        'retiredKeyringIds': List<dynamic> retired,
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
              }
              when _idPattern.hasMatch(id) &&
                  ids.add(id) &&
                  _validName(name) &&
                  SessionProvider.validModelId(model) &&
                  (slot == null ||
                      (_idPattern.hasMatch(slot) && slots.add(slot)))) {
            loaded.add(
              ProviderProfile._(
                id,
                name,
                LiveProvider.values.byName(provider),
                model,
                slot,
              ),
            );
          } else {
            throw const FormatException();
          }
        }
        for (final slot in retired) {
          if (slot is! String ||
              !_idPattern.hasMatch(slot) ||
              !slots.add(slot)) {
            throw const FormatException();
          }
        }
        _profiles = List.unmodifiable(loaded);
        _retiredKeys = Set.unmodifiable(retired.cast<String>());
        return;
      }
      throw const FormatException();
    } on Object {
      loadError = 'Saved profiles could not be read. You can still connect with a session-only key.';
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
      !name.contains(RegExp(r'[\x00-\x1f\x7f]'));

  ProviderProfile _find(String id) =>
      _profiles.where((profile) => profile.id == id).firstOrNull ??
      (throw const ProviderProfileException(
        'This profile is no longer saved.',
      ));

  void _ensureWritable() {
    if (loadError case final message?) {
      throw ProviderProfileException(message);
    }
  }

  Future<void> _persist(
    List<ProviderProfile> profiles,
    Set<String> retiredKeys,
  ) async {
    _ensureWritable();
    final temp = File('${_file.path}.tmp');
    try {
      await temp.writeAsString(
        jsonEncode({
          'version': 1,
          'profiles': profiles.map((profile) => profile._toJson()).toList(),
          'retiredKeyringIds': retiredKeys.toList(),
        }),
        flush: true,
      );
      await temp.rename(_file.path);
    } on FileSystemException {
      throw const ProviderProfileException(
        'Saved profiles could not be updated. Check workspace permissions and disk space.',
      );
    }
    _profiles = List.unmodifiable(profiles);
    _retiredKeys = Set.unmodifiable(retiredKeys);
  }

  Future<SessionProvider> connect(String id, {String? sessionKey}) async {
    final profile = _find(id);
    final slot = profile._keyId;
    final key =
        sessionKey ??
        (slot == null
            ? throw const ProviderProfileException('Enter a session-only key.')
            : await _keyring.read(slot));
    return SessionProvider(profile.provider, profile.modelId, key);
  }

  Future<bool> save({
    String? id,
    required String name,
    required LiveProvider provider,
    required String model,
    required ProfileKeyChange keyChange,
    required String key,
  }) async {
    _ensureWritable();
    if (!_validName(name) || !SessionProvider.validModelId(model)) {
      throw const ProviderProfileException(
        'Enter a profile name (up to 80 characters) and a valid model ID.',
      );
    }
    final previous = id == null ? null : _find(id);
    final previousSlot = previous?._keyId;
    if (keyChange == ProfileKeyChange.keep &&
        previousSlot != null &&
        previous!.provider != provider) {
      throw const ProviderProfileException(
        'Supply a new key or forget the saved key when changing providers.',
      );
    }

    var slot = keyChange == ProfileKeyChange.keep ? previousSlot : null;
    if (keyChange == ProfileKeyChange.remember) {
      SessionProvider(provider, model, key);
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
    return previousSlot != null && previousSlot != slot;
  }

  Future<bool> delete(String id) async {
    final profile = _find(id);
    await _persist(_profiles.where((entry) => entry.id != id).toList(), {
      ..._retiredKeys,
      ?profile._keyId,
    });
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
