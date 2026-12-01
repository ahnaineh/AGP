import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_transcription_controller.dart';
import 'package:agp/desktop_transcription_engines.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_media/agp_media.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:agp_transcription/agp_transcription.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

const _session = 'capture-1795000000000000-a1';
const _rate = 48000;

void main() {
  late Directory root;
  late Directory media;
  late Directory workspace;
  late DesktopTranscriptionSelection selection;
  late File exe;
  late File weights;

  setUp(() async {
    // Resolve so Windows 8.3 short names (RUNNER~1) match resolved paths.
    root = Directory(
      (await Directory.systemTemp.createTemp('agp-transcription-test-'))
          .resolveSymbolicLinksSync(),
    );
    media = Directory('${root.path}/media');
    workspace = Directory('${root.path}/workspace');
    exe = await File('${root.path}/cli').writeAsString('fixture cli');
    weights = await File('${root.path}/model').writeAsString('fixture weights');
    selection = (
      engineId: 'whisper.cpp',
      modelId: 'whisper.cpp/multilingual',
      language: SpeechLanguage.autoDetect,
      options: {'executable': exe.path, 'weights': weights.path},
    );
  });

  tearDown(() => root.delete(recursive: true));

  test(
    'saved captures accept decimal timestamps and lowercase hex suffixes',
    () async {
      final library = await MediaLibrary.open(libraryRoot: media);
      addTearDown(library.close);
      const valid = 'capture-00042-0af';
      for (final (index, session) in [
        valid,
        'capture-0x42-0af',
        'capture--0af',
        'capture-42-',
        'capture-42-0Af',
        'capture-42-0af-extra',
        'Capture-42-0af',
        'capture-99999999999999999999-0af',
      ].indexed) {
        final writer = await library.begin(
          SegmentSpec(
            sessionId: session,
            trackId: 'microphone',
            epochId: 'initial',
            segmentId: 'first',
            relativePath: 'segment-$index.wav',
            format: PcmFormat(sampleRate: _rate, channels: 1),
            startFrame: 0,
            maxFrames: 1,
          ),
        );
        await writer.write(Uint8List(2));
        await writer.finalize();
      }
      final memory = MemoryStore.open(
        File('${root.path}/capture-parsing.sqlite'),
      );
      addTearDown(memory.close);
      final controller = DesktopTranscriptionController(
        memory: memory,
        mediaRoot: media,
        inspectMedia: library.reconcileCatalog,
        engines: DesktopTranscriptionRegistry([]),
      );
      addTearDown(controller.dispose);
      final saved = (await controller.recordings()).single;
      expect(saved.id, valid);
      expect(
        saved.startedAt,
        DateTime.fromMicrosecondsSinceEpoch(42, isUtc: true),
      );
    },
  );

  test('resumes finalized windows with the legacy checkpoint and independent epoch times', () async {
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
          engines: DesktopTranscriptionRegistry([
            whisperCppEngine(
              transport: (executable, model) {
                expect(p.equals(executable, exe.path), isTrue);
                expect(p.equals(model, weights.path), isTrue);
                return fake;
              },
            ),
          ]),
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
      // A checkpoint produced by the pre-registry desktop build still resumes.
      final legacyKey = sha256.convert(
        utf8.encode(
          jsonEncode([
            'agp-pcm16-window-v1',
            25,
            sha256.convert(await exe.readAsBytes()).toString(),
            sha256.convert(await weights.readAsBytes()).toString(),
            'auto',
          ]),
        ),
      );
      await desktop.memory.checkCaptureTranscription(
        _session,
        legacyKey.toString(),
      );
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
      await weights.writeAsString('other weights');
      await expectLater(
        controller.transcribe(_session, selection),
        throwsA(isA<MemoryException>()),
      );
      expect(calls.length, 6);
    } finally {
      controller.dispose();
      await desktop.close();
    }
  });

  test(
    'an injected engine uses the same durable job and exact binding',
    () async {
      final library = await MediaLibrary.open(libraryRoot: media);
      try {
        await _write(
          library,
          'microphone',
          'part-1',
          seconds: 2,
          values: (50, 50),
          gap: _rate,
        );
      } finally {
        await library.close();
      }

      final attempts = <String>[];
      var fail = true;
      var remotePreparations = 0;
      var revision = 'fixture-revision';
      DesktopTranscriptionEngine fixture(
        String id, {
        TranscriptionLocality locality = TranscriptionLocality.sameMachine,
      }) => DesktopTranscriptionEngine(
        id: id,
        label: id,
        locality: locality,
        models: const [
          (id: 'batch', label: 'Batch', languages: SpeechLanguage.values),
          (id: 'other', label: 'Other model', languages: SpeechLanguage.values),
        ],
        fields: const [(id: 'preset', label: 'Preset', isFile: false)],
        prepare: (selected) async {
          if (locality == TranscriptionLocality.remote) remotePreparations++;
          return DesktopEngineBinding(
            configurationFingerprint: selected.options['preset']!,
            adapter: _FixtureAdapter(
              model: (
                provider: id,
                model: selected.modelId,
                revision: revision,
                locality: locality,
              ),
              run: (request) async* {
                expect(request.model.provider, 'fixture');
                expect(request.language, SpeechLanguage.english);
                final wav = (await request.openWav().toList()).single;
                expect(wav.length, 44 + 16000 * 2);
                expect(
                  ByteData.sublistView(Uint8List.fromList(wav))
                      .getUint32(24, Endian.little),
                  16000,
                );
                attempts.add(request.windowId);
                yield TranscriptSegment(
                  ordinal: 0,
                  text: 'fixturewindow',
                  startMs: 20,
                  endMs: 100,
                  finality: SegmentFinality.finalized,
                );
                if (fail && attempts.length == 2) {
                  throw const TranscriptionException(
                    TranscriptionFailure.inferenceFailed,
                    'Synthetic failure after emitting a final segment',
                  );
                }
              },
            ),
          );
        },
      );
      final engines = DesktopTranscriptionRegistry([
        fixture('fixture'),
        fixture('other-fixture'),
        fixture('remote', locality: TranscriptionLocality.remote),
      ]);
      DesktopTranscriptionSelection select({
        String engine = 'fixture',
        String model = 'batch',
        SpeechLanguage language = SpeechLanguage.english,
        String preset = 'original',
      }) => (
        engineId: engine,
        modelId: model,
        language: language,
        options: {'preset': preset},
      );
      DesktopTranscriptionController controllerFor(MemoryStore memory) =>
          DesktopTranscriptionController(
            memory: memory,
            mediaRoot: media,
            inspectMedia: () => _catalog(media),
            engines: engines,
          );

      var desktop = await DesktopController.open(workspace);
      var controller = controllerFor(desktop.memory);
      try {
        expect(engines.localEngines.map((engine) => engine.id), [
          'fixture',
          'other-fixture',
        ]);
        await expectLater(
          controller.transcribe(_session, select(engine: 'remote')),
          throwsA(
            isA<TranscriptionException>().having(
              (error) => error.failure,
              'failure',
              TranscriptionFailure.policyDenied,
            ),
          ),
        );
        expect(remotePreparations, 0);
        expect(attempts, isEmpty);
        await expectLater(
          controller.transcribe(_session, select()),
          throwsA(
            isA<TranscriptionException>().having(
              (error) => error.failure,
              'failure',
              TranscriptionFailure.inferenceFailed,
            ),
          ),
        );
        expect(controller.progress?.completed, 1);
        expect(remotePreparations, 0);
        expect((await desktop.memory.findSources('fixturewindow')).length, 1);
      } finally {
        controller.dispose();
        await desktop.close();
      }

      fail = false;
      desktop = await DesktopController.open(workspace);
      controller = controllerFor(desktop.memory);
      try {
        final before = await desktop.memory.sequence;
        final conflict = throwsA(
          isA<MemoryException>().having(
            (error) => error.code,
            'code',
            'idempotency_conflict',
          ),
        );
        for (final changed in [
          select(engine: 'other-fixture'),
          select(model: 'other'),
          select(language: SpeechLanguage.arabic),
          select(preset: 'changed'),
        ]) {
          await expectLater(controller.transcribe(_session, changed), conflict);
        }
        revision = 'changed-revision';
        await expectLater(controller.transcribe(_session, select()), conflict);
        expect(attempts.length, 2);
        expect(await desktop.memory.sequence, before);
        revision = 'fixture-revision';

        await controller.transcribe(_session, select());
        expect(controller.progress, (
          completed: 2,
          total: 2,
          resumed: 1,
          segments: 2,
        ));
        expect(attempts, [
          '$_session/microphone/initial/part-1/0',
          '$_session/microphone/initial/part-1/$_rate',
          '$_session/microphone/initial/part-1/$_rate',
        ]);
        final sources = (await desktop.memory.findSources('fixturewindow'))
            .map((row) => row.input);
        expect(sources.map((source) => (source.startMs, source.endMs)), [
          (20, 100),
          (1020, 1100),
        ]);
        expect(
          sources.every((source) => source.attribution == 'unknown'),
          isTrue,
        );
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
      engines: DesktopTranscriptionRegistry([
        whisperCppEngine(
          transport: (_, _) => _Transport(
            (_, language) =>
                _report(language, text: 'Not committed', multilingual: false),
          ),
        ),
      ]),
    );
    try {
      await expectLater(
        controller.transcribe(_session, (
          engineId: selection.engineId,
          modelId: selection.modelId,
          language: SpeechLanguage.english,
          options: selection.options,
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

  test(
    'finalized transcription wakes synthesis once for the saved batch',
    () async {
      final library = await MediaLibrary.open(libraryRoot: media);
      try {
        await _write(
          library,
          'microphone',
          'part-1',
          seconds: 26,
          values: (800, 1000),
        );
      } finally {
        await library.close();
      }
      final desktop = await DesktopController.open(workspace);
      addTearDown(desktop.close);
      var decoded = 0;
      final engine = _Transport((wav, language) {
        decoded++;
        return _report(language, text: 'Transcript window $decoded.');
      });
      final transcription = DesktopTranscriptionController(
        memory: desktop.memory,
        mediaRoot: media,
        inspectMedia: () => _catalog(media),
        engines: DesktopTranscriptionRegistry([
          whisperCppEngine(transport: (_, _) => engine),
        ]),
        runSourceBatch: desktop.withFinalizedSourceBatch,
      );
      addTearDown(transcription.dispose);

      var requests = 0;
      final client = MockClient((request) async {
        requests++;
        expect(decoded, 2);
        final wire = jsonDecode(request.body) as Map<String, dynamic>;
        final input = (wire['input'] as List).last as Map;
        final packet = jsonDecode(input['content'] as String) as Map;
        final sources = (packet['sources'] as List)
            .cast<Map<String, dynamic>>();
        expect(sources.map((source) => source['text']), [
          'Transcript window 1.',
          'Transcript window 2.',
        ]);
        return http.Response(
          jsonEncode({
            'model': 'offline-model',
            'status': 'completed',
            'output': [
              {
                'type': 'message',
                'status': 'completed',
                'role': 'assistant',
                'content': [
                  {
                    'type': 'output_text',
                    'text': jsonEncode({
                      'blocks': [
                        {
                          'id': 'summary',
                          'heading': 'Transcript',
                          'body': 'Both windows were reviewed.',
                          'sources': [1, 2],
                        },
                      ],
                    }),
                  },
                ],
              },
            ],
          }),
          200,
        );
      });
      addTearDown(client.close);
      desktop.configure(
        SessionProvider(LiveProvider.openai, 'offline-model', 'OFFLINE-ONLY'),
      );
      desktop.enableBackgroundSynthesis(client: client);
      await desktop.waitForBackgroundSynthesis();
      expect(requests, 0);

      await transcription.transcribe(_session, selection);
      await desktop.waitForBackgroundSynthesis();
      expect(requests, 1);
      expect(
        (await desktop.memory.readPage(SynthesisWorker.accountId(_session)))
            ?.page
            ?.blocks
            .single
            .evidence,
        hasLength(2),
      );
      await transcription.transcribe(_session, selection);
      await desktop.waitForBackgroundSynthesis();
      expect(decoded, 2);
      expect(requests, 1);
    },
  );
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

final class _FixtureAdapter implements TranscriptionAdapter {
  _FixtureAdapter({required this.model, required this.run});

  @override
  final TranscriptionModel model;
  final Stream<TranscriptSegment> Function(TranscriptionRequest) run;

  @override
  Stream<TranscriptSegment> transcribe(TranscriptionRequest request) =>
      run(request);
}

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
