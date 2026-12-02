// Renders one question's trajectory from an evaluation run as Markdown.
//
//   dart run tool/show_trace.dart --traces out.json.traces.jsonl.gz --id d016
//
// Shows the request, every model turn (text and tool calls), each tool
// result (shortened), the released answer with its checked citations, the
// evidence ledger's operations, and the judge's verdict.
import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';

void main(List<String> args) {
  final o =
      (ArgParser()
            ..addOption('traces', mandatory: true)
            ..addOption('id', mandatory: true)
            ..addOption('max-result', defaultsTo: '600'))
          .parse(args);
  final id = o.option('id')!;
  final maxResult = int.parse(o.option('max-result')!);
  final lines = const LineSplitter().convert(
    utf8.decode(gzip.decode(File(o.option('traces')!).readAsBytesSync())),
  );
  final trace = lines
      .where((l) => l.trim().isNotEmpty)
      .map((l) => jsonDecode(l) as Map<String, Object?>)
      .firstWhere(
        (t) => t['id'] == id,
        orElse: () => throw ArgumentError('No trace for $id'),
      );
  stdout.write(renderTrace(trace, maxResult: maxResult));
}

String renderTrace(Map<String, Object?> t, {int maxResult = 600}) {
  String cut(String s) => s.length <= maxResult
      ? s
      : '${s.substring(0, maxResult)}… (${s.length} chars)';
  final out = StringBuffer()
    ..writeln(
      '# Trace ${t['id']} (${t['category']}, ${t['split']}, ${t['system']})',
    )
    ..writeln()
    ..writeln('**Question:** ${t['query']}')
    ..writeln();
  final calls = (t['calls'] as List? ?? const []).cast<Map<String, Object?>>();
  final requests =
      (t['conversation'] ?? t['last_request_messages']) as Map? ?? const {};
  // Exchanges carry their role; older traces only had the model id.
  final firstModel = calls.isEmpty ? null : calls.first['model'];
  bool isAgent(Map<String, Object?> c) =>
      c['role'] == null ? c['model'] == firstModel : c['role'] == 'agent';
  final agentCalls = calls.where(isAgent).toList();
  final conversation =
      ((requests['agent'] ?? requests[firstModel]) as List? ?? const [])
          .cast<Map<String, Object?>>();

  // The conversation as the model last saw it. In single-retrieval runs the
  // first search is the host's, not a model decision.
  out
    ..writeln('## Conversation and tool calls')
    ..writeln();
  var hostSearch = t['system'] == 'single-retrieval';
  for (final m in conversation) {
    switch (m['role']) {
      case 'system':
        out.writeln(
          '- **System prompt** (${(m['content'] as String? ?? '').length} chars, not shown)',
        );
      case 'user':
        out.writeln('- **User:** ${cut(m['content'] as String? ?? '')}');
      case 'assistant':
        out.writeln(hostSearch ? '- **Host search**' : '- **Model**');
        hostSearch = false;
        if (m['content'] case final String text when text.trim().isNotEmpty) {
          out.writeln('  - says: ${cut(text)}');
        }
        for (final call in (m['tool_calls'] as List? ?? const [])) {
          final fn = (call as Map)['function'] as Map;
          out.writeln('  - calls `${fn['name']}` ${fn['arguments']}');
        }
      case 'tool':
        out.writeln('  - result: ${cut(m['content'] as String? ?? '')}');
    }
  }
  if (agentCalls.isNotEmpty) {
    final response = agentCalls.last['response'];
    final content = response is Map ? response['content'] : response;
    out.writeln('- **Final model reply:** ${cut('${content ?? '(none)'}')}');
  }
  out
    ..writeln()
    ..writeln('## Model calls')
    ..writeln();
  for (final c in calls) {
    out.writeln(
      '- #${c['seq']} ${c['role'] ?? c['model']}: ${c['status']}, '
      '${c['latency_ms']} ms, ${(c['usage'] as Map?)?['prompt_tokens'] ?? '?'} prompt tokens',
    );
  }
  final rejudgeCalls = (t['rejudge_calls'] as List? ?? const [])
      .map((e) => (e as Map).cast<String, Object?>())
      .toList();
  String? verdictSource;
  if (rejudgeCalls.isNotEmpty) {
    out
      ..writeln()
      ..writeln('## Rejudge calls')
      ..writeln();
    for (final (idx, rc) in rejudgeCalls.indexed) {
      final passNum = idx + 1;
      final subCalls = (rc['calls'] as List? ?? const [])
          .map((e) => (e as Map).cast<String, Object?>())
          .toList();
      final hash = rc['benchmark_hash'] as String?;
      final error = rc['error'] as String?;
      // Older traces did not record whether a re-grade succeeded; a 200
      // response says nothing about whether its reply passed validation.
      final succeeded = rc['succeeded'] as bool?;
      final hashNote = hash == null
          ? ''
          : ' (labels ${hash.length > 8 ? hash.substring(0, 8) : hash})';
      final statusNote = switch (succeeded) {
        true => 'succeeded',
        false => 'failed${error == null ? '' : ': $error'}',
        null => 'outcome not recorded${error == null ? '' : ': $error'}',
      };
      out.writeln('- **Rejudge #$passNum**$hashNote — $statusNote');
      for (final c in subCalls) {
        out.writeln(
          '  - #${c['seq']} ${c['role'] ?? c['model']}: ${c['status']}, '
          '${c['latency_ms']} ms, ${(c['usage'] as Map?)?['prompt_tokens'] ?? '?'} prompt tokens',
        );
      }
      if (succeeded == true && subCalls.isNotEmpty) {
        final lastCall = subCalls.last;
        verdictSource =
            'rejudge #$passNum call #${lastCall['seq']} (${lastCall['model'] ?? lastCall['role'] ?? 'judge'})';
      } else if (succeeded == null) {
        // It may or may not have replaced the earlier verdict.
        verdictSource =
            'unknown (rejudge #$passNum has no success metadata in this trace)';
      }
    }
  }
  if (verdictSource == null) {
    final initialJudgeCalls = calls.where((c) => !isAgent(c)).toList();
    if (initialJudgeCalls.isNotEmpty) {
      final lastJudge = initialJudgeCalls.last;
      verdictSource =
          'initial judge call #${lastJudge['seq']} (${lastJudge['model'] ?? lastJudge['role'] ?? 'judge'})';
    }
  }
  out
    ..writeln()
    ..writeln('## Released answer')
    ..writeln()
    ..writeln(
      '- Status: ${t['answer_status'] ?? 'none'}; failure: ${t['failure'] ?? 'none'}',
    )
    ..writeln('- Answer: ${t['answer'] ?? '(none)'}');
  final cited = (t['cited_text'] as List? ?? const []).cast<String>();
  final citations = (t['citations'] as List? ?? const []);
  for (final (i, c) in citations.indexed) {
    out.writeln(
      '- Citation ${i + 1}: `${jsonEncode(c)}`'
      '${i < cited.length ? '\n  > ${cut(cited[i]).replaceAll('\n', '\n  > ')}' : ''}',
    );
  }
  final outcome = (t['outcome'] as Map?) ?? const {};
  out
    ..writeln()
    ..writeln('## Budget and evidence ledger')
    ..writeln()
    ..writeln(
      '- Model calls ${outcome['model_calls']}, tool calls ${outcome['tool_calls']}, '
      'E5 encodings ${outcome['encoding_calls']}, recovered errors ${outcome['recovered_errors']}, '
      'peak context ${outcome['peak_context_characters']} chars',
    );
  for (final op in (t['run_trace'] as List? ?? const [])) {
    out.writeln('- ledger: ${jsonEncode(op)}');
  }
  final judgement = (t['judgement'] as Map?) ?? const {};
  final statedVerdict = judgement['stated_verdict'];
  final verdict = judgement['verdict'];
  final disagreementNote =
      statedVerdict != null && verdict != null && statedVerdict != verdict
      ? ', judge stated: $statedVerdict'
      : '';
  out
    ..writeln()
    ..writeln('## Judge')
    ..writeln()
    // A judge call that produced no valid verdict is not a verdict source.
    ..writeln(
      '- Verdict source: ${verdict == null ? 'none' : verdictSource ?? 'unknown'}',
    )
    ..writeln(
      '- Verdict: **${verdict ?? 'none'}** (score ${t['score']}$disagreementNote)',
    )
    ..writeln(
      '- Propositions met: ${judgement['propositions']}; forbidden claims made: ${judgement['forbidden_violated']}',
    )
    ..writeln('- Notes: ${judgement['notes'] ?? ''}');
  return out.toString();
}
