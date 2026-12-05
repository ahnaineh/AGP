import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:agp_agent/agp_agent.dart';
import 'package:crypto/crypto.dart' show sha1;
import 'package:http/http.dart' as http;

import 'desktop_transcription_vocabulary.dart';
import 'desktop_usage.dart';

enum SpeechProvider {
  local('On this computer'),
  speechmatics('Speechmatics'),
  deepgram('Deepgram'),
  openrouter('OpenRouter');

  const SpeechProvider(this.label);
  final String label;

  bool get cloud => this != local;
  Map<String, String> get models => switch (this) {
    local => const {'whisper-community-1': 'Faster Whisper + Community-1'},
    speechmatics => const {'enhanced': 'Enhanced', 'standard': 'Standard'},
    deepgram => const {'nova-3': 'Nova-3'},
    openrouter => const {},
  };
}

enum SpeechOption {
  english('en', 'English'),
  arabic('ar', 'Arabic'),
  bilingual('ar_en', 'Arabic + English'),
  multilingual('multi', 'Multilingual'),
  detect('auto', 'Detect language');

  const SpeechOption(this.code, this.label);
  final String code, label;

  /// The languages a recording with this option was configured for; empty
  /// when the provider detects them.
  List<String> get languages => switch (this) {
    english => const ['en'],
    arabic => const ['ar'],
    bilingual => const ['ar', 'en'],
    multilingual || detect => const [],
  };
}

enum SpeechDispatch {
  manual('After recording · start manually'),
  automatic('After recording · automatically'),
  live('Live · automatically');

  const SpeechDispatch(this.label);
  final String label;
}

typedef SpeechProfile = ({
  SpeechProvider provider,
  String model,
  SpeechOption language,
  String python,
  String whisper,
  String diarizer,
});

List<SpeechOption> speechOptions(SpeechProvider provider, String model) =>
    switch (provider) {
      SpeechProvider.openrouter => [SpeechOption.detect],
      SpeechProvider.local => [
        SpeechOption.detect,
        SpeechOption.english,
        SpeechOption.arabic,
      ],
      SpeechProvider.speechmatics => [
        SpeechOption.english,
        SpeechOption.arabic,
        if (model == 'enhanced') SpeechOption.bilingual,
      ],
      SpeechProvider.deepgram => [
        SpeechOption.english,
        SpeechOption.arabic,
        SpeechOption.bilingual,
        SpeechOption.multilingual,
      ],
    };

/// The language used until the user picks one for a provider and model.
///
/// Prefers Arabic + English where the model offers it. Meetings in Lebanon
/// often mix both languages, and with English only a provider can drop the
/// Arabic speech without any error.
SpeechOption defaultSpeechOption(List<SpeechOption> options) {
  if (options.contains(SpeechOption.bilingual)) return SpeechOption.bilingual;
  return options.first;
}

class SpeechFailure implements Exception {
  const SpeechFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Offsets are relative to one provider input. Labels have no meaning outside it.
typedef SpeechWord = ({
  double start,
  double end,
  String text,
  String? speaker,
  bool overlap,

  /// The language the provider reported for this word's result, if any.
  String? language,
});

/// [until] is the end of the audio the result covers, in seconds, when the
/// provider reports it. A result can cover more audio than its last word.
typedef SpeechUpdate = void Function(
  List<SpeechWord> words,
  bool finalResult,
  double? until,
);

class SpeechCloud {
  SpeechCloud({
    Uri? speechmaticsBatch,
    Uri? speechmaticsLive,
    Uri? deepgramBatch,
    Uri? deepgramLive,
  }) : _smBatch =
           speechmaticsBatch ??
           Uri.https('eu1.asr.api.speechmatics.com', '/v2/jobs'),
       _smLive =
           speechmaticsLive ??
           Uri(scheme: 'wss', host: 'eu.rt.speechmatics.com', path: '/v2'),
       _dgBatch = deepgramBatch ?? Uri.https('api.deepgram.com', '/v1/listen'),
       _dgLive =
           deepgramLive ??
           Uri(scheme: 'wss', host: 'api.deepgram.com', path: '/v1/listen');

  final Uri _smBatch, _smLive, _dgBatch, _dgLive;

  String _auth(SpeechProvider provider, String key) =>
      provider == SpeechProvider.speechmatics ? 'Bearer $key' : 'Token $key';

  Future<void> validate(SpeechProfile profile, String key) async {
    if (profile.provider != SpeechProvider.speechmatics &&
        profile.provider != SpeechProvider.deepgram) {
      throw const SpeechFailure(
        'Choose a direct speech provider for this operation.',
      );
    }
    final sm = profile.provider == SpeechProvider.speechmatics;
    final uri = sm
        ? _smBatch.replace(queryParameters: {'limit': '1'})
        : _dgBatch.replace(path: '/v1/auth/token');
    await _http(http.Request('GET', uri), profile, key);
  }

  Map<String, Object> _smConfig(
    SpeechProfile profile,
    List<VocabularyTerm> vocabulary,
  ) => {
    'language': profile.language.code,
    'model': profile.model,
    'diarization': 'speaker',
    if (vocabulary.isNotEmpty)
      'additional_vocab': speechmaticsVocabulary(vocabulary),
  };

  Map<String, Object> _dgQuery(
    SpeechProfile profile,
    List<VocabularyTerm> vocabulary, {
    int? sampleRate,
  }) => {
    'model': profile.model,
    'language': switch (profile.language) {
      SpeechOption.bilingual || SpeechOption.multilingual => 'multi',
      _ => profile.language.code,
    },
    if (profile.language == SpeechOption.bilingual)
      'language_hint': ['ar', 'en'],
    // Nova-3 takes key terms, repeated once per term. Older models used
    // `keywords`, which Nova-3 rejects.
    if (profile.model.startsWith('nova-3') && vocabulary.isNotEmpty)
      'keyterm': deepgramKeyterms(vocabulary),
    'diarize_model': sampleRate == null ? 'v2' : 'v1',
    'punctuate': 'true',
    'mip_opt_out': 'true',
    if (sampleRate != null) ...{
      'encoding': 'linear16',
      'channels': '1',
      'sample_rate': '$sampleRate',
      'interim_results': 'true',
    },
  };

  Future<List<SpeechWord>> batch(
    SpeechProfile profile,
    String key,
    File wav, {
    BeginProviderUsage? beginUsage,
    int? sampleRate,
    void Function()? beforeDispatch,
    List<VocabularyTerm> vocabulary = const [],
  }) async {
    if (profile.provider != SpeechProvider.speechmatics &&
        profile.provider != SpeechProvider.deepgram) {
      throw const SpeechFailure(
        'Choose a direct speech provider for this operation.',
      );
    }
    final size = await wav.length();
    if (size > 1024 * 1024 * 1024) {
      throw const SpeechFailure(
        'The saved track exceeds the 1 GiB processing limit.',
      );
    }
    var bytesSent = 0;
    final audio = wav.openRead().map((chunk) {
      bytesSent += chunk.length;
      return chunk;
    });
    final provider = _liveProvider(profile.provider);
    final model = profile.model.contains(key) ? 'Unavailable' : profile.model;
    CompleteProviderUsage? complete;
    var usage = const ProviderUsage();
    var succeeded = false;
    var uploadRejected = false;
    void observeUpload(int status, Map<String, dynamic>? data) {
      uploadRejected =
          status >= 400 && status < 500 && status != 408 && status != 499;
      if (data != null) usage = ProviderUsage.fromResponse(provider, data);
    }

    void begin() {
      beforeDispatch?.call();
      complete = beginUsage?.call(
        provider,
        model,
        UsageFeature.transcription,
        audioUsdPerMinute: _rate(profile, live: false),
      );
    }

    try {
      if (profile.provider == SpeechProvider.deepgram) {
        final request = _WavUpload(
          _dgBatch.replace(queryParameters: _dgQuery(profile, vocabulary)),
          audio,
          size,
        );
        begin();
        final data = await _http(
          request,
          profile,
          key,
          timeout: const Duration(minutes: 15),
          observe: observeUpload,
        );
        final alternatives =
            (data['results']['channels'] as List).single['alternatives'];
        final words = _deepgramWords(alternatives, requireDiarization: true);
        succeeded = true;
        return applyVocabulary(words, vocabulary);
      }
      final request = http.MultipartRequest('POST', _smBatch)
        ..fields['config'] = jsonEncode({
          'type': 'transcription',
          'transcription_config': _smConfig(profile, vocabulary),
        })
        ..files.add(
          http.MultipartFile('data_file', audio, size, filename: 'audio.wav'),
        );
      begin();
      final created = await _http(
        request,
        profile,
        key,
        timeout: const Duration(minutes: 15),
        observe: observeUpload,
      );
      final id = created['id'];
      if (id is! String || !_isSpeechmaticsJobId(id)) {
        throw const SpeechFailure(
          'Speechmatics did not return a valid job ID.',
        );
      }
      final job = _smBatch.replace(path: '${_smBatch.path}/$id');
      final deadline = Stopwatch()..start();
      var delay = 1;
      while (deadline.elapsed < const Duration(hours: 2)) {
        final state = await _http(
          http.Request('GET', job),
          profile,
          key,
          observe: (_, data) {
            if (data == null) return;
            final reported = ProviderUsage.fromResponse(provider, data);
            if (reported.hasReportedUsage) usage = reported;
          },
        );
        switch (state['job']?['status']) {
          case 'done':
            final result = await _http(
              http.Request(
                'GET',
                job.replace(
                  path: '${job.path}/transcript',
                  queryParameters: {'format': 'json-v2'},
                ),
              ),
              profile,
              key,
              timeout: const Duration(minutes: 5),
            );
            final words = _speechmaticsWords(
              result['results'],
              requireDiarization: true,
            );
            succeeded = true;
            return applyVocabulary(words, vocabulary);
          case 'running':
          case 'queued':
            await Future<void>.delayed(Duration(seconds: delay));
            delay = min(10, delay * 2);
          default:
            throw const SpeechFailure(
              'Speechmatics could not process the job. Check your account and selected model/language.',
            );
        }
      }
      throw const SpeechFailure(
        'Speechmatics did not finish in time. Check the job in your Speechmatics account.',
      );
    } finally {
      complete?.call(
        succeeded,
        !succeeded && !uploadRejected ? usage.withUnconfirmedCharge() : usage,
        audioSeconds: sampleRate == null
            ? null
            : max(0, bytesSent - 44) / (sampleRate * 2),
      );
    }
  }

  LiveProvider _liveProvider(SpeechProvider provider) =>
      provider == SpeechProvider.speechmatics
      ? LiveProvider.speechmatics
      : LiveProvider.deepgram;

  double? _rate(SpeechProfile profile, {required bool live}) =>
      speechUsdPerMinute(
        _liveProvider(profile.provider),
        profile.model,
        live: live,
        multilingual:
            profile.language == SpeechOption.bilingual ||
            profile.language == SpeechOption.multilingual,
      );

  Future<Map<String, dynamic>> _http(
    http.BaseRequest request,
    SpeechProfile profile,
    String key, {
    Duration timeout = const Duration(seconds: 15),
    void Function(int, Map<String, dynamic>?)? observe,
  }) async {
    final client = http.Client();
    request.followRedirects = false;
    request.headers['Authorization'] = _auth(profile.provider, key);
    try {
      return await (() async {
        final response = await client.send(request);
        final status = response.statusCode;
        if (status < 200 || status >= 300) {
          observe?.call(status, null);
          if (observe != null) {
            try {
              observe(status, await _readSpeechBody(response));
            } catch (_) {
              // Rejections can have a non-JSON body.
            }
          }
          throw switch (response.statusCode) {
            401 || 403 => SpeechFailure(
              '${profile.provider.label} rejected access. Check the transcription key, permissions and account.',
            ),
            429 => SpeechFailure(
              '${profile.provider.label} limited this request. Check quota and retry later.',
            ),
            final code => SpeechFailure(
              '${profile.provider.label} returned HTTP $code. Check availability and the selected configuration.',
            ),
          };
        }
        final data = await _readSpeechBody(response);
        observe?.call(status, data);
        return data;
      })().timeout(timeout);
    } on SpeechFailure {
      rethrow;
    } on TimeoutException {
      throw SpeechFailure(
        '${profile.provider.label} timed out. Check your connection.',
      );
    } catch (_) {
      throw SpeechFailure(
        'Could not read a response from ${profile.provider.label}. Check your connection and provider status.',
      );
    } finally {
      client.close();
    }
  }

  Future<Map<String, dynamic>> _readSpeechBody(
    http.StreamedResponse response,
  ) async {
    final bytes = <int>[];
    await for (final chunk in response.stream) {
      if (bytes.length + chunk.length > 64 * 1024 * 1024) {
        throw const SpeechFailure('The provider response exceeded 64 MiB.');
      }
      bytes.addAll(chunk);
    }
    return jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
  }

  Future<SpeechSocket> connect(
    SpeechProfile profile,
    String key,
    int sampleRate,
    SpeechUpdate onUpdate, {
    BeginProviderUsage? beginUsage,
    List<VocabularyTerm> vocabulary = const [],
  }) async {
    if (profile.provider != SpeechProvider.speechmatics &&
        profile.provider != SpeechProvider.deepgram) {
      throw const SpeechFailure(
        'Choose a direct speech provider for this operation.',
      );
    }
    final sm = profile.provider == SpeechProvider.speechmatics;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    var transferred = false;
    CompleteProviderUsage? complete;
    try {
      final uri = sm
          ? _smLive
          : _dgLive.replace(
              queryParameters: _dgQuery(
                profile,
                vocabulary,
                sampleRate: sampleRate,
              ),
            );
      complete = beginUsage?.call(
        _liveProvider(profile.provider),
        profile.model.contains(key) ? 'Unavailable' : profile.model,
        UsageFeature.transcription,
        audioUsdPerMinute: _rate(profile, live: true),
      );
      final (ws, transport) = await _upgrade(
        client,
        uri,
        _auth(profile.provider, key),
      ).timeout(const Duration(seconds: 10));
      final socket = SpeechSocket._(
        ws,
        transport,
        sm,
        sampleRate,
        vocabulary.isEmpty
            ? onUpdate
            : (words, finalResult, until) => onUpdate(
                applyVocabulary(words, vocabulary),
                finalResult,
                until,
              ),
        complete,
      );
      complete = null;
      try {
        if (sm) {
          ws.add(
            jsonEncode({
              'message': 'StartRecognition',
              'audio_format': {
                'type': 'raw',
                'encoding': 'pcm_s16le',
                'sample_rate': sampleRate,
              },
              'transcription_config': {
                ..._smConfig(profile, vocabulary),
                'enable_partials': true,
              },
            }),
          );
        }
        await socket._ready.future.timeout(const Duration(seconds: 8));
        transferred = true;
        return socket;
      } catch (_) {
        socket.close();
        rethrow;
      }
    } catch (_) {
      throw SpeechFailure(
        'Could not open ${profile.provider.label} live transcription. Check access and connectivity.',
      );
    } finally {
      client.close(force: !transferred);
      complete?.call(false, const ProviderUsage(), audioSeconds: 0);
    }
  }
}

class _WavUpload extends http.BaseRequest {
  _WavUpload(Uri uri, this.audio, int size) : super('POST', uri) {
    contentLength = size;
    headers['Content-Type'] = 'audio/wav';
  }

  final Stream<List<int>> audio;

  @override
  http.ByteStream finalize() {
    super.finalize();
    return http.ByteStream(audio);
  }
}

/// Upgrade only the configured endpoint. HttpClient normally follows GET
/// redirects, including some redirects carrying an Authorization header.
Future<(WebSocket, Socket)> _upgrade(
  HttpClient client,
  Uri uri,
  String authorization,
) async {
  final request = await client.getUrl(
    uri.replace(scheme: uri.scheme == 'wss' ? 'https' : 'http'),
  );
  request.followRedirects = false;
  final random = Random.secure();
  final key = base64Encode(List.generate(16, (_) => random.nextInt(256)));
  request.headers
    ..set(HttpHeaders.authorizationHeader, authorization)
    ..set(HttpHeaders.connectionHeader, 'Upgrade')
    ..set(HttpHeaders.upgradeHeader, 'websocket')
    ..set('Sec-WebSocket-Key', key)
    ..set('Sec-WebSocket-Version', '13');
  final response = await request.close();
  final accept = base64Encode(
    sha1
        .convert(ascii.encode('${key}258EAFA5-E914-47DA-95CA-C5AB0DC85B11'))
        .bytes,
  );
  if (response.statusCode != 101 ||
      response.headers.value('Sec-WebSocket-Accept') != accept ||
      response.headers.value(HttpHeaders.upgradeHeader)?.toLowerCase() !=
          'websocket' ||
      response.headers.value('Sec-WebSocket-Extensions') != null) {
    throw const SpeechFailure('The provider refused the WebSocket upgrade.');
  }
  final transport = await response.detachSocket();
  return (
    WebSocket.fromUpgradedSocket(
      transport,
      serverSide: false,
      compression: CompressionOptions.compressionOff,
    ),
    transport,
  );
}

class SpeechSocket {
  SpeechSocket._(
    this._ws,
    this._transport,
    this._sm,
    this._sampleRate,
    this._onUpdate,
    this._usage,
  ) {
    _ready.future.ignore();
    _done.future.ignore();
    if (!_sm) _ready.complete();
    _ws.pingInterval = const Duration(seconds: 5);
    _ws.listen(
      _message,
      onError: (Object _) => _fail(),
      onDone: () {
        if (_finishing &&
            !_sm &&
            _metadata &&
            _ws.closeCode == WebSocketStatus.normalClosure) {
          _complete();
        } else if (!_done.isCompleted) {
          _fail();
        }
      },
    );
  }

  final WebSocket _ws;
  final Socket _transport;
  final bool _sm;
  final int _sampleRate;
  final SpeechUpdate _onUpdate;
  CompleteProviderUsage? _usage;
  int _bytesSent = 0;
  double? _lastFinalEnd;
  ProviderUsage _observedUsage = const ProviderUsage();
  final _ready = Completer<void>(), _done = Completer<void>();
  bool _finishing = false, _metadata = false;
  int _chunks = 0, _ack = 0, _pendingBytes = 0, _sentFrames = 0;
  double? _metadataDuration;
  double? get processedDuration => _sm
      ? (_ack == _chunks ? _sentFrames / _sampleRate : null)
      : _metadataDuration;
  final _unacknowledged = <int, int>{};
  Future<void> get done => _done.future;

  void _message(dynamic encoded) {
    try {
      final data = jsonDecode(encoded as String) as Map<String, dynamic>;
      if (_sm) {
        switch (data['message']) {
          case 'RecognitionStarted':
            if (!_ready.isCompleted) _ready.complete();
          case 'AudioAdded':
            final ack = data['seq_no'] as int;
            if (ack < _ack || ack > _chunks) throw const FormatException();
            while (_ack < ack) {
              _pendingBytes -= _unacknowledged.remove(++_ack)!;
            }
          case 'AddTranscript':
          case 'AddPartialTranscript':
            final finalResult = data['message'] == 'AddTranscript';
            _transcript(
              _speechmaticsWords(
                data['results'],
                requireDiarization: finalResult,
              ),
              finalResult,
              ((data['metadata'] as Map?)?['end_time'] as num?)?.toDouble(),
            );
          case 'EndOfTranscript':
            if (!_finishing) throw const FormatException();
            _complete();
          case 'Error':
            _recordUsage(data);
            _fail();
        }
      } else {
        switch (data['type']) {
          case 'Results':
            final finalResult = data['is_final'] == true;
            _transcript(
              _deepgramWords(
                data['channel']['alternatives'],
                requireDiarization: finalResult,
              ),
              finalResult,
              switch ((data['start'], data['duration'])) {
                // Whole milliseconds: 0.8 + 1.6 must not end past 2.4.
                (final num start, final num duration) =>
                  ((start + duration) * 1000).round() / 1000,
                _ => null,
              },
            );
          case 'Metadata':
            _metadata = true;
            _recordUsage(data);
            final duration = (data['duration'] as num?)?.toDouble();
            if (duration != null && duration.isFinite && duration >= 0) {
              _metadataDuration = duration;
            }
          case 'Error':
            _recordUsage(data);
            _fail();
        }
      }
    } catch (_) {
      _fail();
    }
  }

  void _recordUsage(Map<String, dynamic> data) {
    final usage = ProviderUsage.fromResponse(
      _sm ? LiveProvider.speechmatics : LiveProvider.deepgram,
      data,
    );
    if (usage.hasReportedUsage) _observedUsage = usage;
  }

  void _transcript(List<SpeechWord> words, bool finalResult, double? end) {
    if (finalResult) {
      final processed = end ?? (words.isEmpty ? null : words.last.end);
      if (processed != null &&
          processed.isFinite &&
          processed > (_lastFinalEnd ?? 0)) {
        _lastFinalEnd = processed;
      }
    }
    _onUpdate(words, finalResult, end);
  }

  bool add(List<int> pcm) {
    if (_done.isCompleted || _finishing) return false;
    if (_sm &&
        (_chunks - _ack >= 450 ||
            _pendingBytes + pcm.length > _sampleRate * 2 * 8)) {
      _fail();
      return false;
    }
    try {
      _ws.add(pcm);
      _bytesSent += pcm.length;
      _chunks++;
      _sentFrames += pcm.length ~/ 2;
      if (_sm) {
        _unacknowledged[_chunks] = pcm.length;
        _pendingBytes += pcm.length;
      }
      return true;
    } catch (_) {
      _fail();
      return false;
    }
  }

  Future<void> finish() async {
    if (!_done.isCompleted && !_finishing) {
      _finishing = true;
      _ws.add(
        jsonEncode(
          _sm
              ? {'message': 'EndOfStream', 'last_seq_no': _chunks}
              : {'type': 'CloseStream'},
        ),
      );
    }
    try {
      await done.timeout(const Duration(seconds: 15));
    } on TimeoutException {
      _fail();
      await done;
    } finally {
      close();
    }
  }

  void _complete() {
    _finishUsage(true);
    if (!_done.isCompleted) _done.complete();
  }

  void _fail() {
    const failure = SpeechFailure(
      'Live transcription was interrupted or the provider returned invalid diarization.',
    );
    if (!_ready.isCompleted) _ready.completeError(failure);
    if (!_done.isCompleted) _done.completeError(failure);
    close();
  }

  void _finishUsage(bool success) {
    final finish = _usage;
    _usage = null;
    final sent = _bytesSent / (_sampleRate * 2);
    final fallback = _lastFinalEnd;
    finish?.call(
      success,
      ProviderUsage(
        audioSeconds:
            _observedUsage.audioSeconds ??
            (success || fallback == null ? null : min(sent, fallback)),
        cost: _observedUsage.cost,
        unconfirmedCharge: !success && _bytesSent > 0,
      ),
      audioSeconds: sent,
    );
  }

  void close() {
    _finishUsage(false);
    _ws.close().ignore();
    _transport.destroy();
  }
}

List<SpeechWord> _speechmaticsWords(
  dynamic results, {
  required bool requireDiarization,
}) {
  final out = <SpeechWord>[];
  var sawSpeakerField = false;
  var prefix = '';
  for (final row in results as List) {
    final alternatives = row['alternatives'] as List? ?? const [];
    if (alternatives.isEmpty) continue;
    final alternative = alternatives.first as Map;
    final text = alternative['content'] as String;
    if (row['type'] == 'punctuation') {
      if (row['attaches_to'] == 'next' || out.isEmpty) {
        prefix += text;
      } else {
        final last = out.removeLast();
        out.add((
          start: last.start,
          end: last.end,
          text: '${last.text}$text',
          speaker: last.speaker,
          overlap: last.overlap,
          language: last.language,
        ));
      }
      continue;
    }
    if (row['type'] != 'word' && row['type'] != 'entity') continue;
    sawSpeakerField |= alternative.containsKey('speaker');
    final label = alternative['speaker'] as String?;
    out.add(
      speechWord(
        row['start_time'],
        row['end_time'],
        '$prefix$text',
        label == 'UU' || label == 'unknown' || label?.isEmpty == true
            ? null
            : label,
        language: alternative['language'],
      ),
    );
    prefix = '';
  }
  _requireSpeakerField(requireDiarization, out, sawSpeakerField);
  return out;
}

List<SpeechWord> _deepgramWords(
  dynamic alternatives, {
  required bool requireDiarization,
}) {
  final alternative = (alternatives as List).single;
  final words = alternative['words'] as List;
  final out = [
    for (final row in words)
      speechWord(
        row['start'],
        row['end'],
        row['punctuated_word'] ?? row['word'],
        row['speaker'] is int ? row['speaker'].toString() : null,
        language: row['language'],
      ),
  ];
  if (out.isEmpty &&
      (alternative['transcript'] as String?)?.trim().isNotEmpty == true) {
    throw const SpeechFailure('Provider returned text without timed words.');
  }
  _requireSpeakerField(
    requireDiarization,
    out,
    words.any((row) => row['speaker'] is int),
  );
  return out;
}

void _requireSpeakerField(
  bool required,
  List<SpeechWord> words,
  bool supplied,
) {
  if (required && words.isNotEmpty && !supplied) {
    throw const SpeechFailure(
      'The provider returned speech without diarization. Check model and account support.',
    );
  }
}

SpeechWord speechWord(
  dynamic start,
  dynamic end,
  dynamic text,
  String? speaker, {
  bool overlap = false,
  Object? language,
}) {
  if (start is! num ||
      end is! num ||
      !start.isFinite ||
      !end.isFinite ||
      start < 0 ||
      end < start ||
      text is! String ||
      text.trim().isEmpty) {
    throw const SpeechFailure(
      'The engine returned an invalid word or timestamp.',
    );
  }
  return (
    start: start.toDouble(),
    end: end.toDouble(),
    text: text.trim(),
    speaker: speaker,
    overlap: overlap,
    language: speechLanguage(language),
  );
}

/// A provider's language code as a primary language tag ("en-US" is "en"),
/// or null when it is not one.
String? speechLanguage(Object? code) {
  if (code is! String) return null;
  final primary = code.trim().split(RegExp('[-_]')).first.toLowerCase();
  return RegExp(r'^[a-z]{2,3}$').hasMatch(primary) ? primary : null;
}

bool _isAsciiAlphanumeric(int code) =>
    (code >= 0x30 && code <= 0x39) ||
    (code >= 0x41 && code <= 0x5a) ||
    (code >= 0x61 && code <= 0x7a);

bool _isSpeechmaticsJobId(String id) =>
    id.isNotEmpty &&
    id.length <= 100 &&
    id.codeUnits.every(
      (code) => _isAsciiAlphanumeric(code) || code == 0x5f || code == 0x2d,
    );
