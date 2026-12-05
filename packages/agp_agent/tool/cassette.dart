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

import 'package:agp_agent/agp_agent.dart' show ProviderCredential;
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

/// Deep structural equality for decoded JSON values (order-independent maps,
/// numeric int/double equality).
bool jsonDeepEquals(Object? a, Object? b) {
  if (identical(a, b)) return true;
  if (a is num && b is num) return a == b;
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!jsonDeepEquals(a[i], b[i])) return false;
    }
    return true;
  }
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final key in a.keys) {
      if (!b.containsKey(key) || !jsonDeepEquals(a[key], b[key])) {
        return false;
      }
    }
    return true;
  }
  return a == b;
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
    this.hasExplicitRole = true,
    this.generationControls,
  });
  factory Exchange.fromJson(Map<String, Object?> j) {
    final recordedRole = j['role'] as String?;
    return Exchange(
      sequence: j['seq']! as int,
      hash: j['sha256']! as String,
      role: recordedRole ?? 'agent',
      hasExplicitRole: recordedRole != null,
      status: j['status'] as int?,
      body: j['body'] as String?,
      latencyMs: j['latency_ms']! as int,
      error: j['error'] as String?,
      generationControls: j['generation_controls'] as Map<String, dynamic>?,
    );
  }
  final int sequence;
  final String hash;

  /// Who sent the request: "agent" or "judge".
  final String role;

  /// False only for legacy cassette lines written before exchanges recorded
  /// their role.
  final bool hasExplicitRole;

  /// Null status means the request failed before a response: [error] says how
  /// ("timeout", or the exception's type and message).
  final int? status;
  final String? body;
  final int latencyMs;
  final String? error;

  /// The request body, kept in memory for traces only.
  final String? request;
  final Map<String, dynamic>? generationControls;

  Map<String, Object?> toJson() => {
    'seq': sequence,
    'sha256': hash,
    'role': role,
    'status': status,
    'body': body,
    'latency_ms': latencyMs,
    'error': ?error,
    'generation_controls': ?generationControls,
  };
}

/// A transport failure (no HTTP response). Thrown in place of the original
/// exception both when recording and when replaying, so a recorded failure
/// reads the same either way.
class RecordedTransportError implements Exception {
  RecordedTransportError(this.message);
  final String message;
  @override
  String toString() => 'RecordedTransportError($message)';
}

/// Exchanges of one question; wraps a transport to record or replay them.
class QuestionTape {
  QuestionTape.record(
    this.questionId,
    ChatTransport live, {
    ProviderCredential? credential,
    bool Function(Object?)? containsCredential,
    this.judge,
  }) : _live = live,
       _containsCredential =
           containsCredential ?? credential?.containsOpenRouterCredential,
       _replay = null;
  QuestionTape.replay(this.questionId, List<Exchange> recorded)
    : _live = null,
      judge = null,
      _replay = recorded,
      _containsCredential = null;

  final bool Function(Object?)? _containsCredential;
  final String questionId;
  final ChatTransport? _live, judge;
  final limits = <EvalProvider, EvalUsageLimit>{};
  final List<Exchange>? _replay;
  final exchanges = <Exchange>[];
  int? get lastLatencyMs => exchanges.lastOrNull?.latencyMs;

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
      if (e.hasExplicitRole && e.role != role) {
        _diverge(seq, 'role differs (expected ${e.role}, got $role)');
      }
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
          request: e.error == credentialInRequest ? null : body,
          generationControls: e.generationControls,
        ),
      );
      if (e.error == credentialInRequest) {
        throw OpenRouterFailure(credentialInRequest);
      }
      if (e.status == null) {
        if (e.error == null || e.error == 'timeout') {
          throw TimeoutException('recorded timeout');
        }
        throw RecordedTransportError(e.error!);
      }
      return (status: e.status!, body: e.body!);
    }
    final watch = Stopwatch()..start();
    void fail(String error, {String? request}) => exchanges.add(
      Exchange(
        sequence: seq,
        hash: hash,
        role: role,
        status: null,
        body: null,
        latencyMs: watch.elapsedMilliseconds,
        error: error,
        request: request,
        generationControls: _requestControls(request),
      ),
    );
    if (_containsKey(body)) {
      fail(credentialInRequest);
      throw OpenRouterFailure(credentialInRequest);
    }
    try {
      final received = await (role == 'judge' ? judge ?? _live! : _live!)(body);
      final r = _containsKey(received.body)
          ? (status: received.status, body: _redactedBody(received.body))
          : received;
      exchanges.add(
        Exchange(
          sequence: seq,
          hash: hash,
          role: role,
          status: r.status,
          body: r.body,
          latencyMs: watch.elapsedMilliseconds,
          request: body,
          generationControls: _requestControls(body),
        ),
      );
      return r;
    } on TimeoutException {
      fail('timeout', request: body);
      rethrow;
    } catch (e) {
      if (e is OpenRouterFailure && e.code == credentialInRequest) {
        fail(credentialInRequest);
        rethrow;
      }
      // Network failures are part of the run; record them, and throw what a
      // replay will throw, so both runs fail the request the same way.
      final detail = '${e.runtimeType}: $e';
      final error = _containsKey(detail) ? credentialRedacted : detail;
      fail(error, request: body);
      throw RecordedTransportError(error);
    }
  };

  bool _containsKey(String body) {
    final contains = _containsCredential;
    if (contains == null) return false;
    if (contains(body)) return true;
    try {
      return contains(jsonDecode(body));
    } on FormatException {
      return false;
    }
  }

  Map<String, dynamic>? _requestControls(String? body) {
    if (body == null) return null;
    try {
      return switch (jsonDecode(body)) {
        {'generation_controls': final Map<String, dynamic> controls} =>
          controls,
        {'max_tokens': final num cap, 'temperature': final num temp} => {
          'max_tokens': cap,
          'temperature': temp,
        },
        _ => null,
      };
    } on FormatException {
      return null;
    }
  }

  String _redactedBody(String body) {
    final usage = <String, num>{};
    try {
      if (jsonDecode(body) case {
        'usage': final Map<Object?, Object?> reported,
      }) {
        for (final field in ['prompt_tokens', 'completion_tokens', 'cost']) {
          if (reported[field] case final num value
              when value.isFinite && !_containsKey(value.toString())) {
            usage[field] = value;
          }
        }
      }
    } on FormatException {
      // A non-JSON error body has no provider usage to preserve.
    }
    return jsonEncode({
      credentialRedacted: true,
      if (usage.isNotEmpty) 'usage': usage,
    });
  }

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
      final redacted =
          e.error == credentialRedacted ||
          (e.body != null && isCredentialRedacted(e.body!));
      if (e.body != null) {
        try {
          final data = jsonDecode(e.body!) as Map<String, Object?>;
          final choices = data['choices'] as List?;
          if (e.status == 200 && choices != null && choices.isNotEmpty) {
            message = (choices.first as Map)['message'];
          }
          usage = (data['usage'] as Map?)?.cast<String, Object?>();
        } on Object {
          if (e.status == 200) message = {'unparseable_body': e.body};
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
        if (e.error != credentialInRequest)
          if (readEvalTokenUsage(usage)
              case (input: null, output: _, cached: _) ||
                  (input: _, output: null, cached: _))
            'usage_missing': true,
        'response': message,
        if (redacted || e.error == credentialInRequest)
          credentialRedacted: true,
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

/// Provider-reported cost of one exchange, priced as the spend ledger prices
/// it ([responseCost]); null when a response's price is unknown. An exchange
/// that got no response counts 0 here and is counted by [unknownCharges].
double? exchangeCost(Exchange e) =>
    e.status == null ? 0 : responseCost(e.status!, e.body ?? '');

/// Exchanges that got no response (timeout or lost connection): the provider
/// may have charged for them, at an unknown price, so their known costs are
/// only the known charges.
int unknownCharges(Iterable<Exchange> exchanges, {bool metered = true}) =>
    !metered
    ? 0
    : exchanges
          .where((e) => e.status == null && e.error != credentialInRequest)
          .length;

/// Total cost of [exchanges]; null if any one's cost is unknown.
double? sumExchangeCosts(Iterable<Exchange> exchanges, {bool metered = true}) {
  if (!metered) return 0;
  var total = 0.0;
  for (final e in exchanges) {
    final cost = exchangeCost(e);
    if (cost == null) return null;
    total += cost;
  }
  return total;
}

const currentHarnessVersion = 2;

/// Optional cassette-level metadata recorded alongside exchanges.
class CassetteHeader {
  CassetteHeader({
    this.harnessVersion,
    this.benchmark,
    this.benchmarkHash,
    this.splits,
    this.capUsd,
    this.questionIds,
    this.stopsOnUnknownCharge = false,
    this.singleResultChars,
    this.provider = 'openrouter',
    String? judgeProvider,
    this.listPrice,
  }) : judgeProvider = judgeProvider ?? provider;
  factory CassetteHeader.fromJson(Map<String, Object?> j) => CassetteHeader(
    harnessVersion: j['harness_version'] as int?,
    benchmark: j['benchmark'] as String?,
    benchmarkHash: j['benchmark_hash'] as String?,
    splits: (j['splits'] as List?)?.cast<String>(),
    capUsd: (j['cap_usd'] as num?)?.toDouble(),
    questionIds: (j['question_ids'] as List?)?.cast<String>(),
    stopsOnUnknownCharge: j['stops_on_unknown_charge'] == true,
    singleResultChars: (j['single_result_chars'] as num?)?.toInt(),
    provider: j['provider'] as String? ?? 'openrouter',
    judgeProvider: j['judge_provider'] as String?,
    listPrice: switch (j['list_price_per_mtok']) {
      [final num input, final num output] => (
        input: input.toDouble(),
        output: output.toDouble(),
      ),
      _ => null,
    },
  );
  final int? harnessVersion;
  final String? benchmark;
  final String? benchmarkHash;
  final List<String>? splits;
  final double? capUsd;
  final List<String>? questionIds;

  /// The run stopped sending requests after an unpriced or unanswered one
  /// (see SpendLedger.stopOnUnknownCharge); false for older recordings.
  final bool stopsOnUnknownCharge;

  /// Single retrieval's raised result cap; null means the default 7,000.
  final int? singleResultChars;
  final String provider, judgeProvider;
  final ListPrice? listPrice;

  List<String> providerProblems(
    EvalProvider requested, [
    EvalProvider? judge,
  ]) => [
    if (provider != requested.flag)
      'ConfigMismatch(provider: recorded $provider, got ${requested.flag})',
    if (judge != null && judgeProvider != judge.flag)
      'ConfigMismatch(judge_provider: recorded $judgeProvider, got ${judge.flag})',
  ];

  Map<String, Object?> toJson() => {
    'type': 'header',
    'harness_version': ?harnessVersion,
    'provider': provider,
    'judge_provider': judgeProvider,
    if (listPrice case final price?)
      'list_price_per_mtok': [price.input, price.output],
    if (benchmark != null) 'benchmark': benchmark,
    if (benchmarkHash != null) 'benchmark_hash': benchmarkHash,
    if (splits != null) 'splits': splits,
    if (capUsd != null) 'cap_usd': capUsd,
    if (questionIds != null) 'question_ids': questionIds,
    if (stopsOnUnknownCharge) 'stops_on_unknown_charge': true,
    if (singleResultChars != null) 'single_result_chars': singleResultChars,
  };
}

/// Deterministic results and starting ledger spend recorded for one question.
class RecordedQuestion {
  RecordedQuestion({
    required this.id,
    this.split,
    this.startingSpentUsd,
    this.status,
    this.failure,
    this.answer,
    this.answerStatus,
    this.citations,
    this.judgement,
    this.judgeError,
    this.score,
    this.groundedCitations,
    this.grading,
  });
  factory RecordedQuestion.fromJson(Map<String, Object?> j) => RecordedQuestion(
    id: (j['question'] ?? j['id'])! as String,
    split: j['split'] as String?,
    startingSpentUsd: (j['starting_spent_usd'] as num?)?.toDouble(),
    status: j['status'] as String?,
    failure: j['failure'] as String?,
    answer: j['answer'] as String?,
    answerStatus: j['answer_status'] as String?,
    citations: j['citations'] as List<Object?>?,
    judgement: (j['judgement'] as Map?)?.cast<String, Object?>(),
    judgeError: j['judge_error'] as String?,
    score: (j['score'] as num?)?.toDouble(),
    groundedCitations: j['grounded_citations'] as bool?,
    grading: (j['grading'] as Map?)?.cast<String, Object?>(),
  );

  final String id;
  final String? split;
  final double? startingSpentUsd;
  final String? status;
  final String? failure;
  final String? answer;
  final String? answerStatus;
  final List<Object?>? citations;
  final Map<String, Object?>? judgement;
  final String? judgeError;
  final double? score;
  final bool? groundedCitations;

  /// Judge model and scoring-rule version that produced [score].
  final Map<String, Object?>? grading;

  Map<String, Object?> toJson() => {
    'type': 'question',
    'question': id,
    if (split != null) 'split': split,
    if (startingSpentUsd != null) 'starting_spent_usd': startingSpentUsd,
    'status': status,
    'failure': failure,
    'answer': answer,
    'answer_status': answerStatus,
    'citations': citations,
    'judgement': judgement,
    if (judgeError != null) 'judge_error': judgeError,
    'score': score,
    'grounded_citations': groundedCitations,
    'grading': ?grading,
  };
}

/// One recorded rejudge attempt: a stable identity, so replaying it never
/// counts its charge twice, and the ledger spend it started from.
class RecordedAttempt {
  RecordedAttempt({
    required this.question,
    required this.id,
    this.startingSpentUsd,
  });
  factory RecordedAttempt.fromJson(Map<String, Object?> j) => RecordedAttempt(
    question: j['question']! as String,
    id: j['attempt_id']! as String,
    startingSpentUsd: (j['starting_spent_usd'] as num?)?.toDouble(),
  );
  final String question;
  final String id;
  final double? startingSpentUsd;

  Map<String, Object?> toJson() => {
    'type': 'attempt',
    'question': question,
    'attempt_id': id,
    'starting_spent_usd': ?startingSpentUsd,
  };
}

/// Parsed contents of a cassette file.
class CassetteData {
  CassetteData({
    required this.exchanges,
    required this.questions,
    this.header,
    this.attempts = const {},
    this.problems = const [],
  });
  final CassetteHeader? header;
  final Map<String, List<Exchange>> exchanges;
  final Map<String, RecordedQuestion> questions;
  final Map<String, RecordedAttempt> attempts;

  /// Structural defects found while reading: duplicate headers or records
  /// for one question, and exchange numbers that are not 0, 1, 2, ... per
  /// question. A cassette with any cannot be replayed strictly.
  final List<String> problems;
}

/// Gzipped JSON Lines: cassette metadata + one line per exchange, and one
/// trace per question.
class RunFiles {
  RunFiles(String output)
    : cassette = File('$output.cassette.jsonl.gz'),
      traces = File('$output.traces.jsonl.gz');
  final File cassette, traces;
  CassetteHeader? _header;
  final _cassetteLines = <String>[];
  final _traceLines = <String>[];

  void setHeader(CassetteHeader header) => _header = header;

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

  void addQuestion(RecordedQuestion question) =>
      _cassetteLines.add(jsonEncode(question.toJson()));

  void addAttempt(RecordedAttempt attempt) =>
      _cassetteLines.add(jsonEncode(attempt.toJson()));

  void addTrace(Map<String, Object?> trace) =>
      _traceLines.add(jsonEncode(trace));

  void write() {
    final allCassetteLines = <String>[
      if (_header != null) jsonEncode(_header!.toJson()),
      ..._cassetteLines,
    ];
    final cassettePayload = allCassetteLines.isEmpty
        ? ''
        : '${allCassetteLines.join('\n')}\n';
    final tracePayload = _traceLines.isEmpty
        ? ''
        : '${_traceLines.join('\n')}\n';
    cassette.writeAsBytesSync(gzip.encode(utf8.encode(cassettePayload)));
    traces.writeAsBytesSync(gzip.encode(utf8.encode(tracePayload)));
  }
}

/// Recorded header, per-question expectations and exchanges from a cassette.
CassetteData readCassetteData(
  File file, {
  bool Function(Object?)? containsCredential,
}) {
  CassetteHeader? header;
  final byQuestion = <String, List<Exchange>>{};
  final questions = <String, RecordedQuestion>{};
  final attempts = <String, RecordedAttempt>{};
  final problems = <String>[];
  final text = utf8.decode(gzip.decode(file.readAsBytesSync()));
  for (final line in const LineSplitter().convert(text)) {
    if (line.trim().isEmpty) continue;
    if (containsCredential?.call(line) == true) {
      throw OpenRouterFailure(credentialInRequest);
    }
    final j = jsonDecode(line) as Map<String, Object?>;
    if (containsCredential?.call(j) == true) {
      throw OpenRouterFailure(credentialInRequest);
    }
    switch (j['type']) {
      case 'header':
        if (header != null) problems.add('DuplicateRecord(header)');
        header = CassetteHeader.fromJson(j);
      case 'question':
        final q = RecordedQuestion.fromJson(j);
        if (questions.containsKey(q.id)) {
          problems.add('DuplicateRecord(${q.id}: more than one result)');
        }
        questions[q.id] = q;
      case 'attempt':
        final a = RecordedAttempt.fromJson(j);
        if (attempts.containsKey(a.question)) {
          problems.add('DuplicateRecord(${a.question}: more than one attempt)');
        }
        attempts[a.question] = a;
      default:
        byQuestion
            .putIfAbsent(j['question']! as String, () => [])
            .add(Exchange.fromJson(j));
    }
  }
  for (final MapEntry(key: id, value: list) in byQuestion.entries) {
    list.sort((a, b) => a.sequence.compareTo(b.sequence));
    for (final (i, e) in list.indexed) {
      if (e.sequence != i) {
        problems.add(
          'ExchangeSequence($id: exchanges are numbered '
          '${list.map((e) => e.sequence).join(', ')}, expected 0 to '
          '${list.length - 1})',
        );
        break;
      }
    }
  }
  return CassetteData(
    header: header,
    exchanges: byQuestion,
    questions: questions,
    attempts: attempts,
    problems: problems,
  );
}

/// Why [data] cannot be replayed strictly: a missing or incomplete header,
/// duplicate records, misnumbered exchanges, exchanges without a role,
/// results without their split or starting spend, or exchanges and results
/// outside the recorded question list. Empty for a complete current-format
/// cassette. Older cassettes can still be re-derived with --reparse.
List<String> strictFormatProblems(CassetteData data) {
  final header = data.header;
  if (header == null) {
    return [
      'LegacyFormat(no cassette header; replay with --reparse to re-derive)',
      ...data.problems,
    ];
  }
  final problems = <String>[
    ...data.problems,
    if (header.benchmarkHash == null) 'MissingMetadata(benchmark_hash)',
    if (header.splits == null) 'MissingMetadata(splits)',
    if (header.capUsd == null) 'MissingMetadata(cap_usd)',
    for (final q in data.questions.values) ...[
      if (q.split == null) 'MissingMetadata(${q.id}: split)',
      if (q.startingSpentUsd == null)
        'MissingMetadata(${q.id}: starting_spent_usd)',
    ],
  ];
  final listed = header.questionIds?.toSet();
  if (listed == null) {
    problems.add('MissingMetadata(question_ids)');
  } else {
    for (final id
        in data.exchanges.keys.toSet().difference(listed).toList()..sort()) {
      problems.add(
        'UnlistedQuestion($id: ${data.exchanges[id]!.length} exchange(s) '
        'for a question not in question_ids)',
      );
    }
    for (final id
        in data.questions.keys.toSet().difference(listed).toList()..sort()) {
      problems.add(
        'UnlistedQuestion($id: result for a question not in question_ids)',
      );
    }
    for (final id in header.questionIds!) {
      if (!data.questions.containsKey(id)) {
        problems.add('MissingQuestionRecord($id: no recorded result)');
      }
    }
  }
  final roleless = data.exchanges.values
      .expand((list) => list)
      .where((e) => !e.hasExplicitRole)
      .length;
  if (roleless > 0) {
    problems.add(
      'LegacyFormat($roleless exchange(s) have no role; replay with '
      '--reparse to re-derive)',
    );
  }
  return problems;
}

/// Recorded exchanges per question from a cassette file.
Map<String, List<Exchange>> readCassette(File file) =>
    readCassetteData(file).exchanges;
