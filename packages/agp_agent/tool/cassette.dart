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
    required this.role,
    required this.status,
    required this.body,
    required this.latencyMs,
    this.error,
    this.request,
  });
  factory Exchange.fromJson(Map<String, Object?> j) => Exchange(
    sequence: j['seq']! as int,
    hash: j['sha256']! as String,
    role: j['role'] as String? ?? 'agent',
    status: j['status'] as int?,
    body: j['body'] as String?,
    latencyMs: j['latency_ms']! as int,
    error: j['error'] as String?,
  );
  final int sequence;
  final String hash;

  /// Who sent the request: "agent" or "judge".
  final String role;

  /// Null status means the request failed before a response: [error] says how
  /// ("timeout", or the exception's type and message).
  final int? status;
  final String? body;
  final int latencyMs;
  final String? error;

  /// The request body, kept in memory for traces only.
  final String? request;

  Map<String, Object?> toJson() => {
    'seq': sequence,
    'sha256': hash,
    'role': role,
    'status': status,
    'body': body,
    'latency_ms': latencyMs,
    'error': ?error,
  };
}

/// A transport failure replayed from a recording.
class RecordedTransportError implements Exception {
  RecordedTransportError(this.message);
  final String message;
  @override
  String toString() => 'RecordedTransportError($message)';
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

  /// The agent's transport.
  ChatTransport get transport => transportFor('agent');

  /// A transport whose exchanges are tagged with [role].
  ChatTransport transportFor(String role) => (body) async {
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
          role: role,
          status: e.status,
          body: e.body,
          latencyMs: e.latencyMs,
          error: e.error,
          request: body,
        ),
      );
      if (e.status == null) {
        if (e.error == null || e.error == 'timeout') {
          throw TimeoutException('recorded timeout');
        }
        throw RecordedTransportError(e.error!);
      }
      return (status: e.status!, body: e.body!);
    }
    final watch = Stopwatch()..start();
    void fail(String error) => exchanges.add(
      Exchange(
        sequence: seq,
        hash: hash,
        role: role,
        status: null,
        body: null,
        latencyMs: watch.elapsedMilliseconds,
        error: error,
        request: body,
      ),
    );
    try {
      final r = await _live!(body);
      exchanges.add(
        Exchange(
          sequence: seq,
          hash: hash,
          role: role,
          status: r.status,
          body: r.body,
          latencyMs: watch.elapsedMilliseconds,
          request: body,
        ),
      );
      return r;
    } on TimeoutException {
      fail('timeout');
      rethrow;
    } catch (e) {
      // Network failures are part of the run; record them so a replay fails
      // the same request the same way.
      fail('${e.runtimeType}: $e');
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

  /// Every call with role, latency and usage, plus each role's conversation:
  /// every distinct message any of its requests carried, in first-seen order.
  /// Compaction later replaces old tool results with placeholders; keeping
  /// the union keeps the evidence the model actually saw. Unparseable bodies
  /// are kept as raw text, never thrown.
  Map<String, Object?> trace() {
    final conversation = <String, List<Object?>>{};
    final seen = <String, Set<String>>{};
    final calls = <Map<String, Object?>>[];
    for (final e in exchanges) {
      Map<String, Object?>? req;
      try {
        req = e.request == null
            ? null
            : jsonDecode(e.request!) as Map<String, Object?>;
      } on Object {
        req = null;
      }
      Object? message;
      Map<String, Object?>? usage;
      if (e.status == 200 && e.body != null) {
        try {
          final data = jsonDecode(e.body!) as Map<String, Object?>;
          final choices = data['choices'] as List?;
          if (choices != null && choices.isNotEmpty) {
            message = (choices.first as Map)['message'];
          }
          usage = (data['usage'] as Map?)?.cast<String, Object?>();
        } on Object {
          message = {'unparseable_body': e.body};
        }
      }
      calls.add({
        'seq': e.sequence,
        'role': e.role,
        'model': req?['model'],
        'status': e.status ?? e.error ?? 'failed',
        'latency_ms': e.latencyMs,
        'request_messages': (req?['messages'] as List?)?.length,
        'usage': usage,
        'response': message,
      });
      for (final m in (req?['messages'] as List? ?? const [])) {
        if ((seen[e.role] ??= {}).add(jsonEncode(m))) {
          (conversation[e.role] ??= []).add(m);
        }
      }
    }
    return {'calls': calls, 'conversation': conversation};
  }
}

/// Provider-reported cost of one exchange; zero when absent or unreadable.
double exchangeCost(Exchange e) {
  if (e.status != 200 || e.body == null) return 0;
  try {
    final usage = (jsonDecode(e.body!) as Map)['usage'] as Map?;
    return (usage?['cost'] as num?)?.toDouble() ?? 0;
  } on Object {
    return 0;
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
    addExchanges(tape);
    addTrace(trace);
  }

  void addExchanges(QuestionTape tape) {
    for (final e in tape.exchanges) {
      _cassetteLines.add(
        jsonEncode({'question': tape.questionId, ...e.toJson()}),
      );
    }
  }

  void addTrace(Map<String, Object?> trace) =>
      _traceLines.add(jsonEncode(trace));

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
