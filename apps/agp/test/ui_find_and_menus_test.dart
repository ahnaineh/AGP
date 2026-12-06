import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:agp/desktop_capture_host.dart';
import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_find.dart';
import 'package:agp/desktop_meeting_records.dart';
import 'package:agp/desktop_saved_recordings.dart';
import 'package:agp/desktop_speech_profiles.dart';
import 'package:agp/desktop_speech_run.dart';
import 'package:agp/ui/find/find_palette.dart';
import 'package:agp/ui/meetings/meeting_detail_workspace.dart';
import 'package:agp/ui/meetings/meeting_overflow_menu.dart';
import 'package:agp/ui/meetings/meetings_workspace.dart';
import 'package:agp/ui/theme/agp_palettes.dart';
import 'package:agp/ui/theme/agp_theme_tokens.dart';
import 'package:agp_capture/agp_capture.dart';
import 'package:agp_media/agp_media.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _CaptureBackend implements CaptureBackend {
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
  }) => throw UnsupportedError('These tests never record.');
}

class _ScreenshotBinding extends AutomatedTestWidgetsFlutterBinding {
  @override
  bool get disableShadows => false;
}

const _screensEnv = 'AGP_FIND_SCREENS';
const _surface = ValueKey('find-test-surface');

Widget _app(Widget child, {bool reduceMotion = false}) => RepaintBoundary(
  key: _surface,
  child: MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: buildAgpThemeData(
      tokens: AgpPalettes.warmEditorial.tokensFor(Brightness.light),
    ),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
      child: child!,
    ),
    home: Scaffold(body: child),
  ),
);

void _size(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

/// Writes a PNG of the test surface when AGP_FIND_SCREENS names a directory.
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

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  await tester.runAsync(() async {
    final clock = Stopwatch()..start();
    while (finder.evaluate().isEmpty &&
        clock.elapsed < const Duration(seconds: 10)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await tester.pump(const Duration(milliseconds: 50));
    }
  });
  expect(finder, findsWidgets);
}

/// Opens the palette from a button so the dialog has a real navigator.
class _Launcher extends StatelessWidget {
  const _Launcher(this.sources);

  final FindSources Function() sources;

  @override
  Widget build(BuildContext context) => Center(
    child: TextButton(
      onPressed: () => unawaited(showFindPalette(context, sources())),
      child: const Text('Open find'),
    ),
  );
}

void main() {
  if (Platform.environment[_screensEnv] == null) {
    TestWidgetsFlutterBinding.ensureInitialized();
  } else {
    _ScreenshotBinding();
  }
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

  group('Find palette', () {
    late List<String> ran;

    FindItem item(
      FindGroup group,
      String title, {
      String? subtitle,
      String? shortcut,
      String? detail,
      List<String> keywords = const [],
      bool enabled = true,
      IconData icon = Icons.circle_outlined,
    }) => FindItem(
      group: group,
      title: title,
      subtitle: subtitle,
      shortcut: shortcut,
      detail: detail,
      keywords: keywords,
      enabled: enabled,
      icon: icon,
      onSelected: () => ran.add(title),
    );

    FindSources sources({
      Future<List<FindItem>> Function(String query)? transcripts,
    }) => FindSources(
      actions: [
        item(
          FindGroup.actions,
          'New chat',
          subtitle: 'Ask Duo a new question',
          icon: Icons.add_comment_outlined,
        ),
        item(
          FindGroup.actions,
          'Start recording',
          icon: Icons.fiber_manual_record_outlined,
        ),
        item(
          FindGroup.actions,
          'Open Settings',
          shortcut: 'Ctrl+,',
          keywords: const ['preferences'],
          icon: Icons.tune_rounded,
        ),
        item(
          FindGroup.actions,
          'Open Connections',
          subtitle: 'Models, keys and transcription',
          icon: Icons.hub_outlined,
        ),
        item(
          FindGroup.actions,
          'Meeting records',
          icon: Icons.video_library_outlined,
        ),
        item(
          FindGroup.actions,
          'Transcribe a saved recording',
          enabled: false,
          icon: Icons.subtitles_outlined,
        ),
      ],
      meetings: [
        item(
          FindGroup.meetings,
          'Pilot launch review',
          subtitle: 'Dec 3, 2026',
          icon: Icons.calendar_today_outlined,
        ),
        item(
          FindGroup.meetings,
          'Hiring sync',
          subtitle: 'Dec 1, 2026',
          icon: Icons.calendar_today_outlined,
        ),
      ],
      chats: [
        item(
          FindGroup.chats,
          'What did we decide about the pilot settings?',
          subtitle: 'Launch on Tuesday with the reduced scope.',
          icon: Icons.chat_bubble_outline,
        ),
      ],
      transcripts: transcripts,
      ask: (query) => item(
        FindGroup.ask,
        'Ask Duo “$query”',
        icon: Icons.auto_awesome_outlined,
      ),
    );

    setUp(() => ran = []);

    testWidgets('transcript search lists every match, not six', (tester) async {
      _size(tester, const Size(1000, 900));
      Future<List<FindItem>> hits(String query) async => [
        for (var i = 1; i <= 30; i++)
          item(
            FindGroup.transcripts,
            'Budget meeting $i',
            subtitle: '…the budget for line $i…',
            icon: Icons.format_quote_outlined,
          ),
      ];
      Future<int> shown({required int limit}) async {
        await tester.pumpWidget(
          _app(
            Builder(
              builder: (context) => TextButton(
                onPressed: () => unawaited(
                  showFindPalette(
                    context,
                    FindSources(transcripts: hits),
                    initialQuery: 'budget',
                    transcriptLimit: limit,
                  ),
                ),
                child: const Text('Open find'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open find'));
        await tester.pumpAndSettle();
        await tester.pump(FindPalette.transcriptDelay);
        await tester.pumpAndSettle();
        // Scroll to the end of the results, then name the last row seen.
        final list = find.descendant(
          of: find.byType(FindPalette),
          matching: find.byType(ListView),
        );
        for (var i = 0; i < 30; i++) {
          await tester.drag(list, const Offset(0, -300));
          await tester.pump();
        }
        await tester.pumpAndSettle();
        for (var n = 30; n > 0; n--) {
          if (find.text('Budget meeting $n').evaluate().isNotEmpty) return n;
        }
        return 0;
      }

      // The full palette keeps six rows per group so others stay visible.
      expect(await shown(limit: FindPalette.groupLimit), 6);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      // "Search transcripts…" shows every match.
      expect(await shown(limit: FindPalette.allTranscriptMatches), 30);
    });

    testWidgets('meeting search lists every title match, not six', (
      tester,
    ) async {
      _size(tester, const Size(1000, 900));
      // Nine meetings share one recurring title.
      final meetings = [
        for (var i = 1; i <= 9; i++)
          item(
            FindGroup.meetings,
            'Weekly sync',
            subtitle: 'Week $i',
            icon: Icons.calendar_today_outlined,
          ),
      ];
      Future<int> shown({required bool allMeetings}) async {
        await tester.pumpWidget(
          _app(
            Builder(
              builder: (context) => TextButton(
                onPressed: () => unawaited(
                  showFindPalette(
                    context,
                    FindSources(meetings: meetings),
                    initialQuery: 'weekly',
                    allMeetings: allMeetings,
                  ),
                ),
                child: const Text('Open find'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open find'));
        await tester.pumpAndSettle();
        final list = find.descendant(
          of: find.byType(FindPalette),
          matching: find.byType(ListView),
        );
        for (var i = 0; i < 10; i++) {
          await tester.drag(list, const Offset(0, -300));
          await tester.pump();
        }
        await tester.pumpAndSettle();
        for (var n = 9; n > 0; n--) {
          if (find.text('Week $n').evaluate().isNotEmpty) return n;
        }
        return 0;
      }

      // The full palette keeps six rows per group.
      expect(await shown(allMeetings: false), 6);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      // "Find a meeting…" lists all nine.
      expect(await shown(allMeetings: true), 9);
    });

    testWidgets('transcript-only search runs for a single character', (
      tester,
    ) async {
      _size(tester, const Size(1000, 900));
      final queries = <String>[];
      Future<List<FindItem>> hits(String query) async {
        queries.add(query);
        return [
          item(
            FindGroup.transcripts,
            'Tokyo planning',
            subtitle: '…次の会議は火曜日です…',
            icon: Icons.format_quote_outlined,
          ),
        ];
      }

      Future<void> open({required int minQuery}) async {
        await tester.pumpWidget(
          _app(
            Builder(
              builder: (context) => TextButton(
                onPressed: () => unawaited(
                  showFindPalette(
                    context,
                    FindSources(transcripts: hits),
                    initialQuery: '会',
                    minTranscriptQuery: minQuery,
                  ),
                ),
                child: const Text('Open find'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open find'));
        await tester.pumpAndSettle();
        await tester.pump(FindPalette.transcriptDelay);
        await tester.pumpAndSettle();
      }

      // The full palette waits for two characters.
      await open(minQuery: FindPalette.defaultMinTranscriptQuery);
      expect(queries, isEmpty);
      expect(find.text('Tokyo planning'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      // "Search transcripts…" searches one CJK character.
      await open(minQuery: 1);
      expect(queries, ['会']);
      expect(find.text('Tokyo planning'), findsOneWidget);
    });

    testWidgets('lists actions, meetings and chats before typing', (
      tester,
    ) async {
      _size(tester, const Size(1000, 900));
      await tester.pumpWidget(_app(_Launcher(sources)));
      await tester.tap(find.text('Open find'));
      await tester.pumpAndSettle();

      for (final header in ['Actions', 'Meetings', 'Chats']) {
        expect(find.text(header), findsOneWidget);
      }
      expect(find.text('Open Settings'), findsOneWidget);
      expect(find.text('Meeting records'), findsOneWidget);
      expect(find.text('Pilot launch review'), findsOneWidget);
      expect(
        find.text('What did we decide about the pilot settings?'),
        findsOneWidget,
      );
      expect(find.textContaining('Ask Duo “'), findsNothing);
      await _capture(tester, 'find-palette-empty');
    });

    testWidgets('typing filters, arrows move and Enter opens the item', (
      tester,
    ) async {
      _size(tester, const Size(1000, 900));
      await tester.pumpWidget(_app(_Launcher(sources)));
      await tester.tap(find.text('Open find'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'settings');
      await tester.pumpAndSettle();
      expect(find.text('Open Settings'), findsOneWidget);
      expect(find.text('New chat'), findsNothing);
      expect(find.text('Hiring sync'), findsNothing);
      expect(
        find.text('What did we decide about the pilot settings?'),
        findsOneWidget,
      );
      expect(find.text('Ask Duo “settings”'), findsOneWidget);

      // Open Settings is first; one step down is the matching chat.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(ran, ['What did we decide about the pilot settings?']);
      expect(find.byType(FindPalette), findsNothing);

      // Up from the first row wraps to the last row: the Ask row.
      await tester.tap(find.text('Open find'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'preferences');
      await tester.pumpAndSettle();
      expect(find.text('Open Settings'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(ran.last, 'Ask Duo “preferences”');
    });

    testWidgets('Escape closes and disabled actions do not run', (
      tester,
    ) async {
      _size(tester, const Size(1000, 900));
      await tester.pumpWidget(_app(_Launcher(sources)));
      await tester.tap(find.text('Open find'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'transcribe');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Transcribe a saved recording'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(ran, isEmpty);
      expect(find.byType(FindPalette), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(FindPalette), findsNothing);
      expect(ran, isEmpty);
    });

    testWidgets('transcript matches arrive after a short pause', (
      tester,
    ) async {
      _size(tester, const Size(1000, 900));
      final queries = <String>[];
      await tester.pumpWidget(
        _app(
          _Launcher(
            () => sources(
              transcripts: (query) async {
                queries.add(query);
                return [
                  item(
                    FindGroup.transcripts,
                    'Pilot launch review',
                    subtitle: '…we approved the pilot budget for Tuesday…',
                    detail: 'Speaker 1 · 4.0–7.2 s',
                    icon: Icons.format_quote_outlined,
                  ),
                ];
              },
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open find'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'bud');
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'budget');
      await tester.pump();
      expect(find.text('Searching transcripts…'), findsOneWidget);
      await tester.pump(FindPalette.transcriptDelay);
      await tester.pumpAndSettle();
      expect(queries, ['budget']);
      expect(find.text('In transcripts'), findsOneWidget);
      expect(find.text('Speaker 1 · 4.0–7.2 s'), findsOneWidget);
      await _capture(tester, 'find-palette-transcripts');

      await tester.tap(find.textContaining('approved the pilot budget'));
      await tester.pumpAndSettle();
      expect(ran, ['Pilot launch review']);
    });

    testWidgets('opens without motion when reduced motion is on', (
      tester,
    ) async {
      _size(tester, const Size(1000, 900));
      await tester.pumpWidget(_app(_Launcher(sources), reduceMotion: true));
      await tester.tap(find.text('Open find'));
      await tester.pump();
      final palette = find.byType(FindPalette);
      expect(palette, findsOneWidget);
      expect(
        ModalRoute.of(tester.element(palette))!.transitionDuration,
        Duration.zero,
      );
      expect(
        find.byType(FadeTransition).evaluate().where((element) {
          return find
              .descendant(of: find.byWidget(element.widget), matching: palette)
              .evaluate()
              .isNotEmpty;
        }),
        isEmpty,
      );
      await tester.pumpAndSettle();
    });

    test('shortcut label follows the platform', () {
      expect(findShortcutLabel(TargetPlatform.macOS), '⌘K');
      expect(findShortcutLabel(TargetPlatform.windows), 'Ctrl+K');
      expect(findShortcutLabel(TargetPlatform.linux), 'Ctrl+K');
    });
  });

  group('Desktop find sources', () {
    test('actions include Meeting records and Transcribe', () {
      final actions = findActionItems(
        platform: TargetPlatform.macOS,
        newChat: () {},
        openSettings: () {},
        startRecording: () {},
        meetingRecords: () {},
        transcribe: () {},
        canTranscribe: false,
      );
      final titles = actions.map((item) => item.title).toList();
      expect(
        titles,
        containsAll([
          'New question',
          'Settings',
          'Record',
          'Manage recordings',
          'Transcribe a saved recording',
        ]),
      );
      expect(
        actions.singleWhere((item) => item.title == 'Settings').shortcut,
        '⌘,',
      );
      expect(
        actions
            .singleWhere((item) => item.title == 'Transcribe a saved recording')
            .enabled,
        isFalse,
      );
      expect(
        actions
            .singleWhere((item) => item.title == 'Manage recordings')
            .matches('meeting records'),
        isTrue,
      );
    });

    test('chats are newest first and skip blank questions', () {
      final opened = <String>[];
      final items = findChatItems([
        SavedTurn('old', 'First question'),
        SavedTurn('blank', '   '),
        SavedTurn('new', 'Latest question'),
      ], onOpen: opened.add);
      expect(items.map((item) => item.title), [
        'Latest question',
        'First question',
      ]);
      items.first.onSelected();
      expect(opened, ['new']);
    });
  });

  group('Meeting menus', () {
    late Directory directory;
    late DesktopController controller;
    late DesktopCaptureHost capture;
    final meeting = Meeting(
      id: 'pilot',
      title: 'Pilot launch review',
      startedAt: DateTime(2026, 12, 3, 10),
      timezone: 'UTC',
    );
    final source = SourceInput(
      eventId: 'turn',
      sourceId: 'pilot-transcript',
      revision: 1,
      kind: SourceKind.transcript,
      content: 'We approved the pilot budget for Tuesday.',
      recordedAt: meeting.startedAt,
      ingestedAt: meeting.startedAt,
      finalized: true,
      meetingId: meeting.id,
      speakerLabel: 'Layla',
      startMs: 1000,
      endMs: 3000,
    );

    Future<void> open(WidgetTester tester) async {
      await tester.runAsync(() async {
        directory = await Directory.systemTemp.createTemp('agp-find-menus-');
        controller = await DesktopController.open(directory);
        await controller.memory.ingestMeetingSource(meeting, source);
        await controller.refresh();
        await controller.selectMeeting(meeting);
        capture = await DesktopCaptureHost.open(
          directory,
          capture: _CaptureBackend(),
          companionWindowSupported: false,
        );
      });
      addTearDown(
        () => tester.runAsync(() async {
          await capture.close();
          await controller.close();
          await directory.delete(recursive: true);
        }),
      );
    }

    testWidgets('overflow menu runs enabled actions only', (tester) async {
      final ran = <String>[];
      await tester.pumpWidget(
        _app(
          Center(
            child: MeetingOverflowMenu(
              tooltip: 'More meeting actions',
              actions: () => [
                MeetingMenuAction(
                  label: 'Meeting records',
                  icon: Icons.video_library_outlined,
                  onSelected: () => ran.add('records'),
                ),
                MeetingMenuAction(
                  label: 'Transcribe this recording',
                  icon: Icons.subtitles_outlined,
                  enabled: false,
                  onSelected: () => ran.add('transcribe'),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.tap(find.byTooltip('More meeting actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Transcribe this recording'));
      await tester.pumpAndSettle();
      expect(ran, isEmpty);
      await tester.tap(find.text('Meeting records'));
      await tester.pumpAndSettle();
      expect(ran, ['records']);
      expect(find.text('Meeting records'), findsNothing);
    });

    testWidgets('library toolbar keeps Meeting records in the ⋯ menu', (
      tester,
    ) async {
      _size(tester, const Size(1280, 860));
      await open(tester);
      await tester.pumpWidget(
        _app(MeetingsWorkspace(controller: controller, capture: capture)),
      );
      await tester.pumpAndSettle();

      expect(
        find.widgetWithText(TextButton, 'Manage recordings'),
        findsNothing,
      );
      expect(find.widgetWithText(TextButton, 'Transcribe'), findsNothing);
      // The in-page transcript search stays.
      expect(
        find.widgetWithText(TextField, 'Find exact words across transcripts'),
        findsOneWidget,
      );

      // Library toolbar menu, plus the meeting header's own menu.
      expect(
        find.byKey(const ValueKey('meeting-overflow-menu')),
        findsOneWidget,
      );
      final menus = find.byKey(const ValueKey('library-overflow-menu'));
      expect(menus, findsOneWidget);
      await tester.tap(menus);
      await tester.pumpAndSettle();
      expect(find.text('Manage recordings'), findsOneWidget);
      await tester.tap(find.text('Manage recordings'));
      await _waitFor(tester, find.byType(DesktopMeetingRecordsPage));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('meeting ⋯ menu offers Transcribe and Meeting records', (
      tester,
    ) async {
      _size(tester, const Size(1280, 860));
      await open(tester);
      final speech = DesktopSpeechRun(
        profiles: DesktopSpeechProfiles(directory),
        memory: controller.memory,
        mediaRoot: capture.mediaRoot,
        inspectMedia: capture.inspectMedia,
        save: (fn) => fn(),
        onSaved: (_, _, _) async {},
      );
      addTearDown(speech.dispose);
      final recordings = DesktopSavedRecordings(
        memory: controller.memory,
        inspectMedia: capture.inspectMedia,
        notes: controller.notes,
      );
      final saved = RecoveryEntry(
        SegmentSpec(
          sessionId: meeting.id,
          trackId: 'microphone',
          epochId: 'initial',
          segmentId: 'clip',
          relativePath: 'clip.wav',
          format: PcmFormat(sampleRate: 48000, channels: 1),
          startFrame: 0,
          maxFrames: 1,
        ),
        RecoveryState.ready,
        frames: 1,
      );
      await tester.pumpWidget(
        _app(
          MeetingDetailWorkspace(
            controller: controller,
            meeting: meeting,
            capture: capture,
            speech: speech,
            recordings: recordings,
            recordingStatus: 'Recording saved',
            savedAudioLoader: () async => [saved],
          ),
        ),
      );
      await _waitFor(tester, find.text('Open audio'));
      await tester.pumpAndSettle();

      // Transcribe left the audio strip; it lives in the meeting menu now.
      expect(find.widgetWithText(FilledButton, 'Transcribe'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('meeting-overflow-menu')));
      await tester.pumpAndSettle();
      expect(find.text('Meeting records'), findsOneWidget);
      expect(find.text('Transcribe this recording'), findsOneWidget);
      await _capture(tester, 'meeting-overflow-menu');

      await tester.tap(find.text('Transcribe this recording'));
      await _waitFor(tester, find.text('Transcribe a saved recording'));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('transcript hits become palette rows for their meeting', (
      tester,
    ) async {
      await open(tester);
      await tester.pumpWidget(_app(const SizedBox()));
      final hits = (await tester.runAsync(
        () => controller.memory.findSources('budget'),
      ))!;
      final opened = <(String, SourceRef)>[];
      final items = findTranscriptItems(
        tester.element(find.byType(SizedBox).last),
        hits,
        controller.meetings,
        'budget',
        onOpen: (id, ref) => opened.add((id, ref)),
      );
      expect(items.single.title, 'Pilot launch review');
      expect(items.single.subtitle, contains('pilot budget'));
      await items.single.onSelected();
      expect(opened.single.$1, 'pilot');
      expect(opened.single.$2.sourceId, 'pilot-transcript');
    });
  });
}
