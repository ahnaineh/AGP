import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/export/export_document.dart';
import 'package:agp/ui/chat/chat_view.dart';
import 'package:agp/ui/duo/duo_loader.dart';
import 'package:agp/ui/duo/duo_mark.dart';
import 'package:agp/ui/duo/duo_reaction.dart';
import 'package:agp/ui/export/report_card.dart';
import 'package:agp/ui/meetings/meetings_workspace.dart';
import 'package:agp/ui/memory/memory_view.dart';
import 'package:agp/ui/preferences/ui_preferences.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Finder _duo(DuoPose pose) =>
    find.byWidgetPredicate((w) => w is DuoMark && w.pose == pose);

String _answer(String text, {String status = 'answered'}) => jsonEncode({
  'version': 2,
  'text': text,
  'status': status,
  'evidence': <Object>[],
  'provider': 'openai',
  'model': 'test-model',
  'modelCalls': 1,
  'toolCalls': 0,
  'sourceSequence': 1,
});

void main() {
  late Directory dir;
  late DesktopController c;
  late TextEditingController question;
  late FocusNode focus;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('agp-duo-placements-');
    c = await DesktopController.open(dir);
    question = TextEditingController();
    focus = FocusNode();
  });

  tearDown(() async {
    question.dispose();
    focus.dispose();
    await c.close();
    await dir.delete(recursive: true);
  });

  Widget app(Widget child, {bool disableAnimations = false}) => MaterialApp(
    theme: UiPreferences.defaults.themeDataFor(Brightness.light),
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(disableAnimations: disableAnimations),
        child: Scaffold(body: child),
      ),
    ),
  );

  Widget chat({bool disableAnimations = false}) => app(
    ChatView(
      controller: c,
      questionController: question,
      questionFocus: focus,
      onAct: (action) => action(),
      onOpenConnections: () {},
    ),
    disableAnimations: disableAnimations,
  );

  void setTurns(List<SavedTurn> turns) {
    c.turns = turns;
    c.timeline = [...turns];
  }

  Future<void> sizeDesk(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  group('Chat', () {
    testWidgets('first launch: Duo waves on the empty chat welcome', (
      tester,
    ) async {
      await sizeDesk(tester);
      await tester.pumpWidget(chat());
      await tester.pumpAndSettle();
      expect(find.text("Hi, I'm Duo"), findsOneWidget);
      expect(_duo(DuoPose.waving), findsOneWidget);
      expect(find.textContaining('I listen to your meetings'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('provider errors show Duo worried beside the failure text', (
      tester,
    ) async {
      await sizeDesk(tester);
      setTurns([
        SavedTurn('run-failed', 'What did Mia approve?')
          ..status = RunStatus.failed
          ..reason = 'provider_http',
        SavedTurn('run-timeout', 'When is the launch?')
          ..status = RunStatus.failed
          ..reason = 'provider_timeout',
        SavedTurn('run-cancelled', 'Never mind')..status = RunStatus.cancelled,
      ]);
      await tester.pumpWidget(chat());
      await tester.pumpAndSettle();
      expect(
        find.textContaining('The provider request failed.'),
        findsOneWidget,
      );
      expect(find.textContaining('The request timed out.'), findsOneWidget);
      expect(_duo(DuoPose.error), findsNWidgets(2));
      // A cancelled answer is not an error: it keeps its stop icon.
      expect(find.text('Answer cancelled.'), findsOneWidget);
      expect(find.byIcon(Icons.stop_circle_outlined), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets(
      'an abstaining answer shows Duo not finding it, and the answer',
      (tester) async {
        await sizeDesk(tester);
        setTurns([
          SavedTurn('run-nf', 'What did we decide about the budget?')
            ..status = RunStatus.succeeded
            ..encodedAnswer = _answer(
              'No meeting mentions a budget decision.',
              status: 'not_found',
            ),
        ]);
        await tester.pumpWidget(chat());
        await tester.pumpAndSettle();
        expect(_duo(DuoPose.notFound), findsOneWidget);
        expect(find.text(DuoNotFoundNote.message), findsOneWidget);
        expect(
          find.textContaining('No meeting mentions a budget decision.'),
          findsOneWidget,
        );
        // History never replays a found reaction.
        expect(find.byType(DuoReaction), findsNothing);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets('a regular answer has no not-found note', (tester) async {
      await sizeDesk(tester);
      setTurns([
        SavedTurn('run-ok', 'Who books the room?')
          ..status = RunStatus.succeeded
          ..encodedAnswer = _answer('Jon books the room.'),
      ]);
      await tester.pumpWidget(chat());
      await tester.pumpAndSettle();
      expect(_duo(DuoPose.notFound), findsNothing);
      expect(find.byType(DuoReaction), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets(
      'preparing an answer shows Duo searching, then a brief found reaction',
      (tester) async {
        await sizeDesk(tester);
        final turn = SavedTurn('run-live', 'Who books the room?')
          ..status = RunStatus.running;
        setTurns([turn]);
        await tester.pumpWidget(chat());
        await tester.pump();
        expect(find.textContaining('Searching your meetings'), findsOneWidget);
        expect(_duo(DuoPose.searching), findsOneWidget);

        turn
          ..status = RunStatus.succeeded
          ..encodedAnswer = _answer('Jon books the room.');
        setTurns([turn]);
        await tester.pumpWidget(chat());
        await tester.pump();
        expect(_duo(DuoPose.searching), findsNothing);
        expect(find.textContaining('Jon books the room.'), findsOneWidget);
        expect(find.byType(DuoReaction), findsOneWidget);
        expect(_duo(DuoPose.found), findsOneWidget);

        // The reaction is brief and never covers the answer.
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
        expect(_duo(DuoPose.found), findsNothing);
        expect(find.textContaining('Jon books the room.'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets('the chat settles under reduced motion with Duo on screen', (
      tester,
    ) async {
      await sizeDesk(tester);
      setTurns([
        SavedTurn('run-live', 'Who books the room?')
          ..status = RunStatus.running,
      ]);
      await tester.pumpWidget(chat(disableAnimations: true));
      await tester.pumpAndSettle();
      expect(_duo(DuoPose.searching), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('Empty states', () {
    testWidgets('an empty meetings library has Duo waving', (tester) async {
      await sizeDesk(tester);
      await tester.pumpWidget(app(MeetingsWorkspace(controller: c)));
      await tester.pumpAndSettle();
      expect(find.text('Your meetings library is empty'), findsOneWidget);
      expect(_duo(DuoPose.waving), findsOneWidget);
      expect(find.text('Import transcript'), findsOneWidget);
      expect(find.text('Add synthetic example'), findsOneWidget);
    });

    testWidgets('empty personal memory has Duo waving', (tester) async {
      await sizeDesk(tester);
      await tester.pumpWidget(app(MemoryView(controller: c)));
      await tester.pumpAndSettle();
      expect(find.text('Nothing saved yet'), findsOneWidget);
      expect(_duo(DuoPose.waving), findsOneWidget);
    });
  });

  group('Report export', () {
    testWidgets('the report preview loads with Duo, then shows the report', (
      tester,
    ) async {
      final document = Completer<ExportDocument>();
      await tester.pumpWidget(
        app(
          ReportPreview(
            title: 'Pilot report',
            document: document.future,
            onClose: () {},
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(DuoLoader), findsOneWidget);
      expect(
        tester.widget<DuoLoader>(find.byType(DuoLoader)).semanticLabel,
        'Loading the report',
      );
      document.complete(
        ExportDocument('Pilot report', [const ExportParagraph('Ready.')]),
      );
      await tester.pumpAndSettle();
      expect(find.byType(DuoLoader), findsNothing);
      expect(find.text('Ready.'), findsOneWidget);
    });

    testWidgets('a report that cannot be read shows Duo worried', (
      tester,
    ) async {
      final document = Completer<ExportDocument>();
      await tester.pumpWidget(
        app(
          ReportPreview(
            title: 'Pilot report',
            document: document.future,
            onClose: () {},
          ),
        ),
      );
      document.completeError(StateError('gone'));
      await tester.pumpAndSettle();
      expect(find.text('Could not read the report.'), findsOneWidget);
      expect(_duo(DuoPose.error), findsOneWidget);
    });
  });

  group('Loaders', () {
    testWidgets('no Material spinner remains in the loading spots tested', (
      tester,
    ) async {
      await tester.pumpWidget(app(const DuoLoader()));
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(DuoLoader), findsOneWidget);
    });
  });
}
