import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:agp/desktop_capture_host.dart';
import 'package:agp/desktop_capture.dart';
import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_heads_up.dart';
import 'package:agp/desktop_meeting_picker.dart' show meetingDisplayTitle;
import 'package:agp/desktop_speech_profiles.dart';
import 'package:agp/desktop_speech_provider.dart';
import 'package:agp/main.dart';
import 'package:agp/export/desktop_export.dart';
import 'package:agp/export/export_markdown.dart';
import 'package:agp/ui/find/find_palette.dart';
import 'package:agp/desktop_live_caption.dart';
import 'package:agp/ui/recording/floating_recording_pill.dart';
import 'package:agp/ui/shell/agp_sidebar.dart';
import 'package:agp/ui/duo/duo_mark.dart';
import 'package:agp/ui/meetings/meeting_detail_workspace.dart';
import 'package:agp/ui/meetings/meeting_import_sheet.dart';
import 'package:agp/ui/meetings/meetings_workspace.dart';
import 'package:agp/ui/memory/memory_view.dart';
import 'package:agp/ui/preferences/ui_preferences_store.dart';
import 'package:agp/ui/theme/agp_palettes.dart';
import 'package:agp/ui/theme/agp_theme_tokens.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_capture/agp_capture.dart';
import 'package:agp_media/agp_media.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/heads_up_fixture.dart';

final class _ValidatedSpeechCloud extends SpeechCloud {
  @override
  Future<void> validate(SpeechProfile profile, String key) async {}
}

final class _RecordingCaptureBackend implements CaptureBackend {
  static const microphone = CaptureTarget(
    serverCookie: 1,
    nodeSerial: 1,
    kind: CaptureTargetKind.microphone,
    label: 'Built-in microphone',
    channels: 1,
  );

  @override
  Future<CaptureDiscovery> discover() async =>
      const CaptureDiscovery(true, [microphone], []);

  @override
  Future<CaptureRecording> startRolling({
    required MediaLibrary library,
    required CaptureTarget target,
    required String sessionId,
    required String trackId,
    required PcmFormat format,
    required int segmentFrames,
    String epochId = 'initial',
    int startFrame = 0,
    CapturePcmTap? onPcm,
  }) async => _RecordingTrack();
}

final class _RecordingTrack implements CaptureRecording {
  final _end = Completer<CaptureResult>();

  @override
  int get capturedFrames => 0;

  @override
  Future<CaptureResult> get completed => _end.future;

  @override
  Future<CaptureResult> stop() {
    if (!_end.isCompleted) {
      _end.complete(
        const CaptureResult(
          CaptureEnd.stopped,
          savedFrames: 0,
          savedSegments: 0,
        ),
      );
    }
    return completed;
  }
}

final class _StubCaptureBackend implements CaptureBackend {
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
    String epochId = 'initial',
    int startFrame = 0,
    CapturePcmTap? onPcm,
  }) => throw UnsupportedError('Not used in saved-audio test');
}

Widget _themedScaffold(
  Widget child, {
  Brightness brightness = Brightness.light,
  AgpPalette palette = AgpPalettes.warmEditorial,
  TargetPlatform? platform,
}) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: buildAgpThemeData(tokens: palette.tokensFor(brightness))
      .copyWith(platform: platform),
  home: Scaffold(body: child),
);

Future<void> _setSize(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

/// Opens Summary and waits for its account read the way the other Summary
/// tests do: the read runs on real I/O, so a bare pumpAndSettle never ends.
Future<void> _openSummary(WidgetTester tester, {bool semantics = false}) async {
  if (semantics) {
    tester.semantics.tap(find.semantics.byLabel('Summary'));
  } else {
    await tester.tap(find.text('Summary'));
  }
  await tester.runAsync(() async {
    await tester.pump();
    await tester
        .widget<FutureBuilder<(PageSnapshot?, List<MeetingSynthesisJob>)>>(
          find.byWidgetPredicate(
            (w) =>
                w is FutureBuilder<(PageSnapshot?, List<MeetingSynthesisJob>)>,
          ),
        )
        .future;
  });
  await tester.pumpAndSettle();
}

/// Loads the app fonts so screenshots show real text, not boxes.
Future<void> _loadFonts(WidgetTester tester) => tester.runAsync(() async {
  Future<ByteData> read(String path) async =>
      ByteData.sublistView(File(path).readAsBytesSync());
  final lato = FontLoader('Lato');
  for (final weight in ['Regular', 'Semibold', 'Bold']) {
    lato.addFont(read('assets/fonts/Lato-$weight.ttf'));
  }
  await lato.load();
  // Material icons ship with the Flutter SDK, not the app.
  final cache = File(Platform.resolvedExecutable).parent.parent.parent.parent;
  final icons = File(
    '${cache.path}/artifacts/material_fonts/MaterialIcons-Regular.otf',
  );
  if (icons.existsSync()) {
    await (FontLoader('MaterialIcons')..addFont(read(icons.path))).load();
  }
  await (FontLoader(
    'DejaVu Sans',
  )..addFont(read('assets/fonts/DejaVuSans.ttf'))).load();
  // Timestamps ask for a monospace font; use the system one when present.
  const mono = '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf';
  if (File(mono).existsSync()) {
    await (FontLoader('monospace')..addFont(read(mono))).load();
  }
});

/// Writes a PNG of [key] when the screenshot variable names a directory.
Future<void> _capture(
  WidgetTester tester,
  GlobalKey key,
  String name, {
  String variable = 'AGP_MEETING_SCREENS',
}) async {
  final dir = Platform.environment[variable];
  if (dir == null) return;
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage();
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    File('$dir/$name.png').writeAsBytesSync(bytes.buffer.asUint8List());
    image.dispose();
  });
}

Future<void> _waitFor(
  WidgetTester tester,
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final limit = DateTime.now().add(timeout);
  while (!condition() && DateTime.now().isBefore(limit)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 15)),
    );
    await tester.pump();
  }
  expect(condition(), isTrue);
}

void _expectTurnHighlight(
  WidgetTester tester,
  Finder text, {
  required bool highlighted,
}) {
  final card = find.ancestor(of: text, matching: find.byType(Material)).first;
  final shape = tester.widget<Material>(card).shape! as RoundedRectangleBorder;
  final tokens = AgpThemeTokens.of(tester.element(card));
  if (highlighted) {
    expect(shape.side, BorderSide(color: tokens.accent, width: 1.5));
  } else {
    expect(shape.side.color, isNot(tokens.accent));
  }
}

void main() {
  late Directory dir;
  late DesktopController controller;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('agp-ui-meetings-memory-');
    controller = await DesktopController.open(dir);
  });

  tearDown(() async {
    await controller.close();
    if (dir.existsSync()) {
      await dir.delete(recursive: true);
    }
  });

  testWidgets('paused recording in Meetings', (tester) async {
    await _setSize(tester, const Size(1440, 900));
    final screens = Platform.environment['AGP_RECORDING_SCREENS'];
    if (screens != null) await _loadFonts(tester);
    final (host, profiles) = (await tester.runAsync(() async {
      final profiles = DesktopSpeechProfiles(
        dir,
        cloud: _ValidatedSpeechCloud(),
      );
      await profiles.validateAndSave(
        profiles.profile(SpeechProvider.deepgram),
        'fixture-dg',
      );
      profiles.setDispatch(SpeechDispatch.live);
      final host = await DesktopCaptureHost.open(
        dir,
        capture: _RecordingCaptureBackend(),
        notes: controller.notes,
        onLifecycle: controller.captureTimelineChanged,
        companionWindowSupported: true,
      );
      addTearDown(host.close);
      await host.saveRoutes([_RecordingCaptureBackend.microphone]);
      return (host, profiles);
    }))!;

    final screen = GlobalKey();
    await tester.runAsync(() async {
      await tester.pumpWidget(
        RepaintBoundary(
          key: screen,
          child: AgpApp(
            controller: controller,
            capture: host,
            speech: profiles,
          ),
        ),
      );
      await host.controls.startManual();
      expect(host.controls.state, DesktopCaptureState.recording);
      final id = host.activeMeetingId!;
      final speech = host.speech!;
      expect(speech.liveCaptioning, isTrue);
      final started = controller.notes.captures.single.startedAt;
      const parts = [
        ('We can keep', 'Speaker 1', 0, 500),
        ('the launch on Thursday', 'Speaker 1', 500, 1200),
        ('if the review is ready.', 'Speaker 1', 1250, 1700),
        ('I’ll send the review this afternoon.', 'Speaker 2', 1800, 2800),
      ];
      speech.liveCaptions.put('microphone', 'initial', [
        for (final (words, speaker, from, to) in parts)
          (
            turn: (
              meetingId: id,
              track: 'microphone',
              epoch: 'initial',
              connection: 1,
              speaker: speaker,
              startMs: from,
              endMs: to,
              text: words,
            ),
            at: Duration(milliseconds: from),
            interim: false,
          ),
      ]);
      await controller.selectMeeting(recordingMeeting(id, started));
      // An existing account would otherwise open on Summary.
      controller.sourcesMeetingHasAccount = true;
    });
    await tester.pump();
    await tester.tap(find.text('Meetings'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final reader = find.byType(CustomScrollView);
    expect(
      find.descendant(of: reader, matching: find.byType(LiveTranscriptPanel)),
      findsOneWidget,
    );
    expect(find.text('Recording'), findsWidgets);
    await tester.runAsync(host.controls.pause);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(host.controls.state, DesktopCaptureState.paused);
    final paused = find.text('Paused');
    // The expanded sidebar lists the meetings, so the page shows only the
    // open meeting's header: one "Paused" each in the sidebar, the page and
    // the pill.
    expect(paused, findsNWidgets(3));
    for (final type in [AgpSidebar, MeetingsWorkspace, FloatingRecordingPill]) {
      expect(
        find.descendant(of: find.byType(type), matching: paused),
        findsOneWidget,
      );
    }
    expect(find.text('Recording'), findsNothing);
    // No banner: "Paused" in the meta line, the pill and Record say it.
    expect(find.text('Recording paused'), findsNothing);
    expect(find.textContaining('Recording in progress'), findsNothing);
    expect(find.textContaining('Microphone · Speaker'), findsNothing);
    await _capture(
      tester,
      screen,
      'paused-meeting',
      variable: 'AGP_RECORDING_SCREENS',
    );
    await _openSummary(tester);
    expect(find.byType(LiveTranscriptPanel), findsNothing);
    await tester.tap(find.text('Transcript'));
    await tester.pump();
    expect(find.byType(LiveTranscriptPanel), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(host.close);
  });

  testWidgets('meeting timestamp uses local time with no stored zone label', (
    tester,
  ) async {
    final instant = DateTime.utc(2026, 12, 4, 23, 31);
    final meeting = Meeting(
      id: 'local-date',
      title: 'Local date check',
      startedAt: instant,
      timezone: 'UTC',
    );
    await _setSize(tester, const Size(1280, 900));
    await tester.pumpWidget(
      _themedScaffold(
        MediaQuery(
          data: const MediaQueryData(alwaysUse24HourFormat: true),
          child: MeetingDetailWorkspace(
            controller: controller,
            meeting: meeting,
          ),
        ),
      ),
    );
    final localizations = MaterialLocalizations.of(
      tester.element(find.byType(MeetingDetailWorkspace)),
    );
    final local = instant.toLocal();
    final expected =
        '${localizations.formatMediumDate(local)} · '
        '${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(local), alwaysUse24HourFormat: true)}';
    if (Platform.isLinux && Platform.environment['TZ'] == 'Asia/Beirut') {
      expect(expected, 'Sat, Dec 5 · 01:31');
    }
    expect(find.text(expected), findsOneWidget);
    expect(find.textContaining('· UTC'), findsNothing);
  });

  Future<void> seedTwoMeetings() async {
    final m1 = Meeting(
      id: 'meeting-aurora',
      title: 'Project Aurora Kickoff',
      startedAt: DateTime.utc(2026, 10, 10, 9, 0),
      timezone: 'UTC',
    );
    final m2 = Meeting(
      id: 'meeting-hiring',
      title: 'Q4 Hiring Sync',
      startedAt: DateTime.utc(2026, 10, 12, 14, 0),
      timezone: 'UTC',
    );
    await controller.memory.ingestMeetingSource(
      m1,
      SourceInput(
        eventId: 'ev-aurora-1',
        sourceId: 'asr/meeting-aurora/microphone/initial/batch/mono/1-0',
        revision: 1,
        kind: SourceKind.transcript,
        content: 'We approved the Project Aurora budget for Q1.',
        recordedAt: DateTime.utc(2026, 10, 10, 9, 1),
        ingestedAt: DateTime.utc(2026, 10, 10, 9, 1),
        meetingId: m1.id,
        finalized: true,
        startMs: 4000,
        endMs: 7200,
        speakerLabel: 'Speaker 1',
        attribution: 'provider_attributed',
      ),
    );
    await controller.memory.ingestMeetingSource(
      m1,
      SourceInput(
        eventId: 'ev-aurora-2',
        sourceId: 'asr/meeting-aurora/microphone/initial/batch/mono/2-0',
        revision: 1,
        kind: SourceKind.transcript,
        content: 'Design review is scheduled for Thursday morning.',
        recordedAt: DateTime.utc(2026, 10, 10, 9, 2),
        ingestedAt: DateTime.utc(2026, 10, 10, 9, 2),
        meetingId: m1.id,
        finalized: true,
        startMs: 12000,
        endMs: 18500,
        speakerLabel: 'Speaker 2',
        attribution: 'provider_attributed',
      ),
    );
    await controller.memory.ingestMeetingSource(
      m2,
      SourceInput(
        eventId: 'ev-hiring-1',
        sourceId: 'asr/meeting-hiring/microphone/initial/batch/mono/1-0',
        revision: 1,
        kind: SourceKind.transcript,
        content: 'Let us open two backend engineering roles next week.',
        recordedAt: DateTime.utc(2026, 10, 12, 14, 1),
        ingestedAt: DateTime.utc(2026, 10, 12, 14, 1),
        meetingId: m2.id,
        finalized: true,
        startMs: 2000,
        endMs: 6500,
        speakerLabel: 'Speaker 1',
        attribution: 'provider_attributed',
      ),
    );
    await controller.refresh();
    await controller.selectMeeting(m2);
  }

  group('MeetingsWorkspace', () {
    testWidgets(
      'switching meetings shows the chosen meeting loading, never an empty transcript',
      (tester) async {
        await tester.runAsync(seedTwoMeetings);
        final aurora = controller.meetings.firstWhere(
          (m) => m.id == 'meeting-aurora',
        );

        // The controller announces the new meeting before its sources load,
        // and says which meeting the loaded sources belong to.
        await tester.runAsync(() async {
          final seen = <(String?, String?, int)>[];
          void listen() => seen.add((
            controller.selectedMeeting?.id,
            controller.sourcesMeetingId,
            controller.sources.length,
          ));
          controller.addListener(listen);
          await controller.selectMeeting(aurora);
          controller.removeListener(listen);
          expect(seen.first, ('meeting-aurora', null, 0));
          expect(seen.last, ('meeting-aurora', 'meeting-aurora', 2));
          await controller.selectMeeting(
            controller.meetings.firstWhere((m) => m.id == 'meeting-hiring'),
          );
        });

        await _setSize(tester, const Size(1280, 900));
        await tester.pumpWidget(
          _themedScaffold(MeetingsWorkspace(controller: controller)),
        );
        await tester.pump();
        expect(
          find.text('Let us open two backend engineering roles next week.'),
          findsOneWidget,
        );

        // The moment after choosing Aurora, before its sources arrive: the
        // state selectMeeting announces first.
        controller
          ..selectedMeeting = aurora
          ..selectedSource = null
          ..sources = []
          ..sourcesMeetingId = null;
        await tester.pumpWidget(
          _themedScaffold(
            MeetingsWorkspace(
              key: const ValueKey('loading'),
              controller: controller,
            ),
          ),
        );
        await tester.pump();
        // The header names the chosen meeting, not the previous one.
        expect(find.text('Project Aurora Kickoff'), findsNWidgets(2));
        expect(find.text('Q4 Hiring Sync'), findsOneWidget);
        expect(find.text('No transcript segments yet'), findsNothing);
        expect(find.bySemanticsLabel('Loading transcript'), findsOneWidget);

        await tester.runAsync(() => controller.selectMeeting(aurora));
        await tester.pump();
        expect(
          find.text('We approved the Project Aurora budget for Q1.'),
          findsOneWidget,
        );
        expect(find.text('No transcript segments yet'), findsNothing);
        expect(find.bySemanticsLabel('Loading transcript'), findsNothing);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'opens Summary when the meeting has an account, else Transcript; the notes margin never changes the tab',
      (tester) async {
        await tester.runAsync(seedTwoMeetings);
        final aurora = controller.meetings.firstWhere(
          (m) => m.id == 'meeting-aurora',
        );
        await tester.runAsync(() => controller.selectMeeting(aurora));
        expect(controller.sourcesMeetingHasAccount, isFalse);
        await _setSize(tester, const Size(1280, 900));
        await tester.pumpWidget(
          _themedScaffold(
            MeetingDetailWorkspace(controller: controller, meeting: aurora),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(CustomScrollView), findsOneWidget);
        expect(find.text('No summary yet'), findsNothing);

        // The Notes and Heads Up panel sits beside the transcript by default.
        // Hiding and showing it keeps the Transcript tab.
        expect(find.text('Add a meeting note'), findsOneWidget);
        await tester.tap(find.byTooltip('Hide Notes and Heads Up'));
        await tester.pumpAndSettle();
        expect(find.text('Add a meeting note'), findsNothing);
        expect(find.byType(CustomScrollView), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('meeting-panel-toggle')));
        await tester.pumpAndSettle();
        expect(find.text('Add a meeting note'), findsOneWidget);
        expect(find.byType(CustomScrollView), findsOneWidget);
        await tester.pumpWidget(const SizedBox());

        // A meeting whose read found an account opens on Summary.
        controller.sourcesMeetingHasAccount = true;
        await tester.runAsync(() async {
          await tester.pumpWidget(
            _themedScaffold(
              MeetingDetailWorkspace(
                key: const ValueKey('with-account'),
                controller: controller,
                meeting: aurora,
              ),
            ),
          );
          await tester
              .widget<
                FutureBuilder<(PageSnapshot?, List<MeetingSynthesisJob>)>
              >(
                find.byWidgetPredicate(
                  (w) =>
                      w
                          is FutureBuilder<
                            (PageSnapshot?, List<MeetingSynthesisJob>)
                          >,
                ),
              )
              .future;
        });
        await tester.pumpAndSettle();
        expect(find.byType(CustomScrollView), findsNothing);
        expect(find.text('No summary yet'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets('detail and panel tabs can be switched by screen readers', (
      tester,
    ) async {
      await tester.runAsync(seedTwoMeetings);
      await _setSize(tester, const Size(1280, 900));
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        _themedScaffold(MeetingsWorkspace(controller: controller)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Add a meeting note'), findsOneWidget);

      tester.semantics.tap(
        find.semantics.byLabel(RegExp(r'^Heads Up(, \d+)?$')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Add a meeting note'), findsNothing);

      tester.semantics.tap(find.semantics.byLabel(RegExp(r'^Notes(, \d+)?$')));
      await tester.pumpAndSettle();
      expect(find.text('Add a meeting note'), findsOneWidget);

      await _openSummary(tester, semantics: true);
      expect(find.byType(CustomScrollView), findsNothing);
      // The panel stays beside Summary.
      expect(find.text('Add a meeting note'), findsOneWidget);
      semantics.dispose();
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets(
      'Notes and Heads Up stay beside Summary and Transcript; hide and width are remembered',
      (tester) async {
        await tester.runAsync(seedTwoMeetings);
        final aurora = controller.meetings.firstWhere(
          (m) => m.id == 'meeting-aurora',
        );
        await tester.runAsync(() => controller.selectMeeting(aurora));
        await _setSize(tester, const Size(1100, 800));
        final prefs = UiPreferencesStore.inMemory();
        addTearDown(prefs.dispose);
        Widget detail(Key key) => _themedScaffold(
          MeetingDetailWorkspace(
            key: key,
            controller: controller,
            meeting: aurora,
            uiPreferences: prefs,
          ),
        );
        await tester.pumpWidget(detail(const ValueKey(1)));
        await tester.pumpAndSettle();

        final panel = find.byKey(const ValueKey('meeting-side-panel'));
        // Only Summary and Transcript are main tabs; the panel holds the rest.
        expect(panel, findsOneWidget);
        expect(
          find.descendant(of: panel, matching: find.text('Notes')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: panel, matching: find.text('Heads Up')),
          findsOneWidget,
        );
        expect(tester.getSize(panel).width, 312);

        await _openSummary(tester);
        expect(panel, findsOneWidget);
        await tester.tap(find.text('Transcript'));
        await tester.pumpAndSettle();
        expect(panel, findsOneWidget);

        // Dragging the edge toward the transcript widens the panel.
        await tester.drag(
          find.byKey(const ValueKey('meeting-panel-resize')),
          const Offset(-60, 0),
        );
        await tester.pumpAndSettle();
        expect(prefs.preferences.meetingPanelWidth, greaterThan(340));
        final widened = tester.getSize(panel).width;
        expect(widened, prefs.preferences.meetingPanelWidth);

        await tester.tap(find.byTooltip('Hide Notes and Heads Up'));
        await tester.pumpAndSettle();
        expect(panel, findsNothing);
        expect(prefs.preferences.meetingPanelOpen, isFalse);

        // A fresh page (another meeting, or after restart) keeps both choices.
        await tester.pumpWidget(detail(const ValueKey(2)));
        await tester.pumpAndSettle();
        expect(panel, findsNothing);
        await tester.tap(find.byKey(const ValueKey('meeting-panel-toggle')));
        await tester.pumpAndSettle();
        expect(panel, findsOneWidget);
        expect(tester.getSize(panel).width, widened);
        expect(prefs.preferences.meetingPanelOpen, isTrue);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'on a narrow page Notes and Heads Up slide over instead of becoming tabs',
      (tester) async {
        await tester.runAsync(seedTwoMeetings);
        final aurora = controller.meetings.firstWhere(
          (m) => m.id == 'meeting-aurora',
        );
        await tester.runAsync(() => controller.selectMeeting(aurora));
        await _setSize(tester, const Size(560, 800));
        await tester.pumpWidget(
          _themedScaffold(
            MeetingDetailWorkspace(controller: controller, meeting: aurora),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('meeting-side-panel')), findsNothing);
        expect(find.text('Add a meeting note'), findsNothing);

        await tester.tap(find.byKey(const ValueKey('meeting-panel-toggle')));
        await tester.pumpAndSettle();
        final over = find.byKey(const ValueKey('meeting-slide-over'));
        expect(over, findsOneWidget);
        expect(find.text('Add a meeting note'), findsOneWidget);
        // The transcript stays underneath, still the main tab.
        expect(find.byType(CustomScrollView), findsOneWidget);

        await tester.tap(find.byTooltip('Close Notes and Heads Up'));
        await tester.pumpAndSettle();
        expect(over, findsNothing);
        await tester.pumpWidget(const SizedBox());
      },
    );

    for (final (name, size) in const [
      ('wide', Size(1360, 860)),
      ('narrow', Size(560, 860)),
    ]) {
      testWidgets('Notes and Heads Up panel render ($name)', (tester) async {
        await _loadFonts(tester);
        await tester.runAsync(seedTwoMeetings);
        final aurora = controller.meetings.firstWhere(
          (m) => m.id == 'meeting-aurora',
        );
        await tester.runAsync(() => controller.selectMeeting(aurora));
        await _setSize(tester, size);
        final boundary = GlobalKey();
        await tester.pumpWidget(
          RepaintBoundary(
            key: boundary,
            child: _themedScaffold(
              name == 'wide'
                  ? MeetingsWorkspace(controller: controller)
                  : MeetingDetailWorkspace(
                      controller: controller,
                      meeting: aurora,
                    ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        if (name == 'wide') {
          expect(
            find.byKey(const ValueKey('meeting-side-panel')),
            findsOneWidget,
          );
        } else {
          await tester.tap(find.byKey(const ValueKey('meeting-panel-toggle')));
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('meeting-slide-over')),
            findsOneWidget,
          );
        }
        expect(find.text('Add a meeting note'), findsOneWidget);
        debugDisableShadows = false;
        await tester.pump();
        await _capture(tester, boundary, 'after-panel-light-$name');
        debugDisableShadows = true;
        await tester.pumpWidget(const SizedBox());
      });
    }

    testWidgets(
      "switching meetings drops the previous meeting's highlight at once",
      (tester) async {
        await tester.runAsync(seedTwoMeetings);
        await _setSize(tester, const Size(1280, 900));
        await tester.pumpWidget(
          _themedScaffold(
            MeetingsWorkspace(
              controller: controller,
              highlightedSourceId:
                  'asr/meeting-hiring/microphone/initial/batch/mono/1-0',
              highlightedRevision: 1,
              highlightNonce: 1,
            ),
          ),
        );
        await tester.pumpAndSettle();
        MeetingDetailWorkspace detail() =>
            tester.widget(find.byType(MeetingDetailWorkspace));
        expect(detail().highlightedSourceId, isNotNull);

        // The first frame after the tap, before the switch finishes, must
        // not hand the old highlight to the next meeting.
        await tester.tap(find.text('Project Aurora Kickoff'));
        await tester.pump();
        expect(detail().highlightedSourceId, isNull);
        await _waitFor(
          tester,
          () =>
              controller.selectedMeeting?.id == 'meeting-aurora' &&
              controller.selectedSource?.input.meetingId == 'meeting-aurora',
        );
        await tester.pumpAndSettle();
        expect(detail().highlightedSourceId, isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets('quick filters combine with title search and can be cleared', (
      tester,
    ) async {
      await tester.runAsync(seedTwoMeetings);
      await _setSize(tester, const Size(1280, 900));
      await tester.pumpWidget(
        _themedScaffold(MeetingsWorkspace(controller: controller)),
      );
      await tester.pumpAndSettle();

      // Both seeded meetings were imported; none needs attention.
      await tester.tap(find.text('Imported').first);
      await tester.pumpAndSettle();
      expect(find.text('Project Aurora Kickoff'), findsOneWidget);
      await tester.tap(find.text('Needs attention'));
      await tester.pumpAndSettle();
      expect(find.text('No meetings match this filter.'), findsOneWidget);
      await tester.tap(find.text('Clear filters'));
      await tester.pumpAndSettle();
      expect(find.text('Project Aurora Kickoff'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, 'Search meeting titles'),
        'aurora',
      );
      await tester.tap(find.text('Recorded'));
      await tester.pumpAndSettle();
      expect(find.text('No matching meeting titles.'), findsOneWidget);
      await tester.tap(find.text('All'));
      await tester.pumpAndSettle();
      expect(find.text('Project Aurora Kickoff'), findsOneWidget);
      // The selected meeting's row and header both show its title; the
      // search hides the other row.
      expect(find.text('Q4 Hiring Sync'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets(
      'Windows library omits obsolete capture notice and offers transcript import',
      (tester) async {
        await _setSize(tester, const Size(1024, 720));
        await tester.pumpWidget(
          _themedScaffold(MeetingsWorkspace(controller: controller)),
        );
        await tester.pumpAndSettle();

        expect(
          find.text('Find exact words across transcripts'),
          findsOneWidget,
        );
        expect(find.textContaining('not available on Windows'), findsNothing);
        expect(find.text('Record'), findsNothing);
        expect(find.text('Import a meeting'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    testWidgets(
      'narrow (<760) shows the list full width, then the detail with a back button; wide (>=760) shows both',
      (tester) async {
        await tester.runAsync(seedTwoMeetings);

        // Narrow viewport: the open meeting shows with a way back to the list.
        await _setSize(tester, const Size(390, 740));
        await tester.pumpWidget(
          _themedScaffold(MeetingsWorkspace(controller: controller)),
        );
        await tester.pumpAndSettle();

        expect(find.byType(AlertDialog), findsNothing);
        expect(find.text('Q4 Hiring Sync'), findsOneWidget);
        expect(
          find.widgetWithText(TextField, 'Search meeting titles'),
          findsNothing,
        );

        await tester.tap(find.text('All meetings'));
        await tester.pumpAndSettle();
        final narrowSearch = find.widgetWithText(
          TextField,
          'Search meeting titles',
        );
        expect(narrowSearch, findsOneWidget);
        expect(find.text('All meetings'), findsNothing);
        await tester.enterText(narrowSearch, 'no-such-meeting');
        await tester.pumpAndSettle();
        expect(find.text('No matching meeting titles.'), findsOneWidget);

        await tester.enterText(narrowSearch, 'Aurora');
        await tester.pumpAndSettle();
        await tester.runAsync(
          () => tester.tap(find.text('Project Aurora Kickoff')),
        );
        await _waitFor(
          tester,
          () =>
              controller.selectedMeeting?.id == 'meeting-aurora' &&
              controller.selectedSource?.input.meetingId == 'meeting-aurora',
        );
        await tester.pumpAndSettle();
        expect(find.text('All meetings'), findsOneWidget);
        expect(narrowSearch, findsNothing);

        // Wide viewport: list and detail side by side, no dialog.
        await _setSize(tester, const Size(1280, 900));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        expect(find.text('All meetings'), findsNothing);
        expect(
          find.widgetWithText(TextField, 'Search meeting titles'),
          findsOneWidget,
        );
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'cross-meeting transcript search jumps directly to matching meeting and turn',
      (tester) async {
        await tester.runAsync(seedTwoMeetings);
        await _setSize(tester, const Size(1280, 900));
        await tester.pumpWidget(
          _themedScaffold(MeetingsWorkspace(controller: controller)),
        );
        await tester.pumpAndSettle();

        expect(controller.selectedMeeting?.id, 'meeting-hiring');

        final searchBox = find.widgetWithText(
          TextField,
          'Find exact words across transcripts',
        );
        await tester.enterText(searchBox, 'Aurora');
        await tester.tap(find.byTooltip('Search transcripts'));
        await _waitFor(
          tester,
          () => find.textContaining('1 transcript match').evaluate().isNotEmpty,
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('1 transcript match'), findsOneWidget);
        expect(
          find.textContaining('approved the Project Aurora budget'),
          findsOneWidget,
        );

        await tester.tap(
          find.textContaining('approved the Project Aurora budget'),
        );
        await _waitFor(
          tester,
          () =>
              controller.selectedMeeting?.id == 'meeting-aurora' &&
              controller.selectedSource?.input.sourceId ==
                  'asr/meeting-aurora/microphone/initial/batch/mono/1-0',
        );
        await tester.pumpAndSettle();

        // Rows show m:ss; the exact range lives in the row's Details.
        expect(find.text('0:04'), findsOneWidget);
        expect(find.text('Speaker 1'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      },
    );

    for (final exclude in [false, true]) {
      testWidgets(
        'open search clears names and excerpts after ${exclude ? 'exclusion' : 'deletion'}',
        (tester) async {
          await tester.runAsync(() async {
            await seedTwoMeetings();
            await controller.renameSpeaker(
              'meeting-hiring',
              'microphone',
              'Speaker 1',
              'Sara',
            );
          });
          await _setSize(tester, const Size(1280, 900));
          await tester.pumpWidget(
            _themedScaffold(MeetingsWorkspace(controller: controller)),
          );
          final search = find.widgetWithText(
            TextField,
            'Find exact words across transcripts',
          );
          await tester.enterText(search, 'Sara');
          await tester.tap(find.byTooltip('Search transcripts'));
          final name = find.descendant(
            of: find.byType(ListTile),
            matching: find.textContaining('Sara (Speaker 1)'),
          );
          final excerpt = find.descendant(
            of: find.byType(ListTile),
            matching: find.textContaining('backend engineering'),
          );
          await _waitFor(
            tester,
            () => name.evaluate().isNotEmpty && excerpt.evaluate().isNotEmpty,
          );

          await tester.runAsync(() async {
            final source = controller.selectedSource!.input;
            if (exclude) {
              // Exercise withdrawal that does not notify the desktop controller.
              await controller.memory.excludeSource(
                source.sourceId,
                operationId: 'exclude-search-hit',
              );
            } else {
              await controller.changeTranscript(source);
            }
          });
          await tester.pump();
          await _waitFor(
            tester,
            () => name.evaluate().isEmpty && excerpt.evaluate().isEmpty,
          );
          await tester.pump(const Duration(milliseconds: 250));
          await _waitFor(
            tester,
            () => find
                .text('No transcript matches for “Sara”.')
                .evaluate()
                .isNotEmpty,
          );
          await tester.pumpWidget(const SizedBox());
        },
      );
    }

    testWidgets(
      'a dirty draft guards meeting navigation and app exit, and deletion clears it',
      (tester) async {
        await tester.runAsync(seedTwoMeetings);
        await _setSize(tester, const Size(1440, 900));
        await tester.pumpWidget(AgpApp(controller: controller));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Meetings'));
        await tester.pumpAndSettle();

        final field = find.widgetWithText(TextField, 'Transcript text');
        final actions = find.byTooltip('Transcript segment actions');
        // The meeting list lives in the expanded sidebar.
        final switchToAurora = find.descendant(
          of: find.byType(AgpSidebar),
          matching: find.text('Project Aurora Kickoff'),
        );
        Future<void> openAction(String action) async {
          await tester.tap(actions.first);
          await tester.pumpAndSettle();
          await tester.tap(find.text(action));
          await tester.pumpAndSettle();
        }

        await openAction('Edit text');
        await tester.enterText(field, 'My unsaved transcript change.');
        await tester.tap(switchToAurora);
        await tester.pumpAndSettle();
        expect(find.text('Discard transcript changes?'), findsOneWidget);
        await tester.tap(find.text('Keep editing'));
        await tester.pumpAndSettle();
        expect(controller.selectedMeeting?.id, 'meeting-hiring');
        expect(
          tester.widget<TextField>(field).controller!.text,
          'My unsaved transcript change.',
        );

        final exit = tester.binding.handleRequestAppExit();
        await tester.pumpAndSettle();
        expect(find.text('Discard transcript changes?'), findsOneWidget);
        await tester.tap(find.text('Keep editing'));
        await tester.pumpAndSettle();
        expect(await exit, ui.AppExitResponse.cancel);
        expect(
          tester.widget<TextField>(field).controller!.text,
          'My unsaved transcript change.',
        );

        await tester.tap(switchToAurora);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Discard changes'));
        await _waitFor(
          tester,
          () => controller.sourcesMeetingId == 'meeting-aurora',
        );
        expect(field, findsNothing);

        await openAction('Edit text');
        await tester.enterText(
          field,
          'This draft belongs to a passage I will delete.',
        );
        await openAction('Delete text');
        final dialog = find.byType(AlertDialog);
        await tester.tap(
          find.descendant(of: dialog, matching: find.text('Delete text')),
        );
        await _waitFor(tester, () => controller.sources.length == 1);
        await tester.pumpAndSettle();

        await openAction('Edit text');
        expect(find.text('Discard transcript changes?'), findsNothing);
        expect(
          tester.widget<TextField>(field).controller!.text,
          controller.sources.single.input.content,
        );
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'Desktop Find updates after restoring a metadata speaker label',
      (tester) async {
        await tester.runAsync(() async {
          await seedTwoMeetings();
          await controller.renameSpeaker(
            'meeting-hiring',
            'microphone',
            'Speaker 1',
            'Sara',
          );
        });
        await _setSize(tester, const Size(1440, 900));
        await tester.pumpWidget(AgpApp(controller: controller));
        await tester.pumpAndSettle();

        Future<void> search(
          String query, {
          required bool expectedTranscript,
        }) async {
          await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
          await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
          await tester.pumpAndSettle();
          final field = find.descendant(
            of: find.byType(FindPalette),
            matching: find.byType(TextField),
          );
          await tester.enterText(field, query);
          await tester.pump(FindPalette.transcriptDelay);
          await _waitFor(
            tester,
            () => find.text('Searching transcripts…').evaluate().isEmpty,
          );
          expect(
            find.text('In transcripts'),
            expectedTranscript ? findsOneWidget : findsNothing,
          );
          if (expectedTranscript) {
            expect(
              find.textContaining(
                query == 'Sara' ? 'Sara (Speaker 1)' : 'Speaker 1 · 2.0–6.5 s',
              ),
              findsOneWidget,
            );
          }
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
        }

        await search('Sara', expectedTranscript: true);
        await tester.tap(find.text('Meetings'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Sara (Speaker 1)'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Use original label'));
        await _waitFor(
          tester,
          () => find.text('Speaker 1').evaluate().isNotEmpty,
        );
        await search('Speaker 1', expectedTranscript: true);
        await search('Sara', expectedTranscript: false);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'an untimed plain-text import does not show a clickable or renamed speaker',
      (tester) async {
        const text = '[00:00:04] Speaker 2: The original words.';
        await tester.runAsync(() async {
          final meeting = Meeting(
            id: 'plain',
            title: 'Plain text',
            startedAt: DateTime.utc(2026, 12, 2),
            timezone: 'UTC',
          );
          await controller.importTranscript(
            meeting: meeting,
            sourceId: 'plain-source',
            revision: 1,
            text: text,
          );
          await controller.renameSpeaker(
            meeting.id,
            importedTranscriptTrack,
            'Speaker 2',
            'Sara',
          );
        });
        await _setSize(tester, const Size(1280, 900));
        await tester.pumpWidget(
          _themedScaffold(MeetingsWorkspace(controller: controller)),
        );
        await tester.pumpAndSettle();
        expect(find.text(text), findsOneWidget);
        expect(find.text('Speaker 2'), findsNothing);
        expect(find.textContaining('Sara (Speaker 2)'), findsNothing);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets('renames every matching turn from an anchored popover', (
      tester,
    ) async {
      final screens = Platform.environment['AGP_MEETING_SCREENS'];
      if (screens != null) await _loadFonts(tester);
      await tester.runAsync(() async {
        await seedTwoMeetings();
        final meeting = controller.meetings.firstWhere(
          (m) => m.id == 'meeting-aurora',
        );
        await controller.memory.setSpeakerName(
          'meeting-hiring',
          'microphone',
          'Speaker 1',
          'Sara',
        );
        await controller.memory.ingest(
          SourceInput(
            eventId: 'same-speaker',
            sourceId: 'asr/meeting-aurora/microphone/initial/batch/mono/3-0',
            revision: 1,
            kind: SourceKind.transcript,
            meetingId: meeting.id,
            recordedAt: meeting.startedAt,
            ingestedAt: meeting.startedAt,
            finalized: true,
            startMs: 24000,
            endMs: 30000,
            speakerLabel: 'Speaker 1',
            content: 'I will send the revised spreadsheet.',
          ),
        );
        await controller.selectMeeting(meeting);
      });
      await _setSize(tester, const Size(1280, 900));
      final boundary = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: _themedScaffold(
            MeetingsWorkspace(controller: controller),
            platform: TargetPlatform.linux,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Speaker 1'), findsNWidgets(2));
      await tester.tap(find.text('Speaker 1').first);
      final field = find.widgetWithText(TextField, 'Speaker name');
      await _waitFor(tester, () => find.text('Sara').evaluate().isNotEmpty);
      expect(find.byType(AlertDialog), findsNothing);
      expect(tester.widget<TextField>(field).controller!.text, 'Speaker 1');
      await _capture(tester, boundary, 'rename-speaker-popover');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(field, findsNothing);

      await tester.tap(find.text('Speaker 1').first);
      await _waitFor(tester, () => find.text('Sara').evaluate().isNotEmpty);
      await tester.tap(find.text('Sara'));
      expect(tester.widget<TextField>(field).controller!.text, 'Sara');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await _waitFor(
        tester,
        () => find.text('Sara (Speaker 1)').evaluate().length == 2,
      );
      expect(find.text('Speaker 2'), findsOneWidget);

      await tester.tap(find.text('Sara (Speaker 1)').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Use original label'));
      await _waitFor(
        tester,
        () => find.text('Speaker 1').evaluate().length == 2,
      );
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets(
      'inline editing supports shortcuts, switching and a stale revision',
      (tester) async {
        if (Platform.environment['AGP_MEETING_SCREENS'] != null) {
          await _loadFonts(tester);
        }
        await tester.runAsync(() async {
          await seedTwoMeetings();
          await controller.selectMeeting(
            controller.meetings.firstWhere((m) => m.id == 'meeting-aurora'),
          );
        });
        await _setSize(tester, const Size(1280, 900));
        final boundary = GlobalKey();
        await tester.pumpWidget(
          RepaintBoundary(
            key: boundary,
            child: _themedScaffold(
              MeetingsWorkspace(controller: controller),
              platform: TargetPlatform.linux,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final field = find.widgetWithText(TextField, 'Transcript text');
        final original = controller.sources.first.input;
        final actions = find.byTooltip('Transcript segment actions');
        Future<void> edit(int index) async {
          await tester.tap(actions.at(index));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Edit text'));
          await tester.pumpAndSettle();
        }

        await tester.tap(find.text(original.content));
        await tester.pump(const Duration(milliseconds: 75));
        await tester.tap(find.text(original.content));
        await tester.pumpAndSettle();
        expect(field, findsOneWidget);
        await tester.enterText(field, 'Draft only');
        await edit(1);
        expect(find.text('Discard transcript changes?'), findsOneWidget);
        await tester.tap(find.text('Keep editing'));
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(field).controller!.text, 'Draft only');
        await tester.tap(field);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(field, findsNothing);
        expect(find.text(original.content), findsOneWidget);

        await edit(0);
        await tester.enterText(field, 'Revised budget for the next quarter.');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        await _capture(tester, boundary, 'inline-transcript-edit');
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await _waitFor(
          tester,
          () =>
              controller.selectedSource?.input.revision == 2 &&
              field.evaluate().isEmpty,
        );
        expect(controller.selectedSource!.input.reason, 'Edited in transcript');
        expect(find.text('Edited'), findsOneWidget);

        await edit(0);
        await tester.enterText(field, 'Keep my changes.');
        await tester.runAsync(
          () => controller.changeTranscript(
            controller.selectedSource!.input,
            text: 'A concurrent correction.',
            reason: 'Corrected from another window.',
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Save'));
        await _waitFor(
          tester,
          () => find
              .text('This transcript changed. Reopen the current revision.')
              .evaluate()
              .isNotEmpty,
        );
        expect(
          tester.widget<TextField>(field).controller!.text,
          'Keep my changes.',
        );
        await edit(1);
        await tester.tap(find.text('Discard changes'));
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(field).controller!.text,
          contains('Design review'),
        );
        await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
        await tester.pumpAndSettle();
        expect(field, findsNothing);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'transcript reader uses CustomScrollView, avoids cluttering unselected turns, edits/deletes text, scopes in chat, and deletes meeting',
      (tester) async {
        await tester.runAsync(seedTwoMeetings);
        await tester.runAsync(
          () => controller.selectMeeting(
            controller.meetings.firstWhere((m) => m.id == 'meeting-aurora'),
          ),
        );
        String? scopedMeetingId;

        await _setSize(tester, const Size(1280, 900));
        await tester.pumpWidget(
          _themedScaffold(
            MeetingsWorkspace(
              controller: controller,
              onScopeInChat: (id) => scopedMeetingId = id,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(CustomScrollView), findsOneWidget);
        expect(find.text('Speaker 1'), findsOneWidget);
        expect(find.text('0:04'), findsOneWidget);

        // Edit text / Delete text sit in each segment's menu, not inline.
        expect(find.text('Edit text'), findsNothing);
        expect(find.text('Delete text'), findsNothing);
        expect(find.byTooltip('Transcript segment actions'), findsNWidgets(2));

        // Ask about this meeting callback
        await tester.tap(find.text('Ask about this meeting'));
        await tester.pump();
        expect(scopedMeetingId, 'meeting-aurora');

        // Edit text flow
        await tester.tap(find.byTooltip('Transcript segment actions').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Edit text'));
        await tester.pumpAndSettle();
        expect(
          find.widgetWithText(TextField, 'Transcript text'),
          findsOneWidget,
        );
        await tester.enterText(
          find.widgetWithText(TextField, 'Transcript text'),
          'We approved the Project Aurora budget for Q2.',
        );
        await tester.enterText(
          find.widgetWithText(TextField, 'Reason (optional)'),
          'Updated quarter.',
        );
        await tester.pump();
        await tester.tap(find.widgetWithText(FilledButton, 'Save'));
        await _waitFor(
          tester,
          () =>
              controller.selectedSource?.input.revision == 2 &&
              find
                  .widgetWithText(TextField, 'Transcript text')
                  .evaluate()
                  .isEmpty,
        );
        await tester.pumpAndSettle();
        expect(
          find.text('We approved the Project Aurora budget for Q2.'),
          findsOneWidget,
        );

        // Delete text flow
        await tester.tap(find.byTooltip('Transcript segment actions').first);
        await tester.pumpAndSettle();
        final deleteEntry = find.widgetWithText(
          PopupMenuItem<String>,
          'Delete text',
        );
        expect(
          tester.widget<PopupMenuItem<String>>(deleteEntry).enabled,
          isTrue,
        );
        await tester.runAsync(() => tester.tap(deleteEntry));
        await tester.pumpAndSettle();
        expect(find.text('Delete transcript text?'), findsOneWidget);
        await tester.tap(find.widgetWithText(FilledButton, 'Delete text'));
        await _waitFor(tester, () => controller.sources.length == 1);
        await tester.pumpAndSettle();

        // Delete meeting lives in the More actions menu.
        expect(find.text('Delete meeting'), findsNothing);
        await tester.tap(find.byTooltip('More actions'));
        await tester.pumpAndSettle();
        // The dialog continuation performs real database I/O.
        await tester.runAsync(() => tester.tap(find.text('Delete meeting')));
        await tester.pumpAndSettle();
        expect(find.text('Permanently delete meeting?'), findsOneWidget);
        await tester.tap(find.widgetWithText(FilledButton, 'Delete meeting'));
        await _waitFor(
          tester,
          () =>
              controller.deletedMeetings.contains('meeting-aurora') &&
              !controller.deletingMeeting,
        );
        await tester.pumpAndSettle();
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'collapsing and expanding the sidebar keeps unsaved transcript and note edits',
      (tester) async {
        await tester.runAsync(seedTwoMeetings);
        await _setSize(tester, const Size(1440, 900));
        await tester.pumpWidget(AgpApp(controller: controller));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Meetings'));
        await tester.pumpAndSettle();

        final field = find.widgetWithText(TextField, 'Transcript text');
        await tester.tap(find.byTooltip('Transcript segment actions').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Edit text'));
        await tester.pumpAndSettle();
        await tester.enterText(field, 'My unsaved transcript change.');
        await tester.pump();
        await tester.enterText(
          find.widgetWithText(TextField, 'Add a meeting note'),
          'My unsaved note.',
        );
        await tester.pump();

        Future<void> toggleSidebar() async {
          await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
          await tester.sendKeyEvent(LogicalKeyboardKey.backslash);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
          await tester.pumpAndSettle();
        }

        // Collapse to the rail: the page shows its own list beside the
        // meeting. Then expand again: the list moves back to the sidebar.
        for (final width in [
          AgpSidebar.collapsedWidth,
          AgpSidebar.expandedWidth,
        ]) {
          await toggleSidebar();
          expect(tester.getSize(find.byType(AgpSidebar)).width, width);
          expect(field, findsOneWidget);
          expect(
            tester.widget<TextField>(field).controller!.text,
            'My unsaved transcript change.',
          );
          expect(find.text('My unsaved note.'), findsOneWidget);
        }
        expect(controller.selectedMeeting?.id, 'meeting-hiring');
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets('deleting the open meeting opens the newest one every time', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await seedTwoMeetings();
        final design = Meeting(
          id: 'meeting-design',
          title: 'Design review',
          startedAt: DateTime.utc(2026, 10, 11, 9, 0),
          timezone: 'UTC',
        );
        await controller.memory.ingestMeetingSource(
          design,
          SourceInput(
            eventId: 'ev-design-1',
            sourceId: 'asr/meeting-design/microphone/initial/batch/mono/1-0',
            revision: 1,
            kind: SourceKind.transcript,
            content: 'The welcome screen should ask one question.',
            recordedAt: DateTime.utc(2026, 10, 11, 9, 1),
            ingestedAt: DateTime.utc(2026, 10, 11, 9, 1),
            meetingId: design.id,
            finalized: true,
            startMs: 1000,
            endMs: 4000,
            speakerLabel: 'Speaker 1',
            attribution: 'provider_attributed',
          ),
        );
        await controller.refresh();
      });
      await _setSize(tester, const Size(1440, 900));
      await tester.pumpWidget(AgpApp(controller: controller));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Meetings'));
      await tester.pumpAndSettle();

      Future<void> openAndDelete(String id, String title) async {
        await tester.tap(
          find.descendant(
            of: find.byType(AgpSidebar),
            matching: find.text(title),
          ),
        );
        await _waitFor(
          tester,
          () =>
              controller.selectedMeeting?.id == id &&
              controller.sourcesMeetingId == id,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('More actions'));
        await tester.pumpAndSettle();
        await tester.runAsync(() => tester.tap(find.text('Delete meeting')));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Delete meeting'));
        await _waitFor(
          tester,
          () =>
              controller.deletedMeetings.contains(id) &&
              !controller.deletingMeeting,
        );
        // The newest meeting opens in place of a "choose a meeting" page.
        await _waitFor(
          tester,
          () =>
              controller.selectedMeeting?.id == 'meeting-hiring' &&
              controller.sourcesMeetingId == 'meeting-hiring',
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Choose a meeting'), findsNothing);
      }

      // The first delete auto-opens the newest meeting; the second one
      // must do it again rather than remembering it already did.
      await openAndDelete('meeting-aurora', 'Project Aurora Kickoff');
      await openAndDelete('meeting-design', 'Design review');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets(
      'Meeting account tab gates synthesis offline, discloses charges online, and citation click jumps to transcript',
      (tester) async {
        if (Platform.environment.containsKey('AGP_RECORDING_SCREENS')) {
          await _loadFonts(tester);
        }
        await tester.runAsync(seedTwoMeetings);
        await tester.runAsync(
          () => controller.selectMeeting(
            controller.meetings.firstWhere((m) => m.id == 'meeting-aurora'),
          ),
        );
        await _setSize(tester, const Size(1280, 900));
        final screen = GlobalKey();
        await tester.pumpWidget(
          RepaintBoundary(
            key: screen,
            child: _themedScaffold(MeetingsWorkspace(controller: controller)),
          ),
        );
        await tester.pumpAndSettle();

        // Open the Summary tab (offline)
        await tester.tap(find.text('Summary'));
        await tester.runAsync(() async {
          await tester.pump();
          final fb = tester
              .widget<
                FutureBuilder<(PageSnapshot?, List<MeetingSynthesisJob>)>
              >(
                find.byWidgetPredicate(
                  (w) =>
                      w
                          is FutureBuilder<
                            (PageSnapshot?, List<MeetingSynthesisJob>)
                          >,
                ),
              );
          await fb.future;
        });
        await tester.pumpAndSettle();

        expect(find.byType(AlertDialog), findsNothing);
        expect(
          find.text('Connect a provider to build a summary.'),
          findsOneWidget,
        );
        expect(
          tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Build summary'),
              )
              .onPressed,
          isNull,
        );
        expect(find.text('Add next part'), findsNothing);
        await tester.tap(find.text('Details'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          tester
              .widget<TextButton>(
                find.widgetWithText(TextButton, 'Add next part'),
              )
              .onPressed,
          isNull,
        );
        // The empty summary is compact: Duo, one line, no inner card.
        expect(find.text('No summary yet'), findsOneWidget);
        expect(find.text('Close'), findsNothing);

        // The Transcript tab returns to the transcript
        await tester.tap(find.text('Transcript'));
        await tester.pumpAndSettle();
        expect(find.byType(CustomScrollView), findsOneWidget);

        // Configure provider and synthesize an evidence-linked account
        await tester.runAsync(
          () => controller.renameSpeaker(
            'meeting-aurora',
            'microphone',
            'Speaker 1',
            'Sara',
          ),
        );
        controller.configure(
          SessionProvider(LiveProvider.openai, 'offline-model', 'OFFLINE-ONLY'),
        );
        await tester.pumpAndSettle();

        await tester.runAsync(() async {
          final client = MockClient((request) async {
            return http.Response(
              jsonEncode({
                'model': 'offline-model',
                'status': 'completed',
                'usage': {
                  'input_tokens': 100,
                  'output_tokens': 40,
                  'total_tokens': 140,
                },
                'output': [
                  {
                    'type': 'message',
                    'status': 'completed',
                    'role': 'assistant',
                    'content': [
                      {
                        'type': 'output_text',
                        'text': jsonEncode({
                          'blocks': [
                            {
                              'id': 'budget',
                              'heading': 'Budget Decision',
                              'body':
                                  'Sara approved the Project Aurora Q1 budget.',
                              'sources': [1],
                            },
                          ],
                        }),
                      },
                    ],
                  },
                ],
              }),
              200,
            );
          });
          addTearDown(client.close);
          await controller.synthesizeMeeting('meeting-aurora', client: client);
        });

        await tester.tap(find.text('Summary'));
        await tester.runAsync(() async {
          await tester.pump();
          final fb = tester
              .widget<
                FutureBuilder<(PageSnapshot?, List<MeetingSynthesisJob>)>
              >(
                find.byWidgetPredicate(
                  (w) =>
                      w
                          is FutureBuilder<
                            (PageSnapshot?, List<MeetingSynthesisJob>)
                          >,
                ),
              );
          await fb.future;
        });
        await tester.pumpAndSettle();

        expect(find.text('Budget Decision'), findsOneWidget);
        expect(
          find.text('Sara approved the Project Aurora Q1 budget.'),
          findsOneWidget,
        );
        expect(find.byType(ActionChip), findsNothing);
        expect(find.text('Add next part'), findsNothing);
        expect(find.textContaining('Account revision'), findsNothing);
        expect(find.text('Recent synthesis jobs'), findsNothing);
        await _capture(
          tester,
          screen,
          'summary',
          variable: 'AGP_RECORDING_SCREENS',
        );

        await tester.tap(find.text('Details'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.textContaining('Account revision'), findsOneWidget);
        expect(find.text('Recent synthesis jobs'), findsOneWidget);
        expect(
          find.byWidgetPredicate(
            (w) =>
                w is Tooltip && (w.message ?? '').contains('can incur charges'),
          ),
          findsNWidgets(2),
        );
        expect(
          find.textContaining('Provider charges may apply.'),
          findsOneWidget,
        );
        expect(
          tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Build summary'),
              )
              .onPressed,
          isNotNull,
        );
        final source = find.byType(ActionChip);
        expect(source, findsOneWidget);
        expect(find.textContaining('Source 1 · r1'), findsOneWidget);
        await tester.ensureVisible(source);
        await tester.tap(source);
        await _waitFor(
          tester,
          () => find.byType(CustomScrollView).evaluate().isNotEmpty,
        );
        await tester.pumpAndSettle();

        expect(find.byType(CustomScrollView), findsOneWidget);
        expect(
          controller.selectedSource?.input.sourceId,
          'asr/meeting-aurora/microphone/initial/batch/mono/1-0',
        );
        final selected = controller.selectedMeeting!;
        expect(
          (await tester.runAsync(
            () => controller.meetingTools.summary(selected.id),
          ))!['summary'],
          contains('Sara approved'),
        );
        await _openSummary(tester);
        expect(
          find.text('Sara approved the Project Aurora Q1 budget.'),
          findsOneWidget,
        );
        await tester.runAsync(
          () => controller.renameSpeaker(
            selected.id,
            'microphone',
            'Speaker 1',
            'Maya',
          ),
        );
        await _waitFor(
          tester,
          () => find
              .textContaining('This account needs a rebuild')
              .evaluate()
              .isNotEmpty,
        );
        expect(find.textContaining('Sara approved'), findsNothing);
        await tester.runAsync(() async {
          final stale = await controller.memory.readPage(
            SynthesisWorker.accountId(selected.id),
          );
          expect(stale?.health, EvidenceHealth.stale);
          expect(
            (await controller.meetingTools.summary(selected.id))['available'],
            false,
          );
          final export = renderMarkdown(
            await loadMeetingNotes(controller, selected),
          );
          expect(export, contains('No current meeting account is available.'));
          expect(export, isNot(contains('Sara')));
          final jobs = await controller.memory.recentMeetingSynthesis(
            selected.id,
          );
          expect(
            jobs.any(
              (job) =>
                  job.status == 'pending' &&
                  job.sourceId == SynthesisWorker.accountId(selected.id),
            ),
            isTrue,
          );
        });

        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'opening an edited citation scrolls to the exact historical revision and can return to the head',
      (tester) async {
        const original = 'We approved the Project Aurora budget for Q1.';
        const revised = 'We approved the Project Aurora budget for Q2.';
        await tester.runAsync(seedTwoMeetings);
        final meeting = controller.meetings.singleWhere(
          (m) => m.id == 'meeting-aurora',
        );
        final lastTurn = List.filled(10, 'The call ends here.').join(' ');
        late SourceInput cited;
        await tester.runAsync(() async {
          await controller.selectMeeting(meeting);
          cited = controller.sources
              .singleWhere((row) => row.input.content == original)
              .input;
          for (var i = 0; i < 10; i++) {
            await controller.memory.ingestMeetingSource(
              meeting,
              SourceInput(
                eventId: 'ev-historical-filler-$i',
                sourceId: 'historical-filler-$i',
                revision: 1,
                kind: SourceKind.transcript,
                content: i == 9
                    ? lastTurn
                    : List.filled(
                        10,
                        'Discussion of agenda item $i.',
                      ).join(' '),
                recordedAt: meeting.startedAt.add(Duration(minutes: i + 3)),
                ingestedAt: meeting.startedAt,
                meetingId: meeting.id,
                finalized: true,
              ),
            );
          }
          await controller.changeTranscript(
            cited,
            text: revised,
            reason: 'Correct the quarter.',
          );
        });
        expect(controller.selectedSource?.input.revision, 2);
        expect(
          controller.sources
              .where((row) => row.input.sourceId == cited.sourceId)
              .map((row) => row.input.revision),
          [2],
        );

        await _setSize(tester, const Size(1280, 720));
        Widget workspace({SourceRef? highlight}) => _themedScaffold(
          MeetingDetailWorkspace(
            controller: controller,
            meeting: meeting,
            highlightedSourceId: highlight?.sourceId,
            highlightedRevision: highlight?.revision,
          ),
        );
        await tester.pumpWidget(workspace());
        await tester.pumpAndSettle();
        final transcript = find.byType(CustomScrollView);
        final oldText = find.text(original);
        final latestText = find.text(revised);
        expect(latestText, findsOneWidget);
        expect(oldText, findsNothing);
        await tester.scrollUntilVisible(
          find.text(lastTurn),
          350,
          scrollable: find.descendant(
            of: transcript,
            matching: find.byType(Scrollable),
          ),
        );
        await tester.pumpAndSettle();
        expect(latestText.hitTestable(), findsNothing);

        final ref = SourceRef(sourceId: cited.sourceId, revision: 1);
        await tester.runAsync(() => controller.inspectCitation(ref));
        await tester.pumpWidget(workspace(highlight: ref));
        await tester.pumpAndSettle();

        expect(controller.selectedSource?.input.revision, 1);
        expect(
          find.text('Historical revision (rev 1)').hitTestable(),
          findsOneWidget,
        );
        expect(oldText.hitTestable(), findsOneWidget);
        expect(
          tester.getRect(transcript).contains(tester.getCenter(oldText)),
          isTrue,
        );
        _expectTurnHighlight(tester, oldText, highlighted: true);
        _expectTurnHighlight(tester, latestText, highlighted: false);

        await tester.tap(find.text('Return to latest revision'));
        await _waitFor(
          tester,
          () => controller.selectedSource?.input.revision == 2,
        );
        await tester.pumpAndSettle();

        expect(oldText, findsNothing);
        expect(find.text('Historical revision (rev 1)'), findsNothing);
        expect(latestText.hitTestable(), findsOneWidget);
        _expectTurnHighlight(tester, latestText, highlighted: true);

        await tester.runAsync(() => controller.inspectCitation(ref));
        await tester.pumpWidget(workspace());
        await tester.pumpAndSettle();
        expect(oldText, findsOneWidget);
        await tester.runAsync(() => controller.selectMeeting(meeting));
        await tester.pumpAndSettle();
        expect(oldText, findsNothing);
        expect(latestText.hitTestable(), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'inline notes margin saves locally first, supports edit/delete, and preserves note suggestion consent',
      (tester) async {
        await tester.runAsync(seedTwoMeetings);
        await tester.runAsync(
          () => controller.selectMeeting(
            controller.meetings.firstWhere((m) => m.id == 'meeting-aurora'),
          ),
        );
        await _setSize(tester, const Size(1280, 900));
        await tester.pumpWidget(
          _themedScaffold(MeetingsWorkspace(controller: controller)),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Notes'));
        await tester.pumpAndSettle();

        final note = find.widgetWithText(TextField, 'Add a meeting note');
        expect(find.text('0/8000'), findsNothing);
        await tester.enterText(note, 'a' * 7000);
        await tester.pump();
        expect(find.text('7000/8000'), findsNothing);
        await tester.enterText(note, 'a' * 7001);
        await tester.pump();
        expect(find.text('7001/8000'), findsOneWidget);
        await tester.enterText(note, 'a' * 8001);
        await tester.pump();
        expect(find.text('8000/8000'), findsOneWidget);
        expect(
          tester.widget<TextField>(note).controller!.text,
          hasLength(8000),
        );
        await tester.enterText(note, 'Confirm budget sign-off with finance.');
        await tester.pump();
        expect(find.textContaining('/8000'), findsNothing);
        await tester.tap(find.text('Attach the transcript line at 0:04'));
        await tester.tap(find.widgetWithText(FilledButton, 'Save note'));
        await tester.pumpAndSettle();

        final notes = controller.notes.list('meeting-aurora');
        expect(notes, hasLength(1));
        expect(notes.single.text, 'Confirm budget sign-off with finance.');
        expect(
          notes.single.citation?.sourceId,
          'asr/meeting-aurora/microphone/initial/batch/mono/1-0',
        );

        // Review wording opens the note suggestion consent dialog
        await tester.tap(find.text('Review wording…'));
        await tester.pumpAndSettle();
        expect(find.text('Allow note suggestions'), findsOneWidget);
        expect(
          tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Suggest wording'),
              )
              .onPressed,
          isNull,
        );
        await tester.tap(find.text('Keep original'));
        await tester.pumpAndSettle();

        // Inline edit note
        await tester.tap(find.byTooltip('Edit note'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextField, 'Edit meeting note'),
          'Finance signed off on Aurora Q1 budget.',
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Save edit'));
        await tester.pumpAndSettle();
        expect(
          controller.notes.list('meeting-aurora').single.text,
          'Finance signed off on Aurora Q1 budget.',
        );

        // Delete note with confirmation
        await tester.tap(find.byTooltip('Delete note'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Delete note'));
        await tester.pumpAndSettle();
        expect(controller.notes.list('meeting-aurora'), isEmpty);
        await tester.pumpWidget(const SizedBox());
      },
    );

    for (final archivePlayback in [true, false]) {
      testWidgets(
        archivePlayback
            ? 'Heads Up evidence highlights its track and epoch among colliding timestamps'
            : 'Heads Up evidence falls back to the closest turn when its route and epoch are absent',
        (tester) async {
          final meeting = Meeting(
            id: 'meeting-route-jump',
            title: 'Heads Up evidence navigation',
            startedAt: DateTime.utc(2026, 10, 16),
            timezone: 'UTC',
          );
          final playback = headsUpScript[3].text;
          const microphone = 'The microphone picked up a different passage.';
          const previousEpoch = 'Playback before the pause.';
          const laterPlayback = 'Playback continued with a different subject.';
          Future<void> saveTurn(
            String track,
            String epoch,
            int ms,
            String text,
          ) async {
            final id = 'asr/${meeting.id}/$track/$epoch/live/mono/1-$ms';
            await controller.memory.ingestMeetingSource(
              meeting,
              SourceInput(
                eventId: 'ingest/$id',
                sourceId: id,
                revision: 1,
                kind: SourceKind.transcript,
                content: text,
                recordedAt: meeting.startedAt,
                ingestedAt: meeting.startedAt,
                meetingId: meeting.id,
                finalized: true,
                startMs: ms,
                endMs: ms + 800,
                speakerLabel: 'Speaker 2',
                attribution: 'provider_attributed',
              ),
            );
          }

          final client = MockClient((request) async => replyToHeadsUp(request));
          addTearDown(client.close);
          final headsUp = DesktopHeadsUp(
            dir,
            connection: () => controller.headsUpProvider,
            client: client,
            interval: Duration.zero,
          );
          addTearDown(headsUp.dispose);
          await tester.runAsync(() async {
            await saveTurn('microphone', 'resume-2', 1000, microphone);
            await saveTurn('playbackStream', 'initial', 1000, previousEpoch);
            if (archivePlayback) {
              await saveTurn('playbackStream', 'resume-2', 1000, playback);
              await saveTurn('playbackStream', 'resume-2', 2600, laterPlayback);
            }
            await controller.selectMeeting(meeting);
            controller.configure(
              SessionProvider(
                LiveProvider.openai,
                'gpt-6.1-terra',
                'OFFLINE-ONLY',
              ),
            );
            headsUp.setEnabled(true);
            headsUp.acceptFinalizedTurns([
              (
                meetingId: meeting.id,
                track: 'playbackStream',
                epoch: 'resume-2',
                connection: 1,
                speaker: 'Speaker 2',
                startMs: 1000,
                endMs: 1800,
                text: playback,
              ),
            ]);
            await headsUp.drain();
          });

          await _setSize(tester, const Size(1280, 900));
          await tester.pumpWidget(
            _themedScaffold(
              MeetingDetailWorkspace(
                controller: controller,
                meeting: meeting,
                headsUp: headsUp,
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Heads Up').first);
          await tester.pumpAndSettle();
          // Each open Heads Up item carries Duo raising its flag.
          expect(
            find.byWidgetPredicate(
              (w) => w is DuoMark && w.pose == DuoPose.headsUp,
            ),
            findsWidgets,
          );
          await tester.tap(find.byTooltip('Jump to 0:01 in the transcript'));
          await tester.pumpAndSettle();

          final target = find.text(archivePlayback ? playback : microphone);
          expect(target.hitTestable(), findsOneWidget);
          _expectTurnHighlight(tester, target, highlighted: true);
          _expectTurnHighlight(
            tester,
            find.text(previousEpoch),
            highlighted: false,
          );
          if (archivePlayback) {
            _expectTurnHighlight(
              tester,
              find.text(microphone),
              highlighted: false,
            );
            _expectTurnHighlight(
              tester,
              find.text(laterPlayback),
              highlighted: false,
            );
          }
          await tester.pumpWidget(const SizedBox());
        },
      );
    }

    testWidgets(
      'inline Follow-ups / Heads-up reviews items and enforces Calendar draft validation & confirmation',
      (tester) async {
        await tester.runAsync(seedTwoMeetings);
        await tester.runAsync(
          () => controller.selectMeeting(
            controller.meetings.firstWhere((m) => m.id == 'meeting-aurora'),
          ),
        );
        controller.configure(
          SessionProvider(LiveProvider.openai, 'gpt-6.1-terra', 'OFFLINE-ONLY'),
        );
        final headsUpClient = MockClient(
          (request) async => replyToHeadsUp(request),
        );
        addTearDown(headsUpClient.close);

        final headsUp = DesktopHeadsUp(
          dir,
          connection: () => controller.headsUpProvider,
          client: headsUpClient,
          interval: Duration.zero,
        );
        addTearDown(headsUp.dispose);

        await tester.runAsync(() async {
          headsUp.setEnabled(true);
          headsUp.acceptFinalizedTurns([
            (
              meetingId: 'meeting-aurora',
              track: 'microphone',
              epoch: 'initial',
              connection: 1,
              speaker: 'Speaker 2',
              startMs: 12000,
              endMs: 18500,
              text: headsUpScript[3].text,
            ),
          ]);
          await headsUp.drain();
        });
        expect(headsUp.items('meeting-aurora'), isNotEmpty);

        var handoffCalls = 0;
        await _setSize(tester, const Size(1280, 900));
        await tester.pumpWidget(
          _themedScaffold(
            MeetingsWorkspace(
              controller: controller,
              headsUp: headsUp,
              onCalendarDraft: (_) async {
                handoffCalls++;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Heads Up').first);
        await tester.pumpAndSettle();

        expect(find.text('Send the agenda'), findsOneWidget);
        await tester.tap(find.text('Calendar draft'));
        await tester.pumpAndSettle();

        expect(find.text('Review calendar draft'), findsOneWidget);
        // Cancel executes 0 writes
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(handoffCalls, 0);

        // Reopen and validate End must be after start
        await tester.tap(find.text('Calendar draft'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Start'),
          '2026-12-03T11:00+02:00',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'End'),
          '2026-12-03T10:00+02:00',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Timezone'),
          'Asia/Beirut',
        );
        await tester.tap(find.text('Open in calendar review'));
        await tester.pumpAndSettle();
        expect(find.text('End must be after start.'), findsOneWidget);
        expect(handoffCalls, 0);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'MeetingDetailWorkspace keeps saved-audio controls bounded with 120+ WAV segments at 1024x768',
      (tester) async {
        await tester.runAsync(seedTwoMeetings);
        final meeting = controller.meetings.firstWhere(
          (m) => m.id == 'meeting-aurora',
        );
        await tester.runAsync(() => controller.selectMeeting(meeting));

        const segmentCount = 124;
        final savedSegments = [
          for (var i = 0; i < segmentCount; i++)
            RecoveryEntry(
              SegmentSpec(
                sessionId: meeting.id,
                trackId: i.isEven ? 'microphone' : 'playbackStream',
                epochId: 'initial',
                segmentId: 'seg-${i.toString().padLeft(4, '0')}',
                relativePath:
                    '${i.isEven ? 'microphone' : 'playbackStream'}-seg-$i.wav',
                format: PcmFormat(sampleRate: 48000, channels: 1),
                startFrame: i * 48000 * 30,
                maxFrames: 48000 * 30,
              ),
              RecoveryState.ready,
              frames: 48000 * 30,
            ),
        ];
        late DesktopCaptureHost capture;
        await tester.runAsync(() async {
          capture = await DesktopCaptureHost.open(
            dir,
            capture: _StubCaptureBackend(),
            companionWindowSupported: false,
          );
        });
        addTearDown(() async {
          await tester.runAsync(capture.close);
        });

        await _setSize(tester, const Size(1024, 768));
        await tester.pumpWidget(
          _themedScaffold(
            MeetingDetailWorkspace(
              controller: controller,
              meeting: meeting,
              capture: capture,
              recordingStatus: 'Audio saved',
              savedAudioLoader: () async => savedSegments,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('Saved audio ($segmentCount)'), findsOneWidget);
        expect(find.text('Open audio ($segmentCount clips)'), findsOneWidget);
        // Transcript remains clearly visible at 1024x768 (header does not overflow).
        final transcriptFinder = find.textContaining(
          'We approved the Project Aurora budget for Q1.',
        );
        expect(transcriptFinder, findsOneWidget);
        final transcriptRect = tester.getRect(transcriptFinder);
        expect(transcriptRect.top, lessThan(450));
        expect(transcriptRect.bottom, lessThan(768));

        // Tapping Open audio opens a bounded scrollable AlertDialog picker.
        await tester.tap(find.text('Open audio ($segmentCount clips)'));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(find.text('Saved audio ($segmentCount clips)'), findsOneWidget);
        expect(find.text('Microphone · WAV 1'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'showMeetingImportDialog hides advanced fields by default and imports cleanly',
      (tester) async {
        await _setSize(tester, const Size(1024, 768));
        await tester.pumpWidget(
          _themedScaffold(
            Builder(
              builder: (context) => Center(
                child: FilledButton(
                  onPressed: () => showMeetingImportDialog(context, controller),
                  child: const Text('Open import'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open import'));
        await tester.pumpAndSettle();

        expect(find.text('Import a meeting'), findsOneWidget);
        expect(find.widgetWithText(TextField, 'Meeting title'), findsOneWidget);
        expect(
          find.widgetWithText(TextField, 'Transcript text'),
          findsOneWidget,
        );
        // Advanced UUID clutter is tucked behind collapsed disclosure
        expect(find.text('Meeting ID'), findsNothing);
        expect(find.text('Advanced identities & revision'), findsOneWidget);

        await tester.enterText(
          find.widgetWithText(TextField, 'Meeting title'),
          'Streamlined Import Meeting',
        );
        await tester.enterText(
          find.widgetWithText(TextField, 'Transcript text'),
          'Agreed to launch in November.',
        );
        final submit = tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Import'))
            .onPressed!;
        await tester.runAsync(() async {
          await (Function.apply(submit, const []) as Future<void>);
        });
        await tester.pumpAndSettle();

        expect(find.text('Import a meeting'), findsNothing);
        expect(controller.meetings.single.title, 'Streamlined Import Meeting');
        expect(
          controller.selectedSource?.input.content,
          'Agreed to launch in November.',
        );
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'a recording shows local time in the import sheet and transcript details',
      (tester) async {
        final startedAt = DateTime.utc(2026, 10, 25, 0, 30);
        final meeting = recordingMeeting(
          'capture-${startedAt.microsecondsSinceEpoch}-a1',
          startedAt,
        );
        final source = SourceInput(
          eventId: 'ev-local-time',
          sourceId: 'asr/${meeting.id}/microphone/initial/batch/mono/1-0',
          revision: 1,
          kind: SourceKind.transcript,
          content: 'LOCAL_TIME_MARKER budget review.',
          recordedAt: startedAt,
          ingestedAt: startedAt,
          meetingId: meeting.id,
          finalized: true,
          startMs: 1000,
          endMs: 4000,
          speakerLabel: 'Speaker 1',
          attribution: 'provider_attributed',
        );
        await tester.runAsync(() async {
          await controller.memory.ingestMeetingSource(meeting, source);
          await controller.refresh();
          await controller.selectMeeting(meeting);
        });
        await _setSize(tester, const Size(1280, 900));
        await tester.pumpWidget(
          _themedScaffold(
            MeetingDetailWorkspace(
              controller: controller,
              meeting: meeting,
              highlightedSourceId: source.sourceId,
              highlightedRevision: source.revision,
              highlightNonce: 1,
            ),
          ),
        );
        await tester.pumpAndSettle();
        final context = tester.element(find.byType(MeetingDetailWorkspace));
        final shown = meetingDisplayTitle(context, meeting);
        expect(shown, isNot(contains('2026-10-25T')));

        // Technical fields moved from an inline expander to the row's
        // "…" › Details.
        await tester.tap(find.byTooltip('Transcript segment actions').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Details'));
        await tester.pumpAndSettle();
        expect(find.text('Transcript details'), findsOneWidget);
        expect(
          find.textContaining(RegExp(r'^[^\n]+ \(UTC[+-]\d\d:\d\d\)$')),
          findsOneWidget,
        );
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();

        await tester.pumpWidget(
          _themedScaffold(
            Builder(
              builder: (context) => Center(
                child: FilledButton(
                  onPressed: () => showMeetingImportDialog(context, controller),
                  child: const Text('Open import'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open import'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Add to current meeting'));
        await tester.pumpAndSettle();
        final title = tester.widget<TextField>(
          find.widgetWithText(TextField, 'Meeting title'),
        );
        expect(title.controller!.text, shown);
        await tester.enterText(
          find.widgetWithText(TextField, 'Transcript text'),
          'Added notes.',
        );
        final submit = tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Import'))
            .onPressed!;
        await tester.runAsync(() async {
          await (Function.apply(submit, const []) as Future<void>);
        });
        await tester.pumpAndSettle();
        // The stored title is still the generated UTC one.
        expect(controller.meetings.single.title, meeting.title);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'a repaired gap shows its speaker and timestamp between original turns',
      (tester) async {
        final meeting = Meeting(
          id: 'meeting-repaired-gap',
          title: 'Repaired recording',
          startedAt: DateTime.utc(2026, 10, 15, 10),
          timezone: 'UTC',
        );
        final turns = [
          (
            text: 'Original opening turn.',
            mode: 'live',
            start: 1000,
            speaker: 'Speaker 1',
          ),
          (
            text: 'Recovered turn from the gap.',
            mode: 'batch-repair-${'a' * 64}',
            start: 3000,
            speaker: 'Speaker 2',
          ),
          (
            text: 'Original closing turn.',
            mode: 'live',
            start: 5000,
            speaker: 'Speaker 1',
          ),
        ];
        await tester.runAsync(() async {
          for (final (index, turn) in turns.indexed) {
            await controller.memory.ingestMeetingSource(
              meeting,
              SourceInput(
                eventId: 'repair-gap-$index',
                sourceId:
                    'asr/${meeting.id}/microphone/initial/${turn.mode}/mono/1-$index',
                revision: 1,
                kind: SourceKind.transcript,
                content: turn.text,
                recordedAt: meeting.startedAt,
                ingestedAt: meeting.startedAt,
                meetingId: meeting.id,
                finalized: true,
                startMs: turn.start,
                endMs: turn.start + 500,
                speakerLabel: turn.speaker,
                attribution: 'provider_attributed',
              ),
            );
          }
          await controller.refresh();
          await controller.selectMeeting(meeting);
        });

        await _setSize(tester, const Size(1280, 900));
        await tester.pumpWidget(
          _themedScaffold(
            MeetingDetailWorkspace(controller: controller, meeting: meeting),
          ),
        );
        await tester.pumpAndSettle();

        final visibleTurns = [
          for (final turn in turns)
            (text: turn.text, y: tester.getTopLeft(find.text(turn.text)).dy),
        ]..sort((a, b) => a.y.compareTo(b.y));
        expect(
          {
            'order': visibleTurns.map((turn) => turn.text).toList(),
            'repaired timestamp': find.text('0:03').evaluate().length,
            'repaired speaker': find.text('Speaker 2').evaluate().length,
          },
          {
            'order': turns.map((turn) => turn.text).toList(),
            'repaired timestamp': 1,
            'repaired speaker': 1,
          },
        );
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'scrolling transcript updates the visible timestamp and This section notes filter even when selectedSource stays on turn 0',
      (tester) async {
        final meeting = Meeting(
          id: 'meeting-scroll-sync',
          title: 'Scroll Sync Review',
          startedAt: DateTime.utc(2026, 10, 15, 10, 0),
          timezone: 'UTC',
        );
        final sources = <SourceInput>[];
        await tester.runAsync(() async {
          for (var i = 0; i < 20; i++) {
            final source = SourceInput(
              eventId: 'ev-scroll-$i',
              sourceId:
                  'asr/meeting-scroll-sync/microphone/initial/batch/mono/${i + 1}-0',
              revision: 1,
              kind: SourceKind.transcript,
              content:
                  'Turn $i detailed discussion. '
                  '${List.filled(6, 'Covering roadmap milestone $i and architecture checkpoints.').join(' ')}',
              recordedAt: DateTime.utc(2026, 10, 15, 10, i),
              ingestedAt: DateTime.utc(2026, 10, 15, 10, i),
              meetingId: meeting.id,
              finalized: true,
              startMs: i * 60000 + 2000,
              endMs: i * 60000 + 9000,
              speakerLabel: 'Speaker ${i % 2 + 1}',
              attribution: 'provider_attributed',
            );
            sources.add(source);
            await controller.memory.ingestMeetingSource(meeting, source);
          }
          await controller.refresh();
          await controller.selectMeeting(meeting);
          controller.notes.addUser(
            meeting.id,
            'note-turn-0',
            'Note pinned to opening turn',
            passage: SourceRef(
              sourceId: sources[0].sourceId,
              revision: 1,
              startUtf16: 0,
              endUtf16: sources[0].content.length,
            ),
          );
          controller.notes.addUser(
            meeting.id,
            'note-turn-8',
            'Note pinned to turn eight',
            passage: SourceRef(
              sourceId: sources[8].sourceId,
              revision: 1,
              startUtf16: 0,
              endUtf16: sources[8].content.length,
            ),
          );
        });

        await _setSize(tester, const Size(1280, 720));
        await tester.pumpWidget(
          _themedScaffold(
            MeetingDetailWorkspace(controller: controller, meeting: meeting),
          ),
        );
        await tester.pumpAndSettle();

        expect(controller.selectedSource?.input.sourceId, sources[0].sourceId);
        expect(find.textContaining('In view ·'), findsNothing);
        expect(find.text('Transcript at 0:02'), findsOneWidget);

        // Enable "This section" notes filter: starts on turn 0.
        await tester.tap(find.text('This section'));
        await tester.pumpAndSettle();
        expect(find.text('Note pinned to opening turn'), findsOneWidget);
        expect(find.text('Note pinned to turn eight'), findsNothing);

        // Scroll transcript until turn 8 is positioned near the top of the viewport.
        final transcriptView = find.byType(CustomScrollView);
        final viewportRect = tester.getRect(transcriptView);
        final targetText = find.textContaining('Turn 8 detailed discussion.');
        await tester.scrollUntilVisible(
          targetText,
          260,
          scrollable: find.descendant(
            of: transcriptView,
            matching: find.byType(Scrollable),
          ),
          maxScrolls: 30,
        );
        await tester.pumpAndSettle();

        // Nudge turn 8 near the top reading anchor without fling overshoot.
        for (var i = 0; i < 6; i++) {
          final dy = tester.getTopLeft(targetText).dy - viewportRect.top;
          if (dy >= 20 && dy <= 110) break;
          await tester.timedDrag(
            transcriptView,
            Offset(0, -(dy - 70)),
            const Duration(milliseconds: 500),
          );
          await tester.pumpAndSettle();
        }

        // selectedSource remains turn 0 for explicit passage attachment,
        // while the timestamp and This section follow the scrolled visible turn.
        expect(controller.selectedSource?.input.sourceId, sources[0].sourceId);
        expect(find.text('Transcript at 8:02'), findsOneWidget);
        expect(find.text('Attach the transcript line at 0:02'), findsOneWidget);
        expect(find.text('Note pinned to turn eight'), findsOneWidget);
        expect(find.text('Note pinned to opening turn'), findsNothing);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'citation jump brings a far-down turn in a variable-height transcript visibly into the viewport',
      (tester) async {
        final meeting = Meeting(
          id: 'meeting-var-height',
          title: 'Variable Height Transcript',
          startedAt: DateTime.utc(2026, 10, 16, 11, 0),
          timezone: 'UTC',
        );
        final sources = <SourceInput>[];
        await tester.runAsync(() async {
          for (var i = 0; i < 32; i++) {
            final String content;
            if (i < 10) {
              content = 'Short opening remark $i.';
            } else if (i < 24) {
              content = List.filled(
                14,
                'Long technical deep-dive paragraph $i discussing distributed tracing, '
                'backpressure limits, storage compaction, and rollout verification.',
              ).join('\n\n');
            } else if (i == 29) {
              content =
                  'TARGET_TURN_29_MARKER Final sign-off on launch criteria.';
            } else {
              content = 'Late wrap-up decision $i.';
            }
            final source = SourceInput(
              eventId: 'ev-vh-$i',
              sourceId:
                  'asr/meeting-var-height/microphone/initial/batch/mono/${i + 1}-0',
              revision: 1,
              kind: SourceKind.transcript,
              content: content,
              recordedAt: DateTime.utc(2026, 10, 16, 11, i),
              ingestedAt: DateTime.utc(2026, 10, 16, 11, i),
              meetingId: meeting.id,
              finalized: true,
              startMs: i * 45000 + 1000,
              endMs: i * 45000 + 8000,
              speakerLabel: 'Speaker ${i % 3 + 1}',
              attribution: 'provider_attributed',
            );
            sources.add(source);
            await controller.memory.ingestMeetingSource(meeting, source);
          }
          await controller.refresh();
          await controller.selectMeeting(meeting);
        });

        await _setSize(tester, const Size(1280, 720));
        await tester.pumpWidget(
          _themedScaffold(
            MeetingDetailWorkspace(controller: controller, meeting: meeting),
          ),
        );
        await tester.pumpAndSettle();

        final targetFinder = find.textContaining('TARGET_TURN_29_MARKER');
        expect(targetFinder, findsNothing);

        // Trigger a citation jump directly to turn 29 past the tall middle section.
        final targetSource = sources[29];
        await tester.pumpWidget(
          _themedScaffold(
            MeetingDetailWorkspace(
              controller: controller,
              meeting: meeting,
              highlightedSourceId: targetSource.sourceId,
              highlightedRevision: targetSource.revision,
              highlightNonce: 1,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(targetFinder, findsOneWidget);
        final viewportRect = tester.getRect(find.byType(CustomScrollView));
        final targetRect = tester.getRect(targetFinder);
        expect(targetRect.top, greaterThanOrEqualTo(viewportRect.top - 1));
        expect(targetRect.bottom, lessThanOrEqualTo(viewportRect.bottom + 1));
        expect(find.text('Transcript at 21:46'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      },
    );
  });

  group('MemoryView', () {
    testWidgets(
      'inline add, search, topic filter, inline edit, restore, confirmed forget, and session toggle reset on disconnect',
      (tester) async {
        await _setSize(tester, const Size(1024, 768));
        // Seed a replaced chain so history & restore can be verified
        final older = controller.personalMemory.save(
          statement: 'Prefer morning standups.',
          topic: 'Schedule',
        );
        controller.personalMemory.save(
          statement: 'Prefer afternoon standups.',
          topic: 'Schedule',
          replaces: older.id,
        );

        await tester.pumpWidget(
          _themedScaffold(MemoryView(controller: controller)),
        );
        await tester.pumpAndSettle();

        expect(find.text('Personal memory'), findsOneWidget);
        expect(find.text('Prefer afternoon standups.'), findsOneWidget);

        // Sharing toggle disabled when disconnected
        final toggleFinder = find.widgetWithText(
          SwitchListTile,
          'Share personal memory with chat',
        );
        // Learning from chat is a separate, persistent switch, on by default.
        final learnFinder = find.widgetWithText(
          SwitchListTile,
          'Learn from chat automatically',
        );
        expect(tester.widget<SwitchListTile>(learnFinder).value, isTrue);
        expect(
          find.text('Connect a memory or chat model to learn from chat.'),
          findsOneWidget,
        );
        expect(tester.widget<SwitchListTile>(toggleFinder).onChanged, isNull);
        expect(tester.widget<SwitchListTile>(toggleFinder).value, isFalse);

        // Connect provider -> toggle can enable -> disconnect resets to false (#5 invariant)
        controller.configure(
          SessionProvider(LiveProvider.openai, 'offline-model', 'OFFLINE-ONLY'),
        );
        await tester.pumpAndSettle();
        expect(
          tester.widget<SwitchListTile>(toggleFinder).onChanged,
          isNotNull,
        );
        await tester.tap(toggleFinder);
        await tester.pumpAndSettle();
        expect(controller.personalMemoryEnabled, isTrue);
        expect(tester.widget<SwitchListTile>(toggleFinder).value, isTrue);

        controller.configure(null);
        await tester.pumpAndSettle();
        expect(controller.personalMemoryEnabled, isFalse);
        expect(tester.widget<SwitchListTile>(toggleFinder).value, isFalse);

        // Inline add memory
        await tester.tap(find.text('Add memory'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Statement'),
          'Use concise bullet lists in recaps.',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Project or topic (optional)'),
          'Writing',
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Save memory'));
        await tester.pumpAndSettle();

        expect(
          find.text('Use concise bullet lists in recaps.'),
          findsOneWidget,
        );

        // Search filter
        await tester.enterText(
          find.widgetWithText(TextField, 'Search personal memories'),
          'bullet',
        );
        await tester.pumpAndSettle();
        expect(
          find.text('Use concise bullet lists in recaps.'),
          findsOneWidget,
        );
        expect(find.text('Prefer afternoon standups.'), findsNothing);

        await tester.tap(find.byTooltip('Clear search'));
        await tester.pumpAndSettle();
        expect(find.text('Prefer afternoon standups.'), findsOneWidget);

        // Topic filter chip
        await tester.tap(find.widgetWithText(FilterChip, 'Writing'));
        await tester.pumpAndSettle();
        expect(
          find.text('Use concise bullet lists in recaps.'),
          findsOneWidget,
        );
        expect(find.text('Prefer afternoon standups.'), findsNothing);
        await tester.tap(find.widgetWithText(FilterChip, 'All'));
        await tester.pumpAndSettle();

        // Inline edit on the Writing entry
        final editButtons = find.byTooltip('Edit');
        await tester.tap(editButtons.last);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Statement'),
          'Use concise numbered lists in recaps.',
        );
        final saveChanges = find.widgetWithText(FilledButton, 'Save changes');
        await tester.ensureVisible(saveChanges);
        await tester.pumpAndSettle();
        await tester.tap(saveChanges);
        await tester.pumpAndSettle();
        expect(saveChanges, findsNothing);
        expect(
          find.text('Use concise numbered lists in recaps.'),
          findsOneWidget,
        );
        expect(
          controller.personalMemory
              .entries()
              .where((e) => e.current)
              .map((e) => e.statement),
          contains('Use concise numbered lists in recaps.'),
        );

        // Expand replaced history and restore older entry
        await tester.tap(find.text('Earlier: 1 replaced'));
        await tester.pumpAndSettle();
        expect(find.text('Prefer morning standups.'), findsOneWidget);
        await tester.tap(find.byTooltip('Make current again').first);
        await tester.pumpAndSettle();
        expect(controller.personalMemory.entry(older.id)?.current, isTrue);

        // Confirmed forget
        await tester.tap(find.byTooltip('Forget').first);
        await tester.pumpAndSettle();
        expect(find.text('Forget this?'), findsOneWidget);
        await tester.tap(find.widgetWithText(FilledButton, 'Forget'));
        await tester.pumpAndSettle();
        expect(controller.personalMemory.entry(older.id), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  });

  group('Viewport sweep (360px to 1280px, zero overflow)', () {
    const viewports = <Size>[
      Size(360, 640),
      Size(390, 700),
      Size(720, 700),
      Size(850, 700),
      Size(1024, 768),
      Size(1280, 900),
    ];

    testWidgets('MeetingsWorkspace has zero overflows across all viewports', (
      tester,
    ) async {
      await tester.runAsync(seedTwoMeetings);
      for (final (index, size) in viewports.indexed) {
        await _setSize(tester, size);
        await tester.pumpWidget(
          _themedScaffold(
            MeetingsWorkspace(controller: controller, onScopeInChat: (_) {}),
            brightness: index.isEven ? Brightness.light : Brightness.dark,
            palette: index.isEven
                ? AgpPalettes.warmEditorial
                : AgpPalettes.midnightSlate,
          ),
        );
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: 'MeetingsWorkspace overflowed at $size',
        );
      }
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('MemoryView has zero overflows across all viewports', (
      tester,
    ) async {
      controller.personalMemory.save(
        statement: 'Keep summaries crisp and cite exact speakers.',
        topic: 'Summaries',
      );
      controller.personalMemory.save(
        statement: 'I work in Eastern Time.',
        topic: 'General',
      );

      for (final (index, size) in viewports.indexed) {
        await _setSize(tester, size);
        await tester.pumpWidget(
          _themedScaffold(
            MemoryView(controller: controller, onOpenConnections: () {}),
            brightness: index.isEven ? Brightness.light : Brightness.dark,
            palette: index.isEven
                ? AgpPalettes.warmEditorial
                : AgpPalettes.obsidianRose,
          ),
        );
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: 'MemoryView overflowed at $size',
        );
      }
      await tester.pumpWidget(const SizedBox());
    });
  });
}
