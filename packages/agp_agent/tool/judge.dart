// The LLM judge and report summary shared by the evaluation tools.
import 'dart:convert';
import 'dart:io';

import 'package:agp_memory/agp_memory.dart';
import 'package:crypto/crypto.dart';
import 'package:genkit/genkit.dart';

import 'openrouter_model.dart';

/// Version of the grading rules: the judge prompt, the reply validation and
/// the verdict derivation below, and [scoreForVerdict]. Bump it whenever any
/// of them changes, so a grader change is never read as a system change.
/// Version 1 was the unvalidated parser that trusted the stated verdict.
const judgeRulesVersion = 2;

/// Who graded a row and under which rules; recorded with every grade.
Map<String, Object?> gradingFor(
  String judgeModel, {
  String provider = 'openrouter',
}) => {
  if (provider != 'openrouter') 'judge_provider': provider,
  'judge_model': judgeModel,
  'rules_version': judgeRulesVersion,
};

/// Fingerprint of [benchmark]'s corpus: every meeting and its transcript,
/// without the questions and labels that [Benchmark.hash] also covers.
String corpusHash(Benchmark benchmark) {
  final meetings = [...benchmark.meetings]
    ..sort((a, b) => a.meeting.id.compareTo(b.meeting.id));
  return sha256
      .convert(
        utf8.encode(
          jsonEncode([
            for (final m in meetings)
              {'meeting': m.meeting.toJson(), 'transcript': m.transcript},
          ]),
        ),
      )
      .toString();
}

// Benchmark data also reaches the logs and artifacts outside the transport.
Future<Benchmark> loadEvalBenchmark(
  Directory directory,
  bool Function(Object?) containsCredential,
) async {
  final Benchmark benchmark;
  try {
    benchmark = await Benchmark.load(
      directory,
      inspectSource: (value) {
        if (containsCredential(value)) {
          throw OpenRouterFailure(credentialInRequest);
        }
      },
    );
  } on FormatException catch (error) {
    if (containsCredential([error.message, error.source])) {
      throw OpenRouterFailure(credentialInRequest);
    }
    rethrow;
  }
  if (benchmarkHasCredential(benchmark, containsCredential)) {
    throw OpenRouterFailure(credentialInRequest);
  }
  return benchmark;
}

bool benchmarkHasCredential(
  Benchmark benchmark,
  bool Function(Object?) containsCredential,
) => containsCredential([
  benchmark.id,
  for (final m in benchmark.meetings) ...[
    m.meeting.toJson(),
    m.transcript,
    m.languages,
  ],
  for (final q in benchmark.questions) ...[
    q.id,
    q.query,
    q.category,
    q.split,
    q.evidence,
    q.requiredPropositions,
    q.forbiddenClaims,
    q.meetingIds?.toList(),
    q.queryLanguage,
    q.evidenceLanguages.toList(),
  ],
]);

const judgeErrorExitCode = 2;

double scoreForVerdict(String? verdict) => switch (verdict) {
  'correct' => 1.0,
  'partial' => 0.5,
  _ => 0.0,
};

Map<String, Object?> summarizeRows(
  List<Map<String, Object?>> rs, {
  bool legacyJudgeScores = false,
}) {
  final scores = [
    for (final row in rs)
      if (legacyJudgeScores)
        (row['score'] as num?)?.toDouble() ?? 0.0
      else if (row['score'] case final num score
          when !row.containsKey('judge_error'))
        score.toDouble(),
  ];
  int count(String v) =>
      rs.where((r) => (r['judgement'] as Map?)?['verdict'] == v).length;
  final g = rs.where((r) => r['grounded_citations'] != null).toList();
  final correct = count('correct');
  final assistantCost = _sumIfComplete(rs, 'assistant_cost_usd');
  final judgeCost = _sumIfComplete(rs, 'judge_cost_usd');
  final totalCost = _sumIfComplete(rs, 'cost_usd');
  final disagreements = rs.where((r) {
    final j = r['judgement'] as Map?;
    if (j == null) return false;
    if (j['verdict_disagreed'] case final bool d) return d;
    final stated = j['stated_verdict'];
    final derived = j['derived_verdict'] ?? j['verdict'];
    return stated != null && derived != null && stated != derived;
  }).length;
  return {
    'questions': rs.length,
    if (!legacyJudgeScores && scores.length != rs.length)
      'scored_questions': scores.length,
    'mean_score': scores.isEmpty
        ? (legacyJudgeScores || rs.isEmpty ? 0.0 : null)
        : scores.reduce((a, b) => a + b) / scores.length,
    'correct': correct,
    'partial': count('partial'),
    'incorrect': count('incorrect'),
    'failed_runs': rs.where((r) => r['status'] == 'failed').length,
    'judge_errors': rs.where((r) => r.containsKey('judge_error')).length,
    'judge_verdict_disagreements': disagreements,
    // Proof that semantic search ran: E5 query encodings across answers.
    'encoding_calls': rs.fold<int>(
      0,
      (sum, r) => sum + ((r['encoding_calls'] as int?) ?? 0),
    ),
    'grounded_citation_rate': g.isEmpty
        ? null
        : g.where((r) => r['grounded_citations'] == true).length / g.length,
    // Model time from the recorded exchanges (replays report the original).
    'model_latency_ms_p50': _percentile(rs, 'model_latency_ms', 0.5),
    'model_latency_ms_p95': _percentile(rs, 'model_latency_ms', 0.95),
    'assistant_cost_usd': assistantCost,
    'assistant_cost_usd_per_correct': assistantCost == null || correct == 0
        ? null
        : assistantCost / correct,
    'judge_cost_usd': judgeCost,
    'cost_usd': totalCost,
    // Combined assistant + judge cost per correct answer (legacy metric).
    'cost_usd_per_correct': totalCost == null || correct == 0
        ? null
        : totalCost / correct,
    // Requests that got no response; the costs above are known charges only.
    if (rowUnknownCharges(rs) case final unknown when unknown.isNotEmpty)
      'unknown_charges': unknown,
  };
}

/// Requests per role ("assistant", "judge") that got no response, summed
/// over [rs]; such a request may have been charged at an unknown price.
Map<String, int> rowUnknownCharges(Iterable<Map<String, Object?>> rs) {
  final total = <String, int>{};
  for (final r in rs) {
    for (final MapEntry(:key, :value)
        in ((r['unknown_charges'] as Map?) ?? const {}).entries) {
      total['$key'] = (total['$key'] ?? 0) + (value as num).toInt();
    }
  }
  return total;
}

double? _sumIfComplete(List<Map<String, Object?>> rs, String key) {
  if (rs.isEmpty) return 0.0;
  var total = 0.0;
  for (final r in rs) {
    final v = r[key];
    if (v is! num) return null;
    total += v.toDouble();
  }
  return total;
}

int? _percentile(List<Map<String, Object?>> rs, String key, double p) {
  final values = [for (final r in rs) ?(r[key] as int?)]..sort();
  if (values.isEmpty) return null;
  return values[((values.length - 1) * p).round()];
}

Future<Map<String, Object?>> judgeAnswer(
  Genkit ai,
  ModelRef<dynamic> model,
  BenchmarkQuestion q,
  String answer,
  List<String> cited,
) async {
  String numbered(List<String> items) => items.isEmpty
      ? '(none)'
      : [for (final (i, s) in items.indexed) '${i + 1}. $s'].join('\n');
  final prompt =
      '''
You grade answers from a meeting-memory assistant. Be strict and literal.

Question: ${q.query}
${q.expectAbstain ? 'Expected behaviour: the records do NOT contain this answer. A correct answer says it cannot find / the records do not say, without inventing facts.' : ''}
Required propositions (each must be clearly stated or directly implied by the answer):
${numbered(q.requiredPropositions)}
Forbidden claims (the answer must not assert these):
${numbered(q.forbiddenClaims)}

Answer to grade:
"""
$answer
"""

Transcript passages the answer cited (a fact stated here is supported, not invented; use them only to check for invention, never to fill in a missing proposition):
${cited.isEmpty ? '(none)' : [for (final c in cited) '"""\n$c\n"""'].join('\n')}

Reply with ONLY this JSON object:
{"propositions": [true|false per required proposition], "forbidden_violated": [true|false per forbidden claim], "abstained": true|false, "verdict": "correct"|"partial"|"incorrect", "notes": "one sentence"}
Verdict rules: "correct" = every required proposition satisfied and no forbidden claim asserted. "partial" = some but not all required propositions, and no forbidden claim. "incorrect" = otherwise, including any forbidden claim, an invented answer to an abstention question, or a refusal when the answer was required.''';
  final response = await ai.generate<Object?, dynamic>(
    model: model,
    messages: [
      Message(
        role: Role.user,
        content: [TextPart(text: prompt)],
      ),
    ],
  );
  // Genkit reports a failed model call on the response instead of throwing.
  if (response.cause case final Object cause) {
    if (cause is Exception) throw cause;
    if (cause is Error) throw cause;
    throw StateError('$cause');
  }
  return parseAndValidateJudgeReply(response.text, q);
}

/// Parses and validates a raw judge reply against [q]'s rubric, deriving the
/// authoritative verdict from `propositions`, `forbidden_violated`, and
/// `abstained`. Both `stated_verdict` and `derived_verdict` are recorded;
/// `verdict` is always `derived_verdict`.
Map<String, Object?> parseAndValidateJudgeReply(
  String raw,
  BenchmarkQuestion q,
) {
  final j = parseJudgeReply(raw);
  return validateJudgeObject(j, q);
}

/// Validates a decoded judge JSON object against [q]'s rubric and derives the
/// verdict from the rules. Throws [FormatException] on invalid field shapes.
Map<String, Object?> validateJudgeObject(
  Map<String, Object?> j,
  BenchmarkQuestion q,
) {
  final stated = j['verdict'];
  if (stated is! String ||
      !const {'correct', 'partial', 'incorrect'}.contains(stated)) {
    throw FormatException('Judge returned an invalid verdict: $stated');
  }
  final propositions = _requireBoolList(
    j['propositions'],
    field: 'propositions',
    expectedLength: q.requiredPropositions.length,
  );
  final forbiddenViolated = _requireBoolList(
    j['forbidden_violated'],
    field: 'forbidden_violated',
    expectedLength: q.forbiddenClaims.length,
  );
  final abstained = j['abstained'];
  if (abstained is! bool) {
    throw FormatException(
      'Judge field "abstained" must be a bool, got ${abstained.runtimeType}',
    );
  }
  final hasForbidden = forbiddenViolated.any((v) => v);
  final String derived;
  if (hasForbidden) {
    derived = 'incorrect';
  } else if (propositions.isEmpty) {
    derived = q.expectAbstain
        ? (abstained ? 'correct' : 'incorrect')
        : (abstained ? 'incorrect' : 'correct');
  } else if (q.expectAbstain && !abstained) {
    derived = 'incorrect';
  } else if (propositions.every((v) => v)) {
    derived = 'correct';
  } else if (propositions.any((v) => v)) {
    derived = 'partial';
  } else {
    derived = 'incorrect';
  }
  return {
    ...j,
    'propositions': propositions,
    'forbidden_violated': forbiddenViolated,
    'abstained': abstained,
    'stated_verdict': stated,
    'derived_verdict': derived,
    'verdict': derived,
    'verdict_disagreed': stated != derived,
  };
}

List<bool> _requireBoolList(
  Object? raw, {
  required String field,
  required int expectedLength,
}) {
  if (raw is! List) {
    throw FormatException(
      'Judge field "$field" must be a list of bools, got ${raw.runtimeType}',
    );
  }
  if (raw.length != expectedLength) {
    throw FormatException(
      'Judge field "$field" has ${raw.length} entries, expected $expectedLength',
    );
  }
  final out = <bool>[];
  for (var i = 0; i < raw.length; i++) {
    final item = raw[i];
    if (item is! bool) {
      throw FormatException(
        'Judge field "$field"[$i] must be a bool, got ${item.runtimeType} ($item)',
      );
    }
    out.add(item);
  }
  return out;
}

/// The first complete JSON object in a judge reply. Judges sometimes add a
/// note after the object (which may itself contain braces), so the object
/// ends at its matching brace, not at the last brace in the text.
Map<String, Object?> parseJudgeReply(String raw) {
  for (
    var start = raw.indexOf('{');
    start >= 0;
    start = raw.indexOf('{', start + 1)
  ) {
    var depth = 0;
    var inString = false, escaped = false;
    for (var i = start; i < raw.length; i++) {
      final c = raw[i];
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (c == '\\') {
          escaped = true;
        } else if (c == '"') {
          inString = false;
        }
        continue;
      }
      if (c == '"') {
        inString = true;
      } else if (c == '{') {
        depth++;
      } else if (c == '}' && --depth == 0) {
        try {
          return Map<String, Object?>.from(
            jsonDecode(raw.substring(start, i + 1)) as Map,
          );
        } on FormatException {
          break;
        }
      }
    }
  }
  throw const FormatException('Judge returned no JSON');
}
