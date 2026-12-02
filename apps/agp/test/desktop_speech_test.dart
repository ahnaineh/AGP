import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:agp/desktop_speech_profiles.dart';
import 'package:agp/desktop_speech_provider.dart';
import 'package:agp/desktop_speech_run.dart';
import 'package:agp_media/agp_media.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/desktop_speech_fixture.dart';

const id = 'capture-1795000000000000-a1';
const rate = 48000;

class _ValidationCloud extends SpeechCloud {
  final seen = <String>[];

  @override
  Future<void> validate(SpeechProfile profile, String key) async =>
      seen.add(key);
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
    profiles = DesktopSpeechProfiles(root, cloud: fixture.cloud);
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

  test('speech key parsing enforces its ASCII bounds', () async {
    final p = profile(SpeechProvider.speechmatics);
    final cloud = _ValidationCloud();
    final saved = DesktopSpeechProfiles(root, cloud: cloud);
    addTearDown(saved.dispose);
    final key = '!${'a' * 1022}~';
    await saved.validateAndSave(p, ' $key ');
    expect(cloud.seen, [key]);
    for (final invalid in ['a' * 1025, 'a b', 'a\tb', 'aéb', 'a\x7f']) {
      await expectLater(
        saved.validateAndSave(p, invalid),
        throwsA(
          isA<SpeechFailure>().having(
            (failure) => failure.message,
            'message',
            'Enter a valid API key without spaces.',
          ),
        ),
        reason: invalid,
      );
    }
    expect(cloud.seen, [key]);
  });

  group('transcript passages', () {
    // One word every 0.4 s, each 0.3 s long, unless a gap is given.
    List<SpeechWord> spoken(
      List<String> texts, {
      Map<int, double> gaps = const {},
      String? Function(int)? speaker,
    }) {
      final out = <SpeechWord>[];
      var at = 0.0;
      for (final (i, text) in texts.indexed) {
        at += gaps[i] ?? 0;
        out.add(speechWord(at, at + 0.3, text, speaker?.call(i)));
        at += 0.4;
      }
      return out;
    }

    List<String> passages(List<SpeechWord> words) {
      final out = <String>[];
      var first = 0;
      while (first < words.length) {
        final after = speechTurnEnd(words, first);
        out.add(words.getRange(first, after).map((w) => w.text).join(' '));
        first = after;
      }
      return out;
    }

    test('a long sentence is not cut inside a number', () {
      final filler = List.filled(26, 'word');
      final words = spoken([
        ...filler,
        'twelve',
        'hundred',
        'and',
        'fifty',
        'dollars.',
        'Next',
        'item.',
      ]);
      final out = passages(words);
      expect(out.first, endsWith('twelve hundred and fifty dollars.'));
      expect(out.last, 'Next item.');
    });

    test('a pause inside a sentence keeps the negation with its verb', () {
      final words = spoken(
        ['ما', 'وافقنا', 'على', 'السعر', 'الجديد.', 'Then', 'more.'],
        gaps: {1: 1.5, 5: 1.5},
      );
      expect(passages(words), ['ما وافقنا على السعر الجديد.', 'Then more.']);
    });

    test('at the hard limit a passage ends after its last sentence', () {
      final words = spoken([
        ...List.filled(39, 'one'),
        'end.',
        ...List.filled(40, 'two'),
      ]);
      final out = passages(words);
      expect(out.first.split(' '), hasLength(40));
      expect(out.first, endsWith('end.'));
    });

    test('without punctuation a passage ends at the time limit', () {
      final words = spoken(List.filled(70, 'word'));
      expect(passages(words).map((p) => p.split(' ').length), [60, 10]);
    });

    test('a long pause or a new speaker still ends a passage', () {
      final words = spoken(
        ['first', 'part', 'second', 'part', 'other', 'voice'],
        gaps: {2: 3.5},
        speaker: (i) => i < 4 ? 'A' : 'B',
      );
      expect(passages(words), ['first part', 'second part', 'other voice']);
    });
  });

  test('Speechmatics polls jobs only for valid returned IDs', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final cloud = SpeechCloud(
      speechmaticsBatch: Uri.http('127.0.0.1:${server.port}', '/jobs'),
    );
    final wav = await File('${root.path}/fixture.wav').writeAsBytes([0]);
    var jobId = '';
    final polls = <String>[];
    server.listen((request) async {
      await request.drain<void>();
      final path = request.uri.path;
      final Object reply;
      if (request.method == 'POST') {
        reply = {'id': jobId};
      } else if (path.endsWith('/transcript')) {
        reply = {'results': <Object?>[]};
      } else {
        polls.add(path);
        reply = {
          'job': {'status': 'done'},
        };
      }
      request.response.write(jsonEncode(reply));
      await request.response.close();
    });

    final p = profile(SpeechProvider.speechmatics);
    final accepted = 'A-_${'0' * 97}';
    jobId = accepted;
    await cloud.batch(p, 'fixture', wav);
    expect(polls, ['/jobs/$accepted']);
    for (final invalid in ['', '${accepted}0', 'a/b', 'a.b', 'é', 'a\n']) {
      jobId = invalid;
      await expectLater(
        cloud.batch(p, 'fixture', wav),
        throwsA(
          isA<SpeechFailure>().having(
            (failure) => failure.message,
            'message',
            'Speechmatics did not return a valid job ID.',
          ),
        ),
        reason: invalid,
      );
    }
    expect(polls, ['/jobs/$accepted']);
  });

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
    await profiles.validateAndSave(local, '');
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
        await profiles.validateAndSave(p, key);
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
        await profiles.validateAndSave(p, key);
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

  test('network gap reconnects, preserves WAVs and permits explicit batch recovery', () async {
    fixture.disconnectFirst = true;
    final p = profile(SpeechProvider.deepgram);
    await profiles.validateAndSave(p, 'fixture-dg');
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
      await profiles.validateAndSave(p, 'fixture-dg');
      fixture.omitDiarization = true;
      await saveAudio();
      await expectLater(run.batch(id, p), throwsA(isA<SpeechFailure>()));
      expect(await memory.findSources('Cedar budget'), isEmpty);
    },
  );

  test(
    'a saved profile carrying an old key slot is refused, not loaded',
    () async {
      await profiles.validateAndSave(
        profile(SpeechProvider.deepgram),
        'fixture-dg',
      );
      final file = File('${root.path}/transcription-profiles-v1.json');
      final data =
          jsonDecode(await file.readAsString()) as Map<String, Object?>;
      ((data['profiles']! as List).single as Map)
        ..['slot'] = 'transcription-${'ab' * 16}'
        ..['remembered'] = true;
      await file.writeAsString(jsonEncode(data));
      final restart = DesktopSpeechProfiles(root, cloud: fixture.cloud);
      try {
        await restart.load();
        expect(restart.loadError, isNotNull);
      } finally {
        restart.dispose();
      }
    },
  );

  test(
    'a session key is not saved and is required again after restart',
    () async {
      final dg = profile(SpeechProvider.deepgram);
      await profiles.validateAndSave(dg, 'fixture-dg');
      profiles.setDispatch(SpeechDispatch.live);
      final data = await File('${root.path}/transcription-profiles-v1.json')
          .readAsString();
      expect(data, isNot(contains('fixture-')));
      final restart = DesktopSpeechProfiles(root, cloud: fixture.cloud);
      try {
        await restart.load();
        expect(restart.automatic, isNull);
        expect(restart.ready(SpeechProvider.deepgram), isFalse);
        await expectLater(
          restart.validateAndSave(dg, ''),
          throwsA(isA<SpeechFailure>()),
        );
        await restart.validateAndSave(dg, 'fixture-dg');
        expect(restart.ready(SpeechProvider.deepgram), isTrue);
      } finally {
        restart.dispose();
      }
    },
  );

  test(
    'after-recording automatic mode dispatches only after an opted-in stop',
    () async {
      final p = profile(SpeechProvider.deepgram);
      await profiles.validateAndSave(p, 'fixture-dg');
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
