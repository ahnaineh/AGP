import 'dart:io';

import 'package:agp/desktop_capture.dart';
import 'package:agp/desktop_capture_host.dart';
import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_notes.dart';
import 'package:agp/main.dart';
import 'package:agp/ui/duo/duo_loader.dart';
import 'package:agp/ui/duo/duo_mark.dart';
import 'package:agp/ui/preferences/ui_preferences.dart';
import 'package:agp/ui/preferences/ui_preferences_store.dart';
import 'package:agp/ui/recording/audio_popover.dart';
import 'package:agp/ui/recording/floating_recording_pill.dart';
import 'package:agp/ui/motion/destination_fade.dart';
import 'package:agp/ui/shell/agp_shell_header.dart';
import 'package:agp/ui/meetings/meeting_facts.dart' show MeetingRowStatus;
import 'package:agp/ui/shell/agp_sidebar.dart';
import 'package:flutter/gestures.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

final class _FakeStopwatch extends Stopwatch {
  Duration _elapsed = Duration.zero;
  bool _running = false;

  void advance(Duration delta) {
    if (_running) {
      _elapsed += delta;
    }
  }

  @override
  bool get isRunning => _running;

  @override
  Duration get elapsed => _elapsed;

  @override
  int get elapsedMicroseconds => _elapsed.inMicroseconds;

  @override
  int get elapsedMilliseconds => _elapsed.inMilliseconds;

  @override
  void start() => _running = true;

  @override
  void stop() => _running = false;

  @override
  void reset() => _elapsed = Duration.zero;
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('agp-shell-rec-test-');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Widget wrapThemed(
    Widget child, {
    Brightness brightness = Brightness.light,
    bool disableAnimations = false,
  }) {
    final theme = UiPreferences.defaults.themeDataFor(brightness);
    return MaterialApp(
      theme: theme,
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(disableAnimations: disableAnimations),
          child: Scaffold(body: child),
        ),
      ),
    );
  }

  Widget wrapViewport(
    Widget child, {
    Brightness brightness = Brightness.light,
  }) {
    final theme = UiPreferences.defaults.themeDataFor(brightness);
    return MaterialApp(
      theme: theme,
      home: Scaffold(body: child),
    );
  }

  Future<DesktopCaptureController> openController({
    bool routesReady = true,
    bool supportPause = true,
    Stopwatch? elapsedStopwatch,
    VoidCallback? onStart,
    VoidCallback? onStop,
    VoidCallback? onPause,
    VoidCallback? onResume,
  }) {
    return DesktopCaptureController.open(
      preferences: File('${tempDir.path}/capture-preferences'),
      routesReady: routesReady,
      elapsedStopwatch: elapsedStopwatch,
      start: (_) async => onStart?.call(),
      stop: () async => onStop?.call(),
      pause: supportPause ? () async => onPause?.call() : null,
      resume: supportPause ? () async => onResume?.call() : null,
    );
  }

  group('AgpSidebar & AgpShellLayout', () {
    testWidgets(
      'focus order contract: Tab, Tab, Enter activates Meetings at 360x540 and 1280x900',
      (tester) async {
        for (final size in const [Size(360, 540), Size(1280, 900)]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          var selected = AgpDestination.chat;
          await tester.pumpWidget(
            wrapViewport(
              StatefulBuilder(
                builder: (context, setState) => AgpShellLayout(
                  sidebar: AgpSidebar(
                    selected: selected,
                    onSelectDestination: (dest) =>
                        setState(() => selected = dest),
                    onToggleCollapsed: () {},
                    meetings: [
                      SidebarMeetingItem(
                        meetingId: 'm1',
                        title: 'Weekly sync',
                        startedAt: _sidebarDay,
                      ),
                    ],
                  ),
                  child: const Center(
                    child: TextField(
                      decoration: InputDecoration(
                        hintText: 'Ask a question or follow up',
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(selected, AgpDestination.chat);
          // Import, saved answers, the theme toggle and "On this device"
          // moved out of the sidebar, so they add no focus stops here.
          expect(find.text('Import text'), findsNothing);
          expect(find.text('Saved answers'), findsNothing);
          expect(find.text('On this device'), findsNothing);
          expect(find.byIcon(Icons.brightness_auto_outlined), findsNothing);

          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();

          expect(
            selected,
            AgpDestination.meetings,
            reason: 'Tab, Tab, Enter must activate Meetings at $size',
          );
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      'focus order contract holds when desktop sidebar is collapsed to icon rail',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        var selected = AgpDestination.chat;
        await tester.pumpWidget(
          wrapViewport(
            StatefulBuilder(
              builder: (context, setState) => AgpShellLayout(
                sidebar: AgpSidebar(
                  selected: selected,
                  collapsed: true,
                  onToggleCollapsed: () {},
                  onSelectDestination: (dest) =>
                      setState(() => selected = dest),
                ),
                child: const SizedBox.expand(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();

        expect(selected, AgpDestination.meetings);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'hides Record button cleanly when capture is null and shows quick-access lists',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        String? openedMeeting;
        var collapsed = false;

        await tester.pumpWidget(
          wrapViewport(
            StatefulBuilder(
              builder: (context, setState) => AgpShellLayout(
                sidebar: AgpSidebar(
                  selected: AgpDestination.chat,
                  collapsed: collapsed,
                  onToggleCollapsed: () =>
                      setState(() => collapsed = !collapsed),
                  onSelectDestination: (_) {},
                  meetings: [
                    SidebarMeetingItem(
                      meetingId: 'm-1',
                      title: 'Design critique',
                      startedAt: _sidebarDay,
                    ),
                    SidebarMeetingItem(
                      meetingId: 'm-2',
                      title: 'Sprint planning',
                      startedAt: _sidebarDay,
                    ),
                    SidebarMeetingItem(
                      meetingId: 'm-3',
                      title: 'Customer call',
                      startedAt: _sidebarDay,
                    ),
                    SidebarMeetingItem(
                      meetingId: 'm-4',
                      title: 'Architecture review',
                      startedAt: _sidebarDay,
                    ),
                    SidebarMeetingItem(
                      meetingId: 'm-5',
                      title: 'Release check',
                      startedAt: _sidebarDay,
                    ),
                    SidebarMeetingItem(
                      meetingId: 'm-6',
                      title: 'Sixth meeting',
                      startedAt: _sidebarDay,
                    ),
                  ],
                  onOpenMeeting: (id) => openedMeeting = id,
                ),
                child: const SizedBox.expand(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Record button must be completely absent when capture == null.
        expect(find.text('Record'), findsNothing);
        expect(find.text('Recording'), findsNothing);

        // Every meeting is listed (no five-item cap) and opens on tap.
        expect(find.text('Release check'), findsOneWidget);
        expect(find.text('Sixth meeting'), findsOneWidget);

        await tester.tap(find.text('Design critique'));
        await tester.pumpAndSettle();
        expect(openedMeeting, 'm-1');

        // The footer holds only Settings: saved answers, Import, the theme
        // toggle and "On this device" now live in Ask, Meetings, Ctrl+K and
        // Settings.
        expect(find.text('Saved answers'), findsNothing);
        expect(find.text('Import text'), findsNothing);
        expect(find.text('On this device'), findsNothing);
        expect(find.byIcon(Icons.brightness_auto_outlined), findsNothing);
        expect(find.byIcon(Icons.lock_outline_rounded), findsNothing);

        // Collapse toggles sidebar width to collapsedWidth (68px).
        await tester.tap(find.byTooltip(r'Collapse sidebar (Ctrl+\)'));
        await tester.pumpAndSettle();
        expect(collapsed, isTrue);
        final sidebarBox = tester.getSize(find.byType(AgpSidebar));
        expect(sidebarBox.width, AgpSidebar.collapsedWidth);
      },
    );

    testWidgets('Recent meetings lists the newest meeting first', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final dir = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('agp_recent_order_'),
      ))!;
      final c = (await tester.runAsync(() => DesktopController.open(dir)))!;
      addTearDown(() async {
        await tester.runAsync(c.close);
        await tester.runAsync(() => dir.delete(recursive: true));
      });
      // Storage order (by id and by insertion) is a, b, c; dates are not.
      final today = DateTime.utc(2026, 12, 4, 15);
      const seeded = [
        ('a-oldest', 'Oldest planning', 10),
        ('b-newest', 'Newest launch review', 0),
        ('c-middle', 'Middle design sync', 5),
      ];
      await tester.runAsync(() async {
        for (final (id, title, daysAgo) in seeded) {
          final start = today.subtract(Duration(days: daysAgo));
          await c.memory.ingestMeetingSource(
            Meeting(id: id, title: title, startedAt: start, timezone: 'UTC'),
            SourceInput(
              eventId: 'ev-$id',
              sourceId: 'import/$id/0',
              revision: 1,
              kind: SourceKind.transcript,
              content: 'Notes for $title.',
              recordedAt: start,
              ingestedAt: start,
              meetingId: id,
              finalized: true,
            ),
          );
        }
        await c.refresh();
      });
      expect(
        c.meetings.map((m) => m.id),
        isNot(['b-newest', 'c-middle', 'a-oldest']),
      );

      await tester.pumpWidget(AgpApp(controller: c));
      await tester.pumpAndSettle();

      double top(String title) => tester
          .getTopLeft(
            find.descendant(
              of: find.byType(AgpSidebar),
              matching: find.text(title),
            ),
          )
          .dy;
      expect(top('Newest launch review'), lessThan(top('Middle design sync')));
      expect(top('Middle design sync'), lessThan(top('Oldest planning')));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets(
      'AgpShellLayout preserves child TextField state across 360x540 -> 1280x900 resize',
      (tester) async {
        tester.view.physicalSize = const Size(360, 540);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          wrapViewport(
            AgpShellLayout(
              sidebar: AgpSidebar(
                selected: AgpDestination.chat,
                onSelectDestination: (_) {},
              ),
              child: const Center(
                child: TextField(
                  decoration: InputDecoration(hintText: 'Draft composer'),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField), 'Preserved draft text');
        await tester.pump();
        expect(find.text('Preserved draft text'), findsOneWidget);

        tester.view.physicalSize = const Size(1280, 900);
        await tester.pumpAndSettle();
        expect(find.text('Preserved draft text'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Right-click on Record toggles anchored AudioPopover and dismisses on Esc or outside tap',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final controller = (await tester.runAsync(openController))!;
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          wrapViewport(
            AgpShellLayout(
              sidebar: AgpSidebar(
                selected: AgpDestination.chat,
                onSelectDestination: (_) {},
                captureController: controller,
              ),
              child: const Center(child: Text('Workspace canvas')),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Record'), findsOneWidget);
        expect(find.byType(AudioPopover), findsNothing);

        await tester.tap(find.text('Record'), buttons: kSecondaryButton);
        await tester.pumpAndSettle();
        expect(find.byType(AudioPopover), findsOneWidget);
        expect(find.text('Start recording'), findsOneWidget);

        // Dismiss via outside tap on workspace canvas.
        await tester.tapAt(const Offset(900, 300));
        await tester.pumpAndSettle();
        expect(find.byType(AudioPopover), findsNothing);

        // Reopen and dismiss via Escape key.
        await tester.tap(find.text('Record'), buttons: kSecondaryButton);
        await tester.pumpAndSettle();
        expect(find.byType(AudioPopover), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byType(AudioPopover), findsNothing);

        // Reopen and dismiss via Close icon button.
        await tester.tap(find.text('Record'), buttons: kSecondaryButton);
        await tester.pumpAndSettle();
        expect(find.byType(AudioPopover), findsOneWidget);

        await tester.tap(find.byTooltip('Close audio controls'));
        await tester.pumpAndSettle();
        expect(find.byType(AudioPopover), findsNothing);
      },
    );
    testWidgets(
      'Record starts in one click when routes are ready, else opens options',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        for (final ready in const [true, false]) {
          var starts = 0;
          final controller = (await tester.runAsync(
            () => openController(routesReady: ready, onStart: () => starts++),
          ))!;
          await tester.pumpWidget(
            wrapViewport(
              AgpShellLayout(
                sidebar: AgpSidebar(
                  key: ValueKey(ready),
                  selected: AgpDestination.chat,
                  onSelectDestination: (_) {},
                  captureController: controller,
                ),
                child: const SizedBox.expand(),
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.text('Record'));
          await tester.pump();
          await tester.pump();
          if (ready) {
            expect(starts, 1);
            expect(find.byType(AudioPopover), findsNothing);
            expect(find.text('Recording'), findsOneWidget);
            await tester.runAsync(controller.stop);
          } else {
            expect(starts, 0);
            expect(find.byType(AudioPopover), findsOneWidget);
          }
          await tester.pumpWidget(const SizedBox());
          controller.dispose();
        }
      },
    );
  });

  group('Sidebar accessibility and page fade', () {
    testWidgets('Record and Search or ask can be activated by screen readers', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final semantics = tester.ensureSemantics();
      var starts = 0;
      var asks = 0;
      final controller = (await tester.runAsync(
        () => openController(onStart: () => starts++),
      ))!;
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        wrapViewport(
          AgpShellLayout(
            sidebar: AgpSidebar(
              selected: AgpDestination.chat,
              onSelectDestination: (_) {},
              captureController: controller,
              onAskOrFind: () => asks++,
            ),
            child: const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      tester.semantics.tap(find.semantics.byLabel('Search or ask (Ctrl+K)'));
      expect(asks, 1);
      tester.semantics.tap(find.semantics.byLabel('Record'));
      await tester.pump();
      await tester.pump();
      expect(starts, 1);
      await tester.runAsync(controller.stop);
      semantics.dispose();
    });

    testWidgets('page state survives the destination fade', (tester) async {
      Widget page(Object destination) => MaterialApp(
        home: Scaffold(
          body: DestinationFade(
            destination: destination,
            child: const _Counter(),
          ),
        ),
      );
      await tester.pumpWidget(page('a'));
      await tester.tap(find.text('Count 0'));
      await tester.pump();
      expect(find.text('Count 1'), findsOneWidget);

      await tester.pumpWidget(page('b'));
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tap(find.text('Count 1'));
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.text('Count 2'), findsOneWidget);
    });
  });

  group('AgpShellHeader', () {
    testWidgets(
      'renders title, subtitle, badge, and actions cleanly at 360px and 1280px',
      (tester) async {
        for (final width in const [360.0, 1280.0]) {
          tester.view.physicalSize = Size(width, 600);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          await tester.pumpWidget(
            wrapViewport(
              Column(
                children: [
                  AgpShellHeader(
                    title:
                        'Very long workspace view title for testing ellipsis',
                    subtitle: 'Secondary quiet status line',
                    badge: const Chip(label: Text('2 sources')),
                    actions: [
                      TextButton(
                        onPressed: () {},
                        child: const Text('Import text'),
                      ),
                      IconButton(
                        tooltip: 'Inspector',
                        onPressed: () {},
                        icon: const Icon(Icons.view_sidebar_outlined),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('Import text'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
      },
    );
  });

  group('AudioPopover', () {
    testWidgets(
      'wires auto-detect toggle, start/pause/resume/stop, and elapsed timer',
      (tester) async {
        var starts = 0;
        var pauses = 0;
        var resumes = 0;
        var stops = 0;
        final controller = (await tester.runAsync(
          () => openController(
            onStart: () => starts++,
            onPause: () => pauses++,
            onResume: () => resumes++,
            onStop: () => stops++,
          ),
        ))!;
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          wrapThemed(
            Center(
              child: AudioPopover(
                controller: controller,
                elapsedOverride: const Duration(minutes: 2, seconds: 5),
              ),
            ),
            disableAnimations: true,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Record a meeting'), findsOneWidget);
        expect(find.text('Auto-detect meetings'), findsOneWidget);
        expect(controller.autoStart, isFalse);

        // Toggle auto-detect preference (multi-step atomic file write).
        await tester.tap(find.byType(Switch));
        await tester.pump();
        for (
          var i = 0;
          i < 200 && (controller.savingPreference || !controller.autoStart);
          i++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        await tester.pumpAndSettle();
        expect(controller.autoStart, isTrue);

        // Start recording -> Pause -> Resume -> Stop.
        await tester.tap(find.text('Start recording'));
        await tester.pump();
        expect(starts, 1);
        expect(find.text('Recording meeting'), findsOneWidget);
        expect(find.text('02:05'), findsOneWidget);

        await tester.tap(find.text('Pause'));
        await tester.pump();
        expect(pauses, 1);
        expect(find.text('Recording paused'), findsOneWidget);

        await tester.tap(find.text('Resume'));
        await tester.pump();
        expect(resumes, 1);
        expect(find.text('Recording meeting'), findsOneWidget);

        await tester.tap(find.text('Stop recording'));
        await tester.pump();
        expect(stops, 1);
        expect(find.text('Start recording'), findsOneWidget);
      },
    );

    testWidgets(
      'preserves controller elapsed duration across closing and reopening AudioPopover during recording and pause',
      (tester) async {
        final watch = _FakeStopwatch();
        final controller = (await tester.runAsync(
          () => openController(elapsedStopwatch: watch),
        ))!;
        addTearDown(controller.dispose);

        await tester.runAsync(controller.startManual);
        watch.advance(const Duration(minutes: 2, seconds: 17));

        // Open AudioPopover mid-recording: shows authoritative 02:17, not 00:00.
        await tester.pumpWidget(
          wrapThemed(
            Center(child: AudioPopover(controller: controller)),
            disableAnimations: true,
          ),
        );
        await tester.pump();
        expect(find.text('02:17'), findsOneWidget);

        // Close popover while recording continues.
        await tester.pumpWidget(wrapThemed(const SizedBox.shrink()));
        watch.advance(const Duration(seconds: 25));

        // Reopen popover: elapsed preserved and advanced to 02:42.
        await tester.pumpWidget(
          wrapThemed(
            Center(child: AudioPopover(controller: controller)),
            disableAnimations: true,
          ),
        );
        await tester.pump();
        expect(find.text('02:42'), findsOneWidget);

        // Pause recording: elapsed freezes even as time passes while closed.
        await tester.tap(find.text('Pause'));
        await tester.pump();
        expect(find.text('Recording paused'), findsOneWidget);
        expect(find.text('02:42'), findsOneWidget);

        await tester.pumpWidget(wrapThemed(const SizedBox.shrink()));
        watch.advance(const Duration(seconds: 40));

        // Reopen popover while paused: still shows 02:42 (not reset to 00:00).
        await tester.pumpWidget(
          wrapThemed(
            Center(child: AudioPopover(controller: controller)),
            disableAnimations: true,
          ),
        );
        await tester.pump();
        expect(find.text('Recording paused'), findsOneWidget);
        expect(find.text('02:42'), findsOneWidget);

        // Stop resets controller elapsed back to zero.
        await tester.tap(find.text('Stop recording'));
        await tester.pump();
        expect(controller.elapsed, Duration.zero);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'shows Pop out companion window only when supportsCompanionWindow is true',
      (tester) async {
        const channel = MethodChannel('org.agp.notebook/desktop_capture');
        final calls = <MethodCall>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          (call) async {
            calls.add(call);
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            channel,
            null,
          ),
        );

        final supportedHost = (await tester.runAsync(() async {
          final host = await DesktopCaptureHost.open(
            tempDir,
            companionWindowSupported: true,
          );
          addTearDown(host.close);
          return host;
        }))!;

        await tester.pumpWidget(
          wrapThemed(Center(child: AudioPopover(capture: supportedHost))),
        );
        await tester.pumpAndSettle();

        expect(find.text('Pop out companion window'), findsOneWidget);
        await tester.tap(find.text('Pop out companion window'));
        await tester.pumpAndSettle();
        expect(calls.map((c) => c.method), contains('showCompanionWindow'));

        final unsupportedHost = (await tester.runAsync(() async {
          final host = await DesktopCaptureHost.open(
            tempDir,
            companionWindowSupported: false,
          );
          addTearDown(host.close);
          return host;
        }))!;

        await tester.pumpWidget(
          wrapThemed(Center(child: AudioPopover(capture: unsupportedHost))),
        );
        await tester.pumpAndSettle();
        expect(find.text('Pop out companion window'), findsNothing);
      },
    );
  });

  group('FloatingRecordingPill', () {
    testWidgets('hides completely when capture is null or idle', (
      tester,
    ) async {
      // Null capture/controller -> hidden.
      await tester.pumpWidget(
        wrapThemed(const Stack(children: [FloatingRecordingPill()])),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AgpLiveRecordingDot), findsNothing);
      expect(find.text('Stop'), findsNothing);

      // Idle controller -> hidden.
      final controller = (await tester.runAsync(openController))!;
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        wrapThemed(
          Stack(children: [FloatingRecordingPill(controller: controller)]),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AgpLiveRecordingDot), findsNothing);
      expect(find.text('Stop'), findsNothing);
    });

    testWidgets(
      'shows timer, quick-note inline popover, pause/resume, stop, and transcribing state',
      (tester) async {
        final savedNotes = <(String, RecordingNoteAnchor?)>[];
        final controller = (await tester.runAsync(openController))!;
        addTearDown(controller.dispose);

        await tester.runAsync(controller.startManual);

        await tester.pumpWidget(
          wrapThemed(
            Stack(
              children: [
                FloatingRecordingPill(
                  controller: controller,
                  elapsedOverride: const Duration(minutes: 1, seconds: 24),
                  onSaveQuickNote: (text, anchor) =>
                      savedNotes.add((text, anchor)),
                ),
              ],
            ),
            disableAnimations: true,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('01:24'), findsOneWidget);
        expect(find.text('Note'), findsOneWidget);
        expect(find.byTooltip('Pause recording'), findsOneWidget);
        expect(find.byTooltip('Stop recording'), findsOneWidget);
        // Duo listens while recording, beside the live dot.
        DuoPose recordingPose() => tester
            .widget<DuoMark>(find.byKey(const ValueKey('recording-duo')))
            .pose;
        expect(recordingPose(), DuoPose.listening);
        expect(find.byType(AgpLiveRecordingDot), findsOneWidget);

        // Open inline quick-note popover right above the pill.
        await tester.tap(find.text('Note'));
        await tester.pumpAndSettle();
        expect(find.text('Quick note · 01:24'), findsOneWidget);

        // Empty submission shows validation error.
        await tester.tap(find.text('Save note'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Enter a note'), findsOneWidget);
        expect(savedNotes, isEmpty);

        // Valid quick note saves and closes popover.
        await tester.enterText(
          find.byType(TextField),
          'Follow up on launch date',
        );
        await tester.tap(find.text('Save note'));
        await tester.pumpAndSettle();
        expect(savedNotes, hasLength(1));
        expect(savedNotes.single.$1, 'Follow up on launch date');
        expect(find.text('Quick note · 01:24'), findsNothing);

        // Pause -> Resume -> Stop.
        await tester.tap(find.byTooltip('Pause recording'));
        await tester.pump();
        expect(find.text('Paused'), findsOneWidget);
        expect(find.byTooltip('Resume recording'), findsOneWidget);
        await tester.pump(DuoMark.poseTransition);
        expect(recordingPose(), DuoPose.idle);

        await tester.tap(find.byTooltip('Resume recording'));
        await tester.pump();
        expect(find.byTooltip('Pause recording'), findsOneWidget);

        await tester.tap(find.byTooltip('Stop recording'));
        await tester.pump();
        expect(find.text('01:24'), findsNothing);

        // Transcribing state shows calm transcription pill while idle.
        await tester.pumpWidget(
          wrapThemed(
            Stack(
              children: [
                FloatingRecordingPill(
                  controller: controller,
                  isTranscribing: true,
                  transcribingLabel: 'Transcribing meeting…',
                ),
              ],
            ),
            disableAnimations: true,
          ),
        );
        await tester.pump();
        expect(find.text('Transcribing meeting…'), findsOneWidget);
        // The transcribing spinner is Duo's loader, still labelled.
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.byType(DuoLoader), findsOneWidget);
        expect(
          tester.widget<DuoLoader>(find.byType(DuoLoader)).semanticLabel,
          'Transcribing',
        );
      },
    );

    testWidgets(
      'shows pop-out icon button only when supportsCompanionWindow is true',
      (tester) async {
        const channel = MethodChannel('org.agp.notebook/desktop_capture');
        final calls = <MethodCall>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          (call) async {
            calls.add(call);
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            channel,
            null,
          ),
        );

        final controller = (await tester.runAsync(openController))!;
        addTearDown(controller.dispose);
        await tester.runAsync(controller.startManual);

        final supportedHost = (await tester.runAsync(() async {
          final host = await DesktopCaptureHost.open(
            tempDir,
            companionWindowSupported: true,
          );
          addTearDown(host.close);
          return host;
        }))!;

        await tester.pumpWidget(
          wrapThemed(
            Stack(
              children: [
                FloatingRecordingPill(
                  capture: supportedHost,
                  controller: controller,
                  onSaveQuickNote: (_, _) {},
                ),
              ],
            ),
            disableAnimations: true,
          ),
        );
        await tester.pump();

        expect(find.byTooltip('Pop out recording window'), findsOneWidget);
        await tester.tap(find.byTooltip('Pop out recording window'));
        await tester.pump();
        expect(calls.map((c) => c.method), contains('showCompanionWindow'));

        final unsupportedHost = (await tester.runAsync(() async {
          final host = await DesktopCaptureHost.open(
            tempDir,
            companionWindowSupported: false,
          );
          addTearDown(host.close);
          return host;
        }))!;

        await tester.pumpWidget(
          wrapThemed(
            Stack(
              children: [
                FloatingRecordingPill(
                  capture: unsupportedHost,
                  controller: controller,
                  onSaveQuickNote: (_, _) {},
                ),
              ],
            ),
            disableAnimations: true,
          ),
        );
        await tester.pump();
        expect(find.byTooltip('Pop out recording window'), findsNothing);
      },
    );

    testWidgets(
      'zero RenderFlex overflows from 360px to 1280px across Light and Dark',
      (tester) async {
        final controller = (await tester.runAsync(openController))!;
        addTearDown(controller.dispose);
        await tester.runAsync(controller.startManual);

        final supportedHost = (await tester.runAsync(() async {
          final host = await DesktopCaptureHost.open(
            tempDir,
            companionWindowSupported: true,
          );
          addTearDown(host.close);
          return host;
        }))!;

        const viewports = [
          Size(360, 540),
          Size(390, 640),
          Size(650, 500),
          Size(720, 700),
          Size(760, 700),
          Size(1000, 900),
          Size(1280, 900),
        ];

        for (final brightness in Brightness.values) {
          for (final size in viewports) {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1.0;
            addTearDown(tester.view.resetPhysicalSize);
            addTearDown(tester.view.resetDevicePixelRatio);

            await tester.pumpWidget(
              MaterialApp(
                theme: UiPreferences.defaults.themeDataFor(brightness),
                home: MediaQuery(
                  data: MediaQueryData(size: size, disableAnimations: true),
                  child: Scaffold(
                    body: AgpShellLayout(
                      sidebar: AgpSidebar(
                        selected: AgpDestination.chat,
                        onSelectDestination: (_) {},
                        onToggleCollapsed: () {},
                        capture: supportedHost,
                        captureController: controller,
                        meetings: [
                          SidebarMeetingItem(
                            meetingId: 'm1',
                            title: 'Product architecture sync',
                            status: MeetingRowStatus.recording,
                            startedAt: _sidebarDay,
                          ),
                        ],
                      ),
                      bottomBar: FloatingRecordingPill(
                        capture: supportedHost,
                        controller: controller,
                        elapsedOverride: const Duration(
                          hours: 1,
                          minutes: 4,
                          seconds: 9,
                        ),
                        onSaveQuickNote: (_, _) {},
                      ),
                      child: Column(
                        children: [
                          AgpShellHeader(
                            title: 'Chat',
                            subtitle: 'Local workspace',
                            actions: [
                              TextButton(
                                onPressed: () {},
                                child: const Text('Sources'),
                              ),
                            ],
                          ),
                          const Expanded(child: SizedBox.expand()),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pump();
            expect(
              tester.takeException(),
              isNull,
              reason: 'Unexpected overflow/exception at $size ($brightness)',
            );
          }
        }
      },
    );
  });

  testWidgets('last scroll item stays fully above the docked bar', (
    tester,
  ) async {
    final controller = (await tester.runAsync(openController))!;
    addTearDown(controller.dispose);
    await tester.runAsync(controller.startManual);
    await tester.runAsync(controller.pause);

    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    var tappedLast = false;
    await tester.pumpWidget(
      wrapThemed(
        AgpShellLayout(
          sidebar: const SizedBox.shrink(),
          bottomBar: FloatingRecordingPill(controller: controller),
          child: ListView(
            controller: scroll,
            padding: EdgeInsets.zero,
            children: [
              const SizedBox(height: 1000),
              Center(
                child: TextButton(
                  onPressed: () => tappedLast = true,
                  child: const Text('Last item'),
                ),
              ),
            ],
          ),
        ),
        disableAnimations: true,
      ),
    );
    final last = find.widgetWithText(TextButton, 'Last item');
    await tester.scrollUntilVisible(
      last,
      250,
      scrollable: find.byType(Scrollable),
    );
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pump();
    final bar = find.byType(FloatingRecordingPill);
    expect(
      tester.getBottomLeft(last).dy,
      lessThanOrEqualTo(tester.getTopLeft(bar).dy),
    );
    expect(last.hitTestable(), findsOneWidget);
    await tester.tap(last);
    expect(tappedLast, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('native companion defaults to pinned and restores the toggle', (
    tester,
  ) async {
    const channel = MethodChannel('org.agp.notebook/desktop_capture');
    const codec = StandardMethodCodec();
    final messenger = tester.binding.defaultBinaryMessenger;
    final pinUpdates = <bool>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'update') {
        pinUpdates.add(
          (call.arguments as Map<Object?, Object?>)['companionPinned']! as bool,
        );
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final (preferences, host) = (await tester.runAsync(() async {
      final preferences = await UiPreferencesStore.open(tempDir);
      final host = await DesktopCaptureHost.open(
        tempDir,
        uiPreferences: preferences,
      );
      await host.controls.connectLinux();
      return (preferences, host);
    }))!;
    expect(pinUpdates, [true]);

    Future<void> setPinned(bool pinned) async {
      await messenger.handlePlatformMessage(
        channel.name,
        codec.encodeMethodCall(MethodCall('setCompanionPinned', pinned)),
        (ByteData? reply) {
          expect(reply, isNotNull);
          expect(codec.decodeEnvelope(reply!), isNull);
        },
      );
      await preferences.flush();
    }

    await tester.runAsync(() => setPinned(false));
    expect(pinUpdates, [true, false]);
    expect(preferences.preferences.companionPinned, isFalse);
    await tester.runAsync(host.close);
    preferences.dispose();

    await tester.runAsync(() async {
      final reopened = await UiPreferencesStore.open(tempDir);
      expect(reopened.preferences.companionPinned, isFalse);
      final nextHost = await DesktopCaptureHost.open(
        tempDir,
        uiPreferences: reopened,
      );
      try {
        await nextHost.controls.connectLinux();
        expect(pinUpdates.last, isFalse);
        await messenger.handlePlatformMessage(
          channel.name,
          codec.encodeMethodCall(const MethodCall('setCompanionPinned', true)),
          (_) {},
        );
        await reopened.flush();
        expect(pinUpdates.last, isTrue);
      } finally {
        await nextHost.close();
        reopened.dispose();
      }
      final saved = await UiPreferencesStore.open(tempDir);
      expect(saved.preferences.companionPinned, isTrue);
      saved.dispose();
    });
  });

  test('formatRecordingDuration formats MM:SS and H:MM:SS cleanly', () {
    expect(formatRecordingDuration(Duration.zero), '00:00');
    expect(formatRecordingDuration(const Duration(seconds: 7)), '00:07');
    expect(
      formatRecordingDuration(const Duration(minutes: 12, seconds: 34)),
      '12:34',
    );
    expect(
      formatRecordingDuration(const Duration(hours: 1, minutes: 3, seconds: 5)),
      '1:03:05',
    );
    expect(formatRecordingDuration(const Duration(seconds: -5)), '00:00');
  });
}

class _Counter extends StatefulWidget {
  const _Counter();

  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  int _count = 0;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: () => setState(() => _count++),
    child: Text('Count $_count'),
  );
}

final _sidebarDay = DateTime(2026, 11, 2, 10);
