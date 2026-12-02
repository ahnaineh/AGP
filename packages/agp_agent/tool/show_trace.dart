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
  final requests = (t['last_request_messages'] as Map?) ?? const {};
  final agentModel = calls.isEmpty ? null : calls.first['model'];
  final conversation = ((requests[agentModel] as List?) ?? const [])
      .cast<Map<String, Object?>>();
  final agentCalls = calls.where((c) => c['model'] == agentModel).toList();

  out.writeln('## Model turns and tool calls');
  out.writeln();
  var turn = 0;
  for (final m in conversation) {
    switch (m['role']) {
      case 'system':
        out.writeln(
          '- **System prompt** (${(m['content'] as String? ?? '').length} chars, not shown)',
        );
      case 'user':
        out.writeln('- **User:** ${cut(m['content'] as String? ?? '')}');
      case 'assistant':
        turn++;
        final c = turn <= agentCalls.length ? agentCalls[turn - 1] : null;
        final meta = c == null
            ? ''
            : ' (${c['latency_ms']} ms, ${(c['usage'] as Map?)?['prompt_tokens']} prompt tokens)';
        out.writeln('- **Model turn $turn$meta**');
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
  if (agentCalls.length > turn) {
    final last = agentCalls.last;
    final response = (last['response'] as Map?) ?? const {};
    out.writeln(
      '- **Model turn ${turn + 1}, final** (${last['latency_ms']} ms): '
      '${cut('${response['content'] ?? ''}')}',
    );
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
  out
    ..writeln()
    ..writeln('## Judge')
    ..writeln()
    ..writeln(
      '- Verdict: **${judgement['verdict'] ?? 'none'}** (score ${t['score']})',
    )
    ..writeln(
      '- Propositions met: ${judgement['propositions']}; forbidden claims made: ${judgement['forbidden_violated']}',
    )
    ..writeln('- Notes: ${judgement['notes'] ?? ''}');
  return out.toString();
}
