// Live eval for Heads Up calendar_event actions. Not part of `flutter test`.
//
//   cd apps/agp
//   OPENROUTER_API_KEY=... HEADS_UP_EVAL_MODEL=openai/<model> \
//   HEADS_UP_EVAL_UPSTREAM=openai \
//   HEADS_UP_EVAL_SPEND_CAP=0.50 \
//   flutter test tool/heads_up_calendar_eval_test.dart
//
// Sends each case from eval/heads_up/calendar_cases.json through the real
// Heads Up prompt and host validation, then scores the stored structured args.
// The report goes to HEADS_UP_EVAL_OUTPUT (default: build/heads_up_eval.json).
// Requests stop once provider-reported cost reaches the spend cap; a response
// without a reported cost is charged HEADS_UP_EVAL_UNKNOWN_COST (default 0.02).
// HEADS_UP_EVAL_UPSTREAM is the OpenRouter provider pin the app requires.
// A provider failure or the spend cap fails the case and the test.
import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_heads_up.dart';
import 'package:agp/desktop_heads_up_actions.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

final class _CappedClient extends http.BaseClient {
  _CappedClient(this.cap, this.unknownCost);
  final double cap;
  final double unknownCost;
  final _inner = http.Client();
  double spent = 0;
  int requests = 0;

  bool get exhausted => spent + unknownCost > cap;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (exhausted) throw StateError('Spend cap reached.');
    final response = await _inner.send(request);
    final bytes = await response.stream.toBytes();
    requests++;
    var cost = unknownCost;
    try {
      if (jsonDecode(utf8.decode(bytes)) case {
        'usage': {'cost': final num reported},
      }) {
        cost = reported.toDouble();
      }
    } on FormatException {
      // Charged as unknown.
    }
    spent += cost;
    return http.StreamedResponse(
      Stream.value(bytes),
      response.statusCode,
      headers: response.headers,
      request: response.request,
      reasonPhrase: response.reasonPhrase,
    );
  }
}

bool _matches(Map<String, Object?> event, Map<String, dynamic> want) {
  final title = (event['title'] as String).toLowerCase();
  final words = (want['title_has'] as List?)?.cast<String>() ?? const [];
  return event['start'] == want['start'] &&
      event['time_zone'] == want['time_zone'] &&
      (words.isEmpty || words.any((w) => title.contains(w.toLowerCase())));
}

/// The OpenRouter route from the eval environment variables.
SessionProvider evalRoute(Map<String, String> env) => SessionProvider(
  LiveProvider.openrouter,
  env['HEADS_UP_EVAL_MODEL'] ?? '',
  env['OPENROUTER_API_KEY'] ?? '',
  upstream: env['HEADS_UP_EVAL_UPSTREAM'],
);

/// Sends one case's turns through Heads Up and scores the stored actions.
/// A failed provider request fails the case.
Future<Map<String, Object?>> runEvalCase(
  Map<String, dynamic> c, {
  required SessionProvider route,
  required http.Client client,
  required String meeting,
  required String zone,
}) async {
  final workspace = Directory.systemTemp.createTempSync('heads-up-eval-');
  final detector = DesktopHeadsUp(
    workspace,
    connection: () => route,
    client: client,
  );
  try {
    detector.setEnabled(true);
    detector.setTimeZone(zone);
    final turns = (c['turns'] as List).cast<String>();
    for (final (i, text) in turns.indexed) {
      detector.acceptFinalizedTurns([
        (
          meetingId: meeting,
          track: 'microphone',
          epoch: 'initial',
          connection: 1,
          speaker: 'Speaker ${i % 2 + 1}',
          startMs: i * 6000,
          endMs: i * 6000 + 5000,
          text: text,
        ),
      ]);
      await detector.drain();
    }
    // Only completed checks count; a failed request is not "quiet".
    final checks = detector.metrics(meeting);
    final failures = [
      if (checks.length != turns.length) 'incomplete_checks',
      for (final row in checks)
        if (!const {'quiet', 'duplicate', 'published'}.contains(row['outcome']))
          row['outcome'],
    ];
    final items = detector.items(meeting);
    final events = [
      for (final item in items)
        if (item.history.last.action case (
          name: calendarEventAction,
          :final args,
        ))
          args ?? {'title': item.history.last.title, 'invalid': true},
    ];
    final expected = (c['expect'] as List).cast<Map<String, dynamic>>();
    final allowed = (c['allow'] as List? ?? const [])
        .cast<Map<String, dynamic>>();
    final unmatched = [...events];
    var pass = failures.isEmpty;
    for (final want in expected) {
      final hit = unmatched.where((e) => _matches(e, want)).firstOrNull;
      if (hit == null) pass = false;
      unmatched.remove(hit);
    }
    if (unmatched.any((e) => !allowed.any((want) => _matches(e, want)))) {
      pass = false;
    }
    return {
      'id': c['id'],
      'pass': pass,
      'expected': expected,
      'events': events,
      'other_items': [
        for (final item in items)
          if (item.history.last.action == null)
            {
              'kind': item.history.last.kind.name,
              'title': item.history.last.title,
            },
      ],
      'issue': detector.issue,
      'provider_failures': failures,
    };
  } finally {
    detector.dispose();
    workspace.deleteSync(recursive: true);
  }
}

void main() {
  final env = Platform.environment;
  final key = env['OPENROUTER_API_KEY'] ?? '';
  final model = env['HEADS_UP_EVAL_MODEL'] ?? '';
  final upstream = env['HEADS_UP_EVAL_UPSTREAM'] ?? '';
  final skip = key.isEmpty || model.isEmpty || upstream.isEmpty
      ? 'Set OPENROUTER_API_KEY, HEADS_UP_EVAL_MODEL and '
            'HEADS_UP_EVAL_UPSTREAM to run the live eval.'
      : null;

  test('Heads Up calendar_event live eval', skip: skip, () async {
    // A widget binding would replace real HTTP with a stub.
    HttpOverrides.global = null;
    final fixture = jsonDecode(
      File('../../eval/heads_up/calendar_cases.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    final client = _CappedClient(
      double.parse(env['HEADS_UP_EVAL_SPEND_CAP'] ?? '0.50'),
      double.parse(env['HEADS_UP_EVAL_UNKNOWN_COST'] ?? '0.02'),
    );
    final route = evalRoute(env);
    final started = DateTime.parse(fixture['meeting_started_at'] as String);
    final results = <Map<String, Object?>>[];
    for (final (n, raw) in (fixture['cases'] as List).indexed) {
      final c = raw as Map<String, dynamic>;
      if (client.exhausted) {
        results.add({'id': c['id'], 'pass': false, 'error': 'spend_cap'});
        continue;
      }
      results.add(
        await runEvalCase(
          c,
          route: route,
          client: client,
          meeting:
              'capture-${started.microsecondsSinceEpoch}-${n.toRadixString(16)}',
          zone: fixture['user_time_zone'] as String,
        ),
      );
    }
    final passed = results.where((r) => r['pass'] == true).length;
    final report = {
      'model': model,
      'ran_at': DateTime.now().toUtc().toIso8601String(),
      'passed': passed,
      'cases': results.length,
      'requests': client.requests,
      'spent_usd_estimate': client.spent,
      'results': results,
    };
    final output = File(
      env['HEADS_UP_EVAL_OUTPUT'] ?? p.join('build', 'heads_up_eval.json'),
    )..parent.createSync(recursive: true);
    output.writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert(report),
    );
    // ignore: avoid_print
    print(
      'Heads Up calendar eval: $passed/${results.length} passed, '
      '${client.requests} requests, ~\$${client.spent.toStringAsFixed(4)}. '
      'Report: ${output.path}',
    );
    expect(
      [
        for (final r in results)
          if (r['error'] != null ||
              (r['provider_failures'] as List?)?.isNotEmpty == true)
            r['id'],
      ],
      isEmpty,
      reason: 'Provider failures or the spend cap stopped these cases.',
    );
  }, timeout: const Timeout(Duration(minutes: 10)));
}
