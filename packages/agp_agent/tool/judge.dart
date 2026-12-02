// The LLM judge and report summary shared by the evaluation tools.
import 'dart:convert';

import 'package:agp_memory/agp_memory.dart';
import 'package:genkit/genkit.dart';

Map<String, Object?> summarizeRows(List<Map<String, Object?>> rs) {
  int count(String v) =>
      rs.where((r) => (r['judgement'] as Map?)?['verdict'] == v).length;
  final g = rs.where((r) => r['grounded_citations'] != null).toList();
  return {
    'questions': rs.length,
    'mean_score': rs.isEmpty
        ? 0
        : rs.map((r) => r['score'] as double).reduce((a, b) => a + b) /
              rs.length,
    'correct': count('correct'),
    'partial': count('partial'),
    'incorrect': count('incorrect'),
    'failed_runs': rs.where((r) => r['status'] == 'failed').length,
    'judge_errors': rs.where((r) => r.containsKey('judge_error')).length,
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
    'cost_usd': _sum(rs, 'cost_usd'),
    // Every attempt's cost, failed and partial ones included.
    'cost_usd_per_correct': count('correct') == 0
        ? null
        : _sum(rs, 'cost_usd') / count('correct'),
  };
}

double _sum(List<Map<String, Object?>> rs, String key) =>
    rs.fold<double>(0, (sum, r) => sum + ((r[key] as num?) ?? 0));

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
  final raw = response.text;
  final start = raw.indexOf('{'), end = raw.lastIndexOf('}');
  if (start < 0 || end <= start) {
    throw const FormatException('Judge returned no JSON');
  }
  final j = Map<String, Object?>.from(
    jsonDecode(raw.substring(start, end + 1)) as Map,
  );
  if (!{'correct', 'partial', 'incorrect'}.contains(j['verdict'])) {
    throw const FormatException('Judge returned an invalid verdict');
  }
  return j;
}
