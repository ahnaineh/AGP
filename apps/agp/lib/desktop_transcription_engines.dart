import 'dart:convert';
import 'dart:io';

import 'package:agp_transcription/agp_transcription.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

const transcriptionWindowSeconds = 25;
const transcriptionSampleRate = 16000;
const _audioRevision = 'agp-pcm16-window-v1';

/// Selectable model and language capabilities for the desktop's timed batch
/// WAV contract.
typedef DesktopSpeechModel = ({
  String id,
  String label,
  List<SpeechLanguage> languages,
});

typedef DesktopSpeechField = ({String id, String label, bool isFile});

typedef DesktopTranscriptionSelection = ({
  String engineId,
  String modelId,
  SpeechLanguage language,
  Map<String, String> options,
});

final class DesktopTranscriptionEngine {
  const DesktopTranscriptionEngine({
    required this.id,
    required this.label,
    required this.locality,
    required this.models,
    required this.fields,
    required this.prepare,
  });

  final String id;
  final String label;
  final TranscriptionLocality locality;
  final List<DesktopSpeechModel> models;
  final List<DesktopSpeechField> fields;

  /// Prepares one exact binding without running inference or opening audio.
  final Future<DesktopEngineBinding> Function(DesktopTranscriptionSelection)
  prepare;
}

final class DesktopEngineBinding {
  const DesktopEngineBinding({
    required this.adapter,
    required this.configurationFingerprint,
    this.checkConfiguration,
  }) : _legacyCheckpoint = null;

  const DesktopEngineBinding._legacyWhisper({
    required this.adapter,
    required String checkpoint,
    required this.checkConfiguration,
  }) : configurationFingerprint = checkpoint,
       _legacyCheckpoint = checkpoint;

  final TranscriptionAdapter adapter;

  /// Stable identity of all provider-specific settings that affect decoding.
  /// Fingerprint contents, including local assets, without storing raw options.
  final String configurationFingerprint;

  /// Detect changes to mutable assets during the job.
  final Future<void> Function()? checkConfiguration;
  final String? _legacyCheckpoint;
}

final class DesktopTranscriptionRegistry {
  DesktopTranscriptionRegistry(Iterable<DesktopTranscriptionEngine> engines) {
    for (final engine in engines) {
      if (_engines.containsKey(engine.id)) {
        throw ArgumentError('Duplicate transcription engine ID.');
      }
      _engines[engine.id] = engine;
    }
  }

  final _engines = <String, DesktopTranscriptionEngine>{};

  List<DesktopTranscriptionEngine> get localEngines => [
    for (final engine in _engines.values)
      if (engine.locality == TranscriptionLocality.sameMachine) engine,
  ];

  Future<
    ({
      DesktopEngineBinding binding,
      TranscriptionModel model,
      String checkpoint,
    })
  >
  prepare(DesktopTranscriptionSelection selection) async {
    final engine = _engines[selection.engineId];
    if (engine == null) {
      throw const TranscriptionException(
        TranscriptionFailure.unavailable,
        'The selected transcription engine is unavailable.',
      );
    }
    if (engine.locality != TranscriptionLocality.sameMachine) {
      throw const TranscriptionException(
        TranscriptionFailure.policyDenied,
        'Desktop transcription requires a same-machine engine.',
      );
    }
    final supportsSelection = engine.models.any(
      (model) =>
          model.id == selection.modelId &&
          model.languages.contains(selection.language),
    );
    if (!supportsSelection ||
        selection.options.length != engine.fields.length ||
        engine.fields.any(
          (field) => selection.options[field.id]?.trim().isNotEmpty != true,
        )) {
      throw const TranscriptionException(
        TranscriptionFailure.configuration,
        'Choose a supported model and language and complete the engine settings.',
      );
    }

    final binding = await engine.prepare(selection);
    final model = binding.adapter.model;
    if (model.provider != engine.id ||
        model.model != selection.modelId ||
        model.locality != engine.locality ||
        model.revision.trim().isEmpty ||
        binding.configurationFingerprint.trim().isEmpty) {
      throw const TranscriptionException(
        TranscriptionFailure.configuration,
        'The prepared adapter does not match the selected engine and model.',
      );
    }
    // Only the built-in Whisper registration can use the original key format.
    if (binding._legacyCheckpoint case final legacy?) {
      return (binding: binding, model: model, checkpoint: legacy);
    }
    final digest = transcriptionDigest([
      _audioRevision,
      transcriptionWindowSeconds,
      model.provider,
      model.model,
      model.revision,
      model.locality.name,
      selection.language.code,
      binding.configurationFingerprint,
    ]);
    return (binding: binding, model: model, checkpoint: 'v2:$digest');
  }
}

DesktopTranscriptionEngine whisperCppEngine({
  WhisperTransport Function(String executable, String weights)? transport,
}) => DesktopTranscriptionEngine(
  id: 'whisper.cpp',
  label: 'Whisper.cpp',
  locality: TranscriptionLocality.sameMachine,
  models: const [
    (
      id: 'whisper.cpp/multilingual',
      label: 'Multilingual weights',
      languages: SpeechLanguage.values,
    ),
  ],
  fields: const [
    (id: 'executable', label: 'Whisper.cpp executable', isFile: true),
    (id: 'weights', label: 'Multilingual weights', isFile: true),
  ],
  prepare: (selection) async {
    final executable = await _installedFile(selection.options['executable']!);
    final weights = await _installedFile(selection.options['weights']!);
    final checkpoint = transcriptionDigest([
      _audioRevision,
      transcriptionWindowSeconds,
      executable.digest,
      weights.digest,
      selection.language.code,
    ]);
    return DesktopEngineBinding._legacyWhisper(
      adapter: WhisperTranscriptionAdapter(
        transport:
            transport?.call(executable.file.path, weights.file.path) ??
            WhisperCliTransport(
              executablePath: executable.file.path,
              modelPath: weights.file.path,
            ),
        modelId: selection.modelId,
        modelRevision: checkpoint,
        requireMultilingual: true,
        maxAudioBytes:
            44 + transcriptionWindowSeconds * transcriptionSampleRate * 2,
      ),
      checkpoint: checkpoint,
      checkConfiguration: () async {
        await executable.check();
        await weights.check();
      },
    );
  },
);

String transcriptionDigest(List<Object?> values) =>
    sha256.convert(utf8.encode(jsonEncode(values))).toString();

Future<TranscriptionFileIdentity> _installedFile(String path) async {
  if (!p.isAbsolute(path)) {
    throw ArgumentError(
      'Select an installed Whisper executable and weights file.',
    );
  }
  final file = File(await File(path).resolveSymbolicLinks());
  return TranscriptionFileIdentity.read(file);
}

final class TranscriptionFileIdentity {
  TranscriptionFileIdentity._(this.file, this._stat, this.digest);

  final File file;
  final FileStat _stat;
  final String digest;

  static Future<TranscriptionFileIdentity> read(File file) async {
    final stat = await file.stat();
    if (stat.type != FileSystemEntityType.file || stat.size == 0) {
      throw const FormatException('Select existing, nonempty local files.');
    }
    final digest = await sha256.bind(file.openRead()).first;
    final identity = TranscriptionFileIdentity._(file, stat, digest.toString());
    await identity.check();
    return identity;
  }

  Future<void> check() async {
    final latest = await file.stat();
    if (latest.type != _stat.type ||
        latest.size != _stat.size ||
        latest.modified != _stat.modified ||
        latest.changed != _stat.changed) {
      throw const FormatException(
        'A selected file changed during transcription.',
      );
    }
  }
}
