import 'package:agp/ui/meetings/meeting_facts.dart' show MeetingRowStatus;
import 'package:agp/ui/preferences/ui_preferences.dart';
import 'package:agp/ui/shell/agp_sidebar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // A Wednesday, so "This week" has room before today.
  final now = DateTime(2026, 11, 4, 15);

  Widget host({
    required SidebarMeetingActions actions,
    ValueChanged<String>? onOpen,
  }) => MaterialApp(
    theme: UiPreferences.defaults.themeDataFor(Brightness.light),
    home: Scaffold(
      body: SizedBox(
        width: AgpSidebar.expandedWidth,
        child: SidebarMeetingList(
          now: now,
          header: const Text('Meetings'),
          selectedMeetingId: 'today',
          onOpenMeeting: onOpen,
          actions: actions,
          meetings: [
            SidebarMeetingItem(
              meetingId: 'today',
              title: 'Standup',
              startedAt: DateTime(2026, 11, 4, 9),
            ),
            SidebarMeetingItem(
              meetingId: 'yesterday',
              title: 'Design review',
              startedAt: DateTime(2026, 11, 3, 14),
              status: MeetingRowStatus.imported,
            ),
            SidebarMeetingItem(
              meetingId: 'old',
              title: 'Budget planning',
              startedAt: DateTime(2026, 9, 12, 10),
            ),
          ],
        ),
      ),
    ),
  );

  testWidgets('lists every meeting under date headings and opens on tap', (
    tester,
  ) async {
    String? opened;
    await tester.pumpWidget(
      host(actions: const SidebarMeetingActions(), onOpen: (id) => opened = id),
    );
    await tester.pumpAndSettle();

    expect(find.text('Today'), findsOneWidget);
    expect(find.text('Yesterday'), findsOneWidget);
    for (final title in ['Standup', 'Design review', 'Budget planning']) {
      expect(find.text(title), findsOneWidget);
    }

    await tester.tap(find.text('Budget planning'));
    await tester.pumpAndSettle();
    expect(opened, 'old');
    expect(tester.takeException(), isNull);
  });

  testWidgets('show menu filters and keeps search; add menu keeps Import', (
    tester,
  ) async {
    final calls = <String>[];
    await tester.pumpWidget(
      host(
        actions: SidebarMeetingActions(
          importMeeting: () => calls.add('import'),
          transcribeRecording: () => calls.add('transcribe'),
          tryExample: () => calls.add('example'),
          findMeeting: () => calls.add('find'),
          searchTranscripts: () => calls.add('transcripts'),
          manageRecordings: () => calls.add('recordings'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Filter to imported meetings.
    await tester.tap(find.byKey(SidebarMeetingList.showMenuKey));
    await tester.pumpAndSettle();
    for (final label in [
      'Find a meeting…',
      'Search transcripts…',
      'Manage recordings…',
    ]) {
      expect(find.text(label), findsOneWidget);
    }
    await tester.tap(find.text('Imported'));
    await tester.pumpAndSettle();
    expect(find.text('Design review'), findsOneWidget);
    expect(find.text('Standup'), findsNothing);

    // Search transcripts from the same menu.
    await tester.tap(find.byKey(SidebarMeetingList.showMenuKey));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Search transcripts…'));
    await tester.pumpAndSettle();

    // Every way to add a meeting.
    await tester.tap(find.byKey(SidebarMeetingList.addMenuKey));
    await tester.pumpAndSettle();
    expect(find.text('Transcribe a saved recording…'), findsOneWidget);
    expect(find.text('Try an example meeting'), findsOneWidget);
    await tester.tap(find.text('Import a meeting…'));
    await tester.pumpAndSettle();

    expect(calls, ['transcripts', 'import']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('screen readers can activate the Meetings header', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final opened = <AgpDestination>[];
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: UiPreferences.defaults.themeDataFor(Brightness.light),
        home: Scaffold(
          body: AgpShellLayout(
            sidebar: AgpSidebar(
              selected: AgpDestination.chat,
              onSelectDestination: opened.add,
              meetings: [
                SidebarMeetingItem(
                  meetingId: 'm1',
                  title: 'Standup',
                  startedAt: now,
                ),
              ],
            ),
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final header = find.bySemanticsLabel('Meetings');
    expect(header, findsOneWidget);
    final node = tester.getSemantics(header);
    expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    tester.binding.performSemanticsAction(
      SemanticsActionEvent(
        type: SemanticsAction.tap,
        nodeId: node.id,
        viewId: tester.view.viewId,
      ),
    );
    await tester.pumpAndSettle();
    expect(opened, [AgpDestination.meetings]);
    semantics.dispose();
  });
}
