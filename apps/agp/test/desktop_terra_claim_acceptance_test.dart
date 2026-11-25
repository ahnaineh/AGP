import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_evidence.dart';
import 'package:agp/main.dart' show DesktopShell;
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:http/testing.dart';

import '../../../packages/agp_agent/test/support/writer_handoff.dart';

typedef _Json = Map<String, dynamic>;

class _RealHttp extends HttpOverrides {}

void main() {
  final env = Platform.environment;
  final fixture = env['AGP_TERRA_FIXTURE'];
  final out = env['AGP_TERRA_OUTPUT'];
  final effort = env['AGP_TERRA_EFFORT'];
  final credentialFile = env['AGP_TERRA_CREDENTIAL_FILE'];
  if (fixture == null || out == null || credentialFile == null) {
    test('live Terra acceptance is opt-in', () {}, skip: true);
    return;
  }
  if (effort != 'low' && effort != 'medium') {
    throw StateError('Expected the low or medium Terra effort');
  }
  final cases = (jsonDecode(File(fixture).readAsStringSync()) as List)
      .cast<_Json>();
  for (final row in cases) {
    final id = row['id'] as String;
    if (env['AGP_TERRA_CASE'] case final only? when only != id) continue;
    testWidgets('Terra $effort Desktop Send: $id', (tester) async {
      final traces = File('$out/$id.jsonl');
      expect(traces.existsSync(), isFalse);
      void record(_Json row) => traces.writeAsStringSync(
        '${jsonEncode(row)}\n',
        mode: FileMode.append,
      );
      final originals = <String, String>{};
      late Directory workspace;
      late DesktopController desktop;
      await tester.runAsync(() async {
        workspace = await Directory(out).createTemp('$id-');
        desktop = await DesktopController.open(workspace);
        for (final (index, item)
            in (row['sources'] as List).cast<_Json>().indexed) {
          final source = item['id'] as String;
          final body = item['text'] as String;
          originals[source] = body;
          await desktop.importTranscript(
            meeting: Meeting(
              id: 'synthetic-$source',
              title: item['title'] as String,
              startedAt: DateTime.utc(2031, 5, index + 1),
              timezone: 'UTC',
            ),
            sourceId: source,
            revision: 1,
            text: body,
          );
        }
        desktop.configure(
          SessionProvider(LiveProvider.openai, 'gpt-6.1-terra', 'fixture'),
        );
      });
      var closed = false;
      addTearDown(() async {
        if (!closed) await tester.runAsync(desktop.close);
      });
      await tester.pumpWidget(
        MaterialApp(home: DesktopShell(controller: desktop)),
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Ask a question or follow up'),
        row['question'] as String,
      );
      await tester.pump();
      await tester.runAsync(() async {
        final transport = IOClient(_RealHttp().createHttpClient(null));
        final clock = Stopwatch()..start();
        final key = File(credentialFile).readAsStringSync().trim();
        var calls = 0;
        final client = MockClient((incoming) async {
          final payload = jsonDecode(incoming.body) as _Json;
          final url = Uri.parse('https://api.openai.com/v1/responses');
          if (incoming.url != url ||
              payload['model'] != 'gpt-6.1-terra' ||
              payload['store'] != false ||
              payload['max_output_tokens'] != 2048 ||
              ++calls > 10) {
            throw StateError('Unexpected live dispatch');
          }
          payload['reasoning'] = {
            ...?payload['reasoning'] as Map<String, dynamic>?,
            'effort': effort,
          };
          final outboundBody = jsonEncode(payload);
          record({
            'phase': 'dispatch',
            'endpoint': url.toString(),
            'effort': effort,
            'body_bytes': utf8.encode(outboundBody).length,
            'direct_enabled': const bool.fromEnvironment(
              'AGP_TRIAL_DIRECT_LOOKUP',
            ),
            'tool_names': [
              for (final tool
                  in (payload['tools'] as List? ?? []).cast<_Json>())
                tool['name'],
            ],
            'call': calls,
            ..._evidenceTrace(payload),
          });
          final outbound = http.Request('POST', url)
            ..followRedirects = false
            ..headers['content-type'] = 'application/json'
            ..headers['authorization'] = 'Bearer $key'
            ..body = outboundBody;
          final http.Response response;
          try {
            response = await http.Response.fromStream(
              await transport
                  .send(outbound)
                  .timeout(const Duration(seconds: 70)),
            ).timeout(const Duration(seconds: 15));
          } on Object catch (error) {
            record({
              'phase': 'transport_error',
              'call': calls,
              'error_type': error.runtimeType.toString(),
            });
            rethrow;
          }
          final decoded = jsonDecode(response.body);
          if (decoded is! _Json) {
            record({
              'phase': 'response',
              'call': calls,
              'http': response.statusCode,
            });
            throw StateError('Non-object provider reply');
          }
          final result = decoded;
          final output = <_Json>[];
          for (final part in (result['output'] as List? ?? []).cast<_Json>()) {
            if (part['type'] == 'message') {
              for (final chunk in (part['content'] as List).cast<_Json>()) {
                if (chunk['type'] == 'output_text') {
                  output.add({'draft': chunk['text']});
                }
              }
            } else if (part['type'] == 'function_call') {
              output.add({
                'tool': part['name'],
                'arguments': part['arguments'],
              });
            }
          }
          record({
            'phase': 'response',
            'call': calls,
            'http': response.statusCode,
            'model': result['model'],
            'usage': result['usage'],
            'error': (result['error'] as _Json?)?['code'],
            'output': output,
          });
          return response;
        });
        try {
          await http.runWithClient(() async {
            await tester.tap(find.widgetWithText(FilledButton, 'Send'));
            while (desktop.busy || desktop.turns.isEmpty) {
              if (clock.elapsed > const Duration(seconds: 100)) {
                throw StateError('Desktop Send did not settle');
              }
              await Future<void>.delayed(const Duration(milliseconds: 40));
            }
          }, () => client);
        } finally {
          client.close();
          transport.close();
        }
        final turn = desktop.turns.single;
        final answer = turn.answer;
        record({
          'phase': 'published',
          'status': turn.status.name,
          'reason': turn.reason,
          'text': answer?['text'],
          'evidence': answer?['evidence'],
          'calls': calls,
          'elapsed_ms': clock.elapsedMilliseconds,
        });
        await desktop.close();
        closed = true;
        final reopened = await DesktopController.open(workspace);
        try {
          expect(reopened.turns.single.answer, answer);
          expect(reopened.turns.single.status, turn.status);
          final refs = (answer?['evidence'] as List? ?? []).cast<_Json>();
          final verified = <_Json>[];
          for (final wire in refs) {
            final ref = SourceRef.fromJson(wire);
            final exact = await readSavedExcerpt(reopened.memory, ref);
            expect(ref.revision, 1);
            expect(
              exact.excerpt.text,
              originals[ref.sourceId]!.substring(
                ref.startUtf16!,
                ref.endUtf16!,
              ),
            );
            verified.add({'source': wire, 'text': exact.excerpt.text});
          }
          record({'phase': 'restart', 'matched': true, 'citations': verified});
        } finally {
          await reopened.close();
        }
      });
      await tester.pumpWidget(const SizedBox.shrink());
    }, timeout: const Timeout(Duration(minutes: 2)));
  }
}

_Json _evidenceTrace(_Json payload) {
  final opened = <Object?>[];
  final offers = <Object?>[];
  for (final item in (payload['input'] as List).cast<_Json>()) {
    if (item['type'] == 'function_call_output') {
      final output = jsonDecode(item['output'] as String);
      if (output is! _Json) continue;
      if (output['hits'] case final List<Object?> hits) opened.addAll(hits);
      if (output.containsKey('citation_handle')) opened.add(output);
      if (output.containsKey('excerpts')) {
        final handoff = readWriterHandoff(output);
        offers.add({
          'excerpts': handoff['excerpts'],
          'statements': handoff['statements'],
          'progress': handoff['progress'],
        });
      }
    } else if (item['role'] == 'user' &&
        (item['content'] as String).startsWith('{')) {
      final task = jsonDecode(item['content'] as String) as _Json;
      if (task['untrustedDirectLookup'] case final _Json direct) {
        final handoff = readWriterHandoff(direct);
        opened.addAll((handoff['excerpts'] as List?) ?? []);
        offers.add({...handoff, 'direct': true});
      }
      for (final field in [
        'untrustedInitialSearch',
        'untrustedNotebookOriginal',
      ]) {
        if (task[field] case final _Json initial) {
          opened.addAll(initial['hits'] as List? ?? [initial]);
        }
      }
    }
  }
  return {'opened': opened, 'offered': offers};
}
