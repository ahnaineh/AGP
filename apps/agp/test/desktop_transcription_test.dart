import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_transcription_controller.dart';
import 'package:agp_media/agp_media.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:agp_transcription/agp_transcription.dart';
import 'package:flutter_test/flutter_test.dart';

const _session = 'capture-1795000000000000-a1';
const _rate = 48000;

void main() {
  late Directory root;
  late Directory media;
  late Directory workspace;
  late LocalWhisperSelection selection;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('agp-transcription-test-');
    media = Directory('${root.path}/media');
    workspace = Directory('${root.path}/workspace');
    final exe = await File('${root.path}/cli').writeAsString('fixture cli');
    final model = await File('${root.path}/model')
        .writeAsString('fixture weights');
    selection = (
      executable: exe.path,
      weights: model.path,
      language: SpeechLanguage.autoDetect,
    );
  });

  tearDown(() => root.delete(recursive: true));

  test(
    'resumes finalized windows and indexes independent epoch times',
    () async {
      const samples = [(1000, -500), (200, 800), (800, 1000), (-500, -500)];
      final library = await MediaLibrary.open(libraryRoot: media);
      try {
        await _write(
          library,
          'microphone',
          'part-1',
          seconds: 26,
          values: samples[0],
        );
        await _write(
          library,
          'microphone',
          'part-3',
          start: 30 * _rate,
          seconds: 1,
          values: samples[1],
          gap: 30 * _rate + _rate ~/ 2,
        );
        await _write(
          library,
          'playback',
          'part-1',
          start: 2 * _rate,
          seconds: 1,
          values: samples[2],
        );
        await _write(
          library,
          'microphone',
          'part-2',
          start: 26 * _rate,
          seconds: 4,
          values: samples[3],
        );
        await File('${media.path}/microphone/part-2.wav').delete();
      } finally {
        await library.close();
      }

      final calls = <(int, int)>[];
      var fail = true;
      final fake = _Transport((wav, language) {
        final data = ByteData.sublistView(wav);
        expect(data.getUint16(22, Endian.little), 1);
        expect(data.getUint32(24, Endian.little), 16000);
        expect(wav.length, lessThanOrEqualTo(44 + 25 * 16000 * 2));
        expect(language, selection.language);
        final duration = (wav.length - 44) ~/ 32;
        final sample = data.getInt16(44, Endian.little);
        calls.add((duration, sample));
        if (calls.length == 3 && fail) {
          throw const TranscriptionException(
            TranscriptionFailure.inferenceFailed,
            'Synthetic failure',
          );
        }
        return _report(
          language,
          text: sample == 250 && duration == 1000 ? null : 'مرحباً checkpoint',
        );
      });

      DesktopTranscriptionController controllerFor(MemoryStore memory) =>
          DesktopTranscriptionController(
            memory: memory,
            mediaRoot: media,
            inspectMedia: () => _catalog(media),
            transport: (executable, weights) {
              expect(executable, selection.executable);
              expect(weights, selection.weights);
              return fake;
            },
          );

      var desktop = await DesktopController.open(workspace);
      var controller = controllerFor(desktop.memory);
      try {
        final saved = (await controller.recordings()).single;
        expect((saved.available, saved.unavailable, saved.gaps), (3, 1, 1));
        await expectLater(
          controller.transcribe(_session, selection),
          throwsA(isA<TranscriptionException>()),
        );
        expect(controller.progress?.completed, 2);
        expect((await desktop.memory.findSources('checkpoint')).length, 1);
      } finally {
        controller.dispose();
        await desktop.close();
      }

      fail = false;
      desktop = await DesktopController.open(workspace);
      controller = controllerFor(desktop.memory);
      try {
        await controller.transcribe(_session, selection);
        expect(controller.progress, (
          completed: 5,
          total: 5,
          resumed: 2,
          segments: 4,
        ));
        expect(calls, [
          (25000, 250),
          (1000, 250),
          (500, 500),
          (500, 500),
          (500, 500),
          (1000, 900),
        ]);
        final sources = (await desktop.memory.findSources('مرحباً'))
            .map((row) => row.input)
            .toList();
        expect(sources.map((s) => (s.sourceId, s.startMs, s.endMs)), [
          ('asr/$_session/microphone/initial/part-1/0/0', 20, 100),
          ('asr/$_session/microphone/initial/part-3/1440000/0', 30020, 30100),
          ('asr/$_session/microphone/initial/part-3/1464000/0', 30520, 30600),
          ('asr/$_session/playback/initial/part-1/96000/0', 2020, 2100),
        ]);
        for (final source in sources) {
          expect(source.revision, 1);
          expect(source.finalized, isTrue);
          expect(source.attribution, 'unknown');
          expect(source.speakerLabel, isNull);
          expect(source.speakerPersonId, isNull);
        }
        final first = sources.first;
        await desktop.importTranscript(
          meeting: (await desktop.memory.listMeetings()).single,
          sourceId: first.sourceId,
          revision: 2,
          text: 'Corrected utterance',
          reason: 'Manual correction',
        );
        final before = await desktop.memory.sequence;
        await controller.transcribe(_session, selection);
        expect(controller.progress?.resumed, 5);
        expect(calls.length, 6);
        expect(await desktop.memory.sequence, before);
        final corrected = (await desktop.memory.findSources('Corrected'))
            .single
            .input;
        expect(
          (corrected.revision, corrected.startMs, corrected.endMs),
          (2, 20, 100),
        );
        expect(
          (await desktop.memory.readSource(
            first.sourceId,
            revision: 1,
          ))?.input.content,
          first.content,
        );
        await File(selection.weights).writeAsString('other weights');
        await expectLater(
          controller.transcribe(_session, selection),
          throwsA(isA<MemoryException>()),
        );
        expect(calls.length, 6);
      } finally {
        controller.dispose();
        await desktop.close();
      }
    },
  );

  test('a failed window commit leaves no transcript or checkpoint', () async {
    final memory = MemoryStore.inMemory();
    try {
      final meeting = Meeting(
        id: _session,
        title: 'Synthetic capture',
        startedAt: DateTime.utc(2026, 11, 19),
        timezone: 'UTC',
      );
      SourceInput source(String id, String text) => SourceInput(
        eventId: id,
        sourceId: id,
        revision: 1,
        kind: SourceKind.transcript,
        content: text,
        recordedAt: meeting.startedAt,
        ingestedAt: meeting.startedAt,
        finalized: true,
        meetingId: meeting.id,
        startMs: 0,
        endMs: 100,
      );
      final initial = source('first', 'Initial text');
      await expectLater(
        memory.commitCaptureWindow(
          meeting: meeting,
          decoder: 'binding',
          windowId: 'window',
          fingerprint: 'fingerprint',
          segments: [initial, source('first', 'Conflicting retry')],
        ),
        throwsA(isA<MemoryException>()),
      );
      expect(await memory.sequence, 0);
      expect(await memory.listMeetings(), isEmpty);
      expect(await memory.readSource(initial.sourceId), isNull);
      expect(await memory.readCaptureWindow('window', 'fingerprint'), isNull);

      final receipt = await memory.commitCaptureWindow(
        meeting: meeting,
        decoder: 'binding',
        windowId: 'window',
        fingerprint: 'fingerprint',
        segments: [initial],
      );
      expect(receipt.changedRevisions, {'first': 1});
    } finally {
      await memory.close();
    }
  });

  test('explicit English still rejects English-only weights', () async {
    final library = await MediaLibrary.open(libraryRoot: media);
    try {
      await _write(
        library,
        'microphone',
        'part-1',
        seconds: 1,
        values: (50, 50),
      );
    } finally {
      await library.close();
    }
    final memory = MemoryStore.inMemory();
    final controller = DesktopTranscriptionController(
      memory: memory,
      mediaRoot: media,
      inspectMedia: () => _catalog(media),
      transport: (_, _) => _Transport(
        (_, language) =>
            _report(language, text: 'Not committed', multilingual: false),
      ),
    );
    try {
      await expectLater(
        controller.transcribe(_session, (
          executable: selection.executable,
          weights: selection.weights,
          language: SpeechLanguage.english,
        )),
        throwsA(
          isA<TranscriptionException>().having(
            (error) => error.failure,
            'failure',
            TranscriptionFailure.configuration,
          ),
        ),
      );
      expect(await memory.listMeetings(), isEmpty);
      expect(await memory.sequence, 0);
    } finally {
      controller.dispose();
      await memory.close();
    }
  });
}

String _report(
  SpeechLanguage language, {
  required String? text,
  bool multilingual = true,
}) => jsonEncode({
  'model': {'multilingual': multilingual},
  'params': {'language': language.code, 'translate': false},
  'result': {'language': language == SpeechLanguage.english ? 'en' : 'ar'},
  'transcription': [
    if (text != null)
      {
        'text': text,
        'offsets': {'from': 20, 'to': 100},
      },
  ],
});

final class _Transport implements WhisperTransport {
  _Transport(this.response);

  final String Function(Uint8List, SpeechLanguage) response;

  @override
  Future<String> transcribe(Uint8List wav, SpeechLanguage language) async =>
      response(wav, language);
}

Future<MediaCatalog> _catalog(Directory directory) async {
  final library = await MediaLibrary.open(libraryRoot: directory);
  try {
    return await library.reconcileCatalog();
  } finally {
    await library.close();
  }
}

Future<void> _write(
  MediaLibrary library,
  String track,
  String part, {
  int start = 0,
  required int seconds,
  required (int, int) values,
  int? gap,
}) async {
  final frames = seconds * _rate;
  final writer = await library.begin(
    SegmentSpec(
      sessionId: _session,
      trackId: track,
      epochId: 'initial',
      segmentId: part,
      relativePath: '$track/$part.wav',
      format: PcmFormat(sampleRate: _rate, channels: 2),
      startFrame: start,
      maxFrames: frames,
      gaps: [
        if (gap != null) MediaGap(beforeFrame: gap, reason: 'fixture loss'),
      ],
    ),
  );
  final chunk = ByteData(4 * min(frames, _rate));
  for (var i = 0; i < chunk.lengthInBytes; i += 4) {
    chunk.setInt16(i, values.$1, Endian.little);
    chunk.setInt16(i + 2, values.$2, Endian.little);
  }
  for (var i = 0; i < seconds; i++) {
    await writer.write(chunk.buffer.asUint8List());
  }
  await writer.finalize();
}
