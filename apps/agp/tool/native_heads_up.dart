// Test entrypoint for the shipped Flutter shell and Linux capture overlay.
import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_capture_host.dart';
import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_heads_up.dart';
import 'package:agp/desktop_speech_profiles.dart';
import 'package:agp/desktop_speech_provider.dart';
import 'package:agp/main.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:flutter/widgets.dart';
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../test/support/desktop_speech_fixture.dart';
import '../test/support/heads_up_fixture.dart';

Future<void> main() async {
  final output = Platform.environment['AGP_HEADS_UP_REPLAY'];
  if (output == null ||
      Platform.environment['PIPEWIRE_REMOTE'] != 'agp-desktop-test') {
    throw StateError('Start this fixture on the isolated synthetic desktop.');
  }
  WidgetsFlutterBinding.ensureInitialized();
  final speechFixture = await SpeechFixture.open(
    scriptedFinals: () => headsUpScript
        .take(
          int.parse(
            File(p.join(output, 'release-turn')).readAsStringSync().trim(),
          ),
        )
        .toList(),
  );
  final support = await getApplicationSupportDirectory();
  final controller = await DesktopController.open(
    Directory(p.join(support.path, 'workspace-v1')),
  );
  controller.configure(
    SessionProvider(LiveProvider.openai, 'gpt-6.1-terra', 'SYNTHETIC'),
  );
  final capture = await DesktopCaptureHost.open(
    controller.directory,
    notes: controller.notes,
    onLifecycle: controller.captureTimelineChanged,
  );
  final speech = DesktopSpeechProfiles(
    controller.directory,
    cloud: speechFixture.cloud,
  );
  await speech.load();
  await speech.validateAndSave(
    (
      provider: SpeechProvider.deepgram,
      language: SpeechOption.bilingual,
      model: 'nova-3',
      python: '',
      whisper: '',
      diarizer: '',
    ),
    'fixture-dg',
    remember: false,
  );
  speech.setDispatch(SpeechDispatch.live);
  final detector = DesktopHeadsUp(
    controller.directory,
    connection: () => controller.headsUpProvider,
    client: MockClient(
      (request) async => replyToHeadsUp(
        request,
        seen: (input) {
          File(p.join(output, 'detector-inputs.jsonl')).writeAsStringSync(
            '${jsonEncode(input)}\n',
            mode: FileMode.append,
            flush: true,
          );
        },
      ),
    ),
  );
  runApp(
    AgpApp(
      controller: controller,
      capture: capture,
      speech: speech,
      headsUp: detector,
      onCalendarDraft: (draft) async {
        File(p.join(output, 'calendar-handoff.json')).writeAsStringSync(
          jsonEncode({
            'itemId': draft.itemId,
            'title': draft.title,
            'start': draft.start,
            'end': draft.end,
            'timezone': draft.timezone,
            'attendees': draft.attendees,
          }),
        );
      },
    ),
  );
}
