import 'dart:io';
import 'dart:ui' as ui;

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_notes.dart' show maxMeetingNoteLength;
import 'package:agp/desktop_summary_templates.dart';
import 'package:agp/main.dart';
import 'package:agp/ui/meetings/summary_template_picker.dart';
import 'package:agp/ui/preferences/ui_preferences.dart';
import 'package:agp/ui/settings/summary_templates_settings.dart';
import 'package:agp_agent/agp_agent.dart' show SummarySection, SummaryTemplate;
import 'package:agp_memory/agp_memory.dart' show Meeting;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

late Directory _temp;

Future<void> _loadFonts(WidgetTester tester) => tester.runAsync(() async {
  Future<ByteData> read(String path) async =>
      ByteData.sublistView(File(path).readAsBytesSync());
  final lato = FontLoader('Lato');
  for (final weight in ['Regular', 'Semibold', 'Bold']) {
    lato.addFont(read('assets/fonts/Lato-$weight.ttf'));
  }
  await lato.load();
  final cache = File(Platform.resolvedExecutable).parent.parent.parent.parent;
  final icons = File(
    '${cache.path}/artifacts/material_fonts/MaterialIcons-Regular.otf',
  );
  if (icons.existsSync()) {
    await (FontLoader('MaterialIcons')..addFont(read(icons.path))).load();
  }
});

/// Writes a PNG of [key] when AGP_TEMPLATE_SCREENS names a directory.
Future<void> _capture(WidgetTester tester, GlobalKey key, String name) async {
  final dir = Platform.environment['AGP_TEMPLATE_SCREENS'];
  if (dir == null) return;
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1.5);
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    File('$dir/$name.png').writeAsBytesSync(bytes.buffer.asUint8List());
    image.dispose();
  });
}

Widget _app(Widget child) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: UiPreferences.defaults.themeDataFor(Brightness.light),
  home: Scaffold(body: child),
);

void main() {
  setUp(() async => _temp = await Directory.systemTemp.createTemp('tmpl-'));
  tearDown(() async => _temp.delete(recursive: true));

  group('store', () {
    test(
      'create, edit, duplicate and delete persist across restarts',
      () async {
        final store = DesktopSummaryTemplates(_temp);
        expect(store.all.first.id, SummaryTemplate.generalId);
        expect(store.all.map((t) => t.name), containsAll(['1:1', 'Stand-up']));

        final mine = await store.create(
          name: ' Weekly sync ',
          sections: const [
            SummarySection('Wins'),
            SummarySection('Risks', 'What could slip'),
          ],
          instructions: 'Short.',
        );
        expect(mine.name, 'Weekly sync');
        await store.update(mine.copyWith(name: 'Weekly'));
        final copy = await store.duplicate('stand-up');
        expect(copy.name, 'Stand-up copy');
        expect(copy.builtIn, isFalse);
        expect(copy.sections.map((s) => s.name), ['Done', 'Doing', 'Blockers']);
        await store.setDefault(mine.id);
        await store.rememberFor('meeting-1', copy.id);
        await store.flush();
        store.dispose();

        final reopened = DesktopSummaryTemplates(_temp);
        expect(reopened.loadError, isNull);
        expect(reopened.custom.map((t) => t.name), ['Weekly', 'Stand-up copy']);
        expect(
          reopened.byId(mine.id).sections.last.guidance,
          'What could slip',
        );
        expect(reopened.byId(mine.id).instructions, 'Short.');
        expect(reopened.defaultId, mine.id);
        expect(reopened.templateFor('meeting-1').id, copy.id);
        expect(reopened.templateFor('other').id, mine.id);

        await reopened.delete(mine.id);
        expect(reopened.defaultId, SummaryTemplate.generalId);
        await reopened.delete(copy.id);
        expect(reopened.usedFor('meeting-1'), isNull);
        await reopened.flush();
        reopened.dispose();
        expect(DesktopSummaryTemplates(_temp).custom, isEmpty);
      },
    );

    test(
      'built-ins cannot be edited or deleted; bad input is refused',
      () async {
        final store = DesktopSummaryTemplates(_temp);
        addTearDown(store.dispose);
        expect(() => store.delete('stand-up'), throwsArgumentError);
        expect(
          () => store.update(SummaryTemplate.builtIns[2].copyWith(name: 'X')),
          throwsArgumentError,
        );
        expect(
          () => store.create(name: '', sections: const [SummarySection('A')]),
          throwsArgumentError,
        );
        expect(
          () => store.create(name: 'No sections', sections: const []),
          throwsArgumentError,
        );
        expect(store.all, hasLength(SummaryTemplate.builtIns.length));
      },
    );

    test('a damaged file falls back to the built-ins', () {
      File('${_temp.path}/${DesktopSummaryTemplates.fileName}')
          .writeAsStringSync('{not json');
      final store = DesktopSummaryTemplates(_temp);
      addTearDown(store.dispose);
      expect(store.loadError, isNotNull);
      expect(store.defaultId, SummaryTemplate.generalId);
    });
  });

  group('UI', () {
    testWidgets('picker changes the template; note button inserts headings', (
      tester,
    ) async {
      final store = DesktopSummaryTemplates.inMemory();
      addTearDown(store.dispose);
      String? picked;
      SummaryTemplate? forNote;
      await tester.pumpWidget(
        _app(
          Row(
            children: [
              SummaryTemplatePicker(
                templates: store,
                value: 'general',
                onChanged: (id) => picked = id,
              ),
              NoteTemplateButton(
                templates: store,
                onSelected: (t) => forNote = t,
              ),
            ],
          ),
        ),
      );
      expect(find.text('General'), findsOneWidget);
      await tester.tap(find.byKey(SummaryTemplatePicker.pickerKey));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('Client call').last);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(picked, 'client-call');

      await tester.tap(find.byKey(NoteTemplateButton.buttonKey));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      // General has no sections, so it is not offered for notes.
      expect(find.text('General'), findsOneWidget);
      await tester.tap(find.text('Stand-up').last);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(forNote?.noteScaffold, 'Done:\n\nDoing:\n\nBlockers:\n');
    });

    testWidgets('From template never trims a long draft', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1400, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      late DesktopController desktop;
      await tester.runAsync(() async {
        desktop = await DesktopController.open(_temp);
        await desktop.importTranscript(
          meeting: Meeting(
            id: 'm',
            title: 'Weekly stand-up',
            startedAt: DateTime.utc(2026, 12, 1),
            timezone: 'UTC',
          ),
          sourceId: 'segment',
          revision: 1,
          text: 'Ana finished the login page.',
        );
      });
      addTearDown(() => tester.runAsync(desktop.close));
      await tester.pumpWidget(AgpApp(controller: desktop));
      await tester.tap(find.text('Meetings'));
      await tester.pumpAndSettle();
      if (find.text('Add a meeting note').evaluate().isEmpty) {
        await tester.tap(find.byKey(const ValueKey('meeting-panel-toggle')));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text('Notes'));
      await tester.pumpAndSettle();
      final field = find.widgetWithText(TextField, 'Add a meeting note');

      Future<void> applyStandUp() async {
        await tester.tap(find.byKey(NoteTemplateButton.buttonKey));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Stand-up').last);
        await tester.pumpAndSettle();
      }

      // Room left: headings go on top and the draft is kept below them.
      await tester.enterText(field, 'Already typed.');
      await applyStandUp();
      expect(
        tester.widget<TextField>(field).controller!.text,
        'Done:\n\nDoing:\n\nBlockers:\n\nAlready typed.',
      );

      // No room: the draft stays exactly as typed and an error explains why.
      final draft = 'x' * (maxMeetingNoteLength - 10);
      await tester.enterText(field, draft);
      await applyStandUp();
      expect(tester.widget<TextField>(field).controller!.text, draft);
      expect(
        find.textContaining('No room for the “Stand-up” headings'),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('disabled picker while a summary builds', (tester) async {
      final store = DesktopSummaryTemplates.inMemory();
      addTearDown(store.dispose);
      await tester.pumpWidget(
        _app(
          SummaryTemplatePicker(
            templates: store,
            value: 'stand-up',
            onChanged: null,
          ),
        ),
      );
      final dropdown = tester.widget<DropdownButton<String>>(
        find.byType(DropdownButton<String>),
      );
      expect(dropdown.onChanged, isNull);
      expect(find.text('Stand-up'), findsOneWidget);
    });

    testWidgets('Settings creates a template and sets the default', (
      tester,
    ) async {
      await _loadFonts(tester);
      tester.view.physicalSize = const Size(1240, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = DesktopSummaryTemplates.inMemory();
      addTearDown(store.dispose);
      final shot = GlobalKey();
      await tester.pumpWidget(
        _app(
          SingleChildScrollView(
            child: RepaintBoundary(
              key: shot,
              child: Material(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 600,
                        child: SummaryTemplatesSettings(templates: store),
                      ),
                      const SizedBox(width: 32),
                      SizedBox(
                        width: 520,
                        child: _SummaryPreview(store: store),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(SummaryTemplatesSettings.newKey));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.enterText(
        find.byKey(SummaryTemplateEditor.nameKey),
        'Design crit',
      );
      await tester.enterText(
        find.byKey(SummaryTemplateEditor.sectionsKey),
        'Feedback: what reviewers said\nDecisions\nFollow-ups',
      );
      await tester.tap(find.byKey(SummaryTemplateEditor.saveKey));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(store.custom.single.name, 'Design crit');
      expect(
        store.custom.single.sections.first.guidance,
        'what reviewers said',
      );
      expect(find.text('Feedback · Decisions · Follow-ups'), findsOneWidget);

      await store.setDefault('stand-up');
      await tester.pump();
      expect(
        find.descendant(
          of: find.byKey(SummaryTemplatesSettings.defaultKey),
          matching: find.text('Stand-up'),
        ),
        findsOneWidget,
      );
      // Built-ins offer Duplicate only.
      expect(
        find.byKey(SummaryTemplatesSettings.deleteKey('stand-up')),
        findsNothing,
      );
      expect(
        find.byKey(SummaryTemplatesSettings.deleteKey(store.custom.single.id)),
        findsOneWidget,
      );
      await _capture(tester, shot, 'summary-templates');
    });
  });
}

/// The meeting page's controls and a stand-up summary, for the screenshot.
class _SummaryPreview extends StatelessWidget {
  const _SummaryPreview({required this.store});
  final DesktopSummaryTemplates store;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget section(String name, String? body) => Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            name,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            body ?? 'Nothing discussed',
            style: body == null
                ? theme.textTheme.bodyMedium?.copyWith(
                    fontStyle: FontStyle.italic,
                    color: theme.hintColor,
                  )
                : theme.textTheme.bodyLarge,
          ),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Meeting page · Summary', style: theme.textTheme.labelLarge),
        const SizedBox(height: 10),
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                section('Done', 'Ana finished the login page.'),
                section('Doing', 'Ana starts on search today.'),
                section('Blockers', null),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            SummaryTemplatePicker(
              templates: store,
              value: 'stand-up',
              onChanged: (_) {},
            ),
            const SizedBox(width: 8),
            FilledButton.tonal(
              onPressed: () {},
              child: const Text('Build summary'),
            ),
          ],
        ),
      ],
    );
  }
}
