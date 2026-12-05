import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_evidence.dart';
import 'package:agp/ui/chat/citation_quote_preview.dart';
import 'package:agp/ui/chat/markdown_block_view.dart';
import 'package:agp/ui/preferences/ui_preferences.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _text =
    'Karim: الـ launch صار يوم الثلاثاء 15 December.\n'
    'Lina: I will send the contract to legal by Thursday.';

void main() {
  late Directory dir;
  late DesktopController c;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('agp-quotes-');
    c = await DesktopController.open(dir);
  });

  tearDown(() async {
    await c.close();
    await dir.delete(recursive: true);
  });

  Widget wrap(Widget child) => MaterialApp(
    theme: UiPreferences.defaults.themeDataFor(Brightness.light),
    home: Scaffold(body: Center(child: child)),
  );

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<SourceRef> seedSpan(WidgetTester tester, {bool timed = false}) async {
    await tester.runAsync(() async {
      final meeting = Meeting(
        id: 'm1',
        title: 'Launch sync',
        startedAt: DateTime.utc(2026, 12, 2, 9),
        timezone: 'UTC',
      );
      await c.memory.ingestMeetingSource(
        meeting,
        SourceInput(
          eventId: 'launch',
          sourceId: 'launch',
          revision: 1,
          kind: SourceKind.transcript,
          content: _text,
          recordedAt: meeting.startedAt,
          ingestedAt: meeting.startedAt,
          meetingId: meeting.id,
          finalized: true,
          startMs: timed ? 1000 : null,
          endMs: timed ? 2000 : null,
        ),
      );
      await c.refresh();
    });
    return SourceRef(
      sourceId: 'launch',
      revision: 1,
      startUtf16: _text.indexOf('الـ'),
      endUtf16: _text.length,
    );
  }

  testWidgets('preview shows the exact words, each line in its own direction', (
    tester,
  ) async {
    final ref = await seedSpan(tester);
    await tester.pumpWidget(
      wrap(CitationQuotePreview(controller: c, source: ref, number: 1)),
    );
    await settle(tester);

    final arabic = find.text('الـ launch صار يوم الثلاثاء 15 December.');
    expect(arabic, findsOneWidget);
    expect(tester.widget<Text>(arabic).textDirection, TextDirection.rtl);
    final english = find.text(
      'Lina: I will send the contract to legal by Thursday.',
    );
    expect(tester.widget<Text>(english).textDirection, TextDirection.ltr);
    expect(find.textContaining('Launch sync'), findsOneWidget);
    expect(find.byIcon(Icons.verified_outlined), findsOneWidget);
    expect(find.text('Click to open the full source'), findsOneWidget);
  });

  testWidgets('renamed speaker appears in the same verified quote', (
    tester,
  ) async {
    final ref = await seedSpan(tester, timed: true);
    final citation = await tester.runAsync(
      () => c.memory.readCitedPassage(ref),
    );
    await tester.runAsync(
      () => c.renameSpeaker('m1', importedTranscriptTrack, 'Lina', 'Sara'),
    );
    await tester.pumpWidget(
      wrap(CitationQuotePreview(controller: c, source: ref, number: 1)),
    );
    await settle(tester);
    expect(
      find.text('Sara (Lina): I will send the contract to legal by Thursday.'),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.verified_outlined), findsOneWidget);
    final reopened = await tester.runAsync(
      () => c.memory.readCitedPassage(ref),
    );
    expect(reopened?.toJson(), citation?.toJson());
  });

  testWidgets('answer Sources shows the renamed subtitle speaker', (
    tester,
  ) async {
    final now = DateTime.utc(2026, 12, 2, 9);
    const id = 'subtitles/m1/000001';
    await tester.runAsync(() async {
      await c.memory.ingestMeetingSource(
        Meeting(id: 'm1', title: 'Subtitles', startedAt: now, timezone: 'UTC'),
        SourceInput(
          eventId: 'subtitle-event',
          sourceId: id,
          revision: 1,
          kind: SourceKind.transcript,
          content: 'The budget has been approved.',
          meetingId: 'm1',
          finalized: true,
          recordedAt: now,
          ingestedAt: now,
          startMs: 1000,
          endMs: 2000,
          speakerLabel: 'Speaker 2',
        ),
      );
      await c.renameSpeaker('m1', importedTranscriptTrack, 'Speaker 2', 'Sara');
      await c.refresh();
    });
    await tester.pumpWidget(
      wrap(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showReplySources(
              context,
              controller: c,
              evidence: [SourceRef(sourceId: id, revision: 1)],
              notes: const [],
            ),
            child: const Text('Sources'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Sources'));
    await settle(tester);
    expect(
      find.text('Subtitles · Sara (Speaker 2) · 1.0–2.0 s'),
      findsOneWidget,
    );
  });

  testWidgets('a passage that cannot be verified shows no text', (
    tester,
  ) async {
    final ref = SourceRef(
      sourceId: 'missing',
      revision: 1,
      startUtf16: 0,
      endUtf16: 5,
    );
    await tester.pumpWidget(
      wrap(CitationQuotePreview(controller: c, source: ref)),
    );
    await settle(tester);
    expect(find.text('This passage is no longer available.'), findsOneWidget);
    expect(find.byIcon(Icons.verified_outlined), findsNothing);
  });

  testWidgets('hovering a citation shows the preview; clicking opens it', (
    tester,
  ) async {
    final ref = await seedSpan(tester);
    int? tapped;
    await tester.pumpWidget(
      wrap(
        SizedBox(
          width: 600,
          child: MarkdownBlockView(
            markdown: 'The launch moved to Tuesday [1].',
            citationCount: 1,
            onCitationTap: (index) => tapped = index,
            citationPreview: (index) =>
                CitationQuotePreview(controller: c, source: ref, number: 1),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(CitationQuotePreview), findsNothing);

    final pill = find.byWidgetPredicate(
      (w) => w is Semantics && w.properties.label == 'Citation 1',
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(pill));
    await tester.pump(const Duration(milliseconds: 400));
    await settle(tester);
    expect(find.byType(CitationQuotePreview), findsOneWidget);
    expect(find.textContaining('15 December'), findsOneWidget);

    await tester.tap(pill);
    expect(tapped, 0);
    await mouse.moveTo(Offset.zero);
    await tester.pumpAndSettle(const Duration(seconds: 1));
  });

  test('formats times and detects direction', () {
    expect(formatQuoteTime(65000), '1:05');
    expect(formatQuoteTime(3723000), '1:02:03');
    expect(quoteDirection('  "مرحبا" hello'), TextDirection.rtl);
    expect(quoteDirection('OK، تمام'), TextDirection.ltr);
  });
}
