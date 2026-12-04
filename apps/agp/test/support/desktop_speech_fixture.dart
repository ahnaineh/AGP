import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_speech_provider.dart';

/// Wire-level fixtures use real HTTP uploads and WebSocket audio frames.
class SpeechFixture {
  SpeechFixture._(this.server, this.scriptedFinals);
  final HttpServer server;
  final List<({String text, int speaker})> Function()? scriptedFinals;
  final sockets = <WebSocket>{};
  final requests = <Map<String, Object?>>[];
  final failures = <Object>[];
  bool disconnectFirst = false;

  /// Drops the first stream right after its interim result.
  bool disconnectAfterInterim = false;

  /// Holds the final result until the client closes the stream.
  bool finalOnClose = false;

  /// Start of the Deepgram interim word, in seconds.
  double interimStart = 0;

  /// Seconds of audio the Deepgram final reports covering from 0, if set.
  double? finalCovers;
  double? metadataSeconds;

  /// Drops the stream instead of closing it normally after CloseStream.
  bool failClose = false;
  bool omitDiarization = false;
  List<SpeechWord>? deepgramFinal;

  /// Speechmatics batch words carry these per-word languages (by word
  /// order) when set.
  List<String>? speechmaticsLanguages;

  /// The spoken-language option Deepgram requests must carry.
  SpeechOption deepgramLanguage = SpeechOption.bilingual;
  int streams = 0;
  int audioBytes = 0;
  int batches = 0;
  bool batchByWav = false;

  static Future<SpeechFixture> open({
    List<({String text, int speaker})> Function()? scriptedFinals,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final fixture = SpeechFixture._(server, scriptedFinals);
    server.listen((request) async {
      try {
        await fixture._handle(request);
      } catch (error) {
        fixture.failures.add(error);
        try {
          request.response.statusCode = 500;
          await request.response.close();
        } catch (_) {}
      }
    });
    return fixture;
  }

  Uri _endpoint(String scheme, String path) =>
      Uri(scheme: scheme, host: '127.0.0.1', port: server.port, path: path);
  SpeechCloud get cloud => SpeechCloud(
    speechmaticsBatch: _endpoint('http', '/v2/jobs'),
    speechmaticsLive: _endpoint('ws', '/v2'),
    deepgramBatch: _endpoint('http', '/v1/listen'),
    deepgramLive: _endpoint('ws', '/v1/listen'),
  );

  void _check(bool condition, String message) {
    if (!condition) throw StateError(message);
  }

  Future<void> _handle(HttpRequest request) async {
    final path = request.uri.path;
    final sm = path.startsWith('/v2');
    final header = request.headers.value(HttpHeaders.authorizationHeader);
    requests.add({
      'method': request.method,
      'path': path,
      'query': request.uri.queryParametersAll,
      'authenticated':
          header == (sm ? 'Bearer fixture-sm' : 'Token fixture-dg'),
    });
    if (header != (sm ? 'Bearer fixture-sm' : 'Token fixture-dg')) {
      request.response.statusCode = 401;
      await request.response.close();
      return;
    }

    if (WebSocketTransformer.isUpgradeRequest(request)) {
      await _stream(request, sm);
      return;
    }

    Object response = {'ok': true};
    if (request.method == 'POST') {
      batches++;
      final bytes = await request.expand((chunk) => chunk).toList();
      final body = latin1.decode(bytes);
      _check(body.contains('RIFF') && body.contains('WAVE'), 'expected WAV');
      if (sm) {
        _check(
          body.contains('name="data_file"') &&
              body.contains('"language":"ar_en"') &&
              body.contains('"model":"enhanced"') &&
              body.contains('"diarization":"speaker"'),
          'invalid Speechmatics multipart payload',
        );
        response = {'id': 'fixture-job'};
      } else {
        _checkDg(request.uri, 'v2');
        response = {
          'results': {
            'channels': [
              {
                'alternatives': batchByWav
                    ? _dgWords(omitDiarization, secondAt: 1, only: batches - 1)
                    : _deepgramWords(secondAt: 26),
              },
            ],
          },
        };
      }
    } else if (path == '/v2/jobs/fixture-job') {
      response = {
        'job': {'status': 'done'},
      };
    } else if (path.endsWith('/transcript')) {
      _check(
        request.uri.queryParameters['format'] == 'json-v2',
        'wrong transcript format',
      );
      response = {
        'results': _smWords(
          omitDiarization,
          secondAt: batchByWav ? 1 : 26,
          only: batchByWav ? batches - 1 : null,
          languages: speechmaticsLanguages,
        ),
      };
    }
    request.response.headers.contentType = ContentType.json;
    request.response.write(jsonEncode(response));
    await request.response.close();
  }

  void _checkDg(Uri uri, String version) {
    final query = uri.queryParameters;
    _check(
      query['language'] ==
              (deepgramLanguage == SpeechOption.bilingual
                  ? 'multi'
                  : deepgramLanguage.code) &&
          query['model'] == 'nova-3' &&
          query['mip_opt_out'] == 'true' &&
          query['diarize_model'] == version &&
          !query.containsKey('diarize') &&
          (uri.queryParametersAll['language_hint']?.join(',') ?? '') ==
              (deepgramLanguage == SpeechOption.bilingual ? 'ar,en' : ''),
      'invalid Deepgram model, privacy or diarization query',
    );
  }

  List<Map<String, Object>> _deepgramWords({double secondAt = 0.5}) {
    final words = deepgramFinal;
    if (words == null) return _dgWords(omitDiarization, secondAt: secondAt);
    return [
      {
        'transcript': words.map((word) => word.text).join(' '),
        'words': [
          for (final word in words)
            {
              'punctuated_word': word.text,
              'start': word.start,
              'end': word.end,
              if (word.speaker case final label?) 'speaker': int.parse(label),
              'language': ?word.language,
            },
        ],
      },
    ];
  }

  Future<void> _stream(HttpRequest request, bool sm) async {
    if (!sm) {
      _checkDg(request.uri, 'v1');
      final q = request.uri.queryParameters;
      _check(
        q['encoding'] == 'linear16' &&
            q['channels'] == '1' &&
            q['sample_rate'] == '48000' &&
            q['interim_results'] == 'true',
        'invalid streaming audio query',
      );
    }
    final socket = await WebSocketTransformer.upgrade(request);
    sockets.add(socket);
    final stream = ++streams;
    var samples = 0, messages = 0, emitted = 0;
    var started = !sm, partial = false, finalized = false;
    void send(Map<String, Object?> packet) => socket.add(jsonEncode(packet));
    void words(bool isFinal) => send(
      sm
          ? {
              'message': isFinal ? 'AddTranscript' : 'AddPartialTranscript',
              'results': isFinal
                  ? _smWords(omitDiarization)
                  : [
                      for (final row in _smWords(false).take(1))
                        {
                          ...row,
                          'alternatives': [
                            {'content': 'interim-preview', 'speaker': 'S1'},
                          ],
                        },
                    ],
            }
          : {
              'type': 'Results',
              'is_final': isFinal,
              if (isFinal && finalCovers != null) ...{
                'start': 0.0,
                'duration': finalCovers,
              },
              'channel': {
                'alternatives': isFinal
                    ? _deepgramWords()
                    : [
                        {
                          'transcript': 'interim-preview',
                          'words': [
                            {
                              'word': 'interim-preview',
                              'start': interimStart,
                              'end': interimStart + 0.1,
                            },
                          ],
                        },
                      ],
              },
            },
    );
    try {
      await for (final data in socket) {
        if (data is List<int>) {
          _check(
            started && data.length.isEven,
            'audio sent before ready or unaligned',
          );
          audioBytes += data.length;
          samples += data.length ~/ 2;
          messages++;
          if (sm) send({'message': 'AudioAdded', 'seq_no': messages});
          if (disconnectFirst && stream == 1) {
            await socket.close(WebSocketStatus.goingAway);
            return;
          }
          if (!partial && samples >= 4800) {
            words(false);
            partial = true;
            if (disconnectAfterInterim && stream == 1) {
              await socket.close(WebSocketStatus.goingAway);
              return;
            }
          }
          if (!sm && scriptedFinals != null && messages % 12 == 0) {
            final script = scriptedFinals!();
            if (emitted >= script.length) continue;
            // Unattributed words can occur inside an otherwise diarized result.
            // Keep that case distinct from a provider that omits all labels.
            final count = script[emitted].speaker < 0 ? 2 : 1;
            final after = emitted + count;
            if (after > script.length || samples < 48000 * after) continue;
            final entries = script.sublist(emitted, after);
            send({
              'type': 'Results',
              'is_final': true,
              'channel': {
                'alternatives': [
                  {
                    'transcript': entries.map((entry) => entry.text).join(' '),
                    'words': [
                      for (final (turn, entry) in entries.indexed)
                        for (final (i, token) in entry.text.split(' ').indexed)
                          {
                            'word': token,
                            'punctuated_word': token,
                            'start': emitted + turn + i * 0.05,
                            'end': emitted + turn + (i + 1) * 0.05,
                            if (entry.speaker >= 0) 'speaker': entry.speaker,
                          },
                    ],
                  },
                ],
              },
            });
            emitted = after;
          } else if (scriptedFinals == null &&
              !finalOnClose &&
              !finalized &&
              samples >= 48000) {
            words(true);
            finalized = true;
          }
          continue;
        }
        final json = jsonDecode(data as String) as Map;
        if (sm && json['message'] == 'StartRecognition') {
          final config = json['transcription_config'];
          _check(
            config['language'] == 'ar_en' &&
                config['model'] == 'enhanced' &&
                config['diarization'] == 'speaker' &&
                config['enable_partials'] == true &&
                json['audio_format']['encoding'] == 'pcm_s16le',
            'invalid StartRecognition',
          );
          started = true;
          send({'message': 'RecognitionStarted'});
        } else if (sm && json['message'] == 'EndOfStream') {
          _check(json['last_seq_no'] == messages, 'wrong final sequence');
          if (scriptedFinals == null && !finalized && samples >= 48000) {
            words(true);
          }
          send({'message': 'EndOfTranscript'});
          await socket.close(WebSocketStatus.normalClosure);
          return;
        } else if (!sm && json['type'] == 'CloseStream') {
          if (failClose) {
            await socket.close(WebSocketStatus.goingAway);
            return;
          }
          if (scriptedFinals == null && !finalized && samples >= 48000) {
            words(true);
          }
          send({
            'type': 'Metadata',
            'duration': metadataSeconds ?? samples / 48000,
          });
          await socket.close(WebSocketStatus.normalClosure);
          return;
        } else {
          throw StateError('unexpected live control');
        }
      }
    } finally {
      sockets.remove(socket);
    }
  }

  Future<void> close() async {
    for (final socket in sockets.toList()) {
      socket.close().ignore();
    }
    await server.close(force: true);
  }
}

List<Map<String, Object>> _smWords(
  bool omit, {
  double secondAt = 0.5,
  List<String>? languages,
  int? only,
}) => [
  for (final (i, start, text, speaker) in [
    (0, 0.1, 'Orchard plan', 'S1'),
    (1, secondAt, 'Cedar budget', 'S2'),
    if (secondAt > 1) (2, secondAt + 0.35, 'Orchard returns', 'S1'),
  ])
    if (only == null || only == i)
      {
        'type': 'word',
        'start_time': start,
        'end_time': start + 0.15,
        'alternatives': [
          {
            'content': text,
            if (!omit) 'speaker': speaker,
            'confidence': 0.99,
            if (languages != null) 'language': languages[i],
          },
        ],
        'index': i,
      },
];

List<Map<String, Object>> _dgWords(
  bool omit, {
  double secondAt = 0.5,
  int? only,
}) => [
  {
    'transcript': 'Orchard plan Cedar budget',
    'words': [
      for (final (i, (start, text, speaker)) in [
        (0.1, 'Orchard plan', 0),
        (secondAt, 'Cedar budget', 1),
        if (secondAt > 1) (secondAt + 0.35, 'Orchard returns', 0),
      ].indexed)
        if (only == null || only == i)
          {
            'word': text,
            'start': start,
            'end': start + 0.15,
            if (!omit) 'speaker': speaker,
          },
    ],
  },
];
