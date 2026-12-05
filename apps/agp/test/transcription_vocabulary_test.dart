import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:agp/desktop_openrouter.dart';
import 'package:agp/desktop_provider_profiles.dart';
import 'package:agp/desktop_speech_provider.dart';
import 'package:agp/desktop_transcription_vocabulary.dart';
import 'package:agp_agent/agp_agent.dart' show LiveProvider;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _terms = <VocabularyTerm>[
  (term: 'Aseel', soundsLike: 'a seal'),
  (term: 'Larkspur', soundsLike: 'lark spur'),
  (term: 'EECE 503P', soundsLike: null),
  (term: 'أسيل', soundsLike: null),
  (term: 'Q&A=1', soundsLike: null),
];

SpeechProfile _profile(SpeechProvider provider, String model) => (
  provider: provider,
  model: model,
  language: SpeechOption.bilingual,
  python: '',
  whisper: '',
  diarizer: '',
);

SpeechWord _w(double start, String text, {String speaker = '1'}) => (
  start: start,
  end: start + .3,
  text: text,
  speaker: speaker,
  overlap: false,
  language: null,
);

Future<File> _wav(Directory dir) =>
    File('${dir.path}/clip.wav').writeAsBytes(Uint8List(44 + 16000 * 2));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The engine fixtures below use real loopback HTTP/WebSocket servers.
  HttpOverrides.global = null;
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('agp-vocabulary-'));
  tearDown(() => root.deleteSync(recursive: true));

  group('Vocabulary list', () {
    test('saves, reloads, edits and removes terms', () async {
      final list = TranscriptionVocabulary(root);
      await list.load();
      await list.add('  Larkspur ', soundsLike: 'lark  spur');
      await list.add('EECE   503P');
      await list.add('أسيل', soundsLike: '');
      expect(list.terms, [
        (term: 'Larkspur', soundsLike: 'lark spur'),
        (term: 'EECE 503P', soundsLike: null),
        (term: 'أسيل', soundsLike: null),
      ]);

      final reloaded = TranscriptionVocabulary(root);
      await reloaded.load();
      expect(reloaded.terms, list.terms);

      await reloaded.replace('eece 503p', 'EECE 503P', soundsLike: 'e e c e');
      await reloaded.remove('Larkspur');
      final again = TranscriptionVocabulary(root);
      await again.load();
      expect(again.terms, [
        (term: 'EECE 503P', soundsLike: 'e e c e'),
        (term: 'أسيل', soundsLike: null),
      ]);
      for (final item in [list, reloaded, again]) {
        item.dispose();
      }
    });

    test('quick changes in a row never lose a term', () async {
      final list = TranscriptionVocabulary(root);
      await list.add('Larkspur');
      // Started together, without waiting: each change must build on the
      // one before it, not on the list as it was when it was called.
      final added = list.addAll(['EECE 503P', 'Nour', 'Larkspur']);
      final changes = [
        list.add('Aseel', soundsLike: 'a seal'),
        added,
        list.replace('Larkspur', 'Larkspur', soundsLike: 'lark spur'),
        list.remove('Nour'),
        list.add('أسيل'),
        list.remove('Nour'),
      ];
      await Future.wait(changes);
      expect(await added, 2);
      final expected = [
        (term: 'Larkspur', soundsLike: 'lark spur'),
        (term: 'EECE 503P', soundsLike: null),
        (term: 'Aseel', soundsLike: 'a seal'),
        (term: 'أسيل', soundsLike: null),
      ];
      expect(list.terms, expected);
      // A failed change does not block the ones queued after it.
      final failed = list.add('aseel');
      final after = list.add('Haddad');
      await expectLater(failed, throwsA(isA<VocabularyFailure>()));
      await after;
      final saved = TranscriptionVocabulary(root);
      await saved.load();
      expect(saved.terms, [...expected, (term: 'Haddad', soundsLike: null)]);
      list.dispose();
      saved.dispose();
    });

    test('rejects duplicates, long terms and unsafe characters', () async {
      final list = TranscriptionVocabulary(root);
      await list.add('Larkspur');
      for (final bad in [
        'larkspur',
        '',
        'x' * 51,
        'one two three four five six',
        'a <tag>',
        'back\\slash',
        'line\u0000break',
      ]) {
        await expectLater(list.add(bad), throwsA(isA<VocabularyFailure>()));
      }
      // Valid suggestions are added; duplicates and bad ones are skipped.
      expect(await list.addAll(['Aseel', 'LARKSPUR', '{x}', 'Aseel']), 1);
      expect(list.terms.map((item) => item.term), ['Larkspur', 'Aseel']);
      list.dispose();
    });

    test(
      'an unreadable file locks the list instead of overwriting it',
      () async {
        final file = File('${root.path}/${TranscriptionVocabulary.fileName}')
          ..writeAsStringSync('{"version":1,"terms":[{"term":5}]}');
        final list = TranscriptionVocabulary(root);
        await list.load();
        expect(list.loadError, isNotNull);
        await expectLater(list.add('Aseel'), throwsA(isA<VocabularyFailure>()));
        expect(file.readAsStringSync(), '{"version":1,"terms":[{"term":5}]}');
        list.dispose();
      },
    );
  });

  group('Limits', () {
    test('Deepgram key terms stop inside the token budget', () {
      final many = [
        for (var i = 0; i < maxVocabularyTerms; i++)
          (term: 'Projectname$i Alpha', soundsLike: null),
      ];
      final picked = deepgramKeyterms(many);
      expect(picked.length, lessThan(many.length));
      expect(picked.first, 'Projectname0 Alpha');
      final used = picked.fold<int>(0, (n, t) => n + estimateSpeechTokens(t));
      expect(used, lessThanOrEqualTo(deepgramKeytermTokenBudget));
      // Arabic counts a token per letter, so it fills the budget sooner.
      expect(estimateSpeechTokens('أسيل'), 4);
      expect(estimateSpeechTokens('Larkspur'), 2);
    });

    test('prompt engines get a short, bounded hint', () {
      expect(vocabularyPrompt(const []), isNull);
      expect(
        vocabularyPrompt(_terms),
        'Vocabulary: Aseel, Larkspur, EECE 503P, أسيل, Q&A=1.',
      );
      final many = [
        for (var i = 0; i < maxVocabularyTerms; i++)
          (term: 'Name$i', soundsLike: null),
      ];
      final prompt = vocabularyPrompt(many)!;
      expect(
        estimateSpeechTokens(prompt),
        lessThanOrEqualTo(promptVocabularyTokenBudget),
      );
    });
  });

  group('Fixing words', () {
    test('before and after on a mixed Arabic and English fixture', () {
      final before = [
        _w(0, 'Thanks'),
        _w(.4, 'a'),
        _w(.7, 'seal,'),
        _w(1.1, 'the'),
        _w(1.4, 'lark'),
        _w(1.7, 'spur'),
        _w(2.0, 'demo'),
        _w(2.4, 'for'),
        _w(2.7, 'eece'),
        _w(3.0, '503p.'),
        _w(3.4, 'شكراً', speaker: '2'),
        _w(3.8, 'lark', speaker: '2'),
        _w(4.1, 'spur', speaker: '1'),
      ];
      final after = applyVocabulary(before, _terms);
      expect(
        after.map((word) => word.text).join(' '),
        'Thanks Aseel, the Larkspur demo for EECE 503P. شكراً lark spur',
      );
      final aseel = after[1];
      expect((aseel.start, aseel.end), (.4, 1.0));
      // Words from two speakers are never merged.
      expect(after.last.text, 'spur');
      expect(applyVocabulary(before, const []), same(before));
    });

    test('aliases never span a pause, sentence end, speaker or gap', () {
      String fixed(List<SpeechWord> words, {List<double> breaks = const []}) =>
          applyVocabulary(
            words,
            _terms,
            breaks: breaks,
          ).map((word) => word.text).join(' ');
      // Control: one stretch of speech is merged.
      expect(fixed([_w(0, 'lark'), _w(.4, 'spur')]), 'Larkspur');
      // A pause longer than half a second.
      expect(fixed([_w(0, 'lark'), _w(1.0, 'spur')]), 'lark spur');
      // The first word ends a sentence, in English or Arabic.
      expect(fixed([_w(0, 'lark.'), _w(.4, 'Spur')]), 'lark. Spur');
      expect(fixed([_w(0, 'lark?'), _w(.4, 'spur')]), 'lark? spur');
      expect(fixed([_w(0, 'lark؟'), _w(.4, 'spur')]), 'lark؟ spur');
      // A speaker turn.
      expect(fixed([_w(0, 'lark'), _w(.4, 'spur', speaker: '2')]), 'lark spur');
      // A capture gap between the words.
      expect(
        fixed([_w(0, 'lark'), _w(.4, 'spur')], breaks: [.35]),
        'lark spur',
      );
      // A comma is not a sentence end.
      expect(fixed([_w(0, 'lark,'), _w(.4, 'spur')]), 'Larkspur');
    });

    test('plain names keep the case the engine chose', () {
      final words = [_w(0, 'will'), _w(.3, 'iphone')];
      final after = applyVocabulary(words, const [
        (term: 'Will', soundsLike: null),
        (term: 'iPhone', soundsLike: null),
      ]);
      expect(after.map((word) => word.text), ['will', 'iPhone']);
    });
  });

  test('Add from Memory suggests names, acronyms and codes', () {
    final suggestions = suggestVocabulary(
      [
        'Weekly sync with Larkspur',
        'EECE 503P project review',
        'Aseel Haddad prefers short notes about Larkspur.',
        'Call the team on Monday',
        'اجتماع مع أسيل',
      ],
      existing: ['aseel haddad'],
    );
    expect(suggestions.first, 'Larkspur');
    expect(suggestions, containsAll(['Larkspur', 'EECE 503P']));
    expect(suggestions, isNot(contains('Aseel Haddad')));
    expect(suggestions, isNot(contains('Monday')));
    expect(suggestions, isNot(contains('Weekly')));
  });

  group('Engines receive the terms', () {
    late HttpServer server;
    late List<HttpRequest> seen;
    late List<String> bodies;

    setUp(() async {
      seen = [];
      bodies = [];
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    });
    tearDown(() => server.close(force: true));

    void rejectAll() => server.listen((request) async {
      seen.add(request);
      bodies.add(await utf8.decoder.bind(request).join());
      request.response.statusCode = 401;
      await request.response.close();
    });

    test('Deepgram batch sends one keyterm per term, URL-encoded', () async {
      rejectAll();
      final cloud = SpeechCloud(
        deepgramBatch: Uri.http('127.0.0.1:${server.port}', '/listen'),
      );
      await expectLater(
        cloud.batch(
          _profile(SpeechProvider.deepgram, 'nova-3'),
          'fixture-key',
          await _wav(root),
          vocabulary: _terms,
        ),
        throwsA(isA<SpeechFailure>()),
      );
      final uri = seen.single.uri;
      expect(uri.queryParametersAll['keyterm'], [
        'Aseel',
        'Larkspur',
        'EECE 503P',
        'أسيل',
        'Q&A=1',
      ]);
      // `&` and `=` inside a term cannot split the query.
      expect(uri.query, contains('keyterm=Q%26A%3D1'));
      expect(uri.queryParameters['model'], 'nova-3');
    });

    test('Deepgram leaves keyterm out when the list is empty', () async {
      rejectAll();
      final cloud = SpeechCloud(
        deepgramBatch: Uri.http('127.0.0.1:${server.port}', '/listen'),
      );
      await expectLater(
        cloud.batch(
          _profile(SpeechProvider.deepgram, 'nova-3'),
          'fixture-key',
          await _wav(root),
        ),
        throwsA(isA<SpeechFailure>()),
      );
      expect(seen.single.uri.queryParameters, isNot(contains('keyterm')));
    });

    test('Deepgram live sends keyterm on the socket URL', () async {
      rejectAll();
      final cloud = SpeechCloud(
        deepgramLive: Uri.parse('ws://127.0.0.1:${server.port}/listen'),
      );
      await expectLater(
        cloud.connect(
          _profile(SpeechProvider.deepgram, 'nova-3'),
          'fixture-key',
          16000,
          (_, _, _) {},
          vocabulary: _terms,
        ),
        throwsA(anything),
      );
      expect(seen.single.uri.queryParametersAll['keyterm'], hasLength(5));
    });

    test(
      'Speechmatics batch sends additional_vocab with sounds_like',
      () async {
        rejectAll();
        final cloud = SpeechCloud(
          speechmaticsBatch: Uri.http('127.0.0.1:${server.port}', '/jobs'),
        );
        await expectLater(
          cloud.batch(
            _profile(SpeechProvider.speechmatics, 'enhanced'),
            'fixture-key',
            await _wav(root),
            vocabulary: _terms,
          ),
          throwsA(isA<SpeechFailure>()),
        );
        final body = bodies.single;
        final from = body.indexOf('{"type":"transcription"');
        final config = body.substring(from, body.indexOf('\r\n', from));
        final vocab = (jsonDecode(
          config,
        ) as Map)['transcription_config']['additional_vocab'];
        expect(vocab, [
          {
            'content': 'Aseel',
            'sounds_like': ['a seal'],
          },
          {
            'content': 'Larkspur',
            'sounds_like': ['lark spur'],
          },
          {'content': 'EECE 503P'},
          {'content': 'أسيل'},
          {'content': 'Q&A=1'},
        ]);
      },
    );

    test(
      'Speechmatics live sends additional_vocab in StartRecognition',
      () async {
        final start = Completer<Map<String, Object?>>();
        server.listen((request) async {
          final socket = await WebSocketTransformer.upgrade(request);
          socket.listen((message) {
            if (!start.isCompleted && message is String) {
              start.complete(jsonDecode(message) as Map<String, Object?>);
              socket.close(WebSocketStatus.goingAway);
            }
          });
        });
        final cloud = SpeechCloud(
          speechmaticsLive: Uri.parse('ws://127.0.0.1:${server.port}/'),
        );
        unawaited(
          cloud
              .connect(
                _profile(SpeechProvider.speechmatics, 'enhanced'),
                'fixture-key',
                16000,
                (_, _, _) {},
                vocabulary: _terms,
              )
              .then<void>((socket) => socket.done)
              .catchError((Object _) {}),
        );
        final message = await start.future.timeout(const Duration(seconds: 8));
        expect(message['message'], 'StartRecognition');
        final config = message['transcription_config'] as Map;
        expect((config['additional_vocab'] as List).first, {
          'content': 'Aseel',
          'sounds_like': ['a seal'],
        });
      },
    );

    test('OpenRouter sends a bounded prompt and fixes the words', () async {
      Map<String, Object?>? body;
      final client = MockClient((request) async {
        body = jsonDecode(request.body) as Map<String, Object?>;
        return http.Response(
          jsonEncode({
            'text': 'thanks a seal',
            'words': [
              {'start': 0, 'end': .3, 'word': 'thanks', 'speaker_label': 'A'},
              {'start': .4, 'end': .6, 'word': 'a', 'speaker_label': 'A'},
              {'start': .7, 'end': 1.0, 'word': 'seal', 'speaker_label': 'A'},
            ],
          }),
          200,
        );
      });
      final words = await transcribeOpenRouter(
        SessionProvider(
          LiveProvider.openrouter,
          'openai/whisper-large-v3',
          'local-only-vocabulary-fixture',
          upstream: 'openai',
        ),
        await _wav(root),
        client: client,
        vocabulary: _terms,
      );
      expect(
        body!['prompt'],
        'Vocabulary: Aseel, Larkspur, EECE 503P, أسيل, Q&A=1.',
      );
      expect(body, isNot(contains('keyterms')));
      expect(words.map((word) => word.text), ['thanks', 'Aseel']);
    });
  });
}
