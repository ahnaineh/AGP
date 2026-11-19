import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:agp_transcription/agp_transcription.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late _Transport transport;
  late WhisperTranscriptionAdapter adapter;
  late int opened;

  setUp(() {
    transport = _Transport();
    adapter = WhisperTranscriptionAdapter(
      modelId: 'test-multilingual',
      modelRevision: 'fixture-v1',
      transport: transport,
    );
    opened = 0;
  });

  TranscriptionRequest request({
    TranscriptionModel? selection,
    SpeechLanguage language = SpeechLanguage.arabic,
    Uint8List? wav,
  }) => TranscriptionRequest(
    model: selection ?? adapter.model,
    audioId: 'recording-track',
    windowId: 'window-0004',
    language: language,
    openWav: () async* {
      opened++;
      final bytes = wav ?? _wav();
      yield bytes.sublist(0, 19);
      yield bytes.sublist(19);
    },
  );

  const remoteSelection = (
    provider: 'example-api',
    model: 'test-multilingual',
    revision: 'fixture-v1',
    locality: TranscriptionLocality.remote,
  );

  test(
    'passes the selected language and WAV through exactly one binding',
    () async {
      final remote = _RemoteAdapter(remoteSelection);
      final service = TranscriptionService([remote, adapter]);
      final segments = await service.transcribe(request()).toList();
      expect(transport.language, SpeechLanguage.arabic);
      expect(transport.wav, _wav());
      expect(transport.calls, 1);
      expect(remote.calls, 0);
      expect(opened, 1);
      final segment = segments.single;
      expect(segment.ordinal, 0);
      expect(segment.text, 'أهلاً وسهلاً');
      expect(segment.startMs, 10);
      expect(segment.endMs, 250);
      expect(segment.finality, SegmentFinality.finalized);
      expect(segment.reportedLanguage, 'ar');
      expect(segment.diarization, isNull);
    },
  );

  test('rejects an unavailable exact selection before opening audio', () async {
    final service = TranscriptionService([adapter]);
    final mismatch = (
      provider: adapter.model.provider,
      model: adapter.model.model,
      revision: 'other-revision',
      locality: adapter.model.locality,
    );
    await expectLater(
      service.transcribe(request(selection: mismatch)),
      emitsError(_failure(TranscriptionFailure.unavailable)),
    );
    expect(opened, 0);
    expect(transport.calls, 0);
    expect(() => TranscriptionService([adapter, adapter]), throwsArgumentError);
  });

  test('remote policy is checked on every attempt and fails closed', () async {
    final remote = _RemoteAdapter(remoteSelection);
    final withoutPolicy = TranscriptionService([remote]);
    final input = request(selection: remoteSelection);
    await expectLater(
      withoutPolicy.transcribe(input),
      emitsError(_failure(TranscriptionFailure.policyDenied)),
    );

    final service = TranscriptionService([
      remote,
      adapter,
    ], allowRemoteAudio: (_) async => opened == 0);
    final segments = await service.transcribe(input).toList();
    expect(segments.map((s) => s.finality), [
      SegmentFinality.provisional,
      SegmentFinality.finalized,
    ]);
    expect(segments.last.diarization?.label, 'speaker-1');
    expect(segments.first.ordinal, segments.last.ordinal);
    await expectLater(
      service.transcribe(input),
      emitsError(_failure(TranscriptionFailure.policyDenied)),
    );
    expect(remote.calls, 1);
    expect(opened, 1);
    expect(transport.calls, 0);
  });

  test('only a clean close produces a finalized window for replay', () async {
    final remote = _RemoteAdapter(remoteSelection);
    final service = TranscriptionService([
      remote,
    ], allowRemoteAudio: (_) async => true);
    final input = request(selection: remoteSelection);
    remote.failAfterFinal = true;
    await expectLater(
      service.finalizeWindow(input),
      throwsA(_failure(TranscriptionFailure.inferenceFailed)),
    );
    remote.failAfterFinal = false;
    final completed = await service.finalizeWindow(input);
    expect(completed.model, remoteSelection);
    expect(completed.audioId, input.audioId);
    expect(completed.windowId, input.windowId);
    expect(completed.segments.single.finality, SegmentFinality.finalized);
    expect(() => completed.segments.clear(), throwsUnsupportedError);
    expect(remote.calls, 2);
  });

  test(
    'a local inference failure never retries or dispatches remote',
    () async {
      final remote = _RemoteAdapter(remoteSelection);
      final service = TranscriptionService([
        remote,
        adapter,
      ], allowRemoteAudio: (_) async => true);
      transport.error = const TranscriptionException(
        TranscriptionFailure.inferenceFailed,
        'synthetic failure',
      );
      await expectLater(
        service.transcribe(request()),
        emitsError(_failure(TranscriptionFailure.inferenceFailed)),
      );
      expect(transport.calls, 1);
      expect(remote.calls, 0);
    },
  );

  test('validates audio format and size before dispatch', () async {
    final wrongRate = _wav();
    ByteData.sublistView(wrongRate).setUint32(24, 48000, Endian.little);
    for (final invalid in [wrongRate, Uint8List(100), _wav().sublist(0, 45)]) {
      await expectLater(
        adapter.transcribe(request(wav: invalid)),
        emitsError(_failure(TranscriptionFailure.invalidAudio)),
      );
    }

    final bounded = WhisperTranscriptionAdapter(
      modelId: adapter.model.model,
      modelRevision: adapter.model.revision,
      transport: transport,
      maxAudioBytes: 100,
    );
    await expectLater(
      bounded.transcribe(request()),
      emitsError(_failure(TranscriptionFailure.inputLimit)),
    );
    expect(transport.calls, 0);
  });

  test('refuses Whisper language override on English-only weights', () async {
    transport.response = _result(language: 'en', multilingual: false);
    await expectLater(
      adapter.transcribe(request()),
      emitsError(_failure(TranscriptionFailure.configuration)),
    );
  });

  test('rejects malformed batches before yielding any valid prefix', () async {
    transport.response = _result(extraEndMs: 1010);
    await expectLater(
      adapter.transcribe(request()),
      emitsInOrder([
        emitsError(_failure(TranscriptionFailure.invalidResult)),
        emitsDone,
      ]),
    );
  });

  test('reports no speech as a clean empty batch', () async {
    transport.response = _result(empty: true);
    expect(await adapter.transcribe(request()).toList(), isEmpty);
  });

  group('CLI transport with substitute executable', () {
    late Directory scratch;
    late File weights;
    late File executable;

    setUp(() async {
      scratch = await Directory.systemTemp.createTemp('agp-whisper-test-');
      weights = await File(
        p.join(scratch.path, 'exact weights.bin'),
      ).writeAsString('placeholder');
      executable = File(p.join(scratch.path, 'whisper fixture'));
      addTearDown(() => scratch.delete(recursive: true));
    });

    Future<void> installScript(String body) async {
      await executable.writeAsString('#!/bin/sh\n$body\n');
      final chmod = await Process.run('/bin/chmod', ['700', executable.path]);
      expect(chmod.exitCode, 0);
    }

    WhisperTranscriptionAdapter cliAdapter({Duration? timeout}) =>
        WhisperTranscriptionAdapter(
          modelId: adapter.model.model,
          modelRevision: adapter.model.revision,
          transport: WhisperCliTransport(
            executablePath: executable.path,
            modelPath: weights.path,
            scratchRoot: scratch,
            timeout: timeout ?? const Duration(seconds: 5),
          ),
        );

    void expectNoJobFiles() {
      expect(scratch.listSync().whereType<Directory>(), isEmpty);
    }

    test('invokes explicit executable, model, language and output', () async {
      await installScript('''
[ "\$1" = '--model' ] && [ "\$2" = '${weights.path}' ] || exit 41
[ "\$3" = '--file' ] && [ -s "\$4" ] || exit 42
[ "\$5" = '--language' ] && [ "\$6" = 'ar' ] || exit 43
[ "\$7" = '--output-json' ] && [ "\$8" = '--output-file' ] || exit 44
cat > "\$9.json" <<'JSON'
${_result()}
JSON
''');
      final wav = await File(
        p.join(scratch.path, 'fixture.wav'),
      ).writeAsBytes(_wav());
      final cli = cliAdapter();
      final segments = await cli
          .transcribe(
            TranscriptionRequest.file(
              model: cli.model,
              audioId: 'synthetic',
              windowId: 'first',
              language: SpeechLanguage.arabic,
              wav: wav,
            ),
          )
          .toList();
      expect(segments.single.text, 'أهلاً وسهلاً');
      expectNoJobFiles();
    }, skip: !Platform.isLinux);

    test('fails visibly when the selected model is missing', () async {
      await installScript('exit 41');
      await weights.delete();
      await expectLater(
        cliAdapter().transcribe(request()),
        emitsError(_failure(TranscriptionFailure.unavailable)),
      );
      expectNoJobFiles();
    }, skip: !Platform.isLinux);

    test('kills and reaps timed-out executable, then cleans scratch', () async {
      await installScript('exec /bin/sleep 30');
      await expectLater(
        cliAdapter(
          timeout: const Duration(milliseconds: 100),
        ).transcribe(request()),
        emitsError(_failure(TranscriptionFailure.timeout)),
      );
      expectNoJobFiles();
    }, skip: !Platform.isLinux);
  });
}

Matcher _failure(TranscriptionFailure failure) =>
    isA<TranscriptionException>().having((e) => e.failure, 'failure', failure);

final class _Transport implements WhisperTransport {
  SpeechLanguage? language;
  Uint8List? wav;
  var calls = 0;
  var response = _result();
  TranscriptionException? error;

  @override
  Future<String> transcribe(Uint8List wav, SpeechLanguage language) async {
    calls++;
    this.wav = wav;
    this.language = language;
    if (error case final failure?) throw failure;
    return response;
  }
}

final class _RemoteAdapter implements TranscriptionAdapter {
  _RemoteAdapter(this.model);

  @override
  final TranscriptionModel model;
  var calls = 0;
  var failAfterFinal = false;

  @override
  Stream<TranscriptSegment> transcribe(TranscriptionRequest request) async* {
    calls++;
    await request.openWav().drain<void>();
    for (final finality in SegmentFinality.values) {
      yield TranscriptSegment(
        ordinal: 0,
        text: 'fixture',
        startMs: 0,
        endMs: 10,
        finality: finality,
        diarization: (
          scopeId: request.windowId,
          label: 'speaker-1',
          model: model,
        ),
      );
    }
    if (failAfterFinal) {
      throw const TranscriptionException(
        TranscriptionFailure.inferenceFailed,
        'Synthetic stream failure after partial output.',
      );
    }
  }
}

String _result({
  String language = 'ar',
  bool multilingual = true,
  int? extraEndMs,
  bool empty = false,
}) => jsonEncode({
  'model': {'multilingual': multilingual},
  'params': {'language': language, 'translate': false},
  'result': {'language': language},
  'transcription': [
    if (!empty)
      {
        'text': ' أهلاً وسهلاً',
        'offsets': {'from': 10, 'to': 250},
      },
    if (extraEndMs != null)
      {
        'text': 'invalid span',
        'offsets': {'from': 300, 'to': extraEndMs},
      },
  ],
});

Uint8List _wav() {
  const pcmBytes = 32000;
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
