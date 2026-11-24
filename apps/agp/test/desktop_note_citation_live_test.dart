import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_evidence.dart';
import 'package:agp/desktop_note_evidence.dart';
import 'package:agp/main.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:http/testing.dart';

class _RealHttp extends HttpOverrides {}

void main() {
  final proofPath = Platform.environment['AGP_NOTE_TERRA_PROOF'];
  testWidgets(
    'Terra low cites the Amber Weir transcript and user note separately',
    skip: proofPath == null,
    timeout: const Timeout(Duration(minutes: 6)),
    (tester) async {
      const model = 'gpt-6.1-terra';
      const maxRequests = 8;
      const transcript =
          'Mira: The Amber Weir pressure test was completed on 14 May 2031.';
      const note =
          'I was at the Amber Weir test. The gauge failed and the team stopped the pressure test before completion.';
      const question =
          'What can we verify about when the Amber Weir pressure test was completed? '
          'Cite the transcript and any relevant user note separately, and identify what remains uncertain.';
      const meetingId = 'synthetic-amber-weir';
      const sourceId = 'synthetic-amber-test';
      final proof = File(proofPath!);
      final records = <Map<String, Object?>>[];
      final summary = <String, Object?>{
        'model': model,
        'effort': 'low',
        'case': 'Amber Weir pressure test',
        'request_cap': maxRequests,
        'requests': records,
      };
      void save() => proof.writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert(summary),
        flush: true,
      );

      // The fixture contains only the synthetic original, note, and question.
      late Directory workspace;
      late DesktopController desktop;
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.runAsync(() async {
        workspace = await Directory.systemTemp.createTemp('agp-terra-note-');
        desktop = await DesktopController.open(workspace);
        await desktop.importTranscript(
          meeting: Meeting(
            id: meetingId,
            title: 'Synthetic Amber Weir',
            startedAt: DateTime.utc(2031, 5, 14),
            timezone: 'UTC',
          ),
          sourceId: sourceId,
          revision: 1,
          text: transcript,
        );
        desktop.notes.applyCorrection(
          runId: 'synthetic-amber-note',
          meetingId: meetingId,
          text: note,
          passage: SourceRef(
            sourceId: sourceId,
            revision: 1,
            startUtf16: 0,
            endUtf16: transcript.length,
          ),
        );
        desktop.investigationTimeout = const Duration(minutes: 5);
        // Only the guarded transport below can access the real credential.
        desktop.configure(
          SessionProvider(LiveProvider.openai, model, 'OFFLINE-FIXTURE'),
        );
      });
      addTearDown(() async {
        await desktop.close();
        await workspace.delete(recursive: true);
      });
      await tester.pumpWidget(AgpApp(controller: desktop));
      await tester.enterText(
        find.widgetWithText(TextField, 'Ask a question or follow up'),
        question,
      );
      await tester.pump();
      await tester.runAsync(() async {
        final transport = IOClient(_RealHttp().createHttpClient(null));
        final endpoint = Uri.parse('https://api.openai.com/v1/responses');
        final key = File(Platform.environment['AGP_NOTE_TERRA_KEY_FILE']!)
            .readAsStringSync()
            .trim();
        final mock = MockClient((request) async {
          final payload = jsonDecode(request.body) as Map<String, dynamic>;
          if (records.length >= maxRequests) {
            summary['request_cap_reached'] = true;
            save();
            throw StateError('Synthetic live request cap reached');
          }
          if (request.url != endpoint ||
              request.method != 'POST' ||
              payload['model'] != model) {
            throw StateError('Synthetic live request outside fixture limits');
          }
          payload['reasoning'] = {
            ...?payload['reasoning'] as Map?,
            'effort': 'low',
          };
          payload['store'] = false;
          final body = jsonEncode(payload);
          final record = <String, Object?>{
            'request': records.length + 1,
            'body_bytes': utf8.encode(body).length,
            'included_note': request.body.contains(note),
            'included_note_offer': request.body.contains('offer_id\\":'),
          };
          records.add(record);
          save();
          final outgoing = http.Request('POST', endpoint)
            ..followRedirects = false
            ..headers.addAll({
              'content-type': 'application/json',
              'authorization': 'Bearer $key',
            })
            ..body = body;
          final response = await http.Response.fromStream(
            await transport.send(outgoing),
          );
          record['http'] = response.statusCode;
          final result = jsonDecode(response.body) as Map<String, dynamic>;
          record['model'] = result['model'];
          record['usage'] = result['usage'];
          record['status'] = result['status'];
          record['tool_calls'] = [
            for (final item in result['output'] as List? ?? const [])
              if (item is Map && item['type'] == 'function_call') item['name'],
          ];
          record['model_text'] = [
            for (final item in result['output'] as List? ?? const [])
              if (item is Map && item['type'] == 'message')
                for (final part in item['content'] as List? ?? const [])
                  if (part is Map && part['type'] == 'output_text')
                    part['text'],
          ];
          save();
          return response;
        });

        final done = Completer<void>();
        void changed() {
          if (!desktop.busy && desktop.turns.isNotEmpty && !done.isCompleted) {
            done.complete();
          }
        }

        desktop.addListener(changed);
        final clock = Stopwatch()..start();
        try {
          await http.runWithClient(() async {
            await tester.tap(find.text('Send'));
            await done.future.timeout(const Duration(minutes: 5, seconds: 15));
          }, () => mock);
          final turn = desktop.turns.single;
          summary.addAll({
            'elapsed_ms': clock.elapsedMilliseconds,
            'status': turn.status.name,
            'reason': turn.reason,
            'answer': turn.answer,
          });
          save();
        } finally {
          desktop.removeListener(changed);
          mock.close();
          transport.close();
        }
      });
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
      final saved = desktop.turns.single.answer;
      await tester.runAsync(() async {
        await desktop.close();
        desktop = await DesktopController.open(workspace);
        final turn = desktop.turns.single;
        expect(turn.answer, saved);
        expect(turn.status, RunStatus.succeeded, reason: turn.reason);
        final answer = turn.answer!;
        final source = SourceRef.fromJson(
          (answer['evidence'] as List).single as Map<String, dynamic>,
        );
        final original = await readSavedExcerpt(desktop.memory, source);
        final citation = turn.noteCitations.single;
        expect(source.sourceId, sourceId);
        expect(original.excerpt.text, transcript);
        expect(citation.author, 'user');
        expect(readSavedNote(desktop.notes, citation).text, note);
        summary['after_reopen'] = {
          'original': original.excerpt.toJson(),
          'note': citation.toJson(),
          'note_text': note,
        };
        save();
        desktop.notes.edit(meetingId, citation.noteId, 'Synthetic revision');
        expect(
          readSavedNote(desktop.notes, citation).unavailable,
          contains('edited'),
        );
        desktop.notes.delete(meetingId, citation.noteId);
        expect(
          readSavedNote(desktop.notes, citation).unavailable,
          contains('unavailable'),
        );
        summary['old_note_revision_after_edit_and_delete'] = 'unavailable';
        save();
        final text = answer['text'] as String;
        expect(text, contains('Original excerpt:'));
        expect(text, contains('User note: “$note”'));
        expect(text, contains('couldn’t verify'));
        summary['passed'] = true;
        save();
      });
    },
  );
}
