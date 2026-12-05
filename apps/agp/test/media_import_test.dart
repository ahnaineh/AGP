import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:agp/desktop_capture_host.dart';
import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_heads_up.dart';
import 'package:agp/desktop_media_import.dart';
import 'package:agp/desktop_notes.dart';
import 'package:agp/desktop_saved_recordings.dart';
import 'package:agp/desktop_speech_profiles.dart';
import 'package:agp/desktop_speech_provider.dart';
import 'package:agp/desktop_speech_run.dart';
import 'package:agp/desktop_transcription_vocabulary.dart' show VocabularyTerm;
import 'package:agp_agent/agp_agent.dart' show BeginProviderUsage;
import 'package:agp_capture/agp_capture.dart';
import 'package:agp_media/agp_media.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const fixture = 'test/fixtures/import/tiny-stereo-22k.wav';

class _NoCapture implements CaptureBackend {
  @override
  Future<CaptureDiscovery> discover() async =>
      const CaptureDiscovery(true, [], []);

  @override
  Future<CaptureRecording> startRolling({
    required MediaLibrary library,
    required CaptureTarget target,
    required String sessionId,
    required String trackId,
    required PcmFormat format,
    required int segmentFrames,
    int startFrame = 0,
    CapturePcmTap? onPcm,
    String epochId = 'initial',
  }) => throw UnsupportedError('Imports never record.');
}

/// Answers every batch with two speakers and records what it was sent.
class _FakeTranscriber extends SpeechCloud {
  final sent = <({int bytes, int? sampleRate})>[];
  void Function()? onBatch;

  @override
  Future<void> validate(SpeechProfile profile, String key) async {}

  @override
  Future<List<SpeechWord>> batch(
    SpeechProfile profile,
    String key,
    File wav, {
    BeginProviderUsage? beginUsage,
    int? sampleRate,
    void Function()? beforeDispatch,
    List<VocabularyTerm> vocabulary = const [],
  }) async {
    sent.add((bytes: await wav.length(), sampleRate: sampleRate));
    onBatch?.call();
    return [
      (
        start: 0.0,
        end: 0.2,
        text: 'Ship',
        speaker: 'a',
        overlap: false,
        language: 'en',
      ),
      (
        start: 0.2,
        end: 0.4,
        text: 'Friday.',
        speaker: 'a',
        overlap: false,
        language: 'en',
      ),
    ];
  }
}

/// Writes a fixed WAV, standing in for Media Foundation or ffmpeg.
class _FakeDecoder implements MediaDecoder {
  _FakeDecoder(this.bytes, {this.fail = false});
  final Uint8List bytes;
  final bool fail;
  final decoded = <String>[];

  @override
  String get label => 'Fake decoder';

  @override
  Future<void> decode(File input, File output) async {
    decoded.add(p.basename(input.path));
    if (fail) throw const MediaImportFailure('Fake decoder failed.');
    await output.writeAsBytes(bytes);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  group('WavNormalizer', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('agp-wav-'));
    tearDown(() => dir.delete(recursive: true));

    Future<Uint8List> normalize(File file) async {
      final wav = await WavNormalizer.open(file);
      try {
        final out = BytesBuilder();
        await for (final chunk in wav.pcm()) {
          out.add(chunk);
        }
        return out.takeBytes();
      } finally {
        await wav.close();
      }
    }

    test('converts the 22.05 kHz stereo fixture to 16 kHz mono', () async {
      final wav = await WavNormalizer.open(File(fixture));
      expect(wav.format.channels, 2);
      expect(wav.format.sampleRate, 22050);
      expect(wav.duration.inMilliseconds, 500);
      await wav.close();
      final pcm = await normalize(File(fixture));
      // Half a second at 16 kHz, give or take the last interpolated frame.
      expect(pcm.length ~/ 2, inInclusiveRange(7999, 8001));
      final samples = Int16List.sublistView(pcm);
      expect(samples.any((s) => s.abs() > 1000), isTrue);
    });

    test('downsampling keeps exact length across read boundaries', () async {
      // 96 kHz reads in 8192-frame chunks: each boundary used to shift the
      // next chunk's position, stretching long audio.
      const seconds = 10;
      final samples = List.generate(
        96000 * seconds,
        (i) => (8000 * math.sin(i * 2 * math.pi * 440 / 96000)).round(),
      );
      final file = File(p.join(dir.path, 'hi-rate.wav'))
        ..writeAsBytesSync(pcm16Wav(samples, sampleRate: 96000));
      final pcm = await normalize(file);
      expect(pcm.length ~/ 2, importSampleRate * seconds);
      // The tone stays in phase at the end: compare against a fresh 16 kHz
      // rendering of the same sine.
      final out = Int16List.sublistView(pcm);
      final last = out.length - 10;
      final expected = (8000 * math.sin(last * 6 * 2 * math.pi * 440 / 96000))
          .round();
      expect((out[last] - expected).abs(), lessThan(1200));
    });

    test('passes 16 kHz mono PCM through unchanged', () async {
      final file = File(p.join(dir.path, 'mono.wav'))
        ..writeAsBytesSync(pcm16Wav([0, 100, -100, 32767], sampleRate: 16000));
      expect(Int16List.sublistView(await normalize(file)), [
        0,
        100,
        -100,
        32767,
      ]);
    });

    test('reads float WAVs and skips extra chunks', () async {
      final data = ByteData(8)
        ..setFloat32(0, 0.5, Endian.little)
        ..setFloat32(4, -0.5, Endian.little);
      final header = BytesBuilder()
        ..add('RIFF'.codeUnits)
        ..add(_u32(4 + 26 + 12 + 8 + 8))
        ..add('WAVE'.codeUnits)
        ..add('LIST'.codeUnits)
        ..add(_u32(4))
        ..add('INFO'.codeUnits)
        ..add('fmt '.codeUnits)
        ..add(_u32(16))
        ..add([3, 0, 1, 0])
        ..add(_u32(16000))
        ..add(_u32(64000))
        ..add([4, 0, 32, 0])
        ..add('data'.codeUnits)
        ..add(_u32(0)) // a streaming writer's unknown size
        ..add(data.buffer.asUint8List());
      final file = File(p.join(dir.path, 'float.wav'))
        ..writeAsBytesSync(header.takeBytes());
      expect(Int16List.sublistView(await normalize(file)), [16384, -16384]);
    });

    test('rejects files that are not WAV', () async {
      final file = File(p.join(dir.path, 'bad.wav'))
        ..writeAsStringSync('not audio');
      await expectLater(
        WavNormalizer.open(file),
        throwsA(isA<MediaImportFailure>()),
      );
    });
  });

  group('decoders', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('agp-dec-'));
    tearDown(() => dir.delete(recursive: true));

    test('explains what to install when nothing can decode a file', () async {
      final source = File(p.join(dir.path, 'talk.opus'))
        ..writeAsBytesSync([1, 2, 3]);
      final windows = MediaDecoders(
        platformDecoder: _FakeDecoder(Uint8List(0), fail: true),
        findFfmpeg: () async => null,
        isWindows: true,
      );
      await expectLater(
        decodeMediaForImport(source, dir, windows, (_) async {}),
        throwsA(
          isA<MediaImportFailure>().having(
            (e) => e.message,
            'message',
            allOf(contains('Web Media Extensions'), contains('ffmpeg')),
          ),
        ),
      );
      final linux = MediaDecoders(findFfmpeg: () async => null);
      await expectLater(
        decodeMediaForImport(source, dir, linux, (_) async {}),
        throwsA(
          isA<MediaImportFailure>().having(
            (e) => e.message,
            'message',
            contains('install ffmpeg'),
          ),
        ),
      );
    });

    test('falls back to the next decoder', () async {
      final source = File(p.join(dir.path, 'talk.m4a'))
        ..writeAsBytesSync([1, 2, 3]);
      final failing = _FakeDecoder(Uint8List(0), fail: true);
      final working = _FakeDecoder(File(fixture).readAsBytesSync());
      var frames = 0;
      await decodeMediaForImport(
        source,
        dir,
        MediaDecoders(
          platformDecoder: failing,
          findFfmpeg: () async => working,
        ),
        (pcm) async => frames += pcm.length ~/ 2,
      );
      expect(failing.decoded, ['talk.m4a']);
      expect(working.decoded, ['talk.m4a']);
      expect(frames, inInclusiveRange(7999, 8001));
    });

    test(
      'decodes MP3 with ffmpeg when it is installed',
      () async {
        final ffmpeg = await FfmpegDecoder.find();
        final mp3 = File(p.join(dir.path, 'talk.mp3'));
        final made = await Process.run(ffmpeg!.executable, [
          '-loglevel',
          'error',
          '-i',
          File(fixture).absolute.path,
          mp3.path,
        ]);
        expect(made.exitCode, 0);
        var frames = 0;
        await decodeMediaForImport(
          mp3,
          dir,
          MediaDecoders(findFfmpeg: () async => ffmpeg),
          (pcm) async => frames += pcm.length ~/ 2,
        );
        // MP3 pads with encoder delay; it is still about half a second.
        expect(frames, inInclusiveRange(7500, 9500));
      },
      skip:
          Process.runSync('which', const [
                'ffmpeg',
              ], runInShell: true).exitCode ==
              0
          ? false
          : 'ffmpeg is not installed',
    );
  });

  group('audio import', () {
    late Directory workspace;
    late DesktopController controller;
    late DesktopCaptureHost capture;
    late DesktopSpeechRun speech;
    late _FakeTranscriber transcriber;

    setUp(() async {
      workspace = await Directory.systemTemp.createTemp('agp-media-import-');
      controller = await DesktopController.open(workspace);
      capture = await DesktopCaptureHost.open(
        workspace,
        capture: _NoCapture(),
        notes: controller.notes,
        companionWindowSupported: false,
      );
      transcriber = _FakeTranscriber();
      final profiles = DesktopSpeechProfiles(workspace, cloud: transcriber);
      await profiles.validateAndSave(
        profiles.profile(SpeechProvider.deepgram),
        'fixture-key',
      );
      speech = DesktopSpeechRun(
        profiles: profiles,
        memory: controller.memory,
        mediaRoot: capture.mediaRoot,
        inspectMedia: capture.inspectMedia,
        save: controller.withFinalizedSourceBatch,
        onRecordingState: controller.notes.setTranscriptionState,
        recordingNotes: controller.notes,
        onSaved: (_, _, _) => controller.refresh(),
      );
    });

    tearDown(() async {
      speech.dispose();
      await capture.close();
      await controller.close();
      await workspace.delete(recursive: true);
    });

    MeetingMediaImport importer({MediaDecoder? decoder}) => MeetingMediaImport(
      saveAudio: capture.importAudio,
      speech: speech,
      decoders: MediaDecoders(
        platformDecoder: decoder,
        findFfmpeg: () async => null,
      ),
    );

    test(
      'saves the audio as a recording and transcribes it into a meeting',
      () async {
        final stages = <MediaImportStage>[];
        final media = importer();
        expect(media.engine?.provider, SpeechProvider.deepgram);
        final id = await media.run(
          File(fixture),
          title: 'Design review',
          onStage: (stage, _) => stages.add(stage),
        );

        expect(id, startsWith('capture-'));
        expect(stages.first, MediaImportStage.decoding);
        expect(stages, contains(MediaImportStage.transcribing));

        // One 16 kHz mono WAV of half a second went to the engine.
        expect(transcriber.sent.single.sampleRate, 16000);
        expect(
          transcriber.sent.single.bytes,
          inInclusiveRange(44 + 15998, 44 + 16002),
        );

        // The copy lives in the workspace media library, so retention and
        // reset cover it, and it can be transcribed again.
        final catalog = await capture.inspectMedia();
        final saved = catalog!.segments.where((e) => e.spec.sessionId == id);
        expect(saved.single.spec.trackId, importedTrackId);
        expect(saved.single.spec.format.sampleRate, 16000);
        expect(
          File(p.join(capture.mediaRoot.path, saved.single.spec.relativePath))
              .existsSync(),
          isTrue,
        );
        final recordings = DesktopSavedRecordings(
          memory: controller.memory,
          inspectMedia: capture.inspectMedia,
        );
        expect((await recordings.recordings()).map((r) => r.id), contains(id));
        expect(
          controller.notes.transcriptionState(id),
          RecordingTranscription.complete,
        );

        // A normal meeting: the file's title, timed and attributed passages.
        final meeting = await controller.memory.readMeeting(id);
        expect(meeting?.title, 'Design review');
        final sources = await controller.memory.listSources(meetingId: id);
        final passage = sources.single.input;
        expect(passage.sourceId, startsWith('asr/$id/$importedTrackId/'));
        expect(passage.content, 'Ship Friday.');
        expect(passage.startMs, 0);
        expect(passage.endMs, 400);
        expect(passage.speakerLabel, 'Speaker 1');
        expect(speechSource(passage)?.route, startsWith('Imported file'));

        // Heads Up gets the same turns.
        final turns = importedHeadsUpTurns(id, [passage]);
        expect(turns.single.text, 'Ship Friday.');
        expect(turns.single.speaker, 'Speaker 1');
        expect(turns.single.endMs, 400);
      },
    );

    test('decodes other formats first and keeps the title on retry', () async {
      final decoder = _FakeDecoder(File(fixture).readAsBytesSync());
      final source = File(p.join(workspace.path, 'standup.m4a'))
        ..writeAsBytesSync([0, 1, 2]);
      final id = await importer(decoder: decoder)
          .run(source, title: 'Standup', onStage: (_, _) {});
      expect(decoder.decoded, ['standup.m4a']);
      expect((await controller.memory.readMeeting(id))?.title, 'Standup');
      // A later retry from Saved recordings has no title of its own.
      await speech.batch(id, speech.profiles.profile(SpeechProvider.deepgram));
      expect((await controller.memory.readMeeting(id))?.title, 'Standup');
    });

    test(
      'an imported title belongs only to its own transcription job',
      () async {
        final id = await importer().run(
          File(fixture),
          title: 'Design review',
          onStage: (_, _) {},
        );
        expect(
          (await controller.memory.readMeeting(id))?.title,
          'Design review',
        );
        // Nothing is left for a later recording's commits to pick up.
        expect(speech.importedTitleFor(id), isNull);

        // A recording transcribed after it keeps its generated title.
        final later = await capture.importAudio((write) async {
          await write(Uint8List(importSampleRate * 2));
          return importSampleRate;
        });
        await speech.batch(
          later,
          speech.profiles.profile(SpeechProvider.deepgram),
        );
        expect(
          (await controller.memory.readMeeting(later))?.title,
          startsWith('Recording • '),
        );
      },
    );

    test('the title is scoped to the recording while its job runs', () async {
      String? own, other;
      transcriber.onBatch = () {
        own = speech.importedTitleFor(speech.jobRecordingForTest!);
        other = speech.importedTitleFor('capture-1-live');
      };
      await importer().run(File(fixture), title: 'Scoped', onStage: (_, _) {});
      expect(own, 'Scoped');
      expect(other, isNull);
    });

    test('removes every saved file when decoding fails part way', () async {
      final id = newImportedRecordingId(DateTime.utc(2026, 12, 1));
      await expectLater(
        capture.importAudio((write) async {
          await write(Uint8List(importSegmentFrames * 2 + 3200));
          throw const MediaImportFailure('Broken file.');
        }),
        throwsA(isA<MediaImportFailure>()),
      );
      final catalog = await capture.inspectMedia();
      expect(
        catalog?.segments.where((e) => e.spec.trackId == importedTrackId),
        isEmpty,
      );
      expect(id, startsWith('capture-'));
    });

    test('splits long audio into five-minute WAVs on one track', () async {
      final id = await capture.importAudio((write) async {
        final second = Uint8List(importSampleRate * 2);
        for (var i = 0; i < 301; i++) {
          await write(second);
        }
        return importSampleRate * 301;
      });
      final catalog = await capture.inspectMedia();
      final parts =
          catalog!.segments.where((e) => e.spec.sessionId == id).toList()
            ..sort((a, b) => a.spec.startFrame.compareTo(b.spec.startFrame));
      expect(parts.map((e) => e.frames), [
        importSegmentFrames,
        importSampleRate,
      ]);
      expect(parts.last.spec.startFrame, importSegmentFrames);
      expect(catalog.tracks.where((t) => t.sessionId == id).single.gap, isNull);
    });
  });

  test('Heads Up review stops at once without a model connection', () async {
    final dir = await Directory.systemTemp.createTemp('agp-heads-up-import-');
    final headsUp = DesktopHeadsUp(dir, connection: () => null);
    await headsUp.reviewTranscript([
      (
        meetingId: 'm',
        track: importedTrackId,
        epoch: 'initial',
        connection: 1,
        speaker: 'Maya',
        startMs: 0,
        endMs: 1000,
        text: 'We ship Friday.',
      ),
    ]);
    expect(headsUp.count('m'), 0);
    headsUp.dispose();
    await dir.delete(recursive: true);
  });

  test('splits long passages into Heads Up turns by their timings', () {
    final words = List.generate(400, (i) => 'word$i');
    final text = words.join(' ');
    var at = 0;
    final timings = <TranscriptWordTiming>[
      for (final (i, word) in words.indexed)
        (
          startChar: (at = text.indexOf(word, at)),
          endChar: at + word.length,
          startMs: i * 100,
          endMs: i * 100 + 90,
        ),
    ];
    final source = SourceInput(
      eventId: 'e',
      sourceId: 'subtitles/m/000001',
      revision: 1,
      kind: SourceKind.transcript,
      content: text,
      recordedAt: DateTime.utc(2026),
      ingestedAt: DateTime.utc(2026),
      finalized: true,
      meetingId: 'm',
      speakerLabel: 'Maya',
      startMs: 0,
      endMs: 39990,
      wordTimings: timings,
    );
    final turns = importedHeadsUpTurns('m', [source]);
    expect(turns.length, greaterThan(1));
    expect(
      turns.every((t) => liveSpeechTurnBytes(t.text) <= maxLiveSpeechTurnBytes),
      isTrue,
    );
    expect(turns.map((t) => t.text).join(' '), text);
    expect(turns.first.startMs, 0);
    expect(turns.last.endMs, 39990);
  });
}

List<int> _u32(int value) =>
    (ByteData(4)..setUint32(0, value, Endian.little)).buffer.asUint8List();
