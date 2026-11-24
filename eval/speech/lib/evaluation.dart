import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:agp_transcription/agp_transcription.dart';
import 'package:args/args.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'scoring.dart';

Future<int> runEvaluation(List<String> args) async {
  final parser = ArgParser()
    ..addFlag('transport', negatable: false, help: 'Replay injected outputs.')
    ..addOption(
      'manifest',
      help: 'Labeled speech or silence manifest for local inference.',
    )
    ..addOption('executable', help: 'Absolute path to existing whisper-cli.')
    ..addOption('weights', help: 'Absolute path to existing model weights.')
    ..addOption('model', help: 'Explicit model ID.')
    ..addOption('revision', help: 'Explicit model revision.')
    ..addFlag('help', abbr: 'h', negatable: false);

  try {
    final options = parser.parse(args);
    if (options.flag('help')) {
      stdout.writeln(parser.usage);
      return 0;
    }
    if (options.rest.isNotEmpty) {
      throw const FormatException('Unexpected positional arguments.');
    }

    final replay = options.flag('transport');
    final manifest = options.option('manifest');
    final executable = options.option('executable');
    final weights = options.option('weights');
    final model = options.option('model');
    final revision = options.option('revision');
    final requiredForInference = [
      manifest,
      executable,
      weights,
      model,
      revision,
    ];
    if (replay
        ? requiredForInference.any((value) => value != null)
        : requiredForInference.any(
            (value) => value == null || value.trim().isEmpty,
          )) {
      throw const FormatException(
        'Select --transport alone or supply all five local inference options.',
      );
    }

    final fixturePath = p.join(
      p.dirname(Platform.script.toFilePath()),
      '..',
      'transport_cases.json',
    );
    final manifestFile = File(replay ? fixturePath : manifest!);
    final manifestBytes = await manifestFile.readAsBytes();
    final cases = _cases(
      jsonDecode(utf8.decode(manifestBytes)),
      replay: replay,
    );
    final transport = replay
        ? null
        : WhisperCliTransport(executablePath: executable!, modelPath: weights!);
    final executableHash = replay ? null : await _hash(File(executable!));
    final weightsHash = replay ? null : await _hash(File(weights!));
    final reports = <Map<String, Object?>>[];
    for (final fixture in cases) {
      final adapter = WhisperTranscriptionAdapter(
        modelId: model ?? 'injected-fixture',
        modelRevision: revision ?? 'v1',
        transport: transport ?? _ReplayTransport(fixture.reply!),
      );
      final wav = fixture.wav == null
          ? null
          : File(p.join(p.dirname(manifestFile.absolute.path), fixture.wav!));
      final input = TranscriptionRequest(
        model: adapter.model,
        audioId: fixture.id,
        windowId: 'whole-clip',
        language: fixture.language,
        openWav: wav?.openRead ?? () => Stream.value(_syntheticWav()),
      );
      final audioHash = wav == null ? null : await _hash(wav);
      final clock = Stopwatch()..start();
      final result = await TranscriptionService([
        adapter,
      ]).finalizeWindow(input);
      clock.stop();
      reports.add({
        'id': fixture.id,
        'cohort': fixture.cohort,
        'language': fixture.language.code,
        'wavSha256': ?audioHash,
        if (!replay) 'adapterWallTimeMs': clock.elapsedMilliseconds,
        ...scoreSpeech(
          fixture.reference,
          result.segments,
          fixture.terms,
        ).toJson(),
      });
    }
    stdout.writeln(
      const JsonEncoder.withIndent('  ').convert({
        'evidence': replay
            ? 'injected-transport-and-scoring'
            : 'local-model-inference',
        'inferenceRuns': replay ? 0 : reports.length,
        'model': model,
        'revision': revision,
        if (!replay) ...{
          'provider': 'whisper.cpp',
          'locality': 'sameMachine',
          'executableSha256': executableHash,
          'weightsSha256': weightsHash,
        },
        'manifestSha256': sha256.convert(manifestBytes).toString(),
        'normalization': 'speech-v1',
        'cases': reports,
      }),
    );
    return 0;
  } on FormatException catch (error) {
    stderr
      ..writeln(error.message)
      ..writeln(parser.usage);
    return 64;
  } on TranscriptionException catch (error) {
    stderr.writeln(error);
    return 1;
  } on FileSystemException {
    stderr.writeln(
      'A selected manifest, WAV, executable or weights file could not be read.',
    );
    return 1;
  }
}

typedef _Case = ({
  String id,
  String cohort,
  SpeechLanguage language,
  List<ReferenceSegment> reference,
  List<String> terms,
  String? wav,
  Object? reply,
});

List<_Case> _cases(Object? manifest, {required bool replay}) {
  const invalid = FormatException('Invalid speech evaluation manifest.');
  if (manifest is! List<Object?> || manifest.isEmpty) throw invalid;
  final cases = <_Case>[];
  final ids = <String>{};
  for (final item in manifest) {
    if (item
        case {
          'id': final String id,
          'cohort': final String cohort,
          'language': final String code,
          'reference': final List<Object?> references,
          'terms': final List<Object?> terms,
        }
        when id.trim().isNotEmpty &&
            ids.add(id) &&
            const [
              'english',
              'arabic',
              'code-switch',
              'silence',
            ].contains(cohort) &&
            (cohort == 'silence'
                ? references.isEmpty && terms.isEmpty
                : references.isNotEmpty) &&
            terms.every((term) => term is String && words(term).isNotEmpty)) {
      final language = SpeechLanguage.values
          .where((language) => language.code == code)
          .firstOrNull;
      final wav = item['wav'];
      final reply = item['reply'];
      if (language == null ||
          (replay ? reply == null : wav is! String || wav.isEmpty)) {
        throw invalid;
      }
      cases.add((
        id: id,
        cohort: cohort,
        language: language,
        reference: references.map(_reference).toList(),
        terms: terms.cast<String>(),
        wav: replay ? null : wav as String,
        reply: reply,
      ));
    } else {
      throw invalid;
    }
  }
  return cases;
}

ReferenceSegment _reference(Object? value) {
  if (value case {
    'text': final String text,
    'startMs': final int start,
    'endMs': final int end,
  } when words(text).isNotEmpty && start >= 0 && end > start) {
    return (text: text, startMs: start, endMs: end);
  }
  throw const FormatException('Invalid reference segment.');
}

Future<String> _hash(File file) async =>
    (await sha256.bind(file.openRead()).single).toString();

final class _ReplayTransport implements WhisperTransport {
  _ReplayTransport(this.reply);

  final Object reply;

  @override
  Future<String> transcribe(Uint8List wav, SpeechLanguage language) async =>
      jsonEncode(reply);
}

Uint8List _syntheticWav() {
  const pcmBytes = 2 * 32000;
  final bytes = Uint8List(44 + pcmBytes);
  final header = ByteData.sublistView(bytes);
  bytes.setRange(0, 4, 'RIFF'.codeUnits);
  header.setUint32(4, bytes.length - 8, Endian.little);
  bytes.setRange(8, 16, 'WAVEfmt '.codeUnits);
  header.setUint32(16, 16, Endian.little);
  header.setUint16(20, 1, Endian.little);
  header.setUint16(22, 1, Endian.little);
  header.setUint32(24, 16000, Endian.little);
  header.setUint32(28, 32000, Endian.little);
  header.setUint16(32, 2, Endian.little);
  header.setUint16(34, 16, Endian.little);
  bytes.setRange(36, 40, 'data'.codeUnits);
  header.setUint32(40, pcmBytes, Endian.little);
  return bytes;
}
