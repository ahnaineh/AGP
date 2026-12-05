import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'openrouter_model.dart';

typedef ClaudeProcess =
    Future<({int exitCode, String out, String err})> Function(
      List<String> args,
      String prompt,
    );

Future<({int exitCode, String out, String err})> _runClaude(
  List<String> args,
  String prompt,
) async {
  final installed = File(
    '${Platform.environment['HOME']}/.npm-global/bin/claude',
  );
  final executable = await installed.exists() ? installed.path : 'claude';
  final process = await Process.start(executable, args);
  try {
    final stdout = process.stdout.transform(utf8.decoder).join();
    final stderr = process.stderr.transform(utf8.decoder).join();
    process.stdin.write(prompt);
    final result = await Future.wait<Object?>([
      process.exitCode,
      stdout,
      stderr,
      process.stdin.close(),
    ]).timeout(openRouterAttemptTimeout);
    return (
      exitCode: result[0] as int,
      out: result[1] as String,
      err: result[2] as String,
    );
  } finally {
    process.kill();
  }
}

ChatTransport claudeCodeTransport({
  ClaudeProcess run = _runClaude,
}) => (body) async {
  final chat = jsonDecode(body) as Map<String, dynamic>;
  final messages = chat['messages'] as List;
  if ((chat['tools'] as List?)?.isNotEmpty == true ||
      messages.length != 1 ||
      messages.single is! Map ||
      messages.single['role'] != 'user' ||
      messages.single['content'] is! String) {
    return (
      status: 422,
      body: '{"error":"Claude Code expects one judge prompt"}',
    );
  }
  final prompt = (messages.single as Map)['content'] as String;
  try {
    final result = await run([
      '-p',
      '--model',
      chat['model'] as String,
      '--output-format',
      'json',
      '--tools',
      '',
      '--disable-slash-commands',
      '--strict-mcp-config',
      '--mcp-config',
      '{"mcpServers":{}}',
      '--setting-sources',
      '',
      '--safe-mode',
      '--no-session-persistence',
    ], prompt);
    Map<String, dynamic>? data;
    try {
      final decoded = jsonDecode(result.out);
      if (decoded is Map<String, dynamic>) data = decoded;
    } on FormatException {
      // CLI diagnostics can also appear as plain text.
    }
    final failure =
        result.exitCode != 0 ||
        data?['is_error'] == true ||
        data?['type'] != 'result' ||
        data?['subtype'] != 'success';
    if (failure) {
      final reason =
          "${data?['result'] ?? result.out}\n${data?['errors']}\n${result.err}";
      final unauthorized = RegExp(
        r'\b(?:http|api error:)\s*401\b|\b401 unauthorized\b|'
        r'authentication[_ ](?:error|required)|not (?:logged in|authenticated)|'
        r'unauthenticated|login required|auth_required|please (?:log|sign) in|'
        r'please run /login|(?:invalid|no) api key|invalid authentication',
        caseSensitive: false,
      ).hasMatch(reason);
      if (unauthorized) return (status: 401, body: '{}');
      final limited = RegExp(
        r'\b429\b|rate.limit|usage.limit|hit (your|the) .*limit|too many requests',
        caseSensitive: false,
      ).hasMatch(reason);
      return (
        status: limited ? 429 : 422,
        body: limited
            ? '{}'
            : '{"error":"Claude Code judge failed (exit ${result.exitCode})"}',
      );
    }
    final reply = data?['result'];
    if (reply is! String || reply.trim().isEmpty) {
      return (
        status: 422,
        body: '{"error":"Claude Code returned no judge text"}',
      );
    }
    final usage = data?['usage'];
    num? tokens(String key) =>
        usage is Map && usage[key] is num ? usage[key] as num : null;
    final uncached = tokens('input_tokens');
    final cached = tokens('cache_read_input_tokens');
    final writes = tokens('cache_creation_input_tokens');
    return (
      status: 200,
      body: jsonEncode(
        completionBody(
          reply,
          input: uncached == null
              ? null
              : uncached + (cached ?? 0) + (writes ?? 0),
          output: tokens('output_tokens'),
          cached: cached,
        ),
      ),
    );
  } on ProcessException {
    return (status: 422, body: '{"error":"Could not run the Claude Code CLI"}');
  } on FormatException {
    return (status: 422, body: '{"error":"Could not read Claude Code output"}');
  }
};
