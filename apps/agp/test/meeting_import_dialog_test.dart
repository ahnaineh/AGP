import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:agp/desktop_capture_host.dart';
import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_media_import.dart';
import 'package:agp/desktop_speech_profiles.dart';
import 'package:agp/desktop_speech_provider.dart';
import 'package:agp/desktop_speech_run.dart';
import 'package:agp/desktop_transcription_vocabulary.dart' show VocabularyTerm;
import 'package:agp/ui/meetings/meeting_import_sheet.dart';
import 'package:agp/ui/theme/agp_palettes.dart';
import 'package:agp/ui/theme/agp_theme_tokens.dart';
import 'package:agp_agent/agp_agent.dart' show BeginProviderUsage;
import 'package:agp_capture/agp_capture.dart';
import 'package:agp_media/agp_media.dart';
import 'package:agp_memory/agp_memory.dart' show Meeting;
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const _screensEnv = 'AGP_IMPORT_SCREENS';
const _surface = ValueKey('import-test-surface');

class _ScreenshotBinding extends AutomatedTestWidgetsFlutterBinding {
  @override
  bool get disableShadows => false;
}

class _NoCapture implements CaptureBackend {
  @override
  Future<CaptureDiscovery> discover() async =>
      const CaptureDiscovery(true, [], []);

  @override
  Future<CaptureRecording> startRolling({
    required MediaLibrary library,
    required CaptureTarget target,
    required String sessionId,
    required String trackId,
    required PcmFormat format,
    required int segmentFrames,
    int startFrame = 0,
    CapturePcmTap? onPcm,
    String epochId = 'initial',
  }) => throw UnsupportedError('Imports never record.');
}

/// Holds each batch until [gate] completes, so the test can see progress.
class _GatedTranscriber extends SpeechCloud {
  final started = Completer<void>();
  final gate = Completer<void>();

  @override
  Future<void> validate(SpeechProfile profile, String key) async {}

  @override
  Future<List<SpeechWord>> batch(
    SpeechProfile profile,
    String key,
    File wav, {
    BeginProviderUsage? beginUsage,
    int? sampleRate,
    void Function()? beforeDispatch,
    List<VocabularyTerm> vocabulary = const [],
  }) async {
    if (!started.isCompleted) started.complete();
    await gate.future;
    return [
      (
        start: 0.0,
        end: 0.4,
        text: 'Ship Friday.',
        speaker: 'a',
        overlap: false,
        language: 'en',
      ),
    ];
  }
}

Widget _app(Widget child) => RepaintBoundary(
  key: _surface,
  child: MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: buildAgpThemeData(
      tokens: AgpPalettes.warmEditorial.tokensFor(Brightness.light),
    ),
    // Duo holds still, so screenshots are stable and nothing loops.
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(disableAnimations: true),
      child: child!,
    ),
    home: Scaffold(body: child),
  ),
);

/// Writes a PNG of the test surface when AGP_IMPORT_SCREENS names a directory.
Future<void> _capture(WidgetTester tester, String name) async {
  final dir = Platform.environment[_screensEnv];
  if (dir == null) return;
  await tester.runAsync(() async {
    final boundary =
        tester.renderObject(find.byKey(_surface)) as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1.5);
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    File('$dir/$name.png').writeAsBytesSync(bytes.buffer.asUint8List());
    image.dispose();
  });
}

Future<void> _press(WidgetTester tester, Finder button) async {
  final onPressed = tester.widget<ButtonStyleButton>(button).onPressed!;
  await tester.runAsync(() async {
    final result = Function.apply(onPressed, const []);
    if (result is Future) await result;
  });
  await tester.pump();
}

void main() {
  if (Platform.environment[_screensEnv] == null) {
    TestWidgetsFlutterBinding.ensureInitialized();
  } else {
    _ScreenshotBinding();
  }
  HttpOverrides.global = null;
  setUpAll(() async {
    if (Platform.environment[_screensEnv] == null) return;
    final lato = FontLoader('Lato');
    for (final style in ['Regular', 'Semibold', 'Bold']) {
      lato.addFont(rootBundle.load('assets/fonts/Lato-$style.ttf'));
    }
    await lato.load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });

  late Directory workspace;
  late DesktopController controller;

  setUp(() async {
    workspace = await Directory.systemTemp.createTemp('agp-import-dialog-');
    controller = await DesktopController.open(workspace);
  });
  tearDown(() async {
    await controller.close();
    await workspace.delete(recursive: true);
  });

  void size(WidgetTester tester) {
    tester.view.physicalSize = const Size(900, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Widget launcher({
    MeetingMediaImport? media,
    required String file,
    List<String>? imported,
    List<List<XTypeGroup>>? asked,
    String? headsUpRoute = 'OpenAI / gpt-5-mini',
  }) => _app(
    Builder(
      builder: (context) => Center(
        child: FilledButton(
          onPressed: () => showMeetingImportDialog(
            context,
            controller,
            media: media,
            onImported: imported?.add,
            headsUpRoute: () => headsUpRoute,
            pickFile: (groups) async {
              asked?.add(groups);
              return XFile(file);
            },
          ),
          child: const Text('Open import'),
        ),
      ),
    ),
  );

  testWidgets('imports a subtitle file as a timed meeting with speakers', (
    tester,
  ) async {
    size(tester);
    final srt = File(p.join(workspace.path, 'Roadmap sync.srt'))
      ..writeAsStringSync(
        '﻿1\r\n00:00:01,000 --> 00:00:03,000\r\n'
        'Maya: Welcome back, everyone.\r\n\r\n'
        '2\r\n00:00:03,200 --> 00:00:05,000\r\n'
        '<i>Let\'s</i> start with the launch date.\r\n\r\n'
        '3\r\n00:00:06,000 --> 00:00:09,500\r\n'
        'Ravi: We can ship on Friday if QA signs off.\r\n\r\n'
        '4\r\n00:00:10,000 --> 00:00:12,000\r\n'
        'Lee: I will send the QA plan today.\r\n',
      );
    final imported = <String>[];
    final asked = <List<XTypeGroup>>[];
    await tester.pumpWidget(
      launcher(file: srt.path, imported: imported, asked: asked),
    );
    await tester.tap(find.text('Open import'));
    await tester.pumpAndSettle();
    expect(find.text('Import a meeting'), findsOneWidget);

    await _press(tester, find.widgetWithText(OutlinedButton, 'Choose file…'));
    // Without audio support the one picker offers text and subtitles.
    expect(asked.single.single.extensions, ['txt', 'srt', 'vtt']);
    expect(find.byKey(const ValueKey('subtitle-import-summary')), findsOne);
    expect(find.text('3 passages · 0:12 long · 3 speakers'), findsOneWidget);
    expect(find.text('Maya, Ravi, Lee'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Transcript text'), findsNothing);
    expect(
      tester
          .widget<TextField>(find.widgetWithText(TextField, 'Meeting title'))
          .controller!
          .text,
      'Roadmap sync',
    );
    await _capture(tester, 'import-subtitles');

    // Heads Up review is off until approved, and names where it sends.
    expect(
      find.text(
        'Sends the transcript and speaker names to OpenAI / gpt-5-mini.',
      ),
      findsOneWidget,
    );
    expect(
      find.text('Times and speakers come from the file. Stays on this device.'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('import-heads-up-consent')));
    await tester.pump();
    expect(find.text('Times and speakers come from the file.'), findsOneWidget);

    await _press(tester, find.widgetWithText(FilledButton, 'Import'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Import a meeting'), findsNothing);

    final meeting = controller.meetings.single;
    expect(meeting.title, 'Roadmap sync');
    expect(imported, [meeting.id]);
    final sources = await tester.runAsync(
      () => controller.memory.listSources(meetingId: meeting.id),
    );
    expect(
      sources!.map(
        (s) => (s.input.speakerLabel, s.input.startMs, s.input.endMs),
      ),
      [('Maya', 1000, 5000), ('Ravi', 6000, 9500), ('Lee', 10000, 12000)],
    );
    expect(
      sources.first.input.content,
      "Welcome back, everyone. Let's start with the launch date.",
    );
    // Each cue keeps its own time for citations.
    expect(sources.first.input.wordTimings.map((t) => t.startMs), [1000, 3200]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('imports audio, shows Duo while it transcribes, then opens it', (
    tester,
  ) async {
    size(tester);
    final transcriber = _GatedTranscriber();
    final (capture, speech, media) = (await tester.runAsync(() async {
      final capture = await DesktopCaptureHost.open(
        workspace,
        capture: _NoCapture(),
        notes: controller.notes,
        companionWindowSupported: false,
      );
      final profiles = DesktopSpeechProfiles(workspace, cloud: transcriber);
      await profiles.validateAndSave(
        profiles.profile(SpeechProvider.deepgram),
        'fixture-key',
      );
      final speech = DesktopSpeechRun(
        profiles: profiles,
        memory: controller.memory,
        mediaRoot: capture.mediaRoot,
        inspectMedia: capture.inspectMedia,
        save: controller.withFinalizedSourceBatch,
        onRecordingState: controller.notes.setTranscriptionState,
        recordingNotes: controller.notes,
        onSaved: (_, _, _) => controller.refresh(),
      );
      final media = MeetingMediaImport(
        saveAudio: capture.importAudio,
        speech: speech,
        decoders: MediaDecoders(findFfmpeg: () async => null),
      );
      return (capture, speech, media);
    }))!;
    addTearDown(() async {
      speech.dispose();
      await capture.close();
    });
    final wav = File(p.join(workspace.path, 'Customer call.wav'))
      ..writeAsBytesSync(
        File('test/fixtures/import/tiny-stereo-22k.wav').readAsBytesSync(),
      );
    final imported = <String>[];
    final asked = <List<XTypeGroup>>[];
    await tester.pumpWidget(
      launcher(media: media, file: wav.path, imported: imported, asked: asked),
    );
    await tester.tap(find.text('Open import'));
    await tester.pumpAndSettle();

    await _press(tester, find.widgetWithText(OutlinedButton, 'Choose file…'));
    expect(asked.single.single.extensions, [
      'txt',
      'srt',
      'vtt',
      'wav',
      'mp3',
      'm4a',
      'ogg',
      'opus',
      'flac',
      'webm',
      'mp4',
    ]);
    await tester.tap(find.byKey(const ValueKey('import-heads-up-consent')));
    await tester.pump();
    expect(find.byKey(const ValueKey('media-import-summary')), findsOne);
    expect(
      find.text('Audio · 44 KB · Transcribed by Deepgram'),
      findsOneWidget,
    );
    await _capture(tester, 'import-audio');

    final Future<void> running;
    final submit = tester
        .widget<FilledButton>(
          find.widgetWithText(FilledButton, 'Import and transcribe'),
        )
        .onPressed!;
    running = Function.apply(submit, const []) as Future<void>;
    var done = false;
    unawaited(running.whenComplete(() => done = true));
    // Real IO runs between pumps; saving may also wait for a frame.
    Future<void> settle(bool Function() until) async {
      for (var i = 0; i < 400 && !until(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
      }
      expect(until(), isTrue);
    }

    await settle(() => transcriber.started.isCompleted || done);
    await tester.pump();
    expect(find.text('Transcribing'), findsOneWidget);
    expect(find.byKey(const ValueKey('media-import-progress')), findsOneWidget);
    expect(tester.widget<Chip>(find.byType(Chip)).onDeleted, isNull);
    expect(find.text('Continue in background'), findsOneWidget);
    await _capture(tester, 'import-audio-transcribing');

    transcriber.gate.complete();
    await settle(() => done);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Import a meeting'), findsNothing);

    final meeting = controller.selectedMeeting!;
    expect(meeting.title, 'Customer call');
    expect(imported, [meeting.id]);
    expect(meeting.id, startsWith('capture-'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('keeps an import local unless Heads Up review is approved', (
    tester,
  ) async {
    size(tester);
    final srt = File(p.join(workspace.path, 'Board.vtt'))
      ..writeAsStringSync(
        'WEBVTT\n\n00:00.000 --> 00:02.000\n<v Ana>Revenue is confidential.\n',
      );
    final imported = <String>[];
    await tester.pumpWidget(launcher(file: srt.path, imported: imported));
    await tester.tap(find.text('Open import'));
    await tester.pumpAndSettle();
    await _press(tester, find.widgetWithText(OutlinedButton, 'Choose file…'));
    expect(
      tester
          .widget<CheckboxListTile>(
            find.byKey(const ValueKey('import-heads-up-consent')),
          )
          .value,
      isFalse,
    );
    await _press(tester, find.widgetWithText(FilledButton, 'Import'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(controller.meetings, hasLength(1));
    expect(imported, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('offers no Heads Up review when Heads Up would not run', (
    tester,
  ) async {
    size(tester);
    final srt = File(p.join(workspace.path, 'Board.srt'))
      ..writeAsStringSync('1\n00:00:00,000 --> 00:00:02,000\nAna: Hi.\n');
    await tester.pumpWidget(
      launcher(file: srt.path, imported: <String>[], headsUpRoute: null),
    );
    await tester.tap(find.text('Open import'));
    await tester.pumpAndSettle();
    await _press(tester, find.widgetWithText(OutlinedButton, 'Choose file…'));
    expect(find.byKey(const ValueKey('import-heads-up-consent')), findsNothing);
    expect(
      find.text('Times and speakers come from the file. Stays on this device.'),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('choosing a file leaves "Add to current meeting" completely', (
    tester,
  ) async {
    size(tester);
    final existing = Meeting(
      id: 'existing-meeting',
      title: 'Existing',
      startedAt: DateTime.utc(2026, 11, 2, 9),
      timezone: 'UTC',
    );
    await tester.runAsync(() async {
      await controller.importTranscript(
        meeting: existing,
        sourceId: 'existing-source',
        revision: 1,
        text: 'Original notes.',
      );
    });
    expect(controller.selectedMeeting?.id, existing.id);
    final srt = File(p.join(workspace.path, 'Other.srt'))
      ..writeAsStringSync('1\n00:00:00,000 --> 00:00:02,000\nAna: Hi.\n');
    await tester.pumpWidget(launcher(file: srt.path));
    await tester.tap(find.text('Open import'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add to current meeting'));
    await tester.pump();
    await _press(tester, find.widgetWithText(OutlinedButton, 'Choose file…'));
    // Remove the subtitles and paste text instead.
    await tester.tap(find.byTooltip('Remove file'));
    await tester.pump();
    expect(find.text('Add to current meeting'), findsOneWidget);
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isFalse,
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Meeting title'),
      'Pasted later',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Transcript text'),
      'A different meeting.',
    );
    await _press(tester, find.widgetWithText(FilledButton, 'Import'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Import a meeting'), findsNothing);

    final sources = await tester.runAsync(
      () => controller.memory.listSources(meetingId: existing.id),
    );
    expect(sources!.map((s) => s.input.content), ['Original notes.']);
    expect(
      controller.meetings.map((m) => m.title),
      containsAll(['Existing', 'Pasted later']),
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('audio needs a transcription engine first', (tester) async {
    size(tester);
    final (capture, speech) = (await tester.runAsync(() async {
      final capture = await DesktopCaptureHost.open(
        workspace,
        capture: _NoCapture(),
        companionWindowSupported: false,
      );
      final speech = DesktopSpeechRun(
        profiles: DesktopSpeechProfiles(workspace),
        memory: controller.memory,
        mediaRoot: capture.mediaRoot,
        inspectMedia: capture.inspectMedia,
        save: controller.withFinalizedSourceBatch,
        onSaved: (_, _, _) async {},
      );
      return (capture, speech);
    }))!;
    addTearDown(() async {
      speech.dispose();
      await capture.close();
    });
    var opened = 0;
    final wav = File(p.join(workspace.path, 'call.mp3'))..writeAsBytesSync([1]);
    await tester.pumpWidget(
      launcher(
        media: MeetingMediaImport(
          saveAudio: capture.importAudio,
          speech: speech,
          onSettings: () => opened++,
        ),
        file: wav.path,
      ),
    );
    await tester.tap(find.text('Open import'));
    await tester.pumpAndSettle();
    await _press(tester, find.widgetWithText(OutlinedButton, 'Choose file…'));
    expect(
      find.text('Choose a transcription engine to import audio.'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Import and transcribe'),
          )
          .onPressed,
      isNull,
    );
    await tester.tap(find.text('Open Connections'));
    await tester.pumpAndSettle();
    expect(opened, 1);
    expect(find.text('Import a meeting'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
