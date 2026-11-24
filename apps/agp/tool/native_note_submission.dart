// Test-only AOT entrypoint. It runs the shipped notebook and GTK runner with
// private synthetic capture and deterministic note suggestion transport.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_capture_host.dart';
import 'package:agp/desktop_controller.dart';
import 'package:agp/main.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

const raw = 'we needs send report before noon';
const revision = 'We need to send the report before noon.';
const transcript = 'Mira: We need to send the report before noon.';

Future<void> main() async {
  final evidence = Platform.environment['AGP_NATIVE_NOTE_REPLAY'];
  if (evidence == null ||
      Platform.environment['PIPEWIRE_REMOTE'] != 'agp-desktop-test') {
    throw StateError('Start this fixture on the isolated synthetic desktop.');
  }
  var requests = 0;
  await http.runWithClient(
    () async {
      WidgetsFlutterBinding.ensureInitialized();
      final support = await getApplicationSupportDirectory();
      final desktop = await DesktopController.open(
        Directory(p.join(support.path, 'workspace-v1')),
      );
      desktop.configure(
        SessionProvider(LiveProvider.openai, 'gpt-6.1-terra', 'SYNTHETIC'),
      );
      final seeded = <String>{};
      Future<void> finalizeFixtureTranscript() async {
        desktop.captureTimelineChanged();
        for (final capture in desktop.notes.captures) {
          if (capture.open || !seeded.add(capture.id)) continue;
          for (final note in desktop.notes.list(capture.id)) {
            final offset = note.milliseconds;
            if (note.text != raw || offset == null || note.anchorUnavailable) {
              continue;
            }
            final source =
                'asr/${capture.id}/${note.track}/${note.epoch}/synthetic/0/0';
            await desktop.memory.ingestMeetingSource(
              Meeting(
                id: capture.id,
                title: 'Native replay',
                startedAt: capture.startedAt,
                timezone: 'UTC',
              ),
              SourceInput(
                eventId: 'native-note-${capture.id}',
                sourceId: source,
                revision: 1,
                kind: SourceKind.transcript,
                content: transcript,
                meetingId: capture.id,
                recordedAt: capture.startedAt,
                ingestedAt: DateTime.now(),
                finalized: true,
                startMs: offset,
                endMs: offset + 1000,
              ),
            );
            await desktop.recordSavedTranscriptWindow(source, 1);
            break;
          }
        }
      }

      final capture = await DesktopCaptureHost.open(
        desktop.directory,
        notes: desktop.notes,
        onLifecycle: () => unawaited(finalizeFixtureTranscript()),
      );
      runApp(AgpApp(controller: desktop, capture: capture));
    },
    () => MockClient((request) async {
      final wire = jsonDecode(request.body) as Map;
      final data =
          jsonDecode((wire['input'] as List).last['content'] as String) as Map;
      if (++requests != 1 ||
          wire['model'] != 'gpt-6.1-terra' ||
          data['saved_note'] != raw ||
          (data['nearby_transcript'] as List).single['text'] != transcript) {
        throw StateError('Unexpected native fixture request');
      }
      File(p.join(evidence, 'mock-request.json')).writeAsStringSync(
        jsonEncode({
          'requests': requests,
          'note': data['saved_note'],
          'context': data['nearby_transcript'],
        }),
      );
      return http.Response(
        jsonEncode({
          'model': 'gpt-6.1-terra',
          'status': 'completed',
          'output': [
            {
              'type': 'message',
              'role': 'assistant',
              'status': 'completed',
              'content': [
                {
                  'type': 'output_text',
                  'text': jsonEncode({
                    'wording': revision,
                    'context': [0],
                    'interpretations': <Object?>[],
                  }),
                },
              ],
            },
          ],
        }),
        200,
      );
    }),
  );
}
