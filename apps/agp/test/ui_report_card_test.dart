import 'package:agp/export/desktop_report.dart';
import 'package:agp/export/export_document.dart';
import 'package:agp/ui/export/export_file.dart';
import 'package:agp/ui/export/report_card.dart';
import 'package:agp/ui/theme/agp_palettes.dart';
import 'package:agp/ui/theme/agp_theme_tokens.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
      find.textContaining('Report · 1 sections · 0 sources · '),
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
