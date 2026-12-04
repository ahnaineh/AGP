import 'package:agp/desktop_openrouter.dart';

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:agp/desktop_heads_up.dart' show DesktopHeadsUp;
import 'package:agp/desktop_live_caption.dart' show liveCaptionSpeaker;
import 'package:agp/desktop_provider_profiles.dart' show SessionProvider;
import 'package:agp/desktop_speech_profiles.dart';
import 'package:agp/desktop_speech_provider.dart';
import 'package:agp/desktop_speech_run.dart';
import 'package:agp/desktop_usage.dart';
import 'package:agp_agent/agp_agent.dart' show LiveProvider;
import 'package:agp_capture/agp_capture.dart' show captureClock;
import 'package:agp_media/agp_media.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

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
  late DesktopUsage usage;
  late List<FinalizedSpeechTurn> liveTurns;
  var finalResults = 0;
  late MemoryStore memory;
  var memoryClosed = false;
  final format = PcmFormat(sampleRate: rate, channels: 2);

  SpeechProfile profile(
    SpeechProvider provider, {
    SpeechOption language = SpeechOption.bilingual,
  }) {
    final p = profiles.profile(provider);
    return (
      provider: provider,
      model: p.model,
      language: language,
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
    liveTurns = [];
    finalResults = 0;
    usage = DesktopUsage(root);
    run = DesktopSpeechRun(
      profiles: profiles,
      beginUsage: usage.begin,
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
      onFinalizedTurns: (turns, {required frameZeroAt}) {
        finalResults++;
        liveTurns.addAll(turns);
      },
    );
  });

  tearDown(() async {
    run.dispose();
    usage.dispose();
    profiles.dispose();
    if (!memoryClosed) await memory.close();
    await fixture.close();
    expect(fixture.failures, isEmpty);
    await root.delete(recursive: true);
  });

  Future<void> saveAudio({
    bool gap = false,
    int tailSeconds = 3,
    bool singleWav = true,
  }) async {
    final library = await MediaLibrary.open(libraryRoot: media);
    try {
      for (final (index, frames, start) in [
        if (singleWav)
          (1, rate * (25 + tailSeconds), 0)
        else ...[
          (1, rate * 25, 0),
          (2, rate * tailSeconds, rate * (gap ? 30 : 25)),
        ],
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

  Future<void> archiveDeepgram(
    List<SpeechWord> words, {
    int tailSeconds = 3,
    SpeechOption language = SpeechOption.bilingual,
  }) async {
    fixture
      ..deepgramFinal = words
      ..deepgramLanguage = language;
    final deepgram = profile(SpeechProvider.deepgram, language: language);
    await profiles.validateAndSave(deepgram, 'fixture-dg');
    await saveAudio(tailSeconds: tailSeconds);
    await run.batch(id, deepgram);
  }

  Future<void> streamDeepgram(List<SpeechWord> words) async {
    fixture.deepgramFinal = words;
    await profiles.validateAndSave(
      profile(SpeechProvider.deepgram),
      'fixture-dg',
    );
    profiles.setDispatch(SpeechDispatch.live);
    run.startCapture(id);
    run.addPcm(
      'playbackStream',
      'initial',
      format,
      0,
      Uint8List(rate * 4 ~/ 10),
      captureClock.elapsed,
    );
    await _until(() => run.liveText.join().contains('Interim'));
    run.addPcm(
      'playbackStream',
      'initial',
      format,
      rate ~/ 10,
      Uint8List(rate * 4),
      captureClock.elapsed,
    );
    await _until(() => liveTurns.isNotEmpty);
  }

  test(
    'a turn keeps a language reported for more than half of its words',
    () async {
      expect(speechLanguage('en-US'), 'en');
      expect(speechLanguage('AR'), 'ar');
      expect(speechLanguage('multi'), isNull);
      expect(speechLanguage(7), isNull);
      await archiveDeepgram([
        speechWord(0.0, 0.5, 'Shipping', '0', language: 'en-US'),
        speechWord(0.5, 1.0, 'yalla', '0', language: 'ar'),
        speechWord(1.0, 1.5, 'invoice.', '0', language: 'en'),
        // A tie is not more than half: the configured languages stand.
        speechWord(25.0, 25.5, 'فاتورة', '1', language: 'ar'),
        speechWord(25.5, 26.0, 'shipping.', '1', language: 'en'),
        // A plurality without a majority is not enough either.
        speechWord(26.0, 26.5, 'الشحن', '1', language: 'ar'),
        speechWord(26.5, 27.0, 'وصلت.', '1'),
      ]);
      final sources = await memory.listSources(meetingId: id);
      expect(
        {for (final s in sources) s.input.speakerLabel: s.input.language},
        {'Speaker 1': 'en', 'Speaker 2': null},
      );
      // Speaker 2 counts as the recording's configured Arabic + English.
      expect(await memory.archiveLanguages(), [
        (language: 'en', passages: 2),
        (language: 'ar', passages: 1),
      ]);
    },
  );

  test('Speechmatics per-word languages are kept per turn', () async {
    fixture.speechmaticsLanguages = ['en', 'ar', 'en'];
    final p = profile(SpeechProvider.speechmatics);
    await profiles.validateAndSave(p, 'fixture-sm');
    await saveAudio();
    await run.batch(id, p);
    final sources = await memory.listSources(meetingId: id);
    expect(
      {for (final s in sources) s.input.content: s.input.language},
      {'Orchard plan': 'en', 'Cedar budget': 'ar', 'Orchard returns': 'en'},
    );
  });

  for (final (option, expected) in [
    (SpeechOption.english, ['en']),
    (SpeechOption.bilingual, ['ar', 'en']),
    (SpeechOption.multilingual, <String>[]),
  ]) {
    test('unreported turns keep every configured language: $option', () async {
      await archiveDeepgram([
        speechWord(0.0, 0.5, 'Shipping', '0'),
        speechWord(0.5, 1.0, 'invoice.', '0'),
      ], language: option);
      final source = (await memory.listSources(meetingId: id)).single.input;
      expect(source.language, isNull);
      expect(source.configuredLanguages, expected);
      // No language is guessed from the text: unknown adds nothing.
      expect(await memory.archiveLanguages(), [
        for (final language in expected) (language: language, passages: 1),
      ]);
    });
  }

  test('the archive keeps a sentence crossing 12 s and 64 words', () async {
    final texts = [
      ...List.filled(62, 'planned'),
      'twelve',
      'hundred',
      'and',
      'fifty',
      'dollars.',
      ...List.filled(63, 'confirmed'),
      'approval.',
    ];
    await archiveDeepgram([
      for (final (i, text) in texts.indexed)
        speechWord(i * 0.1875, i * 0.1875 + 0.125, text, '0'),
      speechWord(25.0, 25.125, 'Different speaker.', '1'),
    ]);
    final sources = await memory.listSources(meetingId: id);
    expect(sources, hasLength(2));
    final first = sources
        .singleWhere((s) => s.input.speakerLabel == 'Speaker 1')
        .input;
    expect(first.content, texts.join(' '));
    expect(first.startMs, 0);
    expect(first.endMs, 24500);
    expect(sources.map((s) => s.input.speakerLabel), contains('Speaker 2'));
  });

  test(
    'exact phrase search finds the amount across the old turn cutoff',
    () async {
      final texts = [
        ...List.filled(62, 'planned'),
        'twelve',
        'hundred',
        'and',
        'fifty',
        'dollars.',
      ];
      await archiveDeepgram([
        for (final (i, text) in texts.indexed)
          speechWord(i * 0.1875, i * 0.1875 + 0.125, text, '0'),
      ]);
      expect(
        (await memory.findSources('twelve hundred and fifty'))
            .single
            .input
            .content,
        texts.join(' '),
      );
      final hit = (await memory.searchChunks(
        ChunkSearchRequest(query: 'twelve hundred and fifty', exact: true),
      )).passages.single;
      expect(hit.text, contains('twelve hundred and fifty dollars.'));
      expect((await memory.readCitedPassage(hit.ref))?.text, hit.text);
    },
  );

  test(
    'search and recording notes use timing inside a long archived turn',
    () async {
      final texts = [...List.filled(100, 'transcription'), 'late cue.'];
      await archiveDeepgram([
        for (final (i, text) in texts.indexed)
          speechWord(i * 0.25, i * 0.25 + 0.125, text, '0'),
      ]);
      final hit = (await memory.searchChunks(
        ChunkSearchRequest(query: 'late cue', exact: true, offsetFromMs: 24000),
      )).passages.single;
      expect(hit.offsetStartMs, greaterThan(0));
      expect(hit.offsetEndMs, 25125);
      expect(hit.ref.startUtf16, greaterThan(0));
      expect((await memory.readCitedPassage(hit.ref))?.text, hit.text);
      final nearby = await memory.nearbyRecordingPassages(
        meetingId: id,
        track: 'playbackStream',
        epoch: 'initial',
        offsetMs: 25000,
      );
      expect(nearby.single.text, endsWith('late cue.'));
      expect(
        (await memory.readCitedPassage(nearby.single.source))?.text,
        nearby.single.text,
      );
    },
  );

  group('archive monologue safety cap', () {
    for (final (name, count, markedWord, marker, expected) in [
      ('waits for a sentence after 45 s', 105, 95, 'انتهى؟»', 96),
      ('uses a nearby comma below 90 s', 190, 174, 'التالي،', 175),
      ('uses the last fitting word without punctuation', 190, -1, '', 180),
    ]) {
      test(name, () async {
        final words = [
          for (var i = 0; i < count; i++)
            speechWord(
              i * 0.5,
              i * 0.5 + 0.375,
              i == markedWord
                  ? marker
                  : i == 70
                  ? 'Earlier.'
                  : 'word',
              '0',
            ),
        ];
        await archiveDeepgram(words, tailSeconds: count ~/ 2 - 24);
        final sources =
            (await memory.listSources(meetingId: id))
                .map((s) => s.input)
                .toList()
              ..sort((a, b) => a.startMs!.compareTo(b.startMs!));
        expect(sources, hasLength(2));
        expect(
          sources.first.content,
          words.take(expected).map((w) => w.text).join(' '),
        );
        expect(sources.first.endMs, ((expected - 1) * 500) + 375);
        expect(sources.last.startMs, expected * 500);
        expect(
          sources.map((s) => s.content).join(' '),
          words.map((w) => w.text).join(' '),
        );
      });
    }
  });

  test(
    'a 60-word Arabic final fits Heads Up and all words reach captions',
    () async {
      final texts = [
        for (var i = 0; i < 60; i++) i == 30 ? 'والاجتماعات؟' : 'والاجتماعات',
      ];
      expect(
        utf8.encode(jsonEncode(jsonEncode(texts.join(' ')))).length + 150,
        greaterThan(1400),
      );
      await streamDeepgram([
        for (final (i, text) in texts.indexed)
          speechWord(i / 64, (i + 1) / 64, text, '0'),
      ]);
      expect(liveTurns, hasLength(2));
      expect(liveTurns.first.text, endsWith('والاجتماعات؟'));
      expect(liveTurns.map((t) => t.text).join(' '), texts.join(' '));
      for (final turn in liveTurns) {
        expect(
          utf8.encode(jsonEncode(jsonEncode(turn.text))).length + 150,
          lessThanOrEqualTo(1400),
        );
        expect(turn.speaker, 'Speaker 1');
        expect(run.liveText.single, contains(turn.text));
      }
      expect(liveTurns[1].startMs, 484);
      expect(liveTurns[1].endMs, 938);
      final session = SessionProvider(
        LiveProvider.openai,
        'gpt-6.1-terra',
        'fixture',
      );
      final delivered = <String>[];
      final detector = DesktopHeadsUp(
        root,
        connection: () => session,
        client: MockClient((request) async {
          final wire = jsonDecode(request.body) as Map;
          final input = jsonDecode(
            (wire['input'] as List).last['content'] as String,
          ) as Map;
          delivered.addAll(
            (input['turns'] as List).map((turn) => turn['text'] as String),
          );
          return http.Response(
            jsonEncode({
              'status': 'completed',
              'output': [
                {
                  'type': 'message',
                  'role': 'assistant',
                  'content': [
                    {'type': 'output_text', 'text': '{"items":[]}'},
                  ],
                },
              ],
            }),
            200,
          );
        }),
      );
      addTearDown(detector.dispose);
      detector.setEnabled(true);
      detector.acceptFinalizedTurns(liveTurns);
      await detector.drain();
      expect(delivered.join(' '), texts.join(' '));
      run.endCapture(id, false);
      await run.wait();
      final sources = await memory.listSources(meetingId: id);
      expect(sources.single.input.content, texts.join(' '));
    },
  );

  test(
    'live delivery uses a short pause before falling back to spaces',
    () async {
      final texts = [for (var i = 0; i < 60; i++) 'والاجتماعات'];
      await streamDeepgram([
        for (final (i, text) in texts.indexed)
          speechWord(
            i / 128 + (i < 30 ? 0 : 0.3),
            (i + 1) / 128 + (i < 30 ? 0 : 0.3),
            text,
            '0',
          ),
      ]);
      expect(liveTurns.map((turn) => turn.text), [
        texts.take(30).join(' '),
        texts.skip(30).join(' '),
      ]);
    },
  );

  test(
    'an oversized provider token falls back to Unicode scalar boundaries',
    () async {
      final text = '${'你😀"' * 225}終';
      await streamDeepgram([speechWord(0, 0.5, text, '0')]);
      expect(liveTurns, hasLength(2));
      expect(liveTurns.map((turn) => turn.text).join(), text);
      for (final turn in liveTurns) {
        expect(
          utf8.encode(jsonEncode(jsonEncode(turn.text))).length + 150,
          lessThanOrEqualTo(1400),
        );
      }
    },
  );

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

  test('Arabic + English is the default where the model offers it', () {
    expect(
      defaultSpeechOption(speechOptions(SpeechProvider.deepgram, 'nova-3')),
      SpeechOption.bilingual,
    );
    expect(
      defaultSpeechOption(
        speechOptions(SpeechProvider.speechmatics, 'enhanced'),
      ),
      SpeechOption.bilingual,
    );
    expect(
      defaultSpeechOption(
        speechOptions(SpeechProvider.speechmatics, 'standard'),
      ),
      SpeechOption.english,
    );
    expect(
      defaultSpeechOption(speechOptions(SpeechProvider.local, '')),
      SpeechOption.detect,
    );
  });

  for (final uploaded in [60, 1]) {
    test(
      'Deepgram final transcript after a disconnect is capped at ${uploaded}s',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        server.listen((request) async {
          final peer = await WebSocketTransformer.upgrade(request);
          peer.listen((_) async {
            peer.add(
              jsonEncode({
                'type': 'Results',
                'is_final': true,
                'start': 0,
                'duration': 60,
                'channel': {
                  'alternatives': [
                    {
                      'words': [
                        {'start': 59, 'end': 60, 'word': 'done', 'speaker': 0},
                      ],
                    },
                  ],
                },
              }),
            );
            await peer.close(WebSocketStatus.goingAway);
          });
        });
        final cloud = SpeechCloud(
          deepgramLive: Uri.parse('ws://127.0.0.1:${server.port}/listen'),
        );
        final socket = await cloud.connect(
          profile(SpeechProvider.deepgram),
          'fixture',
          16000,
          (_, _, _) {},
          beginUsage: usage.begin,
        );
        expect(socket.add(Uint8List(16000 * 2 * uploaded)), isTrue);
        await expectLater(socket.done, throwsA(isA<SpeechFailure>()));
        final total = usage
            .report(
              from: DateTime.now().subtract(const Duration(minutes: 1)),
              through: DateTime.now(),
            )
            .total;
        expect(total.failures, 1);
        expect(total.audioSeconds, uploaded);
        expect(total.cost, closeTo(.0112 * uploaded / 60, 1e-10));
      },
    );
  }

  test(
    'OpenRouter transcription error records 18 seconds and reported cost',
    () async {
      final wav = File('${root.path}/test.wav')
        ..writeAsBytesSync(List.filled(44, 0));
      final client = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'error': {'code': 502, 'message': 'upstream interrupted'},
            'usage': {'seconds': 18, 'cost': .032},
          }),
          502,
        ),
      );
      addTearDown(client.close);
      final session = SessionProvider(
        LiveProvider.openrouter,
        'openai/whisper-large-v3',
        'fixture-key-for-accounting',
        upstream: 'openai',
      );
      await expectLater(
        transcribeOpenRouter(
          session,
          wav,
          client: client,
          beginUsage: usage.begin,
        ),
        throwsA(isA<SpeechFailure>()),
      );
      final total = usage
          .report(
            from: DateTime.now().subtract(const Duration(minutes: 1)),
            through: DateTime.now(),
          )
          .total;
      expect(total.failures, 1);
      expect(total.audioSeconds, 18);
      expect(total.cost, .032);
    },
  );

  test(
    'locally rejected OpenRouter transcript still reconciles generation',
    () async {
      final wav = File('${root.path}/test.wav')
        ..writeAsBytesSync(List.filled(44, 0));
      final client = MockClient(
        (request) async => request.method == 'POST'
            ? http.Response(
                '{"id":"gen-transcript","text":"hi","words":[{"word":"hi","start":0,"end":1}]}',
                200,
              )
            : http.Response('{"data":{"total_cost":0.032}}', 200),
      );
      await expectLater(
        transcribeOpenRouter(
          SessionProvider(
            LiveProvider.openrouter,
            'openai/whisper-large-v3',
            'fixture-key-for-accounting',
            upstream: 'openai',
          ),
          wav,
          client: client,
          beginUsage: usage.begin,
        ),
        throwsA(isA<SpeechFailure>()),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(
        usage
            .report(
              from: DateTime.now().subtract(const Duration(minutes: 1)),
              through: DateTime.now(),
            )
            .total
            .cost,
        .032,
      );
    },
  );

  test('Speechmatics polling error retains job duration', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      await request.drain<void>();
      if (request.method == 'POST') {
        request.response.write('{"id":"fixture-job"}');
      } else {
        request.response.statusCode = 500;
        request.response.write('{"job":{"duration":18}}');
      }
      await request.response.close();
    });
    final cloud = SpeechCloud(
      speechmaticsBatch: Uri.http('127.0.0.1:${server.port}', '/jobs'),
    );
    final wav = File('${root.path}/test.wav')
      ..writeAsBytesSync(List.filled(44, 0));
    await expectLater(
      cloud.batch(
        profile(SpeechProvider.speechmatics),
        'fixture',
        wav,
        beginUsage: usage.begin,
      ),
      throwsA(isA<SpeechFailure>()),
    );
    expect(
      usage
          .report(
            from: DateTime.now().subtract(const Duration(minutes: 1)),
            through: DateTime.now(),
          )
          .total
          .audioSeconds,
      18,
    );
  });

  test(
    'Speechmatics rejects StartRecognition before audio at zero cost',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        final peer = await WebSocketTransformer.upgrade(request);
        peer.listen((_) {
          peer.add('{"message":"Error","type":"not_authorised"}');
        });
      });
      final cloud = SpeechCloud(
        speechmaticsLive: Uri.parse('ws://127.0.0.1:${server.port}/'),
      );
      await expectLater(
        cloud.connect(
          profile(SpeechProvider.speechmatics),
          'fixture',
          16000,
          (_, _, _) {},
          beginUsage: usage.begin,
        ),
        throwsA(isA<SpeechFailure>()),
      );
      final total = usage
          .report(
            from: DateTime.now().subtract(const Duration(minutes: 1)),
            through: DateTime.now(),
          )
          .total;
      expect(total.failures, 1);
      expect(total.cost, 0);
    },
  );

  test('Deepgram 401 and 429 uploads record failures without spend', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final cloud = SpeechCloud(
      deepgramBatch: Uri.http('127.0.0.1:${server.port}', '/listen'),
    );
    var requests = 0;
    server.listen((request) async {
      await request.drain<void>();
      request.response.statusCode = [401, 429][requests++];
      await request.response.close();
    });
    final wav = await File('${root.path}/upload.wav')
        .writeAsBytes(Uint8List(44 + rate * 2 * 60));
    final direct = profiles.profile(SpeechProvider.deepgram);
    final selected = (
      provider: direct.provider,
      model: direct.model,
      language: SpeechOption.english,
      python: '',
      whisper: '',
      diarizer: '',
    );
    for (var i = 0; i < 2; i++) {
      await expectLater(
        cloud.batch(
          selected,
          'fixture-key',
          wav,
          sampleRate: rate,
          beginUsage: usage.begin,
        ),
        throwsA(isA<SpeechFailure>()),
      );
    }
    final total = usage
        .report(
          from: DateTime.now().subtract(const Duration(hours: 1)),
          through: DateTime.now(),
        )
        .total;
    expect(requests, 2);
    expect(total.requests, 2);
    expect(total.failures, 2);
    expect(total.knownSpend, 0);
    expect(total.audioSeconds, 0);
    expect(total.tokens, 0);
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

  test('local batch keeps each WAV on its capture clock', () async {
    // This executable stands in for Python/model inference. It checks the
    // host boundary independently; neural timing rejection has Python controls.
    final interpreter = File('${root.path}/fixture-python');
    await interpreter.writeAsString(r'''#!/usr/bin/python3
import json, sys, wave
from pathlib import Path
if sys.argv[2] == 'probe':
    sys.exit(0)
assert sys.argv[2] == 'transcribe'
assert json.loads(sys.argv[8]) == []
with wave.open(sys.argv[6], 'rb') as wav:
    words = [] if wav.getnframes() > 3 * 48000 else [
        {'start': 0.5, 'end': 1.0, 'text': 'Gap mapped passage', 'speaker': None}
    ]
Path(sys.argv[7]).write_text(json.dumps(words))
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
    await saveAudio(gap: true, singleWav: false);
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
    test('${provider.label} batch uploads each WAV once', () async {
      final p = profile(provider);
      await profiles.validateAndSave(p, key);
      expect(profiles.dispatch, SpeechDispatch.manual);
      fixture.batchByWav = true;
      await saveAudio(singleWav: false);
      await run.batch(id, p);
      await run.batch(id, p);
      final rows = await memory.listSources(meetingId: id);
      final first = rows
          .singleWhere((row) => row.input.content == 'Orchard plan')
          .input;
      final second = rows
          .singleWhere((row) => row.input.content == 'Cedar budget')
          .input;
      expect(first.startMs, 100);
      expect(second.startMs, 26000);
      expect(speechSource(second)?.speaker, 'Speaker 2');
      expect(
        await memory.captureWavForSource(first.sourceId),
        '$id/playbackStream/initial/part-1',
      );
      expect(
        await memory.captureWavForSource(second.sourceId),
        '$id/playbackStream/initial/part-2',
      );
      expect(fixture.batches, 2);
      expect(fixture.streams, 0);
    });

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
          captureClock.elapsed,
        );
        await _until(() => run.liveText.join().contains('Interim'));
        run.addPcm(
          'playbackStream',
          'initial',
          format,
          rate ~/ 10,
          Uint8List(rate * 4),
          captureClock.elapsed,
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

  test('live capture binds passages to the WAV sent on each socket', () async {
    await profiles.validateAndSave(
      profile(SpeechProvider.deepgram),
      'fixture-dg',
    );
    profiles.setDispatch(SpeechDispatch.live);
    final library = await MediaLibrary.open(libraryRoot: media);
    final digests = <String, String>{};
    try {
      for (final (index, start) in [(1, 0), (2, rate * 5)]) {
        final spec = SegmentSpec(
          sessionId: id,
          trackId: 'playbackStream',
          epochId: 'initial',
          segmentId: 'part-$index',
          relativePath: '$id/playbackStream/part-$index.wav',
          format: format,
          maxFrames: rate,
          startFrame: start,
        );
        final writer = await library.begin(spec);
        await writer.write(Uint8List(rate * format.bytesPerFrame));
        digests[spec.identity] = (await writer.finalize()).sha256!;
      }
    } finally {
      await library.close();
    }
    run.startCapture(id);
    final first = '$id/playbackStream/initial/part-1';
    final second = '$id/playbackStream/initial/part-2';
    for (final (wav, start, index) in [(first, 0, 1), (second, rate * 5, 2)]) {
      run.addPcm(
        'playbackStream',
        'initial',
        format,
        start,
        Uint8List(rate * format.bytesPerFrame),
        captureClock.elapsed,
        wavId: wav,
      );
      await _until(() => fixture.streams == index);
    }
    run.endCapture(id, false);
    await run.wait();
    final rows = await memory.listSources(meetingId: id);
    expect(rows, hasLength(4));
    expect(await memory.boundCaptureWavDigests(id), digests);
    for (final row in rows) {
      expect(
        await memory.captureWavForSource(row.input.sourceId),
        row.input.startMs! < 5000 ? first : second,
      );
    }
  });

  group('live captions', () {
    List<LiveCaptionLine> drafts() => [
      for (final line in run.liveCaptions.lines)
        if (line.interim) line,
    ];
    List<LiveCaptionLine> finals() => [
      for (final line in run.liveCaptions.lines)
        if (!line.interim) line,
    ];
    Future<void> live(SpeechProvider provider) async {
      await profiles.validateAndSave(
        profile(provider),
        provider == SpeechProvider.deepgram ? 'fixture-dg' : 'fixture-sm',
      );
      profiles.setDispatch(SpeechDispatch.live);
      run.startCapture(id);
    }

    void send(String track, String epoch, int frame, int frames) => run.addPcm(
      track,
      epoch,
      format,
      frame,
      Uint8List(frames * 4),
      captureClock.elapsed,
    );

    test(
      'order both routes on one recording clock and label each route',
      () async {
        await live(SpeechProvider.deepgram);
        expect(run.liveCaptioning, isTrue);
        // The host asks both routes to start together, but system audio
        // takes 500 ms longer to set up. Its first audio arrives later.
        send('microphone', 'initial', 0, rate ~/ 10);
        await Future<void>.delayed(const Duration(milliseconds: 500));
        send('playbackStream', 'initial', 0, rate ~/ 10);
        await _until(() => drafts().length == 2);
        for (final track in ['playbackStream', 'microphone']) {
          send(track, 'initial', rate ~/ 10, rate);
        }
        await _until(() => finals().length == 4);
        expect(drafts(), isEmpty);
        // Both routes heard the same words at 0.1 s and 0.5 s of their own
        // audio, so the later route's lines come after the earlier route's.
        expect(
          [for (final line in finals()) line.turn.track],
          ['microphone', 'microphone', 'playbackStream', 'playbackStream'],
        );
        expect(
          finals()[2].at - finals()[0].at,
          greaterThan(const Duration(milliseconds: 400)),
        );
        // Saved transcript rows and Heads Up keep the route's own clock.
        expect(finals()[2].turn.startMs, 100);
        // Each route numbers its own speakers, so labels name the route.
        expect(
          {for (final line in finals()) liveCaptionSpeaker(line.turn)},
          {
            'Microphone · Speaker 1',
            'Microphone · Speaker 2',
            'App playback · Speaker 1',
            'App playback · Speaker 2',
          },
        );

        // The routes saved different frame counts before the pause. On resume
        // each is anchored again when its first audio arrives.
        await Future<void>.delayed(const Duration(milliseconds: 700));
        for (final (track, frame) in [
          ('microphone', rate * 60),
          ('playbackStream', rate * 58),
        ]) {
          send(track, 'resume-000000000001', frame, rate ~/ 10);
        }
        for (final (track, frame) in [
          ('microphone', rate * 60),
          ('playbackStream', rate * 58),
        ]) {
          send(track, 'resume-000000000001', frame + rate ~/ 10, rate);
        }
        await _until(() => finals().length == 8);
        expect(
          [for (final line in finals().skip(4)) line.turn.text],
          ['Orchard plan', 'Orchard plan', 'Cedar budget', 'Cedar budget'],
        );
        expect(finals().skip(4).first.at, greaterThan(finals()[3].at));
        expect(
          liveCaptionSpeaker(finals().last.turn),
          endsWith('Speaker 2 · Resume 1'),
        );

        // Interim words of a paused route disappear.
        send('microphone', 'resume-000000000002', rate * 62, rate ~/ 10);
        await _until(() => drafts().isNotEmpty);
        run.pauseEpoch('resume-000000000002');
        expect(drafts(), isEmpty);
        expect(run.liveCaptioning, isTrue);
        run.endCapture(id, false);
        expect(run.liveCaptioning, isFalse);
        expect(run.liveCaptions.lines, isEmpty);
        await run.wait();
      },
    );

    for (final (empty, covers, kept) in [
      (false, null, true),
      (false, 2.5, false),
      (true, null, true),
      (true, 1.5, true),
      (true, 2.5, false),
    ]) {
      test(
        'a ${empty ? 'silent' : 'spoken'} final covering ${covers ?? 'its words'} '
        '${kept ? 'keeps' : 'clears'} a draft at 2 s',
        () async {
          fixture
            ..interimStart = 2
            ..finalCovers = covers
            ..deepgramFinal = empty ? const [] : null;
          await live(SpeechProvider.deepgram);
          // One chunk: the draft is at 2.0 s, the words end at 0.65 s.
          send('playbackStream', 'initial', 0, rate * 5 ~/ 2);
          await _until(() => finalResults > 0);
          expect(finals(), hasLength(empty ? 0 : 2));
          expect(
            [for (final line in drafts()) line.turn.text],
            [if (kept) 'interim-preview'],
          );
          if (kept) expect(drafts().single.turn.startMs, 2000);
          run.endCapture(id, false);
          await run.wait();
        },
      );
    }

    test('a first interim keeps its speaker label', () async {
      await live(SpeechProvider.speechmatics);
      send('playbackStream', 'initial', 0, rate ~/ 10);
      await _until(() => drafts().isNotEmpty);
      expect(
        liveCaptionSpeaker(drafts().single.turn),
        'App playback · Speaker 1',
      );
      run.endCapture(id, false);
      await run.wait();
    });

    test(
      'a disconnect clears interim text and recovery clears the warning',
      () async {
        fixture.disconnectAfterInterim = true;
        await live(SpeechProvider.deepgram);
        var sawDraft = false;
        run.addListener(() => sawDraft |= drafts().isNotEmpty);
        send('playbackStream', 'initial', 0, rate ~/ 10);
        await _until(() => run.status?.contains('Live gap') == true);
        expect(sawDraft, isTrue);
        expect(drafts(), isEmpty);
        await Future<void>.delayed(const Duration(milliseconds: 2100));
        send('playbackStream', 'initial', rate * 3, rate * 11 ~/ 10);
        await _until(() => finals().isNotEmpty);
        expect(
          run.status,
          'Live transcription · provider results may be revised.',
        );
        expect(
          liveCaptionSpeaker(finals().last.turn),
          endsWith('Connection 2'),
        );
        run.endCapture(id, false);
        await run.wait();
        // The archive still marks the recording incomplete.
        expect(run.status, contains('incomplete'));
      },
    );

    test('a failed close of a paused epoch keeps the current status', () async {
      fixture.failClose = true;
      await live(SpeechProvider.deepgram);
      send('microphone', 'initial', 0, rate ~/ 10);
      await _until(() => run.liveText.length == 1);
      send('microphone', 'resume-000000000001', rate, rate ~/ 10);
      await _until(() => run.liveText.length == 2);
      const healthy = 'Live transcription · provider results may be revised.';
      expect(run.status, healthy);
      run.pauseEpoch('initial');
      // The failed close clears the old epoch's text.
      await _until(() => run.liveText.length == 1);
      expect(run.status, healthy);
      run.endCapture(id, false);
      await run.wait();
      expect(run.status, contains('incomplete'));
    });

    test('a final that arrives after stop is not shown', () async {
      fixture.finalOnClose = true;
      await live(SpeechProvider.deepgram);
      send('playbackStream', 'initial', 0, rate ~/ 10);
      send('playbackStream', 'initial', rate ~/ 10, rate);
      await _until(() => drafts().isNotEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(finals(), isEmpty);
      run.endCapture(id, false);
      expect(run.liveCaptions.lines, isEmpty);
      await run.wait();
      // The provider did send the final: Heads Up and the archive got it.
      expect(liveTurns, isNotEmpty);
      expect(run.status, contains('2 live transcript passages'));
      expect(run.liveCaptions.lines, isEmpty);
    });
  });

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
      captureClock.elapsed,
    );
    await _until(() => run.status?.contains('Live gap') == true);
    await Future<void>.delayed(const Duration(milliseconds: 2100));
    run.addPcm(
      'playbackStream',
      'initial',
      format,
      rate * 3,
      Uint8List(rate * 4),
      captureClock.elapsed,
    );
    await _until(() => run.liveText.join().contains('Final'));
    expect(run.liveText.join(), contains('Connection 2'));
    expect(
      liveCaptionSpeaker(run.liveCaptions.lines.last.turn),
      endsWith('Connection 2'),
    );
    run.endCapture(id, false);
    await run.wait();
    expect(run.status, contains('incomplete'));
    expect(await memory.findSources('Cedar budget'), isEmpty);
    expect(fixture.batches, 0);
    await run.batch(id, p);
    final totals = usage
        .report(
          from: DateTime.now().subtract(const Duration(hours: 1)),
          through: DateTime.now(),
          provider: LiveProvider.deepgram,
        )
        .total;
    expect(totals.requests, 3); // Two streaming sessions and one upload.
    expect(totals.failures, 1);
    expect(
      totals.audioSeconds,
      closeTo(28 + fixture.audioBytes / (rate * 2) - .1, 0.001),
    );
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
