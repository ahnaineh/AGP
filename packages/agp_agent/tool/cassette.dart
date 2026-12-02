// Record and replay of model exchanges for the answer evaluation.
//
// A recording keeps, per question, every exchange in order: a SHA-256 of the
// exact request body, the response body (or a timeout), and the latency.
// Replaying serves those responses back with no network or key, and fails a
// question as soon as a request differs from the recording, so a replay that
// completes reproduced the original run exactly. Traces keep the full last
// request of each model, which holds the whole conversation up to the answer.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'openrouter_model.dart';

String requestHash(String body) => sha256.convert(utf8.encode(body)).toString();

/// Thrown when a replayed run sends a request the recording does not have.
class ReplayDivergence implements Exception {
  ReplayDivergence(this.questionId, this.sequence, this.reason);
  final String questionId;
  final int sequence;
  final String reason;
  @override
  String toString() => 'ReplayDivergence($questionId #$sequence: $reason)';
}

/// One model exchange as seen by the harness.
class Exchange {
  Exchange({
    required this.sequence,
    required this.hash,
    required this.status,
    required this.body,
    required this.latencyMs,
    this.request,
  });
  factory Exchange.fromJson(Map<String, Object?> j) => Exchange(
    sequence: j['seq']! as int,
    hash: j['sha256']! as String,
    status: j['status'] as int?,
    body: j['body'] as String?,
    latencyMs: j['latency_ms']! as int,
  );
  final int sequence;
  final String hash;

  /// Null status means the request timed out.
  final int? status;
  final String? body;
  final int latencyMs;

  /// The request body, kept in memory for traces only.
  final String? request;

  Map<String, Object?> toJson() => {
    'seq': sequence,
    'sha256': hash,
    'status': status,
    'body': body,
    'latency_ms': latencyMs,
  };
}

/// Exchanges of one question; wraps a transport to record or replay them.
class QuestionTape {
  QuestionTape.record(this.questionId, ChatTransport live)
    : _live = live,
      _replay = null;
  QuestionTape.replay(this.questionId, List<Exchange> recorded)
    : _live = null,
      _replay = recorded;

  final String questionId;
  final ChatTransport? _live;
  final List<Exchange>? _replay;
  final exchanges = <Exchange>[];

  /// The first replay mismatch. Genkit reports a failed model call on its
  /// response instead of throwing, so the harness reads this, not exceptions.
  ReplayDivergence? divergence;

  Never _diverge(int seq, String reason) =>
      throw divergence ??= ReplayDivergence(questionId, seq, reason);

  ChatTransport get transport => (body) async {
    final seq = exchanges.length;
    final hash = requestHash(body);
    if (_replay case final recorded?) {
      if (seq >= recorded.length) _diverge(seq, 'more requests than recorded');
      final e = recorded[seq];
      if (e.hash != hash) _diverge(seq, 'request differs');
      exchanges.add(
        Exchange(
          sequence: seq,
          hash: hash,
          status: e.status,
          body: e.body,
          latencyMs: e.latencyMs,
          request: body,
        ),
      );
      if (e.status == null) throw TimeoutException('recorded timeout');
      return (status: e.status!, body: e.body!);
    }
    final watch = Stopwatch()..start();
    try {
      final r = await _live!(body);
      exchanges.add(
        Exchange(
          sequence: seq,
          hash: hash,
          status: r.status,
          body: r.body,
          latencyMs: watch.elapsedMilliseconds,
          request: body,
        ),
      );
      return r;
    } on TimeoutException {
      exchanges.add(
        Exchange(
          sequence: seq,
          hash: hash,
          status: null,
          body: null,
          latencyMs: watch.elapsedMilliseconds,
          request: body,
        ),
      );
      rethrow;
    }
  };

  /// A replay must consume every recorded exchange.
  void checkComplete() {
    final recorded = _replay;
    if (divergence != null) throw divergence!;
    if (recorded != null && exchanges.length != recorded.length) {
      _diverge(
        exchanges.length,
        'fewer requests than recorded (${recorded.length})',
      );
    }
  }

  /// Model turns with latency and usage, plus each model's full last request.
  Map<String, Object?> trace() {
    final lastRequest = <String, Object?>{};
    final calls = <Map<String, Object?>>[];
    for (final e in exchanges) {
      final req = e.request == null
          ? null
          : jsonDecode(e.request!) as Map<String, Object?>;
      final model = req?['model'] as String?;
      Map<String, Object?>? message, usage;
      if (e.status == 200 && e.body != null) {
        final data = jsonDecode(e.body!) as Map<String, Object?>;
        final choices = data['choices'] as List?;
        if (choices != null && choices.isNotEmpty) {
          message = Map<String, Object?>.from(
            (choices.first as Map)['message'] as Map,
          );
        }
        usage = (data['usage'] as Map?)?.cast<String, Object?>();
      }
      calls.add({
        'seq': e.sequence,
        'model': model,
        'status': e.status ?? 'timeout',
        'latency_ms': e.latencyMs,
        'request_messages': (req?['messages'] as List?)?.length,
        'usage': usage,
        'response': message,
      });
      if (model != null) lastRequest[model] = req?['messages'];
    }
    return {'calls': calls, 'last_request_messages': lastRequest};
  }
}

/// Gzipped JSON Lines: one cassette line per exchange, one trace per question.
class RunFiles {
  RunFiles(String output)
    : cassette = File('$output.cassette.jsonl.gz'),
      traces = File('$output.traces.jsonl.gz');
  final File cassette, traces;
  final _cassetteLines = <String>[];
  final _traceLines = <String>[];

  void add(QuestionTape tape, Map<String, Object?> trace) {
    for (final e in tape.exchanges) {
      _cassetteLines.add(
        jsonEncode({'question': tape.questionId, ...e.toJson()}),
      );
    }
    _traceLines.add(jsonEncode(trace));
  }

  void write() {
    cassette.writeAsBytesSync(
      gzip.encode(utf8.encode('${_cassetteLines.join('\n')}\n')),
    );
    traces.writeAsBytesSync(
      gzip.encode(utf8.encode('${_traceLines.join('\n')}\n')),
    );
  }
}

/// Recorded exchanges per question from a cassette file.
Map<String, List<Exchange>> readCassette(File file) {
  final byQuestion = <String, List<Exchange>>{};
  final text = utf8.decode(gzip.decode(file.readAsBytesSync()));
  for (final line in const LineSplitter().convert(text)) {
    if (line.trim().isEmpty) continue;
    final j = jsonDecode(line) as Map<String, Object?>;
    byQuestion
        .putIfAbsent(j['question']! as String, () => [])
        .add(Exchange.fromJson(j));
  }
  for (final list in byQuestion.values) {
    list.sort((a, b) => a.sequence.compareTo(b.sequence));
  }
  return byQuestion;
}
