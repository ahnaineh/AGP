import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:a2ui_flutter/a2ui_flutter.dart';
import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_evidence.dart';
import 'package:agp/main.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../../packages/agp_agent/test/support/writer_handoff.dart';

typedef _Json = Map<String, dynamic>;
const _model = 'gpt-6.1-terra';

void main() {
  final fixture = jsonDecode(
    File('test/fixtures/terra_chart_replay.json').readAsStringSync(),
  ) as _Json;
  for (final (name, numbered, meeting, control) in [
    ('exact frozen source', true, true, null),
    ('numbered speaker only', true, false, null),
    ('meeting phrase only', false, true, null),
    ('count-only named baseline', false, false, null),
    ('wrong count', true, true, 'count'),
    ('unknown source', true, true, 'source'),
  ]) {
    testWidgets('recorded Terra chart replay: $name', (tester) async {
      tester.view.physicalSize = const Size(1150, 1020);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final workspace = Directory.systemTemp.createTempSync('terra-chart-');
      late DesktopController desktop;
      addTearDown(() async {
        await desktop.close();
        workspace.deleteSync(recursive: true);
      });
      final quotes = <String>[];
      final refs = <SourceRef>[];
      final sources = (fixture['sources'] as List).cast<_Json>();
      final expected = (fixture['expected_spans'] as List).cast<_Json>();
      await tester.runAsync(() async {
        desktop = await DesktopController.open(workspace);
        for (final (index, source) in sources.indexed) {
          final id = source['id'] as String;
          var quote = source['text'] as String;
          if (!numbered) {
            quote = quote.replaceFirst(
              'Speaker ${index + 1}',
              ['Jo', 'Kai'][index],
            );
          }
          if (!meeting) {
            quote = quote.replaceFirst(
              'At this Saffron Lantern triage we',
              'We',
            );
          }
          quotes.add(quote);
          final span = numbered && meeting
              ? expected[index]
              : {...expected[index], 'end_utf16': quote.length};
          expect(quote.length, span['end_utf16']);
          refs.add(SourceRef.fromJson(span));
          await desktop.importTranscript(
            meeting: Meeting(
              id: id,
              title: source['title'] as String,
              startedAt: DateTime.parse('${source['date']}T12:00:00Z'),
              timezone: 'UTC',
            ),
            sourceId: id,
            revision: 1,
            text: quote,
          );
        }
        desktop.configure(
          SessionProvider(LiveProvider.openai, _model, 'OFFLINE-ONLY'),
        );
      });

      final replay = _Replay(
        fixture,
        quotes,
        meetingPhrase: meeting,
        control: control,
      );
      final client = MockClient(replay.send);
      addTearDown(client.close);
      await tester.pumpWidget(AgpApp(controller: desktop));
      await tester.enterText(
        find.widgetWithText(TextField, 'Ask a question or follow up'),
        meeting ? fixture['question'] as String : 'Chart the open tickets',
      );
      await tester.pump();
      await tester.runAsync(() async {
        final clock = Stopwatch()..start();
        await http.runWithClient(() async {
          await tester.tap(find.widgetWithText(FilledButton, 'Send'));
          while (desktop.busy || desktop.turns.isEmpty) {
            if (clock.elapsed > const Duration(seconds: 25)) {
              throw TimeoutException('Desktop Send did not settle');
            }
            await Future<void>.delayed(const Duration(milliseconds: 25));
          }
        }, () => client);
      });
      await tester.pumpAndSettle();
      expect(replay.requests, 4);
      expect(replay.effort, [null, null, null, null]);
      final answer = desktop.turns.single;
      expect(answer.status, RunStatus.succeeded, reason: answer.reason);
      expect(answer.answer!['text'], contains('17 open tickets'));
      expect(answer.answer!['text'], contains('9 open tickets'));
      expect(
        answer.answer!['evidence'],
        unorderedEquals(refs.map((ref) => ref.toJson())),
      );
      expect(
        find.byType(A2uiSurface),
        control == null ? findsOneWidget : findsNothing,
        reason: 'Saved presentation: ${answer.presentation?.toJson()}',
      );
      if (control == null) {
        expect(find.text('17'), findsOneWidget);
        expect(find.text('9'), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        await desktop.close();
        desktop = await DesktopController.open(workspace);
        final saved = desktop.turns.single;
        expect(saved.answer, answer.answer);
        for (final (index, ref) in refs.indexed) {
          final original = await readSavedExcerpt(desktop.memory, ref);
          expect(original.excerpt.text, quotes[index]);
        }
        if (control == null) {
          final presentation = saved.presentation!;
          expect(presentation.kind, AnswerPresentationKind.chart);
          expect(presentation.rows.map((row) => row.value), ['17', '9']);
          expect(presentation.rows.map((row) => row.quote), quotes);
          expect(
            presentation.rows.map((row) => row.source.toJson()),
            refs.map((ref) => ref.toJson()),
          );
        } else {
          expect(saved.presentation, isNull);
        }
      });
      await tester.pumpWidget(AgpApp(controller: desktop));
      await tester.pumpAndSettle();
      expect(
        find.byType(A2uiSurface),
        control == null ? findsOneWidget : findsNothing,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}

class _Replay {
  _Replay(
    _Json recording,
    this.quotes, {
    required this.meetingPhrase,
    this.control,
  }) : replies = (recording['responses'] as List).cast<_Json>();

  final List<_Json> replies;
  final List<String> quotes;
  final bool meetingPhrase;
  final String? control;
  final effort = <Object?>[];
  int requests = 0;

  Future<http.Response> send(http.Request request) async {
    final phase = requests++;
    expect(phase, lessThan(replies.length));
    expect(request.url.toString(), 'https://api.openai.com/v1/responses');
    final body = jsonDecode(request.body) as _Json;
    expect(body['model'], _model);
    effort.add(body['reasoning']);
    final input = (body['input'] as List).cast<_Json>();
    final recorded = replies[phase];
    _Json toolOutput() => jsonDecode(
      input.lastWhere(
        (item) => item['type'] == 'function_call_output',
      )['output'] as String,
    ) as _Json;
    final _Json output;
    if (phase < 2) {
      var arguments = recorded['arguments'] as String;
      if (!meetingPhrase) {
        // The count-only control omits the original search phrase.
        final search = jsonDecode(arguments) as _Json;
        search['query'] = 'open tickets';
        arguments = jsonEncode(search);
      }
      output = {
        'type': 'function_call',
        'status': 'completed',
        'name': recorded['tool'],
        'call_id': 'recorded-$phase',
        'arguments': arguments,
      };
    } else {
      final payload = jsonDecode(recorded['text'] as String) as _Json;
      if (phase == 2) {
        // Search IDs are per run. Rebind only the captured handle list.
        payload['evidence'] = [
          for (final hit in (toolOutput()['hits'] as List).cast<_Json>())
            hit['passage_id'],
        ];
      } else {
        final offers = (readWriterHandoff(toolOutput())['statements'] as List)
            .cast<_Json>();
        final rows = (payload['presentation']['rows'] as List).cast<_Json>();
        for (final (index, row) in rows.indexed) {
          final offer = offers.singleWhere(
            (offered) => offered['text'] == quotes[index],
          );
          row['id'] = offer['id'];
          payload['claims'][index]['evidence'] = [offer['id']];
        }
        if (control == 'count') rows.last['value'] = '80';
        if (control == 'source') rows.last['id'] = 'not-offered';
      }
      output = {
        'type': 'message',
        'role': 'assistant',
        'status': 'completed',
        'content': [
          {'type': 'output_text', 'text': jsonEncode(payload)},
        ],
      };
    }
    return http.Response(
      jsonEncode({
        'model': _model,
        'status': 'completed',
        'output': [output],
      }),
      200,
    );
  }
}
