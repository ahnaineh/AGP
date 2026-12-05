import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:agp/desktop_answer_surface.dart';
import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_evidence.dart';
import 'package:agp/ui/chat/answer_blocks.dart';
import 'package:agp/ui/chat/chat_composer.dart';
import 'package:agp/ui/chat/chat_view.dart';
import 'package:agp/ui/chat/evidence_inspector.dart';
import 'package:agp/ui/chat/markdown_block_view.dart';
import 'package:agp/ui/preferences/ui_preferences.dart';
import 'package:agp/ui/preferences/ui_preferences_store.dart';
import 'package:agp/ui/theme/agp_palettes.dart';
import 'package:agp/ui/theme/agp_theme_tokens.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'desktop_integration_test.dart'
    show call, message, offlineProvider, openAiResponse, planningSource;

Future<void> _loadPreviewFonts() async {
  final lato = FontLoader('Lato');
  for (final style in ['Regular', 'Semibold', 'Bold']) {
    lato.addFont(rootBundle.load('assets/fonts/Lato-$style.ttf'));
  }
  await lato.load();
  await (FontLoader(
    'MaterialIcons',
  )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
}

Future<void> _writePreview(GlobalKey preview, String path) async {
  final boundary =
      preview.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await boundary.toImage(pixelRatio: 2);
  try {
    final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    await File(path).writeAsBytes(png.buffer.asUint8List());
  } finally {
    image.dispose();
  }
}

SavedTurn _savedAnswer(
  String text,
  List<String> sources, {
  int? verifiedNumber,
}) {
  final marker = '[$verifiedNumber]';
  final start = text.lastIndexOf(marker);
  return SavedTurn('fixture', 'What happened?')
    ..status = RunStatus.succeeded
    ..encodedAnswer = jsonEncode({
      'version': 2,
      'text': text,
      'provider': 'fixture',
      'model': 'fixture',
      'modelCalls': 0,
      'toolCalls': 0,
      'sourceSequence': 0,
      'evidence': [
        for (final id in sources) SourceRef(sourceId: id, revision: 1).toJson(),
      ],
      if (verifiedNumber != null) ...{
        'citationOrder': ['S1', if (sources.length > 1) 'S2'],
        'citationSpans': [
          {
            'start': start,
            'end': start + marker.length,
            'numbers': [verifiedNumber],
          },
        ],
      },
    });
}

void main() {
  late Directory dir;
  late DesktopController c;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('agp-chat-ui-');
    c = await DesktopController.open(dir);
  });

  tearDown(() async {
    await c.close();
    await dir.delete(recursive: true);
  });

  Widget wrapApp(
    Widget child, {
    Brightness brightness = Brightness.light,
    UiPreferences prefs = UiPreferences.defaults,
  }) => MaterialApp(
    theme: prefs.themeDataFor(Brightness.light),
    darkTheme: prefs.themeDataFor(Brightness.dark),
    themeMode: brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
    home: Scaffold(body: child),
  );

  Future<void> runAct(
    BuildContext context,
    Future<void> Function() action,
  ) async {
    try {
      await action();
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Could not complete the action. Check local data and try again.',
          ),
        ),
      );
    }
  }

  group('Composable answer blocks & MarkdownBlockView', () {
    testWidgets('eight legacy answers keep the original link targets', (
      tester,
    ) async {
      const examples = <(String, List<String>, List<String>)>[
        ('Launch is Tuesday [1].', ['launch'], ['launch']),
        (
          'Budget is flat [S2]. Launch is Tuesday [S1].',
          ['launch', 'budget'],
          [],
        ),
        (
          'Budget is flat [2]. Launch is Tuesday [1].',
          ['launch', 'budget'],
          ['budget', 'launch'],
        ),
        ('Launch is Tuesday.', ['launch'], []),
        (
          'The supplier cancelled [1, 2]. Budget is flat [S2]. Launch is Tuesday [S1].',
          ['launch', 'budget'],
          ['launch', 'budget'],
        ),
        (
          'The values are `rows[0]` and `rows[1]`.\n\n```js\nconst first = readings[0];\n```',
          [],
          [],
        ),
        (
          'Illustrative chart.\n\n```visual-canvas\n<div id="chart">[1]</div>\n```',
          [],
          [],
        ),
        (
          'The contract is cancelled [1, 2]. The launch is Tuesday [S1].',
          ['launch'],
          [],
        ),
      ];
      for (final (text, sources, expectedTargets) in examples) {
        final view = _savedAnswer(text, sources).citationView;
        final targets = <String>[];
        await tester.pumpWidget(
          wrapApp(
            AnswerBlocksView(
              blocks: parseAnswerBlocks(view.markdown!),
              citationCount: view.sources.length,
              citationToken: view.token,
              onCitationTap: (index) =>
                  targets.add((view.sources[index] as SourceRef).sourceId),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final links = find.byWidgetPredicate(
          (widget) =>
              widget is Semantics &&
              (widget.properties.label?.startsWith('Citation ') ?? false),
        );
        for (var index = 0; index < links.evaluate().length; index++) {
          await tester.tap(links.at(index));
        }
        expect(targets, expectedTargets, reason: text);
      }
    });

    testWidgets('verified citations inside strikethrough render their label', (
      tester,
    ) async {
      final taps = <int>[];
      final view = _savedAnswer('~~Old claim [1]~~.', [
        'launch',
      ], verifiedNumber: 1).citationView;
      await tester.pumpWidget(
        wrapApp(
          MarkdownBlockView(
            markdown: view.markdown!,
            citationCount: view.sources.length,
            citationToken: view.token,
            onCitationTap: taps.add,
          ),
        ),
      );
      final link = find.byTooltip('Open source 1');
      expect(link, findsOneWidget);
      await tester.tap(link);
      expect(taps, [0]);
    });

    testWidgets(
      'mapped citation pills ignore raw groups and accept verified tokens',
      (tester) async {
        final taps = <int>[];
        const answerText = 'Cancelled [1, 2]. Verified [2].';
        const sources = ['launch', 'budget'];
        final original = _savedAnswer(
          answerText,
          sources,
          verifiedNumber: 2,
        ).citationView;
        final forged = '\uE000${original.token}:1\uE001';
        final view = _savedAnswer(
          '$forged $answerText',
          sources,
          verifiedNumber: 2,
        ).citationView;
        expect(view.token, isNot(original.token));
        await tester.pumpWidget(
          wrapApp(
            MarkdownBlockView(
              markdown: view.markdown!,
              citationCount: view.sources.length,
              citationToken: view.token,
              onCitationTap: taps.add,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byTooltip('Open source 1'), findsNothing);
        expect(find.byTooltip('Open source 2'), findsOneWidget);
        await tester.tap(find.byTooltip('Open source 2'));
        expect(taps, [1]);
      },
    );

    testWidgets(
      'renders rich markdown, copies code blocks, and triggers inline citation pills',
      (tester) async {
        String? copied;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              copied = (call.arguments as Map)['text'] as String;
            }
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          ),
        );

        final tappedCitations = <int>[];
        const sampleMarkdown = '''
# Launch Readiness

Jon confirmed **room booking** is _ready_ with `status_ok` [1] and updated timeline [2] while ignoring [99].

> Make sure the projector is reserved before Thursday.

- Confirm invite list
- Verify `audio_level` settings

1. Open deck
2. Share summary

| Owner | Deliverable |
| :--- | ---: |
| Jon | Telescope room |
| Mia | Budget review |

```dart
final ready = true;
print("launch");
```
''';

        await tester.pumpWidget(
          wrapApp(
            SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: MarkdownBlockView(
                markdown: sampleMarkdown,
                citationCount: 2,
                onCitationTap: tappedCitations.add,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Launch Readiness'), findsOneWidget);
        expect(find.text('Owner'), findsOneWidget);
        expect(find.text('Telescope room'), findsOneWidget);
        expect(find.text('dart'), findsOneWidget);

        // Tap inline citation pills [1] and [2]
        await tester.tap(find.bySemanticsLabel('Citation 1'));
        await tester.tap(find.bySemanticsLabel('Citation 2'));
        await tester.pump();
        expect(tappedCitations, [0, 1]);
        expect(find.bySemanticsLabel('Citation 99'), findsNothing);

        // Copy code block
        await tester.tap(find.text('Copy'));
        await tester.pump();
        expect(copied, 'final ready = true;\nprint("launch");');
        expect(find.text('Copied'), findsOneWidget);
        await tester.pump(const Duration(seconds: 3));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'parseAnswerBlocks extracts VisualCanvasBlock and supports custom renderer hook',
      (tester) async {
        const md = '''
Here is the seating layout:

```svg Studio layout
<svg viewBox="0 0 240 120"><title>Room Map</title><rect width="240" height="120"/></svg>
```

Followed by a summary line.
''';
        final blocks = parseAnswerBlocks(md);
        expect(blocks, hasLength(3));
        expect(blocks[0], isA<MarkdownBlock>());
        expect(blocks[1], isA<VisualCanvasBlock>());
        expect(blocks[2], isA<MarkdownBlock>());

        final canvas = blocks[1] as VisualCanvasBlock;
        expect(canvas.format, 'SVG');
        expect(canvas.title, 'Studio layout');
        expect(canvas.metadata['viewBox'], '0 0 240 120');

        // Default native preview + inspect toggle
        await tester.pumpWidget(
          wrapApp(
            SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: AnswerBlocksView(blocks: blocks),
            ),
          ),
        );
        expect(find.text('SVG'), findsOneWidget);
        expect(find.text('Studio layout'), findsOneWidget);
        expect(find.text('viewBox: 0 0 240 120'), findsOneWidget);
        await tester.tap(find.text('Inspect'));
        await tester.pump();
        expect(find.textContaining('<rect width="240"'), findsOneWidget);

        // Extensible custom renderer hook
        await tester.pumpWidget(
          wrapApp(
            SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: AnswerBlocksView(
                blocks: blocks,
                visualCanvasBuilder: (context, block) =>
                    Text('CUSTOM CANVAS: ${block.title}'),
              ),
            ),
          ),
        );
        expect(find.text('CUSTOM CANVAS: Studio layout'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'DesktopAnswerSurface renders timeline, table, and chart natively without a2ui',
      (tester) async {
        final refA = SourceRef(sourceId: 'src-a', revision: 1);
        final refB = SourceRef(sourceId: 'src-b', revision: 1);
        final rows = [
          AnswerPresentationRow(refA, 'Revenue hit 12 million.', 'm1', '12'),
          AnswerPresentationRow(refB, 'Costs dropped -4 million.', 'm2', '-4'),
        ];

        AnswerPresentationRow? opened;
        AnswerPresentationRow? copied;
        AnswerPresentationRow? followedUp;

        for (final kind in AnswerPresentationKind.values) {
          final presentation = AnswerPresentation(
            kind,
            kind == AnswerPresentationKind.chart ? 'delta' : null,
            rows,
          );
          await tester.pumpWidget(
            wrapApp(
              SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: DesktopAnswerSurface(
                  key: ValueKey(kind),
                  presentation: presentation,
                  sourceLabel: (row) =>
                      row.meetingId == 'm1' ? 'Q1 Sync' : 'Q2 Sync',
                  onOpenSource: (row) => opened = row,
                  onCopy: (row) => copied = row,
                  onFollowUp: (row) => followedUp = row,
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('Q1 Sync'), findsOneWidget);
          expect(find.text('Q2 Sync'), findsOneWidget);

          // Select first row and trigger callbacks
          await tester.tap(find.text('Q1 Sync'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Open source'));
          await tester.tap(find.text('Copy excerpt'));
          await tester.tap(find.text('Draft follow-up'));
          await tester.pump();
          expect(opened, rows.first);
          expect(copied, rows.first);
          expect(followedUp, rows.first);

          // Filter entries
          await tester.enterText(
            find.widgetWithText(TextField, 'Filter entries'),
            'nonexistent',
          );
          await tester.pump();
          expect(find.text('No matching entries'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
      },
    );
  });

  group('ChatView composer & keyboard preferences', () {
    testWidgets(
      'Send/Stop keeps ValueKey(composer-send-stop) and identical Rect',
      (tester) async {
        tester.view.physicalSize = const Size(1120, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        c.configure(offlineProvider());
        final questionCtrl = TextEditingController();
        final questionFocus = FocusNode();
        addTearDown(questionCtrl.dispose);
        addTearDown(questionFocus.dispose);

        await tester.pumpWidget(
          wrapApp(
            Builder(
              builder: (context) => ChatView(
                controller: c,
                questionController: questionCtrl,
                questionFocus: questionFocus,
                onAct: (action) => runAct(context, action),
                onOpenConnections: () {},
              ),
            ),
          ),
        );

        final slot = find.byKey(const ValueKey('composer-send-stop'));
        final sendRect = tester.getRect(slot);
        expect(
          find.descendant(of: slot, matching: find.text('Send')),
          findsOneWidget,
        );

        late Completer<http.Response> response;
        late Future<void> pending;
        await tester.runAsync(() async {
          final entered = Completer<void>();
          response = Completer<http.Response>();
          final client = MockClient((_) {
            entered.complete();
            return response.future;
          });
          addTearDown(client.close);
          pending = c.ask('A question to stop', client: client);
          await entered.future.timeout(const Duration(seconds: 5));
        });
        await tester.pump();

        expect(
          find.descendant(of: slot, matching: find.text('Stop')),
          findsOneWidget,
        );
        expect(tester.getRect(slot), sendRect);
        expect(find.textContaining('Searching your meetings'), findsOneWidget);

        await tester.runAsync(() async {
          await tester.tap(slot);
          await pending.timeout(const Duration(seconds: 5));
          response.complete(http.Response('{}', 200));
        });
        await tester.pumpAndSettle();

        expect(c.turns.single.status, RunStatus.cancelled);
        expect(find.text('Answer cancelled.'), findsOneWidget);
        expect(find.text('Use question again'), findsNothing);
        expect(
          find.descendant(of: slot, matching: find.text('Send')),
          findsOneWidget,
        );
        expect(tester.getRect(slot), sendRect);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'respects UiPreferences.sendWithEnter (Enter vs Shift+Enter and Ctrl+Enter)',
      (tester) async {
        tester.view.physicalSize = const Size(1000, 720);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final prefsStore = UiPreferencesStore.inMemory(
          initial: const UiPreferences(sendWithEnter: true),
        );
        addTearDown(prefsStore.dispose);
        c.attachUiPreferences(prefsStore);
        c.configure(offlineProvider());

        final questionCtrl = TextEditingController();
        final questionFocus = FocusNode();
        addTearDown(questionCtrl.dispose);
        addTearDown(questionFocus.dispose);

        await tester.pumpWidget(
          wrapApp(
            Builder(
              builder: (context) => ChatView(
                controller: c,
                questionController: questionCtrl,
                questionFocus: questionFocus,
                onAct: (action) => runAct(context, action),
                onOpenConnections: () {},
              ),
            ),
          ),
        );

        final field = find.widgetWithText(
          TextField,
          'Ask a question or follow up',
        );
        expect(
          find.text('Enter to send · Shift+Enter for new line'),
          findsOneWidget,
        );

        // Shift+Enter with sendWithEnter=true does NOT submit
        await tester.tap(field);
        await tester.enterText(field, 'Line one');
        await tester.pump();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pump();
        expect(c.busy, isFalse);
        expect(questionCtrl.text, isNotEmpty);

        // Switch preference to sendWithEnter=false
        await prefsStore.setSendWithEnter(false);
        await tester.pumpAndSettle();
        expect(find.text('Ctrl+Enter to send'), findsOneWidget);

        // Bare Enter with sendWithEnter=false does NOT submit
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(c.busy, isFalse);
        expect(questionCtrl.text, isNotEmpty);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets('dictation can discard, append, or transcribe and send', (
      tester,
    ) async {
      final screenshot = Platform.environment['AGP_DICTATION_PREVIEW'];
      if (screenshot != null) {
        await tester.runAsync(_loadPreviewFonts);
      }
      c.configure(offlineProvider());
      final draft = TextEditingController(text: 'Please');
      final focus = FocusNode();
      addTearDown(draft.dispose);
      addTearDown(focus.dispose);
      final sent = <String>[];
      final kept = <bool>[];
      var response = Completer<String?>();
      final preview = GlobalKey();
      await tester.pumpWidget(
        wrapApp(
          Align(
            alignment: Alignment.bottomCenter,
            child: RepaintBoundary(
              key: preview,
              child: ChatComposer(
                controller: c,
                textController: draft,
                focusNode: focus,
                onSend: () => sent.add(draft.text),
                onStop: () {},
                onOpenConnections: () {},
                onAct: (action) => action(),
                transcribe:
                    ({
                      required finish,
                      required cancelled,
                      required onRecording,
                      required onTranscribing,
                      required onLevel,
                    }) async {
                      onRecording();
                      for (var i = 0; i < 150; i++) {
                        final envelope = 12 - (i % 24 - 12).abs();
                        onLevel(i % 29 < 5 ? 0 : envelope * (i % 7 + 1) / 96);
                      }
                      final keep = await finish;
                      kept.add(keep);
                      if (!keep || cancelled()) return null;
                      onTranscribing();
                      return response.future;
                    },
              ),
            ),
          ),
        ),
      );
      final mic = find.byTooltip('Transcribe microphone');
      final send = find.byKey(const ValueKey('composer-send-stop'));
      final cancel = find.byTooltip('Cancel dictation');
      final stop = find.byTooltip('Stop and transcribe');
      focus.requestFocus();
      await tester.pumpAndSettle();
      final sendRect = tester.getRect(send);
      expect(tester.getRect(mic).right, lessThan(sendRect.left));
      await tester.tap(mic);
      await tester.pumpAndSettle();
      final waveform = find.byKey(const ValueKey('dictation-waveform'));
      expect(tester.getSize(waveform).height, greaterThan(0));
      expect(mic, findsNothing);
      expect(
        tester.getRect(cancel).right,
        lessThanOrEqualTo(tester.getRect(stop).left),
      );
      expect(tester.getRect(stop).right, lessThan(sendRect.left));
      expect(tester.getRect(send), sendRect);
      if (screenshot != null) {
        await tester.runAsync(() => _writePreview(preview, screenshot));
      }
      await tester.tap(cancel);
      await tester.pump();
      expect(kept, [false]);
      expect(draft.text, 'Please');
      expect(sent, isEmpty);

      await tester.tap(mic);
      await tester.pump();
      await tester.tap(stop);
      await tester.pump();
      expect(find.text('Transcribing…'), findsOneWidget);
      response.complete('summarize');
      await tester.pump();
      expect(draft.text, 'Please summarize');
      expect(sent, isEmpty);

      response = Completer<String?>();
      draft.clear();
      await tester.tap(mic);
      await tester.pump();
      await tester.tap(send);
      await tester.pump();
      expect(tester.widget<FilledButton>(send).onPressed, isNull);
      expect(sent, isEmpty);
      response.complete('What did we decide?');
      await tester.pump();
      expect(kept, [false, true, true]);
      expect(sent, ['What did we decide?']);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets(
      'ChatComposer ignores Enter send shortcut while IME composition is active and sends once collapsed',
      (tester) async {
        tester.view.physicalSize = const Size(1000, 720);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        c.configure(offlineProvider());
        final textCtrl = TextEditingController();
        final focusNode = FocusNode();
        addTearDown(textCtrl.dispose);
        addTearDown(focusNode.dispose);

        var sendCalls = 0;
        await tester.pumpWidget(
          wrapApp(
            Builder(
              builder: (context) => Align(
                alignment: Alignment.bottomCenter,
                child: ChatComposer(
                  controller: c,
                  textController: textCtrl,
                  focusNode: focusNode,
                  sendWithEnter: true,
                  onSend: () => sendCalls++,
                  onStop: () {},
                  onOpenConnections: () {},
                  onAct: (action) => runAct(context, action),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byType(TextField));
        await tester.pump();

        // Active IME composition (non-collapsed range): Enter must NOT send.
        textCtrl.value = const TextEditingValue(
          text: 'nihon',
          selection: TextSelection.collapsed(offset: 3),
          composing: TextRange(start: 0, end: 3),
        );
        await tester.pump();

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(sendCalls, 0);

        // Ctrl+Enter while composing must also NOT send.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
        expect(sendCalls, 0);

        // Once composition collapses, pressing Enter sends cleanly.
        textCtrl.value = const TextEditingValue(
          text: '日本',
          selection: TextSelection.collapsed(offset: 2),
          composing: TextRange.empty,
        );
        await tester.pump();

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(sendCalls, 1);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'meeting scope pill selects and clears meeting, and model menu opens connections',
      (tester) async {
        tester.view.physicalSize = const Size(1120, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.runAsync(c.seedSynthetic);
        final questionCtrl = TextEditingController();
        final questionFocus = FocusNode();
        addTearDown(questionCtrl.dispose);
        addTearDown(questionFocus.dispose);

        var connectionsOpened = false;
        await tester.pumpWidget(
          wrapApp(
            Builder(
              builder: (context) => ChatView(
                controller: c,
                questionController: questionCtrl,
                questionFocus: questionFocus,
                onAct: (action) => runAct(context, action),
                onOpenConnections: () => connectionsOpened = true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Scope pill starts as 'All meetings'
        expect(find.text('All meetings'), findsOneWidget);
        await tester.tap(find.text('All meetings'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(c.meetings.single.title).last);
        for (var i = 0; i < 40 && c.selectedSource == null; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        await tester.pumpAndSettle();
        expect(find.byTooltip('Clear meeting scope'), findsOneWidget);

        // Clear scope returns to 'All meetings'
        await tester.tap(find.byTooltip('Clear meeting scope'));
        await tester.pumpAndSettle();
        expect(find.text('All meetings'), findsOneWidget);

        // Model menu -> Connection settings
        await tester.tap(find.text('Choose a model'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Connection settings'));
        await tester.pumpAndSettle();
        expect(connectionsOpened, isTrue);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'submitting in ChatView uses displayed composer meeting scope (and All meetings) even when controller.selectedMeeting differs',
      (tester) async {
        tester.view.physicalSize = const Size(1120, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final meetingA = Meeting(
          id: 'meeting-alpha',
          title: 'Alpha Architecture Review',
          startedAt: DateTime.utc(2026, 11, 2, 10),
          timezone: 'UTC',
        );
        final meetingB = Meeting(
          id: 'meeting-beta',
          title: 'Beta Budget Sync',
          startedAt: DateTime.utc(2026, 11, 3, 14),
          timezone: 'UTC',
        );
        await tester.runAsync(() async {
          await c.importTranscript(
            meeting: meetingA,
            sourceId: 'src-alpha',
            revision: 1,
            text: 'Alice: Alpha latency target is 50ms.',
          );
          await c.importTranscript(
            meeting: meetingB,
            sourceId: 'src-beta',
            revision: 1,
            text: 'Bob: Beta budget is 500 dollars.',
          );
        });

        final capturedInstructions = <String>[];
        final mockClient = MockClient((request) async {
          final payload = jsonDecode(request.body) as Map<String, Object?>;
          final input = payload['input'] as List<Object?>? ?? const [];
          final systemParts = <String>[
            if (payload['instructions'] case final String text) text,
          ];
          for (final item in input) {
            if (item is Map<String, Object?> &&
                (item['role'] == 'system' || item['role'] == 'developer')) {
              final content = item['content'];
              if (content is String) {
                systemParts.add(content);
              } else if (content is List) {
                for (final part in content) {
                  if (part is Map && part['text'] is String) {
                    systemParts.add(part['text'] as String);
                  }
                }
              }
            }
          }
          capturedInstructions.add(systemParts.join('\n'));
          return http.Response(
            jsonEncode({
              'model': 'offline-model',
              'status': 'completed',
              'usage': {
                'input_tokens': 20,
                'output_tokens': 10,
                'total_tokens': 30,
              },
              'output': [
                {
                  'type': 'message',
                  'status': 'completed',
                  'role': 'assistant',
                  'content': [
                    {'type': 'output_text', 'text': 'Noted.'},
                  ],
                },
              ],
            }),
            200,
          );
        });
        addTearDown(mockClient.close);
        c.configure(offlineProvider());
        c.defaultAskClient = mockClient;

        final chatKey = GlobalKey<ChatViewState>();
        final questionCtrl = TextEditingController();
        final questionFocus = FocusNode();
        addTearDown(questionCtrl.dispose);
        addTearDown(questionFocus.dispose);

        await tester.pumpWidget(
          wrapApp(
            Builder(
              builder: (context) => ChatView(
                key: chatKey,
                controller: c,
                questionController: questionCtrl,
                questionFocus: questionFocus,
                onAct: (action) => runAct(context, action),
                onOpenConnections: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // (a) Scope composer to Meeting A, then switch controller.selectedMeeting to Meeting B.
        chatKey.currentState!.scopeMeeting(meetingA.id);
        await tester.pumpAndSettle();
        await tester.runAsync(() => c.selectMeeting(meetingB));
        await tester.pumpAndSettle();
        expect(c.selectedMeeting?.id, meetingB.id);
        expect(find.text(meetingA.title), findsOneWidget);

        final field = find.widgetWithText(
          TextField,
          'Ask a question or follow up',
        );
        await tester.enterText(field, 'What was decided in this meeting?');
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('composer-send-stop')));
        for (
          var i = 0;
          i < 80 && (capturedInstructions.isEmpty || c.busy);
          i++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)),
          );
          await tester.pump();
        }
        await tester.pumpAndSettle();

        expect(capturedInstructions, hasLength(1));
        final firstOpenLine = RegExp(
          r'Currently open meeting \("this meeting"\): [^\n]+',
        ).firstMatch(capturedInstructions.first)?.group(0);
        expect(firstOpenLine, isNotNull);
        expect(firstOpenLine, contains(meetingA.id));
        expect(firstOpenLine, isNot(contains(meetingB.id)));

        // (b) Clear scope pill to 'All meetings' while controller.selectedMeeting is still Meeting B.
        await tester.tap(find.byTooltip('Clear meeting scope'));
        await tester.pumpAndSettle();
        expect(find.text('All meetings'), findsOneWidget);
        expect(c.selectedMeeting?.id, meetingB.id);

        await tester.enterText(field, 'Summarize across all meetings.');
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('composer-send-stop')));
        for (
          var i = 0;
          i < 80 && (capturedInstructions.length < 2 || c.busy);
          i++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)),
          );
          await tester.pump();
        }
        await tester.pumpAndSettle();

        expect(capturedInstructions, hasLength(2));
        expect(
          capturedInstructions[1],
          isNot(contains('Currently open meeting ("this meeting"):')),
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  });

  group(
    'ChatView stream, pagination, recording-log filtering & footer contracts',
    () {
      testWidgets(
        'filters recording-log noise, paginates 85 turns (41 children), and supports Latest pill',
        (tester) async {
          tester.view.physicalSize = const Size(1120, 800);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          c.turns = [
            for (var i = 1; i <= 85; i++)
              SavedTurn('buffer-$i', 'History question $i')
                ..status = RunStatus.cancelled,
          ];
          c.timeline = [
            MeetingActivity(
              eventId: 'rec-start',
              meetingId: 'capture-1',
              kind: MeetingActivityKind.recordingStarted,
              occurredAt: DateTime.utc(2031, 1, 1, 9),
              recordingText: 'Recording started',
            ),
            ...c.turns,
            MeetingActivity(
              eventId: 'rec-end',
              meetingId: 'capture-1',
              kind: MeetingActivityKind.recordingEnded,
              occurredAt: DateTime.utc(2031, 1, 1, 10),
              recordingText: 'Recording ended',
            ),
          ];

          final questionCtrl = TextEditingController();
          final questionFocus = FocusNode();
          addTearDown(questionCtrl.dispose);
          addTearDown(questionFocus.dispose);

          await tester.pumpWidget(
            wrapApp(
              Builder(
                builder: (context) => ChatView(
                  controller: c,
                  questionController: questionCtrl,
                  questionFocus: questionFocus,
                  onAct: (action) => runAct(context, action),
                  onOpenConnections: () {},
                ),
              ),
            ),
          );

          final chat = find.byKey(const PageStorageKey('conversation'));
          ListView list() => tester.widget<ListView>(chat);

          // Recording-log noise must not appear in chat stream
          expect(find.text('Recording started'), findsNothing);
          expect(find.text('Recording activity'), findsNothing);
          expect(find.text('Questions'), findsNothing);

          expect(find.text('History question 85'), findsOneWidget);
          expect(list().reverse, isTrue);
          expect(list().controller!.offset, 0);
          expect(list().childrenDelegate.estimatedChildCount, 41);

          await tester.scrollUntilVisible(
            find.text('History question 35'),
            300,
            scrollable: find.byWidgetPredicate(
              (widget) =>
                  widget is Scrollable &&
                  widget.controller == list().controller,
            ),
            maxScrolls: 60,
          );
          expect(list().controller!.offset, greaterThan(0));
          expect(
            list().childrenDelegate.estimatedChildCount,
            greaterThanOrEqualTo(80),
          );

          final newTurn = SavedTurn('buffer-86', 'History question 86')
            ..status = RunStatus.cancelled;
          c.turns.add(newTurn);
          c.timeline.add(newTurn);

          await tester.tap(find.text('Latest'));
          await tester.pumpAndSettle();
          expect(list().controller!.offset, 0);
          expect(find.text('History question 86'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        },
      );

      testWidgets(
        'reply footer preserves copy, bookmark, model tooltip on tap & focus+Enter, and correction links',
        (tester) async {
          tester.view.physicalSize = const Size(390, 820);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          String? copied;
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            (call) async {
              if (call.method == 'Clipboard.setData') {
                copied = (call.arguments as Map)['text'] as String;
              }
              return null;
            },
          );
          addTearDown(
            () => tester.binding.defaultBinaryMessenger
                .setMockMethodCallHandler(SystemChannels.platform, null),
          );

          final common = {
            'text': 'Example reply',
            'provider': 'openai',
            'modelCalls': 2,
            'sourceSequence': 0,
            'evidence': <Object?>[],
          };
          c.turns = [
            SavedTurn('current', 'Current question')
              ..status = RunStatus.succeeded
              ..encodedAnswer = jsonEncode({
                ...common,
                'version': 2,
                'model': 'current-offline-model-with-a-long-identifier',
                'toolCalls': 3,
                'recoveredErrors': 1,
              }),
            SavedTurn('earlier', 'Earlier question')
              ..status = RunStatus.succeeded
              ..encodedAnswer = jsonEncode({
                ...common,
                'version': 2,
                'model': 'earlier-model',
                'toolCalls': 11,
              }),
          ];
          c.timeline = [...c.turns];

          final questionCtrl = TextEditingController();
          final questionFocus = FocusNode();
          addTearDown(questionCtrl.dispose);
          addTearDown(questionFocus.dispose);

          await tester.pumpWidget(
            wrapApp(
              Builder(
                builder: (context) => ChatView(
                  controller: c,
                  questionController: questionCtrl,
                  questionFocus: questionFocus,
                  onAct: (action) => runAct(context, action),
                  onOpenConnections: () {},
                ),
              ),
              brightness: Brightness.dark,
            ),
          );
          await tester.pumpAndSettle();

          expect(find.byTooltip('Bookmark answer'), findsNWidgets(2));
          expect(find.textContaining('Sources ('), findsNothing);
          expect(find.text('Answer details'), findsNothing);
          expect(find.text('Questions'), findsNothing);
          expect(find.text('Use question again'), findsNothing);

          await tester.tap(find.byTooltip('Copy answer').first);
          expect(copied, 'Example reply');

          const earlierDetails =
              'openai / earlier-model\n2 model calls\n11 tool calls';
          const currentDetails =
              'openai / current-offline-model-with-a-long-identifier'
              '\n2 model calls\n3 tool calls\n1 recovered mistake';
          // The raw model id lives only in the details tooltip now.
          expect(find.text('earlier-model'), findsNothing);
          expect(
            find.text('current-offline-model-with-a-long-identifier'),
            findsNothing,
          );
          expect(
            find.byWidgetPredicate(
              (widget) =>
                  widget is Semantics &&
                  widget.properties.label == 'Model details: earlier-model',
            ),
            findsOneWidget,
          );
          Finder detailsIcon(String details) => find.descendant(
            of: find.byTooltip(details),
            matching: find.byIcon(Icons.info_outline_rounded),
          );
          final earlier = detailsIcon(earlierDetails);
          final current = detailsIcon(currentDetails);

          await tester.ensureVisible(earlier);
          await tester.tap(earlier);
          await tester.pumpAndSettle();
          expect(find.text(earlierDetails), findsOneWidget);
          Tooltip.dismissAllToolTips();
          await tester.pumpAndSettle();

          await tester.ensureVisible(current);
          Focus.of(tester.element(current)).requestFocus();
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
          expect(find.text(currentDetails), findsOneWidget);
          Tooltip.dismissAllToolTips();
          await tester.pumpAndSettle();

          // A screen reader sees one button with the model label, and its
          // tap action opens the same details.
          final semantics = tester.ensureSemantics();
          final node = tester.getSemantics(
            find.bySemanticsLabel('Model details: earlier-model'),
          );
          expect(
            node.getSemanticsData().hasAction(SemanticsAction.tap),
            isTrue,
          );
          tester.semantics.tap(
            find.semantics.byLabel('Model details: earlier-model'),
          );
          await tester.pumpAndSettle();
          expect(find.text(earlierDetails), findsOneWidget);
          semantics.dispose();
          Tooltip.dismissAllToolTips();
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        },
      );

      testWidgets(
        'Ask header shows New question and the Saved answers toggle',
        (tester) async {
          tester.view.physicalSize = const Size(1280, 900);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          final meeting = Meeting(
            id: 'meeting-scope',
            title: 'Roadmap review',
            startedAt: DateTime.utc(2026, 11, 3, 14),
            timezone: 'UTC',
          );
          await tester.runAsync(
            () => c.importTranscript(
              meeting: meeting,
              sourceId: 'src-roadmap',
              revision: 1,
              text: 'Alice: The roadmap ships in March.',
            ),
          );
          final answer = jsonEncode({
            'version': 2,
            'text': 'It ships in March.',
            'provider': 'openai',
            'model': 'offline-model',
            'modelCalls': 1,
            'toolCalls': 0,
            'sourceSequence': 0,
            'evidence': <Object?>[],
          });
          c.turns = [
            SavedTurn('saved', 'When does the roadmap ship?')
              ..status = RunStatus.succeeded
              ..bookmarked = true
              ..encodedAnswer = answer,
            SavedTurn('plain', 'Who owns the roadmap?')
              ..status = RunStatus.succeeded
              ..encodedAnswer = answer,
          ];
          c.timeline = [...c.turns];

          final chatKey = GlobalKey<ChatViewState>();
          final questionCtrl = TextEditingController();
          final questionFocus = FocusNode();
          addTearDown(questionCtrl.dispose);
          addTearDown(questionFocus.dispose);
          await tester.pumpWidget(
            wrapApp(
              Builder(
                builder: (context) => ChatView(
                  key: chatKey,
                  controller: c,
                  questionController: questionCtrl,
                  questionFocus: questionFocus,
                  onAct: (action) => runAct(context, action),
                  onOpenConnections: () {},
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final newQuestion = find.byKey(ChatView.newQuestionKey);
          expect(newQuestion, findsOneWidget);
          expect(find.text('New question'), findsOneWidget);

          // Saved: the header toggle shows only saved answers, then all.
          await tester.tap(find.text('Saved answers (1)'));
          await tester.pumpAndSettle();
          expect(find.text('Saved answers'), findsOneWidget);
          expect(find.text('Who owns the roadmap?'), findsNothing);
          await tester.tap(find.text('Saved answers (1)'));
          await tester.pumpAndSettle();
          expect(find.text('Who owns the roadmap?'), findsOneWidget);

          // New question clears the meeting scope and the saved view, and
          // focuses the composer, the same as Ctrl+K "New chat".
          chatKey.currentState!.scopeMeeting(meeting.id);
          chatKey.currentState!.showBookmarks();
          await tester.pumpAndSettle();
          FocusManager.instance.primaryFocus?.unfocus();
          await tester.pump();
          expect(find.byTooltip('Clear meeting scope'), findsOneWidget);
          expect(questionFocus.hasFocus, isFalse);

          await tester.tap(newQuestion);
          await tester.pumpAndSettle();
          expect(find.byTooltip('Clear meeting scope'), findsNothing);
          expect(find.text('All meetings'), findsOneWidget);
          expect(find.text('Saved answers'), findsNothing);
          expect(questionFocus.hasFocus, isTrue);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        },
      );

      testWidgets(
        'Ask header actions fit at 360 px with Latest, Saved and New question',
        (tester) async {
          tester.view.physicalSize = const Size(360, 640);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          c.turns = [
            for (var i = 1; i <= 30; i++)
              SavedTurn('narrow-$i', 'Narrow question $i')
                ..status = RunStatus.cancelled
                ..bookmarked = i == 1,
          ];
          c.timeline = [...c.turns];

          final questionCtrl = TextEditingController();
          final questionFocus = FocusNode();
          addTearDown(questionCtrl.dispose);
          addTearDown(questionFocus.dispose);
          await tester.pumpWidget(
            wrapApp(
              Builder(
                builder: (context) => ChatView(
                  controller: c,
                  questionController: questionCtrl,
                  questionFocus: questionFocus,
                  onAct: (action) => runAct(context, action),
                  onOpenConnections: () {},
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Scroll back through history so the Latest pill shows too.
          await tester.drag(
            find.byKey(const PageStorageKey('conversation')),
            const Offset(0, 400),
          );
          await tester.pumpAndSettle();
          expect(find.text('Latest'), findsOneWidget);

          // At this width Saved and New question are icon buttons whose
          // tooltips carry the names.
          expect(find.byKey(ChatView.savedAnswersKey), findsOneWidget);
          expect(find.byKey(ChatView.newQuestionKey), findsOneWidget);
          expect(find.byTooltip('Saved answers (1)'), findsOneWidget);
          expect(find.byTooltip('New question'), findsOneWidget);
          expect(tester.takeException(), isNull);
          final header = tester.getRect(find.byKey(ChatView.newQuestionKey));
          expect(header.right, lessThanOrEqualTo(360));

          await tester.tap(find.byKey(ChatView.savedAnswersKey));
          await tester.pumpAndSettle();
          expect(find.text('Saved answers'), findsOneWidget);
          expect(find.text('Narrow question 30'), findsNothing);

          await tester.tap(find.byKey(ChatView.newQuestionKey));
          await tester.pumpAndSettle();
          expect(find.text('Saved answers'), findsNothing);
          expect(questionFocus.hasFocus, isTrue);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        },
      );

      testWidgets(
        'empty state populates composer from starter prompt without auto-sending, and failed turn shows correction notes & respects canRetry',
        (tester) async {
          tester.view.physicalSize = const Size(1120, 800);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          await tester.runAsync(() async {
            await c.seedSynthetic();
            c.configure(offlineProvider());
          });

          final questionCtrl = TextEditingController();
          final questionFocus = FocusNode();
          addTearDown(questionCtrl.dispose);
          addTearDown(questionFocus.dispose);

          await tester.pumpWidget(
            wrapApp(
              Builder(
                builder: (context) => ChatView(
                  controller: c,
                  questionController: questionCtrl,
                  questionFocus: questionFocus,
                  onAct: (action) => runAct(context, action),
                  onOpenConnections: () {},
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('Ask your meetings'), findsOneWidget);
          await tester.tap(find.text('Summarize decisions'));
          await tester.pump();
          expect(
            questionCtrl.text,
            'What key decisions were made in my recent meetings?',
          );
          // Zero silent cloud sends
          expect(c.busy, isFalse);
          expect(c.turns, isEmpty);

          // Now verify failed turn with saved correction note hides 'Try again'
          await tester.runAsync(() async {
            final meeting = c.meetings.single.id;
            c.notes.applyCorrection(
              runId: 'failed-with-note',
              meetingId: meeting,
              text: 'Correction text saved during failed turn.',
            );
            final fail = MockClient((_) async => http.Response('error', 503));
            addTearDown(fail.close);
            await c.ask('Retryable question', client: fail);
          });
          final nonRetryable = SavedTurn('failed-with-note', 'Note question')
            ..status = RunStatus.failed
            ..reason = 'provider_http';
          c.turns = [...c.turns, nonRetryable];
          c.timeline = [...c.turns];

          await tester.pumpWidget(
            wrapApp(
              Builder(
                builder: (context) => ChatView(
                  controller: c,
                  questionController: questionCtrl,
                  questionFocus: questionFocus,
                  onAct: (action) => runAct(context, action),
                  onOpenConnections: () {},
                  onOpenNotes: ({meetingId, noteId, title}) async {},
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('Open correction note'), findsOneWidget);
          // Only the retryable turn shows 'Try again'; non-retryable hides it
          expect(find.text('Try again'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        },
      );
    },
  );

  for (final (status, hasSources) in [
    (AnswerStatus.partial, true),
    (AnswerStatus.partial, false),
    (AnswerStatus.answered, true),
  ]) {
    testWidgets('reopened $status answer footer with sources=$hasSources', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(840, 520);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final semantics = tester.ensureSemantics();
      final partial = status == AnswerStatus.partial;
      final screenshots = Platform.environment['AGP_PARTIAL_ANSWER_PREVIEW'];
      final explanation = hasSources
          ? 'Duo could not confirm every part of this question. '
                'Open the sources before relying on it.'
          : 'Duo could not confirm every part of this question, and this answer '
                'has no sources. Ask again or check the meeting yourself.';
      const sourceId = 'observatory-planning';
      var step = 0;
      final client = MockClient(
        (_) async => openAiResponse(
          !hasSources
              ? message('The room might be free.')
              : step++ == 0
              ? call('agp_read_source', {'source_id': sourceId}, 'read')
              : message(
                  jsonEncode({
                    'answer': partial
                        ? 'Jon volunteered to book the telescope room [S1]. The meeting record does not confirm availability.'
                        : 'Jon volunteered to book the telescope room [S1].',
                    'status': answerStatusName(status),
                    'citations': ['S1'],
                  }),
                ),
        ),
      );
      addTearDown(client.close);
      await tester.runAsync(() async {
        if (partial && screenshots != null) await _loadPreviewFonts();
        await c.importTranscript(
          meeting: Meeting(
            id: 'observatory',
            title: 'Observatory planning',
            startedAt: DateTime.utc(2026, 11, 1),
            timezone: 'UTC',
          ),
          sourceId: sourceId,
          revision: 1,
          text: 'Jon volunteered to book the telescope room.',
        );
        c.configure(offlineProvider());
        await c.ask(
          partial
              ? 'Who will book the room, and when is it available?'
              : 'Who will book the room?',
          client: client,
        );
        expect(
          c.turns.single.status,
          RunStatus.succeeded,
          reason: c.turns.single.reason,
        );
        await c.close();
        c = await DesktopController.open(dir);
      });
      expect(c.turns.single.answer?['status'], answerStatusName(status));
      if (!hasSources) {
        expect(c.turns.single.answer?['text'], 'The room might be free.');
      }

      final question = TextEditingController();
      final focus = FocusNode();
      addTearDown(question.dispose);
      addTearDown(focus.dispose);
      final preview = GlobalKey();
      for (final brightness in Brightness.values) {
        await tester.pumpWidget(
          RepaintBoundary(
            key: preview,
            child: wrapApp(
              ChatView(
                controller: c,
                questionController: question,
                questionFocus: focus,
                onAct: (action) => action(),
                onOpenConnections: () {},
              ),
              brightness: brightness,
            ),
          ),
        );
        await tester.pumpAndSettle();
        final label = find.text('Partial answer');
        final expected = partial ? findsOneWidget : findsNothing;
        expect(label, expected);
        expect(
          find.textContaining('Sources ('),
          hasSources ? findsOneWidget : findsNothing,
        );
        expect(find.byTooltip(explanation), expected);
        expect(find.bySemanticsLabel(explanation), expected);
        if (partial) {
          final chip = tester.widget<Chip>(
            find.ancestor(of: label, matching: find.byType(Chip)),
          );
          final luminances = [
            chip.backgroundColor!.computeLuminance(),
            chip.labelStyle!.color!.computeLuminance(),
          ]..sort();
          expect(
            (luminances.last + 0.05) / (luminances.first + 0.05),
            greaterThanOrEqualTo(4.5),
          );
          if (screenshots != null) {
            if (!hasSources) {
              tester
                  .state<TooltipState>(
                    find.ancestor(of: label, matching: find.byType(Tooltip)),
                  )
                  .ensureTooltipVisible();
              await tester.pumpAndSettle();
              expect(find.text(explanation), findsOneWidget);
            }
            final filename = hasSources
                ? 'partial-${brightness.name}.png'
                : 'partial-no-sources-${brightness.name}.png';
            await tester.runAsync(
              () => _writePreview(preview, '$screenshots/$filename'),
            );
            if (!hasSources) {
              Tooltip.dismissAllToolTips();
              await tester.pumpAndSettle();
            }
          }
        }
      }
      semantics.dispose();
      await tester.pumpWidget(const SizedBox());
    });
  }

  group('Evidence Inspector wide (>=1100px) & narrow (<1100px) contracts', () {
    testWidgets('a new answer citation opens its source after reopening', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const quote = 'Jon volunteered to reserve the telescope room.';
      const sourceId = 'observatory-planning';
      final meeting = Meeting(
        id: 'observatory',
        title: 'Observatory planning',
        startedAt: DateTime.utc(2026, 11, 1),
        timezone: 'UTC',
      );
      var step = 0;
      final client = MockClient(
        (_) async => openAiResponse(
          step++ == 0
              ? call('agp_read_source', {'source_id': sourceId}, 'read')
              : message(
                  jsonEncode({
                    'answer': 'Jon will handle the room [S1].',
                    'status': 'answered',
                    'citations': ['S1'],
                  }),
                ),
        ),
      );
      addTearDown(client.close);

      await tester.runAsync(() async {
        await c.importTranscript(
          meeting: meeting,
          sourceId: sourceId,
          revision: 1,
          text: quote,
          reason: 'Fixture',
        );
        c.configure(offlineProvider());
        await c.ask('Who will book the room?', client: client);
        await c.close();
        c = await DesktopController.open(dir);
      });
      final turn = c.turns.single;
      expect(turn.status, RunStatus.succeeded, reason: turn.reason);
      expect(turn.answer!['text'], 'Jon will handle the room [1].');
      expect(turn.answer!['citationSpans'], hasLength(1));

      final question = TextEditingController();
      final focus = FocusNode();
      addTearDown(question.dispose);
      addTearDown(focus.dispose);
      late Future<void> openCitation;
      await tester.pumpWidget(
        wrapApp(
          ChatView(
            controller: c,
            questionController: question,
            questionFocus: focus,
            onAct: (action) => openCitation = action(),
            onOpenConnections: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      final citation = find.byWidgetPredicate(
        (widget) =>
            widget is Semantics && widget.properties.label == 'Citation 1',
      );
      expect(citation, findsOneWidget);
      expect(
        find.textContaining(turn.citationView.token!, findRichText: true),
        findsNothing,
      );
      await tester.runAsync(() async {
        await tester.tap(citation);
        await openCitation;
      });
      await tester.pumpAndSettle();

      final inspector = find.byType(EvidenceInspectorPanel);
      expect(inspector, findsOneWidget);
      final entry = tester.widget<EvidenceInspectorPanel>(inspector).entry;
      expect(entry.sourceRef?.sourceId, sourceId);
      expect(entry.text, quote);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets(
      'wide desktop (>=1100px) opens EvidenceInspectorPanel directly, switches citations, jumps to meeting, and fails closed on excluded source',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        const prefix = 'Opening remarks.\n';
        const excerpt1 = 'Jon volunteered to reserve the room.';
        const excerpt2 = 'Mia approved the Friday date.';
        const transcript = '$prefix$excerpt1\n$excerpt2';

        final ref1 = SourceRef(
          sourceId: planningSource,
          revision: 2,
          startUtf16: prefix.length,
          endUtf16: prefix.length + excerpt1.length,
        );
        final ref2 = SourceRef(
          sourceId: planningSource,
          revision: 2,
          startUtf16: transcript.length - excerpt2.length,
          endUtf16: transcript.length,
        );

        await tester.runAsync(() async {
          await c.seedSynthetic();
          await c.importTranscript(
            meeting: c.meetings.single,
            sourceId: planningSource,
            revision: 2,
            text: transcript,
            reason: 'Add complete discussion',
          );
          await c.importTranscript(
            meeting: c.meetings.single,
            sourceId: planningSource,
            revision: 3,
            text: 'Updated transcript revision.',
            reason: 'Correction',
          );
        });

        c.turns = [
          SavedTurn('turn-wide', 'What was decided?')
            ..status = RunStatus.succeeded
            ..encodedAnswer = jsonEncode({
              'version': 2,
              'text': 'Jon reserved the room [1] and Mia approved Friday [2].',
              'provider': 'openai',
              'model': 'offline-model',
              'modelCalls': 2,
              'toolCalls': 1,
              'sourceSequence': 2,
              'evidence': [ref1.toJson(), ref2.toJson()],
            }),
        ];
        c.timeline = [...c.turns];

        final questionCtrl = TextEditingController();
        final questionFocus = FocusNode();
        addTearDown(questionCtrl.dispose);
        addTearDown(questionFocus.dispose);

        String? jumpedMeetingId;
        await tester.pumpWidget(
          wrapApp(
            Builder(
              builder: (context) => ChatView(
                controller: c,
                questionController: questionCtrl,
                questionFocus: questionFocus,
                onAct: (action) => runAct(context, action),
                onOpenConnections: () {},
                onOpenMeeting: (meetingId, ref) async {
                  jumpedMeetingId = meetingId;
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Tap inline [1] citation pill -> opens right-hand EvidenceInspectorPanel
        await tester.tap(find.bySemanticsLabel('Citation 1'));
        for (var i = 0; i < 40; i++) {
          await tester.pump(const Duration(milliseconds: 20));
          if (find.byType(EvidenceInspectorPanel).evaluate().isNotEmpty) break;
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
        }
        await tester.pumpAndSettle();

        expect(find.byType(EvidenceInspectorPanel), findsOneWidget);
        expect(find.byType(BottomSheet), findsNothing);
        expect(find.text(excerpt1), findsOneWidget);
        expect(
          find.textContaining('A newer source revision exists'),
          findsOneWidget,
        );
        expect(find.textContaining(planningSource), findsNothing);

        // Switch to citation 2 inside inspector
        await tester.tap(
          find.descendant(
            of: find.byType(EvidenceInspectorPanel),
            matching: find.text('2'),
          ),
        );
        for (var i = 0; i < 40; i++) {
          await tester.pump(const Duration(milliseconds: 20));
          if (find.text(excerpt2).evaluate().isNotEmpty) break;
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
        }
        await tester.pumpAndSettle();
        expect(find.text(excerpt2), findsOneWidget);

        // Open in meeting button
        await tester.tap(find.text('Open in meeting'));
        for (var i = 0; i < 40 && jumpedMeetingId == null; i++) {
          await tester.pump(const Duration(milliseconds: 20));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
        }
        expect(jumpedMeetingId, c.meetings.single.id);

        // Close inspector via button
        await tester.tap(find.byTooltip('Close evidence'));
        await tester.pumpAndSettle();
        expect(find.byType(EvidenceInspectorPanel), findsNothing);

        // Exclude source -> clicking Sources (2) fails closed!
        await tester.runAsync(() async {
          await c.memory.excludeSource(
            planningSource,
            operationId: 'exclude-wide',
          );
          await expectLater(readSavedExcerpt(c.memory, ref1), throwsStateError);
        });
        await tester.tap(find.text('Sources (2)'));
        for (var i = 0; i < 40; i++) {
          await tester.pump(const Duration(milliseconds: 20));
          if (find.byType(SnackBar).evaluate().isNotEmpty) break;
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
        }
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Could not complete the action'),
          findsOneWidget,
        );
        expect(find.byType(EvidenceInspectorPanel), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'narrow viewport (<1100px at 1000x900) opens BottomSheet + AlertDialog and fails closed',
      (tester) async {
        tester.view.physicalSize = const Size(1000, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        const prefix = 'Intro.\n';
        const excerpt = 'Jon confirmed Friday.';
        const transcript = '$prefix$excerpt';
        final ref = SourceRef(
          sourceId: planningSource,
          revision: 2,
          startUtf16: prefix.length,
          endUtf16: prefix.length + excerpt.length,
        );
        final whole = SourceRef(sourceId: planningSource, revision: 2);

        await tester.runAsync(() async {
          await c.seedSynthetic();
          await c.importTranscript(
            meeting: c.meetings.single,
            sourceId: planningSource,
            revision: 2,
            text: transcript,
            reason: 'Complete notes',
          );
          await c.importTranscript(
            meeting: c.meetings.single,
            sourceId: planningSource,
            revision: 3,
            text: 'Changed to Monday.',
            reason: 'Revision',
          );
        });

        c.turns = [
          SavedTurn('turn-narrow', 'When is it?')
            ..status = RunStatus.succeeded
            ..encodedAnswer = jsonEncode({
              'version': 2,
              'text': 'Jon confirmed Friday.',
              'provider': 'openai',
              'model': 'offline-model',
              'modelCalls': 1,
              'toolCalls': 1,
              'sourceSequence': 2,
              'evidence': [ref.toJson(), whole.toJson()],
            }),
        ];
        c.timeline = [...c.turns];

        final questionCtrl = TextEditingController();
        final questionFocus = FocusNode();
        addTearDown(questionCtrl.dispose);
        addTearDown(questionFocus.dispose);

        await tester.pumpWidget(
          wrapApp(
            Builder(
              builder: (context) => ChatView(
                controller: c,
                questionController: questionCtrl,
                questionFocus: questionFocus,
                onAct: (action) => runAct(context, action),
                onOpenConnections: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final sheet = find.byType(BottomSheet);
        final dialog = find.byType(AlertDialog);

        await tester.tap(find.text('Sources (2)'));
        for (var i = 0; i < 60; i++) {
          await tester.pump(const Duration(milliseconds: 20));
          if (find
              .descendant(of: sheet, matching: find.byType(ListTile))
              .evaluate()
              .isNotEmpty) {
            break;
          }
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
        }
        await tester.pumpAndSettle();

        expect(sheet, findsOneWidget);
        expect(find.byType(EvidenceInspectorPanel), findsNothing);
        expect(find.text('Excerpt 1'), findsOneWidget);
        expect(find.text('Full transcript 2'), findsOneWidget);
        expect(find.textContaining(planningSource), findsNothing);

        await tester.tap(find.text('Excerpt 1'));
        for (var i = 0; i < 60; i++) {
          await tester.pump(const Duration(milliseconds: 20));
          if (dialog.evaluate().isNotEmpty) break;
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
        }
        await tester.pumpAndSettle();

        expect(dialog, findsOneWidget);
        final selectable = find.descendant(
          of: dialog,
          matching: find.byType(SelectableText),
        );
        expect(tester.widget<SelectableText>(selectable).data, excerpt);
        expect(
          find.textContaining('A newer source revision exists'),
          findsOneWidget,
        );
        await tester.tap(find.widgetWithText(TextButton, 'Close'));
        await tester.pumpAndSettle();
        expect(dialog, findsNothing);

        // Exclude source -> fail closed
        await tester.runAsync(
          () => c.memory.excludeSource(planningSource, operationId: 'hide'),
        );
        await tester.tap(find.text('Sources (2)'));
        for (var i = 0; i < 60; i++) {
          await tester.pump(const Duration(milliseconds: 20));
          if (find
              .descendant(of: sheet, matching: find.byType(ListTile))
              .evaluate()
              .isNotEmpty) {
            break;
          }
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
        }
        await tester.pumpAndSettle();
        await tester.tap(find.text('Excerpt 1'));
        for (var i = 0; i < 60; i++) {
          await tester.pump(const Duration(milliseconds: 20));
          if (find.byType(SnackBar).evaluate().isNotEmpty) break;
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
        }
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Could not complete the action'),
          findsOneWidget,
        );
        expect(dialog, findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  });

  group('Viewport sweep (360px to 1280px) zero RenderFlex overflows', () {
    for (final size in const [
      Size(360, 540),
      Size(390, 820),
      Size(720, 700),
      Size(1000, 900),
      Size(1100, 800),
      Size(1280, 900),
    ]) {
      testWidgets(
        'renders rich chat stream & composer cleanly at ${size.width.toInt()}x${size.height.toInt()}',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          await tester.runAsync(c.seedSynthetic);
          c.configure(
            SessionProvider(
              LiveProvider.openai,
              'a-very-long-model-identifier-for-overflow-testing',
              'OFFLINE',
            ),
          );
          final ref = SourceRef(sourceId: planningSource, revision: 1);
          c.turns = [
            SavedTurn('rich-turn', 'Give me a structured recap of the meeting.')
              ..status = RunStatus.succeeded
              ..encodedAnswer = jsonEncode({
                'version': 2,
                'text': '''
## Meeting Recap

Jon confirmed **booking** for the *telescope room* [1].

| Column A | Column B | Column C |
| :--- | :---: | ---: |
| Very long description value | Mid | 42 |

```dart
void verify(String longParameterNameThatTriggersHorizontalScroll) {}
```
''',
                'provider': 'openai',
                'model': 'a-very-long-model-identifier-for-overflow-testing',
                'modelCalls': 2,
                'toolCalls': 4,
                'sourceSequence': 1,
                'evidence': [ref.toJson()],
              }),
          ];
          c.timeline = [...c.turns];

          final questionCtrl = TextEditingController();
          final questionFocus = FocusNode();
          addTearDown(questionCtrl.dispose);
          addTearDown(questionFocus.dispose);

          final palette = AgpPalettes.byId('midnight_slate');
          final tokens = palette.tokensFor(Brightness.dark);
          await tester.pumpWidget(
            MaterialApp(
              theme: buildAgpThemeData(tokens: tokens),
              home: Scaffold(
                body: Builder(
                  builder: (context) => ChatView(
                    controller: c,
                    questionController: questionCtrl,
                    questionFocus: questionFocus,
                    onAct: (action) => runAct(context, action),
                    onOpenConnections: () {},
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  });
}
