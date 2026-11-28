import 'dart:io';
import 'dart:typed_data';

import 'package:agp/desktop_provider_profiles.dart';
import 'package:agp/desktop_speech_profiles.dart';
import 'package:agp/desktop_speech_provider.dart';
import 'package:agp/desktop_speech_run.dart';
import 'package:agp_media/agp_media.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/desktop_speech_fixture.dart';

const id = 'capture-1795000000000000-a1';
const rate = 48000;

class _Keyring implements ProviderKeyring {
  final data = <String, String>{};
  bool locked = false;
  void _check() {
    if (locked) throw ProviderKeyringException(KeyringProblem.locked);
  }

  @override
  Future<String> read(String id) async {
    _check();
    return data[id] ?? (throw ProviderKeyringException(KeyringProblem.missing));
  }

  @override
  Future<void> write(String id, String key) async {
    _check();
    data[id] = key;
  }

  @override
  Future<void> remove(String id) async {
    _check();
    data.remove(id);
  }
}

Future<void> _until(bool Function() ready) async {
  final watch = Stopwatch()..start();
  while (!ready()) {
    if (watch.elapsed > const Duration(seconds: 8)) {
      throw StateError('Fixture timed out');
    }
    await Future<void>.delayed(const Duration(milliseconds: 15));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // These provider fixtures use real loopback HTTP/WebSocket servers.
  HttpOverrides.global = null;
  late Directory root;
  late Directory media;
  late SpeechFixture fixture;
  late DesktopSpeechProfiles profiles;
  late DesktopSpeechRun run;
  late MemoryStore memory;
  var memoryClosed = false;
  late _Keyring keyring;
  final format = PcmFormat(sampleRate: rate, channels: 2);

  SpeechProfile profile(SpeechProvider provider) {
    final p = profiles.profile(provider);
    return (
      provider: provider,
      model: p.model,
      language: SpeechOption.bilingual,
      python: '',
      whisper: '',
      diarizer: '',
    );
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('agp-speech-test-');
    media = Directory('${root.path}/media');
    fixture = await SpeechFixture.open();
    keyring = _Keyring();
    profiles = DesktopSpeechProfiles(
      root,
      cloud: fixture.cloud,
      keyring: keyring,
    );
    memoryClosed = false;
    memory = MemoryStore.open(File('${root.path}/archive.sqlite'));
    run = DesktopSpeechRun(
      profiles: profiles,
      memory: memory,
      mediaRoot: media,
      inspectMedia: () async {
        final library = await MediaLibrary.open(libraryRoot: media);
        try {
          return await library.reconcileCatalog();
        } finally {
          await library.close();
        }
      },
      save: (fn) => fn(),
      onSaved: (_, _, _) async {},
    );
  });

  tearDown(() async {
    run.dispose();
    profiles.dispose();
    if (!memoryClosed) await memory.close();
    await fixture.close();
    expect(fixture.failures, isEmpty);
    await root.delete(recursive: true);
  });

  Future<void> saveAudio({bool gap = false}) async {
    final library = await MediaLibrary.open(libraryRoot: media);
    try {
      for (final (index, frames, start) in [
        (1, rate * 25, 0),
        (2, rate * 3, rate * (gap ? 30 : 25)),
      ]) {
        final writer = await library.begin(
          SegmentSpec(
            sessionId: id,
            trackId: 'playbackStream',
            epochId: 'initial',
            segmentId: 'part-$index',
            relativePath: '$id/playbackStream/part-$index.wav',
            format: format,
            maxFrames: frames,
            startFrame: start,
          ),
        );
        for (var i = 0; i < frames; i += rate) {
          await writer.write(Uint8List(rate * format.bytesPerFrame));
        }
        await writer.finalize();
      }
    } finally {
      await library.close();
    }
  }

  Future<void> checkRestart({required bool batch}) async {
    await memory.close();
    memoryClosed = true;
    final reopened = MemoryStore.open(File('${root.path}/archive.sqlite'));
    try {
      final first = (await reopened.findSources('Orchard plan')).single.input;
      final second = (await reopened.findSources('Cedar budget')).single.input;
      expect(first.speakerLabel, 'Speaker 1');
      expect(second.speakerLabel, 'Speaker 2');
      expect(second.speakerPersonId, isNull);
      expect(first.sourceId.split('/')[2], 'playbackStream');
      expect(second.sourceId.split('/')[2], 'playbackStream');
      expect(speechSource(second)?.route, contains('Stereo mix'));
      expect(second.startMs, batch ? 26000 : 500);
      expect(await reopened.findSources('interim-preview'), isEmpty);
      if (batch) {
        final repeated = (await reopened.findSources('Orchard returns'))
            .single
            .input;
        expect(repeated.speakerLabel, first.speakerLabel);
      }
    } finally {
      await reopened.close();
    }
  }

  test('local batch forwards packed gaps and archives capture-clock bounds', () async {
    // This executable stands in for Python/model inference. It checks the
    // host boundary independently; neural timing rejection has Python controls.
    final interpreter = File('${root.path}/fixture-python');
    await interpreter.writeAsString(r'''#!/usr/bin/python3
import json, sys
from pathlib import Path
if sys.argv[2] == 'probe':
    sys.exit(0)
assert sys.argv[2] == 'transcribe'
assert json.loads(sys.argv[8]) == [25.0]
Path(sys.argv[7]).write_text(json.dumps([
    {'start': 25.5, 'end': 26.0, 'text': 'Gap mapped passage', 'speaker': None}
]))
''');
    final permissions = await Process.run('chmod', ['+x', interpreter.path]);
    expect(permissions.exitCode, 0);
    final models = await Directory('${root.path}/models').create();
    final local = (
      provider: SpeechProvider.local,
      model: profiles.profile(SpeechProvider.local).model,
      language: SpeechOption.detect,
      python: interpreter.path,
      whisper: models.path,
      diarizer: models.path,
    );
    await profiles.validateAndSave(local, '', remember: false);
    await saveAudio(gap: true);
    await run.batch(id, local);
    final source = (await memory.findSources('Gap mapped passage'))
        .single
        .input;
    expect(source.startMs, 30500);
    expect(source.endMs, 31000);
    expect(source.speakerLabel, isNull);
    expect(run.busy, isFalse);
  }, skip: !Platform.isLinux);

  for (final (provider, key) in [
    (SpeechProvider.speechmatics, 'fixture-sm'),
    (SpeechProvider.deepgram, 'fixture-dg'),
  ]) {
    test(
      '${provider.label} batch uploads one whole track across two WAVs',
      () async {
        final p = profile(provider);
        await profiles.validateAndSave(p, key, remember: false);
        expect(profiles.dispatch, SpeechDispatch.manual);
        await saveAudio();
        await run.batch(id, p);
        await run.batch(id, p);
        await checkRestart(batch: true);
        expect(fixture.batches, 1);
        expect(fixture.streams, 0);
      },
    );

    test(
      '${provider.label} live separates interim/final and archives both speakers on stop',
      () async {
        final p = profile(provider);
        await profiles.validateAndSave(p, key, remember: false);
        profiles.setDispatch(SpeechDispatch.live);
        run.startCapture(id);
        run.addPcm(
          'playbackStream',
          'initial',
          format,
          0,
          Uint8List(rate * 4 ~/ 10),
        );
        await _until(() => run.liveText.join().contains('Interim'));
        run.addPcm(
          'playbackStream',
          'initial',
          format,
          rate ~/ 10,
          Uint8List(rate * 4),
        );
        await _until(() => run.liveText.join().contains('Final'));
        expect(await memory.findSources('Cedar budget'), isEmpty);
        run.endCapture(id, false);
        await run.wait();
        expect(run.status, contains('2 live transcript passages'));
        expect(fixture.audioBytes, (rate + rate ~/ 10) * 2);
        await checkRestart(batch: false);
      },
    );
  }

  test(
    'a capture gap prevents later live PCM and incomplete transcript commits',
    () async {
      final p = profile(SpeechProvider.deepgram);
      await profiles.validateAndSave(p, 'fixture-dg', remember: false);
      profiles.setDispatch(SpeechDispatch.live);
      run.startCapture(id);
      run.addPcm('microphone', 'initial', format, 0, Uint8List(rate * 4 ~/ 10));
      await _until(() => fixture.audioBytes > 0);
      run.captureGap();
      final before = fixture.audioBytes;
      run.addPcm(
        'microphone',
        'initial',
        format,
        rate ~/ 10,
        Uint8List(rate * 4),
      );
      run.endCapture(id, true);
      await run.wait();
      expect(fixture.audioBytes, before);
      expect(fixture.streams, 1);
      expect(await memory.findSources('Cedar budget'), isEmpty);
    expect(run.status, contains('Automatic transcription stopped'));
    },
  );

  test('a capture gap cancels pending automatic batch transmission', () async {
    final p = profile(SpeechProvider.deepgram);
    await profiles.validateAndSave(p, 'fixture-dg', remember: false);
    profiles.setDispatch(SpeechDispatch.automatic);
    run.startCapture(id);
    run.captureGap();
    run.endCapture(id, true);
    await run.wait();
    expect(fixture.batches, 0);
    expect(run.status, contains('Review saved audio'));
  });

  test('network gap reconnects, preserves WAVs and permits explicit batch recovery', () async {
    fixture.disconnectFirst = true;
    final p = profile(SpeechProvider.deepgram);
    await profiles.validateAndSave(p, 'fixture-dg', remember: false);
    profiles.setDispatch(SpeechDispatch.live);
    await saveAudio();
    run.startCapture(id);
    run.addPcm(
      'playbackStream',
      'initial',
      format,
      0,
      Uint8List(rate * 4 ~/ 10),
    );
    await _until(() => run.status?.contains('Live gap') == true);
    await Future<void>.delayed(const Duration(milliseconds: 2100));
    run.addPcm(
      'playbackStream',
      'initial',
      format,
      rate * 3,
      Uint8List(rate * 4),
    );
    await _until(() => run.liveText.join().contains('Final'));
    expect(run.liveText.join(), contains('Connection 2'));
    run.endCapture(id, false);
    await run.wait();
    expect(run.status, contains('incomplete'));
    expect(await memory.findSources('Cedar budget'), isEmpty);
    expect(fixture.batches, 0);
    await run.batch(id, p);
    await checkRestart(batch: true);
  });

  test(
    'speech with missing diarization is rejected and never indexed',
    () async {
      final p = profile(SpeechProvider.deepgram);
      await profiles.validateAndSave(p, 'fixture-dg', remember: false);
      fixture.omitDiarization = true;
      await saveAudio();
      await expectLater(run.batch(id, p), throwsA(isA<SpeechFailure>()));
      expect(await memory.findSources('Cedar budget'), isEmpty);
    },
  );

  test('a remembered key uses a separate namespace and a locked vault permits session-only access', () async {
    final dg = profile(SpeechProvider.deepgram);
    final sm = profile(SpeechProvider.speechmatics);
    await profiles.validateAndSave(dg, 'fixture-dg', remember: true);
    await profiles.validateAndSave(sm, 'fixture-sm', remember: false);
    profiles.setDispatch(SpeechDispatch.live);
    expect(keyring.data.keys.single, startsWith('transcription-'));
    final data = await File('${root.path}/transcription-profiles-v1.json')
        .readAsString();
    expect(data, isNot(contains('fixture-')));
    final restart = DesktopSpeechProfiles(
      root,
      cloud: fixture.cloud,
      keyring: keyring,
    );
    try {
      await restart.load();
      expect(restart.automatic, isNull);
      expect(restart.ready(SpeechProvider.deepgram), isFalse);
      keyring.locked = true;
      await expectLater(
        restart.validateAndSave(dg, '', remember: true),
        throwsA(isA<ProviderKeyringException>()),
      );
      await restart.validateAndSave(dg, 'fixture-dg', remember: false);
      expect(restart.ready(SpeechProvider.deepgram), isTrue);
      await expectLater(
        restart.validateAndSave(sm, '', remember: false),
        throwsA(isA<SpeechFailure>()),
      );
    } finally {
      restart.dispose();
    }
  });

  test(
    'after-recording automatic mode dispatches only after an opted-in stop',
    () async {
      final p = profile(SpeechProvider.deepgram);
      await profiles.validateAndSave(p, 'fixture-dg', remember: false);
      await saveAudio();
      run.startCapture(id);
      run.endCapture(id, false);
      expect(fixture.batches, 0);
      profiles.setDispatch(SpeechDispatch.automatic);
      run.startCapture(id);
      expect(fixture.batches, 0);
      run.endCapture(id, false);
      await run.wait();
      expect(fixture.batches, 1);
      await checkRestart(batch: true);
    },
  );
}
