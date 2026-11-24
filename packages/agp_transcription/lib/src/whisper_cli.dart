import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'transcription.dart';
import 'wav.dart';

/// A same-machine transport for the whisper.cpp JSON protocol.
abstract interface class WhisperTransport {
  Future<String> transcribe(Uint8List wav, SpeechLanguage language);
}

/// Runs one explicitly configured, preinstalled whisper.cpp CLI and model.
final class WhisperCliTransport implements WhisperTransport {
  WhisperCliTransport({
    required this.executablePath,
    required this.modelPath,
    this.scratchRoot,
    this.timeout = const Duration(minutes: 5),
  }) {
    if (!p.isAbsolute(executablePath) ||
        !p.isAbsolute(modelPath) ||
        timeout <= Duration.zero) {
      throw const TranscriptionException(
        TranscriptionFailure.configuration,
        'Absolute executable and weights paths and a positive timeout are required.',
      );
    }
  }

  final String executablePath;
  final String modelPath;
  final Directory? scratchRoot;
  final Duration timeout;

  @override
  Future<String> transcribe(Uint8List wav, SpeechLanguage language) async {
    if (!await File(executablePath).exists() ||
        !await File(modelPath).exists()) {
      throw const TranscriptionException(
        TranscriptionFailure.unavailable,
        'The selected Whisper executable or weights are missing.',
      );
    }

    try {
      final scratch = await (scratchRoot ?? Directory.systemTemp).createTemp(
        'agp-asr-',
      );
      try {
        final input = await File(
          p.join(scratch.path, 'input.wav'),
        ).writeAsBytes(wav);
        final output = p.join(scratch.path, 'result');
        await _run(input.absolute.path, p.absolute(output), language);
        final json = File('$output.json');
        if (!await json.exists() || await json.length() > 4 * 1024 * 1024) {
          throw const TranscriptionException(
            TranscriptionFailure.invalidResult,
            'Whisper did not produce a bounded JSON result.',
          );
        }
        return await json.readAsString();
      } finally {
        await scratch.delete(recursive: true);
      }
    } on ProcessException {
      throw const TranscriptionException(
        TranscriptionFailure.unavailable,
        'The selected Whisper executable could not be started.',
      );
    } on FileSystemException {
      throw const TranscriptionException(
        TranscriptionFailure.inferenceFailed,
        'Whisper scratch files could not be read, written or removed.',
      );
    }
  }

  Future<void> _run(
    String input,
    String output,
    SpeechLanguage language,
  ) async {
    final process = await Process.start(
      executablePath,
      [
        '--model',
        modelPath,
        '--file',
        input,
        '--language',
        language.code,
        '--output-json',
        '--output-file',
        output,
        '--no-prints',
      ],
      // An empty Windows environment intermittently fails CreateProcess with
      // ERROR_INVALID_PARAMETER. Pass loader/temp paths without provider keys.
      environment: Platform.isWindows
          ? {
              for (final key in ['SystemRoot', 'WINDIR', 'PATH', 'TEMP', 'TMP'])
                key: ?Platform.environment[key],
            }
          : null,
      includeParentEnvironment: false,
    );
    final out = process.stdout.listen((_) {});
    final err = process.stderr.listen((_) {});
    try {
      final exit = await process.exitCode.timeout(timeout);
      if (exit != 0) {
        throw TranscriptionException(
          TranscriptionFailure.inferenceFailed,
          'Whisper exited with status $exit.',
        );
      }
    } on TimeoutException {
      process.kill(ProcessSignal.sigkill);
      // Reap the direct child before cleaning up its files.
      await process.exitCode;
      throw const TranscriptionException(
        TranscriptionFailure.timeout,
        'The selected Whisper process exceeded its deadline.',
      );
    } finally {
      await Future.wait([out.cancel(), err.cancel()]);
    }
  }
}

/// A batch adapter that accepts one complete WAV through a file or byte stream.
final class WhisperTranscriptionAdapter implements TranscriptionAdapter {
  WhisperTranscriptionAdapter({
    required String modelId,
    required String modelRevision,
    required this._transport,
    this.requireMultilingual = false,
    this.maxAudioBytes = 32 * 1024 * 1024,
    this.inputIdleTimeout = const Duration(seconds: 30),
  }) : model = (
         provider: 'whisper.cpp',
         model: modelId,
         revision: modelRevision,
         locality: TranscriptionLocality.sameMachine,
       ) {
    if (modelId.trim().isEmpty ||
        modelRevision.trim().isEmpty ||
        maxAudioBytes < 44 ||
        inputIdleTimeout <= Duration.zero) {
      throw const TranscriptionException(
        TranscriptionFailure.configuration,
        'Whisper requires explicit model and revision IDs and positive input limits.',
      );
    }
  }

  @override
  final TranscriptionModel model;
  final WhisperTransport _transport;
  final bool requireMultilingual;
  final int maxAudioBytes;
  final Duration inputIdleTimeout;

  @override
  Stream<TranscriptSegment> transcribe(TranscriptionRequest request) async* {
    if (request.model != model) {
      throw const TranscriptionException(
        TranscriptionFailure.configuration,
        'The request does not match this Whisper model binding.',
      );
    }
    final wav = await _readWav(request);
    final durationMs = wavDurationMs(wav);
    final json = await _transport.transcribe(wav, request.language);
    // Validate the entire batch before any segment can escape.
    for (final segment in _parse(
      json,
      request.language,
      durationMs,
      requireMultilingual: requireMultilingual,
    )) {
      yield segment;
    }
  }

  Future<Uint8List> _readWav(TranscriptionRequest request) async {
    final buffer = BytesBuilder();
    try {
      await for (final bytes in request.openWav().timeout(inputIdleTimeout)) {
        if (bytes.length > maxAudioBytes - buffer.length) {
          throw const TranscriptionException(
            TranscriptionFailure.inputLimit,
            'The input WAV exceeds the selected model binding’s byte limit.',
          );
        }
        buffer.add(bytes);
      }
    } on TimeoutException {
      throw const TranscriptionException(
        TranscriptionFailure.timeout,
        'The input WAV stopped delivering bytes.',
      );
    } on FileSystemException {
      throw const TranscriptionException(
        TranscriptionFailure.invalidAudio,
        'The input WAV could not be read.',
      );
    }
    return buffer.takeBytes();
  }
}

List<TranscriptSegment> _parse(
  String json,
  SpeechLanguage requested,
  int durationMs, {
  required bool requireMultilingual,
}) {
  const invalidResult = TranscriptionException(
    TranscriptionFailure.invalidResult,
    'Whisper produced invalid language, transcript or timestamp metadata.',
  );
  final Object? report;
  try {
    report = jsonDecode(json);
  } on FormatException {
    throw invalidResult;
  }
  if (report case {
    'model': {'multilingual': final bool multilingual},
    'params': {'language': final String configured, 'translate': false},
    'result': {'language': final String reported},
    'transcription': final List<Object?> rows,
  }) {
    if (!multilingual &&
        (requireMultilingual || requested != SpeechLanguage.english)) {
      throw const TranscriptionException(
        TranscriptionFailure.configuration,
        'The selected transcription requires multilingual Whisper weights.',
      );
    }
    if (configured != requested.code ||
        reported.trim().isEmpty ||
        (requested != SpeechLanguage.autoDetect &&
            reported != requested.code)) {
      throw invalidResult;
    }
    final segments = <TranscriptSegment>[];
    var previousStartMs = 0;
    for (final row in rows) {
      if (row
          case {
            'text': final String text,
            'offsets': {'from': final int startMs, 'to': final int endMs},
          }
          when startMs >= previousStartMs &&
              endMs > startMs &&
              endMs <= durationMs &&
              text.trim().isNotEmpty) {
        segments.add(
          TranscriptSegment(
            ordinal: segments.length,
            text: text.trim(),
            startMs: startMs,
            endMs: endMs,
            finality: SegmentFinality.finalized,
            reportedLanguage: reported,
          ),
        );
        previousStartMs = startMs;
      } else {
        throw invalidResult;
      }
    }
    return segments;
  }
  throw invalidResult;
}
