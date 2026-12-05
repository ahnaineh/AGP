import 'package:agp/export/desktop_report.dart';
import 'package:agp/export/export_document.dart';
import 'package:agp/ui/export/export_file.dart';
import 'package:agp/ui/export/report_card.dart';
import 'package:agp/ui/theme/agp_palettes.dart';
import 'package:agp/ui/theme/agp_theme_tokens.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('report metadata uses singular and plural count labels', (
    tester,
  ) async {
    for (final n in [1, 2]) {
      final report = StoredReport(
        ReportDraft.parse({
          'title': 'Pilot follow-up',
          'sections': [
            for (var i = 0; i < n; i++)
              {'heading': 'Decision', 'blocks': <Object>[]},
          ],
        }),
        DateTime(2026, 12, 3),
        [
          for (var i = 0; i < n; i++)
            (
              source: SourceRef(sourceId: 'source-$i', revision: 1),
              note: null,
              personalId: null,
              fingerprint: null,
              endUtf16: null,
            ),
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReportCard(
              report: report,
              onDownload: (_) async {},
              onPreview: () {},
            ),
          ),
        ),
      );
      expect(
        find.textContaining(
          n == 1
              ? 'Report · 1 section · 1 source · '
              : 'Report · 2 sections · 2 sources · ',
        ),
        findsOneWidget,
      );
    }
  });

  testWidgets('report card exposes PDF, Word, Markdown, and a preview', (
    tester,
  ) async {
    final report = StoredReport(
      ReportDraft.parse({
        'title': 'Pilot follow-up',
        'sections': [
          {'heading': 'Decisions', 'blocks': <Object>[]},
        ],
      }),
      DateTime(2026, 12, 3, 15, 30),
      [],
    );
    final downloads = <ExportFormat>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAgpThemeData(
          tokens: AgpPalettes.warmEditorial.tokensFor(Brightness.light),
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => ReportCard(
              report: report,
              onDownload: (format) async => downloads.add(format),
              onPreview: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (context) => ReportPreview(
                    title: report.draft.title,
                    document: Future.value(
                      ExportDocument(report.draft.title, [
                        const ExportHeading(2, 'Decisions'),
                        const ExportParagraph(
                          'اتفقنا على إطلاق Pilot 2 يوم الثلاثاء.',
                        ),
                      ]),
                    ),
                    onClose: () => Navigator.of(context).pop(),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.text('Pilot follow-up'), findsOneWidget);
    expect(
      find.textContaining('Report · 1 section · 0 sources · '),
      findsOneWidget,
    );
    await tester.tap(find.text('Download PDF'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('More formats'));
    await tester.pumpAndSettle();
    expect(find.text('Word (.docx)'), findsOneWidget);
    await tester.tap(find.text('Markdown (.md)'));
    await tester.pumpAndSettle();
    expect(downloads, [ExportFormat.pdf, ExportFormat.markdown]);
    await tester.tap(find.text('Preview'));
    await tester.pumpAndSettle();
    expect(find.text('Decisions'), findsOneWidget);
    expect(find.textContaining('Pilot 2'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(ReportCard), findsOneWidget);
  });
}
