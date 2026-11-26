import 'dart:io';

import 'package:a2ui_flutter/a2ui_flutter.dart';
import 'package:agp/desktop_answer_surface.dart';
import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_evidence.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../tool/fixtures/answer_presentation.dart';

void main() {
  late Directory directory;
  late DesktopController desktop;
  late PresentationFixture fixture;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('agp-catalog-');
    desktop = await DesktopController.open(directory);
    await seedPresentation(desktop);
    desktop.configure(presentationProvider);
    fixture = PresentationFixture();
  });
  tearDown(() async {
    fixture.client.close();
    await desktop.close();
    await directory.delete(recursive: true);
  });

  Future<SavedTurn> ask(String question) async {
    final requests = fixture.requests;
    await desktop.ask(
      question,
      client: fixture.client,
      primeDecisionSearch: false,
    );
    final turn = desktop.turns.last;
    expect(fixture.failure, isNull);
    expect(fixture.requests - requests, 4);
    expect(turn.status, RunStatus.succeeded, reason: turn.reason);
    return turn;
  }

  test(
    'released presentations reopen exact originals and persist with text',
    () async {
      final cases = {
        'Show a timeline of triage reviews': AnswerPresentationKind.timeline,
        'Show a table of open tickets': AnswerPresentationKind.table,
        'Chart the open tickets': AnswerPresentationKind.chart,
      };
      final answers = <Map<String, dynamic>>[];
      for (final item in cases.entries) {
        final turn = await ask(item.key);
        final presentation = turn.presentation!;
        expect(presentation.kind, item.value);
        expect(presentation.rows, hasLength(2));
        for (final row in presentation.rows) {
          expect(
            (await readSavedExcerpt(desktop.memory, row.source)).excerpt.text,
            contains(row.quote),
          );
          expect(turn.answer!['text'], contains(row.quote));
          expect(row.source.revision, 1);
        }
        if (item.value == AnswerPresentationKind.timeline) {
          expect(presentation.rows.map((row) => row.value), [
            '19 May 2031',
            '22 May 2031',
          ]);
        }
        if (item.value == AnswerPresentationKind.chart) {
          expect(presentation.rows.map((row) => row.value), ['12', '8']);
        }
        answers.add(turn.answer!);
      }
      await desktop.close();
      desktop = await DesktopController.open(directory);
      expect(desktop.turns.map((turn) => turn.answer), answers);
      expect(
        desktop.turns.map((turn) => turn.presentation!.kind),
        cases.values,
      );
    },
  );

  test(
    'omitted and rejected optional presentations preserve released reply',
    () async {
      final text = (await ask('Plain answer about open tickets'))
          .answer!['text'];
      for (final question in [
        'Chart invalid open tickets',
        'Table with unknown evidence',
      ]) {
        final turn = await ask(question);
        expect(turn.presentation, isNull);
        expect(turn.answer!['text'], text);
        expect(turn.answer!['evidence'], hasLength(2));
      }
    },
  );

  test(
    'counts retain named triage context and exact original citations',
    () async {
      const quotes = [
        'At this Saffron Lantern triage we have 17 open tickets.',
        'At this Copper Beacon triage we have 9 open tickets.',
      ];
      await desktop.close();
      final contextual = await directory.createTemp('contextual-');
      desktop = await DesktopController.open(contextual);
      await seedPresentation(desktop, counts: quotes);
      desktop.configure(presentationProvider);
      fixture.client.close();
      fixture = PresentationFixture(counts: quotes, values: ['17', '9']);

      final answer = await ask('Chart the open tickets');
      final chart = answer.presentation!;
      expect(chart.kind, AnswerPresentationKind.chart);
      expect(chart.rows.map((row) => row.value), ['17', '9']);
      expect(chart.rows.map((row) => row.quote), quotes);
      for (final row in chart.rows) {
        expect(row.source.revision, 1);
        expect(
          (await readSavedExcerpt(desktop.memory, row.source)).excerpt.text,
          contains(row.quote),
        );
      }
      final invalid = await ask('Chart invalid open tickets');
      expect(invalid.presentation, isNull);
      expect(invalid.answer!['evidence'], hasLength(2));
      await desktop.close();
      desktop = await DesktopController.open(contextual);
      expect(desktop.turns.first.presentation!.rows.map((row) => row.value), [
        '17',
        '9',
      ]);
    },
  );

  test(
    'bookmark metadata survives reopening and is cleared with its turn',
    () async {
      final turn = await ask('Show a table of open tickets');
      await desktop.setTurnBookmarked(turn.runId, true);
      await desktop.setTurnBookmarked(turn.runId, true);
      expect(desktop.turns.single.bookmarked, isTrue);
      expect(fixture.requests, 4);
      await desktop.close();
      desktop = await DesktopController.open(directory);
      expect(desktop.turns.single.bookmarked, isTrue);
      expect(
        desktop.turns.single.presentation?.kind,
        AnswerPresentationKind.table,
      );
      await desktop.setTurnBookmarked(turn.runId, false);
      expect(desktop.turns.single.bookmarked, isFalse);
      await desktop.setTurnBookmarked(turn.runId, true);
      await desktop.deleteTurn(turn.runId);
      await desktop.close();
      desktop = await DesktopController.open(directory);
      expect(desktop.turns, isEmpty);
    },
  );

  testWidgets('catalog filters and dispatches only selected local actions', (
    tester,
  ) async {
    final turn = await tester.runAsync(() => ask('Chart the open tickets'));
    final opened = <String>[], copied = <String>[], followUps = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DesktopAnswerSurface(
            presentation: turn!.presentation!,
            sourceLabel: (row) => row.meetingId!,
            onOpenSource: (row) => opened.add(row.source.sourceId),
            onCopy: (row) => copied.add(row.quote),
            onFollowUp: (row) => followUps.add(row.quote),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(A2uiSurface), findsOneWidget);
    expect(find.text('Reported open tickets'), findsOneWidget);
    expect(find.text('12'), findsOneWidget);
    expect(find.text('8'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'triage-1');
    await tester.pumpAndSettle();
    expect(find.text('12'), findsNothing);
    await tester.tap(find.text('8'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open source'));
    await tester.tap(find.text('Copy excerpt'));
    await tester.tap(find.text('Draft follow-up'));
    expect(opened, ['triage-transcript-1']);
    expect(copied, ['Kai: We have 8 open tickets.']);
    expect(followUps, copied);
    expect(fixture.requests, 4);
  });
}
