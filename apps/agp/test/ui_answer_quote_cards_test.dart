import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/ui/chat/answer_quote_cards.dart';
import 'package:agp/ui/preferences/ui_preferences.dart';
import 'package:agp_memory/agp_memory.dart';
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
    home: Scaffold(body: SingleChildScrollView(child: child)),
  );

  SourceRef span(String needle, {String sourceId = 'launch'}) {
    final start = _text.indexOf(needle);
    return SourceRef(
      sourceId: sourceId,
      revision: 1,
      startUtf16: start,
      endUtf16: start + needle.length,
    );
  }

  testWidgets('shows the exact cited words, Arabic right to left, and opens '
      'the source on tap', (tester) async {
    await tester.runAsync(
      () => c.importTranscript(
        meeting: Meeting(
          id: 'm1',
          title: 'Launch sync',
          startedAt: DateTime.utc(2026, 12, 2, 9),
          timezone: 'UTC',
        ),
        sourceId: 'launch',
        revision: 1,
        text: _text,
      ),
    );
    const arabic = 'الـ launch صار يوم الثلاثاء 15 December';
    const english = 'I will send the contract to legal by Thursday';
    final refs = [span(arabic), span(english)];
    SourceRef? opened;

    await tester.pumpWidget(
      wrap(
        AnswerQuoteCards(
          controller: c,
          sources: refs,
          citationNumber: (ref) => refs.indexOf(ref) + 1,
          onOpen: (ref) => opened = ref,
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 60)),
    );
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();

    final arabicQuote = find.text('“$arabic”');
    expect(arabicQuote, findsOneWidget);
    expect(tester.widget<Text>(arabicQuote).textDirection, TextDirection.rtl);
    final englishQuote = find.text('“$english”');
    expect(englishQuote, findsOneWidget);
    expect(tester.widget<Text>(englishQuote).textDirection, TextDirection.ltr);
    expect(find.byIcon(Icons.verified_outlined), findsNWidgets(2));
    expect(find.textContaining('Launch sync'), findsNWidgets(2));

    await tester.tap(englishQuote);
    expect(opened, refs[1]);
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
      wrap(AnswerQuoteCards(controller: c, sources: [ref], onOpen: (_) {})),
    );
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();
    expect(find.text('This passage is no longer available.'), findsOneWidget);
    expect(find.byIcon(Icons.verified_outlined), findsNothing);
  });

  test('formats times and detects direction', () {
    expect(formatQuoteTime(65000), '1:05');
    expect(formatQuoteTime(3723000), '1:02:03');
    expect(quoteDirection('  "مرحبا" hello'), TextDirection.rtl);
    expect(quoteDirection('OK، تمام'), TextDirection.ltr);
  });
}
