import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:agp_agent/agp_agent.dart' show LiveProvider;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'desktop_controller.dart';
import 'desktop_provider_profiles.dart';
import 'desktop_speech_provider.dart';

/// A saved selection is metadata. Credential validation and automatic dispatch
/// are session-scoped, including when a key is remembered.
class DesktopSpeechProfiles extends ChangeNotifier {
  DesktopSpeechProfiles(
    this.workspace, {
    SpeechCloud? cloud,
    ProviderKeyring? keyring,
  }) : cloud = cloud ?? SpeechCloud(),
       _keyring = keyring ?? const DesktopProviderKeyring(),
       _file = File(p.join(workspace.path, 'transcription-profiles-v1.json'));

  final Directory workspace;
  final SpeechCloud cloud;
  final ProviderKeyring _keyring;
  final File _file;
  final _saved = <SpeechProvider, SpeechProfile>{};
  final _slots = <SpeechProvider, String>{};
  final _remembered = <SpeechProvider>{};
  bool _migrated = false;
  final _keys = <SpeechProvider, String>{};
  final _validated = <SpeechProvider>{};
  SpeechProvider? selected;
  DesktopController? _connections;
  ProviderRoute? _routerAssignment;
  SessionProvider? _routerSession;

  bool get hasRouterAssignment =>
      _assignedProvider == SpeechProvider.openrouter;
  SpeechProvider? _assignedProvider;
  SpeechProvider? get assignedProvider => _assignedProvider;

  static LiveProvider _live(SpeechProvider speech) => switch (speech) {
    SpeechProvider.speechmatics => LiveProvider.speechmatics,
    SpeechProvider.deepgram => LiveProvider.deepgram,
    SpeechProvider.openrouter => LiveProvider.openrouter,
    SpeechProvider.local => LiveProvider.local,
  };

  Future<void> migrateCredentials(DesktopController controller) async {
    if (loadError != null || _migrated) return;
    final direct = _saved.values.where(
      (item) =>
          item.provider == SpeechProvider.speechmatics ||
          item.provider == SpeechProvider.deepgram,
    );
    try {
      await controller.importLegacySpeechConnections([
        for (final profile in direct)
          (
            provider: _live(profile.provider),
            model: profile.model,
            keyringId: _slots[profile.provider],
            selected: selected == profile.provider,
          ),
      ]);
      if (direct.isNotEmpty) {
        // Profiles and remembered keys are now owned by Connections. Retain
        // the language preferences and local runtime metadata in this file.
        _slots.clear();
        _remembered.clear();
        if (selected?.cloud == true) selected = null;
        _migrated = true;
        await _persist();
      }
    } catch (_) {
      loadError =
          'Could not migrate saved speech connections. Restart AGP to retry.';
    }
  }

  SessionProvider? get routerSession =>
      hasRouterAssignment ? _routerSession : null;

  Future<void> saveLanguage(SpeechOption language) async {
    final provider = _assignedProvider;
    if (provider == null || provider == SpeechProvider.openrouter) return;
    final current = profile(provider);
    final next = (
      provider: provider,
      model: current.model,
      language: language,
      python: '',
      whisper: '',
      diarizer: '',
    );
    _checkSelection(next);
    final prior = _saved[provider];
    _saved[provider] = next;
    try {
      await _persist();
    } catch (_) {
      if (prior == null) {
        _saved.remove(provider);
      } else {
        _saved[provider] = prior;
      }
      rethrow;
    }
    dispatch = SpeechDispatch.manual;
    notifyListeners();
  }

  SpeechProvider? get batchProvider => _assignedProvider ?? selected;

  void bindConnections(DesktopController? controller) {
    _connections?.removeListener(_syncConnections);
    _connections = controller;
    controller?.addListener(_syncConnections);
    _syncConnections();
  }

  void _syncConnections() {
    final route = _connections?.providerRoute(ProviderRole.transcription);
    final session = _connections?.providerForRole(ProviderRole.transcription);
    if (_routerAssignment == route &&
        identical(_routerSession?.credential, session?.credential)) {
      return;
    }
    _routerAssignment = route;
    final provider = route == null
        ? null
        : _connections!.providerProfiles
              .where((item) => item.id == route.connectionId)
              .firstOrNull
              ?.provider;
    _assignedProvider = switch (provider) {
      LiveProvider.openrouter => SpeechProvider.openrouter,
      LiveProvider.speechmatics => SpeechProvider.speechmatics,
      LiveProvider.deepgram => SpeechProvider.deepgram,
      _ => null,
    };
    _routerSession = session;
    // Switching routes never carries an earlier automatic dispatch grant.
    dispatch = SpeechDispatch.manual;
    notifyListeners();
  }

  SpeechDispatch dispatch = SpeechDispatch.manual;
  String? loadError;

  SpeechProfile profile(SpeechProvider provider) {
    final saved = _saved[provider];
    final model = provider == _assignedProvider
        ? _routerAssignment!.model
        : saved?.model ?? provider.models.keys.firstOrNull ?? '';
    final languages = speechOptions(provider, model);
    final language = saved?.language;
    final chosen = languages.contains(language)
        ? language!
        : defaultSpeechOption(languages);
    return (
      provider: provider,
      model: model,
      language: chosen,
      python: saved?.python ?? '',
      whisper: saved?.whisper ?? '',
      diarizer: saved?.diarizer ?? '',
    );
  }

  bool ready(SpeechProvider provider) => provider == _assignedProvider
      ? _routerSession != null &&
            (provider == SpeechProvider.openrouter ||
                provider.models.containsKey(_routerAssignment?.model))
      : _validated.contains(provider);
  bool remembered(SpeechProvider provider) => _remembered.contains(provider);

  bool canLive(SpeechProfile profile) =>
      profile.provider.cloud &&
      profile.provider.models.containsKey(profile.model) &&
      speechOptions(profile.provider, profile.model).contains(profile.language);

  ({SpeechProfile profile, String? key, SpeechDispatch mode})? get automatic {
    final provider = batchProvider;
    if (hasRouterAssignment ||
        dispatch == SpeechDispatch.manual ||
        provider == null ||
        !ready(provider)) {
      return null;
    }
    final active = profile(provider);
    return (profile: active, key: keyFor(active), mode: dispatch);
  }

  String? keyFor(SpeechProfile profile) {
    if (profile.provider == _assignedProvider &&
        _assignedProvider != SpeechProvider.openrouter) {
      if (!ready(profile.provider) ||
          profile != this.profile(profile.provider)) {
        throw const SpeechFailure(
          'The speech connection changed. Review it in Settings.',
        );
      }
      return _routerSession!.credential.withSpeechKey((key) => key);
    }
    if (!ready(profile.provider) || _saved[profile.provider] != profile) {
      throw const SpeechFailure(
        'Validate this selection in Settings → Transcription first.',
      );
    }
    return _keys[profile.provider];
  }

  void setDispatch(SpeechDispatch mode) {
    final provider = batchProvider;
    if (mode != SpeechDispatch.manual &&
        (hasRouterAssignment ||
            provider == null ||
            !ready(provider) ||
            (mode == SpeechDispatch.live && !canLive(profile(provider))))) {
      throw const SpeechFailure(
        'Validate a provider with this capability first.',
      );
    }
    dispatch = mode;
    notifyListeners();
  }

  Future<void> load() async {
    try {
      if (!await _file.exists()) return;
      final data = jsonDecode(await _file.readAsString()) as Map;
      if (data['version'] != 1) throw const FormatException();
      _migrated = data['connectionsMigrated'] == true;
      final profiles = <SpeechProvider, SpeechProfile>{};
      final slots = <SpeechProvider, String>{};
      final remembered = <SpeechProvider>{};
      for (final raw in data['profiles'] as List) {
        final provider = SpeechProvider.values.byName(
          raw['provider'] as String,
        );
        final profile = (
          provider: provider,
          model: raw['model'] as String,
          language: SpeechOption.values.byName(raw['language'] as String),
          python: raw['python'] as String,
          whisper: raw['whisper'] as String,
          diarizer: raw['diarizer'] as String,
        );
        _checkSelection(profile);
        if (profiles.containsKey(provider)) throw const FormatException();
        profiles[provider] = profile;
        if (raw['slot'] case final String slot) {
          if (!_isSpeechSlot(slot) ||
              !provider.cloud ||
              slots.containsValue(slot)) {
            throw const FormatException();
          }
          slots[provider] = slot;
        }
        if (raw['remembered'] == true) {
          if (!slots.containsKey(provider)) throw const FormatException();
          remembered.add(provider);
        }
      }
      final active = data['selected'] as String?;
      if (active != null) {
        selected = SpeechProvider.values.byName(active);
        if (!profiles.containsKey(selected)) throw const FormatException();
      }
      _saved.addAll(profiles);
      _slots.addAll(slots);
      _remembered.addAll(remembered);
    } catch (_) {
      selected = null;
      loadError = 'Saved transcription profiles are unreadable. Repair or move transcription-profiles-v1.json before saving settings.';
    }
  }

  Future<void> validateAndSave(
    SpeechProfile profile,
    String typed, {
    required bool remember,
  }) async {
    if (loadError case final error?) throw SpeechFailure(error);
    _checkSelection(profile);
    final provider = profile.provider;
    String? key;
    if (provider.cloud) {
      key = typed.trim();
      if (key.isEmpty) {
        final slot = _slots[provider];
        key =
            _keys[provider] ??
            (slot == null
                ? throw SpeechFailure('Enter a ${provider.label} API key.')
                : await _keyring.read(slot));
      }
      if (!_isSpeechKey(key)) {
        throw const SpeechFailure('Enter a valid API key without spaces.');
      }
      await cloud.validate(profile, key);
      if (remember) {
        final random = Random.secure();
        final slot = _slots.putIfAbsent(
          provider,
          () =>
              'transcription-${List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}',
        );
        // Persist the slot before asking Secret Service to write. A failed or
        // interrupted write can be cleaned up even if no profile was validated.
        _saved.putIfAbsent(provider, () => profile);
        await _persist();
        await _keyring.write(slot, key);
        _remembered.add(provider);
      }
    } else {
      await localSpeech(workspace, profile);
    }
    final prior = _saved[provider];
    _saved[provider] = profile;
    try {
      await _persist(select: provider);
    } catch (_) {
      if (prior == null) {
        _saved.remove(provider);
      } else {
        _saved[provider] = prior;
      }
      rethrow;
    }
    selected = provider;
    dispatch = SpeechDispatch.manual;
    if (key != null) _keys[provider] = key;
    _validated.add(provider);
    notifyListeners();
  }

  bool hasKeySlot(SpeechProvider provider) => _slots.containsKey(provider);

  Future<void> disconnect(SpeechProvider provider) async {
    _validated.remove(provider);
    _keys.remove(provider);
    if (selected == provider) dispatch = SpeechDispatch.manual;
    notifyListeners();
  }

  Future<void> forget(SpeechProvider provider) async {
    if (loadError case final error?) throw SpeechFailure(error);
    if (_slots[provider] case final slot?) await _removeKey(provider, slot);
    await disconnect(provider);
    await _persist();
  }

  Future<void> _removeKey(SpeechProvider provider, String slot) async {
    try {
      await _keyring.remove(slot);
    } on ProviderKeyringException catch (error) {
      if (error.problem != KeyringProblem.missing) rethrow;
    }
    _slots.remove(provider);
    _remembered.remove(provider);
  }

  Future<void> _persist({SpeechProvider? select}) async {
    final temp = File('${_file.path}.tmp');
    await temp.writeAsString(
      jsonEncode({
        'version': 1,
        'connectionsMigrated': _migrated,
        'selected': (select ?? selected)?.name,
        'profiles': [
          for (final item in _saved.values)
            {
              'provider': item.provider.name,
              'model': item.model,
              'language': item.language.name,
              'python': item.python,
              'whisper': item.whisper,
              'diarizer': item.diarizer,
              'slot': _slots[item.provider],
              'remembered': remembered(item.provider),
            },
        ],
      }),
      flush: true,
    );
    await temp.rename(_file.path);
  }

  @override
  void dispose() {
    _connections?.removeListener(_syncConnections);
    super.dispose();
  }

  void _checkSelection(SpeechProfile profile) {
    if (!profile.provider.models.containsKey(profile.model) ||
        !speechOptions(
          profile.provider,
          profile.model,
        ).contains(profile.language)) {
      throw const SpeechFailure('Choose a supported model and language.');
    }
  }
}

Future<List<SpeechWord>> localSpeech(
  Directory workspace,
  SpeechProfile profile, {
  File? wav,
  List<double> captureBreaks = const [],
}) async {
  if (![
    profile.python,
    profile.whisper,
    profile.diarizer,
  ].every(p.isAbsolute)) {
    throw const SpeechFailure(
      'Enter absolute paths to Python and both installed model directories.',
    );
  }
  if (!await File(profile.python).exists() ||
      !await Directory(profile.whisper).exists() ||
      !await Directory(profile.diarizer).exists()) {
    throw const SpeechFailure(
      'Python or an installed model directory is missing. Review the paths.',
    );
  }
  final dir = await workspace.createTemp('local-speech-');
  try {
    final script = File(p.join(dir.path, 'transcribe_local.py'));
    await script.writeAsString(
      await rootBundle.loadString('assets/transcribe_local.py'),
    );
    final result = File(p.join(dir.path, 'words.json'));
    final process = await Process.start(
      profile.python,
      [
        script.path,
        wav == null ? 'probe' : 'transcribe',
        profile.whisper,
        profile.diarizer,
        profile.language.code,
        if (wav != null) ...[wav.path, result.path, jsonEncode(captureBreaks)],
      ],
      includeParentEnvironment: false,
      environment: {
        if (Platform.isWindows) ...{
          for (final name in ['SystemRoot', 'WINDIR', 'PATH'])
            name: ?Platform.environment[name],
          'TEMP': dir.path,
          'TMP': dir.path,
          // Windows Python resolves ~ from USERPROFILE rather than HOME.
          // Give libraries the disposable workspace, not the user's profile.
          'USERPROFILE': dir.path,
        } else
          'PATH': '/usr/bin:/bin',
        'HOME': dir.path,
        'TMPDIR': dir.path,
        'XDG_CACHE_HOME': dir.path,
        'HF_HOME': dir.path,
        'MPLCONFIGDIR': dir.path,
        'HF_HUB_OFFLINE': '1',
        'TRANSFORMERS_OFFLINE': '1',
        'HF_HUB_DISABLE_TELEMETRY': '1',
        'PYANNOTE_METRICS_ENABLED': '0',
        'PYTHONNOUSERSITE': '1',
        'OMP_NUM_THREADS': '4',
        'MKL_NUM_THREADS': '4',
      },
    );
    process.stdout.drain<void>().ignore();
    process.stderr.drain<void>().ignore();
    final code = await process.exitCode.timeout(
      wav == null ? const Duration(minutes: 2) : const Duration(hours: 2),
      onTimeout: () async {
        await stopLocalSpeechProcess(process);
        throw const SpeechFailure(
          'Local inference timed out. Check the CPU runtime and model installation.',
        );
      },
    );
    if (code != 0) {
      throw SpeechFailure(switch (code) {
        2 => 'Install a complete multilingual CTranslate2 Whisper model.',
        3 => 'Install the complete pyannote Community-1 model directory.',
        4 => 'Choose multilingual Whisper weights.',
        5 => 'The saved audio is incomplete or has an unsupported format. Inspect the recording before retrying.',
        6 => 'The local transcript had invalid timing and was not saved. Review the audio or try another model.',
        7 => 'Local audio-decoder versions are incompatible. Reinstall the tested transcription dependencies.',
        _ => 'Python could not load or run the models. Check faster-whisper, pyannote.audio 4, and their CPU dependencies.',
      });
    }
    if (wav == null) return [];
    if (await result.length() > 64 * 1024 * 1024) {
      throw const SpeechFailure('The local transcript exceeded 64 MiB.');
    }
    final rows = jsonDecode(await result.readAsString()) as List;
    return [
      for (final row in rows)
        speechWord(
          row['start'],
          row['end'],
          row['text'],
          row['speaker'] as String?,
          overlap: row['overlap'] == true,
        ),
    ];
  } on ProcessException {
    throw const SpeechFailure(
      'Could not start Python. Check that the configured interpreter is executable.',
    );
  } finally {
    await dir.delete(recursive: true);
  }
}

/// Windows virtual-environment launchers create a separate interpreter child.
/// Terminating only the launcher can leave model inference running after timeout.
@visibleForTesting
Future<void> stopLocalSpeechProcess(Process process) async {
  if (Platform.isWindows) {
    final windows = Platform.environment['SystemRoot'] ?? r'C:\Windows';
    try {
      await Process.run(
        p.join(windows, 'System32', 'taskkill.exe'),
        ['/PID', '${process.pid}', '/T', '/F'],
        includeParentEnvironment: false,
        environment: {'SystemRoot': windows, 'WINDIR': windows},
      );
    } finally {
      process.kill(ProcessSignal.sigkill);
    }
  } else {
    process.kill(ProcessSignal.sigkill);
  }
  await process.exitCode;
}

bool _isLowerHexDigit(int code) =>
    (code >= 0x30 && code <= 0x39) || (code >= 0x61 && code <= 0x66);

bool _isSpeechSlot(String slot) {
  const prefix = 'transcription-';
  return slot.length == prefix.length + 32 &&
      slot.startsWith(prefix) &&
      slot.codeUnits.skip(prefix.length).every(_isLowerHexDigit);
}

bool _isSpeechKey(String key) =>
    key.isNotEmpty &&
    key.length <= 1024 &&
    key.codeUnits.every((code) => code >= 0x21 && code <= 0x7e);
