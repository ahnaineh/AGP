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
import 'desktop_route_consent.dart';
import 'desktop_speech_provider.dart';
import 'desktop_speech_scratch.dart';
import 'desktop_transcription_vocabulary.dart';

/// A saved selection is metadata. Automatic dispatch is remembered for the
/// exact provider, model, language and connection key it was allowed for.
/// Keys typed directly here are never saved.
class DesktopSpeechProfiles extends ChangeNotifier {
  DesktopSpeechProfiles(this.workspace, {SpeechCloud? cloud})
    : cloud = cloud ?? SpeechCloud(),
      _file = File(p.join(workspace.path, 'transcription-profiles-v1.json')),
      _dispatchFile = File(p.join(workspace.path, dispatchFileName)),
      vocabulary = TranscriptionVocabulary(workspace);

  static const dispatchFileName = 'transcription-dispatch-v1.json';
  final Directory workspace;
  final SpeechCloud cloud;
  final File _file;
  final File _dispatchFile;

  /// Terms every transcription engine is asked to spell the user's way.
  final TranscriptionVocabulary vocabulary;
  Map<String, Object?>? _savedDispatch;
  final _saved = <SpeechProvider, SpeechProfile>{};
  final _keys = <SpeechProvider, String>{};
  final _validated = <SpeechProvider>{};
  SpeechProvider? selected;
  // The language the user chose last. It carries over when the transcription
  // provider changes, as long as the new provider supports it.
  SpeechOption? _language;
  DesktopController? _connections;
  ProviderRoute? _routerAssignment;
  SessionProvider? _routerSession;

  bool get hasRouterAssignment =>
      _assignedProvider == SpeechProvider.openrouter;
  SpeechProvider? _assignedProvider;
  SpeechProvider? get assignedProvider => _assignedProvider;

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
    final priorLanguage = _language;
    _saved[provider] = next;
    _language = language;
    try {
      await _persist();
    } catch (_) {
      _language = priorLanguage;
      if (prior == null) {
        _saved.remove(provider);
      } else {
        _saved[provider] = prior;
      }
      rethrow;
    }
    dispatch = SpeechDispatch.manual;
    _clearSavedDispatch();
    notifyListeners();
  }

  SpeechProvider? get batchProvider => _assignedProvider ?? selected;

  void bindConnections(DesktopController? controller) {
    _connections?.removeListener(_syncConnections);
    _connections = controller;
    controller?.addListener(_syncConnections);
    _syncConnections();
    // Older files kept the language only on each provider. Take it from the
    // provider in use at startup: the shared route's, else the selected one.
    _language ??= _saved[batchProvider]?.language;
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
    // A saved grant resumes only for the same route and key.
    dispatch = SpeechDispatch.manual;
    _applySavedDispatch();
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
    final language = _wantedLanguage(provider);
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

  // The user's latest choice wins over a provider's earlier one.
  SpeechOption? _wantedLanguage(SpeechProvider provider) =>
      _language ?? _saved[provider]?.language;

  /// Explains why [provider] is not using the language the user chose.
  String? languageFallback(SpeechProvider provider) {
    final wanted = _wantedLanguage(provider);
    final used = profile(provider);
    if (wanted == null || wanted == used.language) return null;
    final model = provider.models[used.model] ?? used.model;
    return '${provider.label}${model.isEmpty ? '' : ' $model'} does not support '
        '${wanted.label}. Using ${used.language.label} instead.';
  }

  bool ready(SpeechProvider provider) => provider == _assignedProvider
      ? _routerSession != null &&
            (provider == SpeechProvider.openrouter ||
                provider.models.containsKey(_routerAssignment?.model))
      : _validated.contains(provider);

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
    // The language follows the user's latest choice; the rest must be what
    // was validated.
    if (!ready(profile.provider) || this.profile(profile.provider) != profile) {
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
    if (mode == SpeechDispatch.manual) {
      _clearSavedDispatch();
    } else {
      _saveDispatch(provider!);
    }
    notifyListeners();
  }

  void _saveDispatch(SpeechProvider provider) {
    final active = profile(provider);
    final routed = provider == _assignedProvider;
    final random = Random.secure();
    final nonce = base64Url.encode(
      List.generate(32, (_) => random.nextInt(256)),
    );
    final route = _routerAssignment;
    final record = <String, Object?>{
      'version': 1,
      'mode': dispatch.name,
      'provider': provider.name,
      'model': active.model,
      'language': active.language.name,
      'python': active.python,
      'whisper': active.whisper,
      'diarizer': active.diarizer,
      if (routed && route != null) ...{
        'connection': route.connectionId,
        'routeModel': route.model,
        'upstream': route.upstream,
        'nonce': nonce,
        'proof': routeConsentProof(_routerSession!.credential, nonce),
      },
    };
    final temporary = File('${_dispatchFile.path}.tmp');
    temporary.writeAsStringSync(jsonEncode(record), flush: true);
    temporary.renameSync(_dispatchFile.path);
    _savedDispatch = record;
  }

  void _clearSavedDispatch() {
    _savedDispatch = null;
    if (_dispatchFile.existsSync()) _dispatchFile.deleteSync();
  }

  /// Restores a saved automatic dispatch when the provider, model, language
  /// and connection key still match. A changed selection clears it. A
  /// connection that is not connected yet leaves it waiting.
  void _applySavedDispatch() {
    final saved = _savedDispatch;
    if (saved == null) return;
    final routed = saved.containsKey('connection');
    // Routed grants wait until the shared connections are known.
    if (routed && _connections == null) return;
    final provider = batchProvider;
    final mode = SpeechDispatch.values
        .where((value) => value.name == saved['mode'])
        .firstOrNull;
    if (mode == null ||
        mode == SpeechDispatch.manual ||
        provider == null ||
        provider.name != saved['provider'] ||
        hasRouterAssignment ||
        routed != (provider == _assignedProvider)) {
      _clearSavedDispatch();
      return;
    }
    final active = profile(provider);
    final route = _routerAssignment;
    if (active.model != saved['model'] ||
        active.language.name != saved['language'] ||
        active.python != saved['python'] ||
        active.whisper != saved['whisper'] ||
        active.diarizer != saved['diarizer'] ||
        (routed &&
            (route == null ||
                route.connectionId != saved['connection'] ||
                route.model != saved['routeModel'] ||
                route.upstream != saved['upstream']))) {
      _clearSavedDispatch();
      return;
    }
    if (routed) {
      final session = _routerSession;
      if (session == null) return;
      if (routeConsentProof(session.credential, saved['nonce'] as String) !=
          saved['proof']) {
        _clearSavedDispatch();
        return;
      }
    }
    if (!ready(provider)) return;
    if (mode == SpeechDispatch.live && !canLive(active)) {
      _clearSavedDispatch();
      return;
    }
    dispatch = mode;
  }

  Future<void> _loadSavedDispatch() async {
    try {
      if (!await _dispatchFile.exists() ||
          await _dispatchFile.length() > 4096) {
        return;
      }
      final data = jsonDecode(await _dispatchFile.readAsString());
      if (data
          case {
            'version': 1,
            'mode': String _,
            'provider': String _,
            'model': String _,
            'language': String _,
            'python': String _,
            'whisper': String _,
            'diarizer': String _,
          }
          when data['connection'] == null ||
              (data['connection'] is String &&
                  data['routeModel'] is String &&
                  data['nonce'] is String &&
                  data['proof'] is String)) {
        _savedDispatch = Map<String, Object?>.from(data);
      }
    } on Object {
      // An unreadable grant is treated as manual dispatch.
    }
  }

  Future<void> load() async {
    await vocabulary.load();
    await _loadSavedDispatch();
    try {
      if (!await _file.exists()) return;
      final data = jsonDecode(await _file.readAsString()) as Map;
      if (data['version'] != 1) throw const FormatException();
      final profiles = <SpeechProvider, SpeechProfile>{};
      for (final raw in data['profiles'] as List) {
        // Key slots from older settings point at keyring items this version
        // no longer manages; refuse the file rather than orphan the key.
        if ((raw as Map).containsKey('slot') || raw.containsKey('remembered')) {
          throw const FormatException();
        }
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
      }
      final language = data['language'] as String?;
      final active = data['selected'] as String?;
      if (active != null) {
        selected = SpeechProvider.values.byName(active);
        if (!profiles.containsKey(selected)) throw const FormatException();
      }
      _saved.addAll(profiles);
      if (language != null) _language = SpeechOption.values.byName(language);
      // A local engine is saved only after its check passed. It stays ready
      // while its files are still there.
      if (profiles[SpeechProvider.local] case final local?
          when File(local.python).existsSync() &&
              Directory(local.whisper).existsSync() &&
              Directory(local.diarizer).existsSync()) {
        _validated.add(SpeechProvider.local);
      }
      _applySavedDispatch();
    } catch (_) {
      selected = null;
      loadError = 'Saved transcription profiles are unreadable. Repair or move transcription-profiles-v1.json before saving settings.';
    }
  }

  Future<void> validateAndSave(SpeechProfile profile, String typed) async {
    if (loadError case final error?) throw SpeechFailure(error);
    _checkSelection(profile);
    final provider = profile.provider;
    String? key;
    if (provider.cloud) {
      key = typed.trim();
      if (key.isEmpty) {
        key =
            _keys[provider] ??
            (throw SpeechFailure('Enter a ${provider.label} API key.'));
      }
      if (!_isSpeechKey(key)) {
        throw const SpeechFailure('Enter a valid API key without spaces.');
      }
      await cloud.validate(profile, key);
    } else {
      await localSpeech(workspace, profile);
    }
    final prior = _saved[provider];
    final priorLanguage = _language;
    _saved[provider] = profile;
    _language = profile.language;
    try {
      await _persist(select: provider);
    } catch (_) {
      _language = priorLanguage;
      if (prior == null) {
        _saved.remove(provider);
      } else {
        _saved[provider] = prior;
      }
      rethrow;
    }
    selected = provider;
    dispatch = SpeechDispatch.manual;
    _clearSavedDispatch();
    if (key != null) _keys[provider] = key;
    _validated.add(provider);
    notifyListeners();
  }

  Future<void> disconnect(SpeechProvider provider) async {
    _validated.remove(provider);
    _keys.remove(provider);
    if (selected == provider) {
      dispatch = SpeechDispatch.manual;
      _clearSavedDispatch();
    }
    notifyListeners();
  }

  Future<void> _persist({SpeechProvider? select}) async {
    final temp = File('${_file.path}.tmp');
    await temp.writeAsString(
      jsonEncode({
        'version': 1,
        'selected': (select ?? selected)?.name,
        'language': ?_language?.name,
        'profiles': [
          for (final item in _saved.values)
            {
              'provider': item.provider.name,
              'model': item.model,
              'language': item.language.name,
              'python': item.python,
              'whisper': item.whisper,
              'diarizer': item.diarizer,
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
    vocabulary.dispose();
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
  List<VocabularyTerm> vocabulary = const [],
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
  final dir = await createSpeechScratch(workspace, SpeechScratchKind.local);
  try {
    final script = File(p.join(dir.path, 'transcribe_local.py'));
    await script.writeAsString(
      await rootBundle.loadString('assets/transcribe_local.py'),
    );
    final result = File(p.join(dir.path, 'words.json'));
    // A file keeps quotes and Arabic text out of the Windows command line.
    final terms = File(p.join(dir.path, 'vocabulary.json'));
    final hasTerms = wav != null && vocabulary.isNotEmpty;
    if (hasTerms) {
      await terms.writeAsString(
        jsonEncode([for (final item in vocabulary) item.term]),
        flush: true,
      );
    }
    final process = await Process.start(
      profile.python,
      [
        script.path,
        wav == null ? 'probe' : 'transcribe',
        profile.whisper,
        profile.diarizer,
        profile.language.code,
        if (wav != null) ...[wav.path, result.path, jsonEncode(captureBreaks)],
        if (hasTerms) terms.path,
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
    return applyVocabulary(
      [
        for (final row in rows)
          speechWord(
            row['start'],
            row['end'],
            row['text'],
            row['speaker'] as String?,
            overlap: row['overlap'] == true,
          ),
      ],
      vocabulary,
      breaks: captureBreaks,
    );
  } on ProcessException {
    throw const SpeechFailure(
      'Could not start Python. Check that the configured interpreter is executable.',
    );
  } finally {
    await releaseSpeechScratch(dir, SpeechScratchKind.local);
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

bool _isSpeechKey(String key) =>
    key.isNotEmpty &&
    key.length <= 1024 &&
    key.codeUnits.every((code) => code >= 0x21 && code <= 0x7e);
