import 'package:flutter/material.dart';

import '../../export/desktop_report.dart';
import '../../export/export_direction.dart';
import '../../export/export_document.dart';
import '../duo/duo_loader.dart';
import '../duo/duo_mark.dart';
import '../theme/agp_theme_tokens.dart';
import 'export_file.dart';
import 'export_menu.dart';

class ReportCard extends StatefulWidget {
  const ReportCard({
    super.key,
    required this.report,
    required this.onDownload,
    required this.onPreview,
  });

  final StoredReport report;
  final Future<void> Function(ExportFormat) onDownload;
  final VoidCallback onPreview;

  @override
  State<ReportCard> createState() => _ReportCardState();
}

class _ReportCardState extends State<ReportCard> {
  bool _downloading = false;

  Future<void> _download(ExportFormat format) async {
    setState(() => _downloading = true);
    try {
      await widget.onDownload(format);
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final report = widget.report;
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final locales = MaterialLocalizations.of(context);
    final date = report.createdAt.toLocal();
    final time = locales.formatTimeOfDay(
      TimeOfDay.fromDateTime(date),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    final sections = report.draft.sections.length;
    final sources = report.evidence.length;
    return Card.outlined(
      margin: EdgeInsets.zero,
      color: tokens.surface,
      child: Padding(
        padding: tokens.cardPadding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.description_outlined,
                  color: tokens.accent,
                  size: 20,
                ),
                SizedBox(width: tokens.spaceSm),
                Expanded(
                  child: Text(
                    report.draft.title,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            SizedBox(height: tokens.spaceXs),
            Text(
              'Report · $sections ${sections == 1 ? 'section' : 'sections'} · '
              '$sources ${sources == 1 ? 'source' : 'sources'} · ${locales.formatMediumDate(date)} $time',
              style: theme.textTheme.bodySmall?.copyWith(
                color: tokens.textMuted,
              ),
            ),
            SizedBox(height: tokens.spaceMd),
            Wrap(
              spacing: tokens.spaceSm,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: _downloading
                      ? null
                      : () => _download(ExportFormat.pdf),
                  icon: const Icon(Icons.file_download_outlined, size: 17),
                  label: const Text('Download PDF'),
                ),
                ExportMenu(
                  items: [
                    ExportMenuItem(
                      icon: Icons.description_outlined,
                      label: 'Word (.docx)',
                      onPressed: () => _download(ExportFormat.docx),
                    ),
                    ExportMenuItem(
                      icon: Icons.description_outlined,
                      label: 'Markdown (.md)',
                      onPressed: () => _download(ExportFormat.markdown),
                    ),
                  ],
                  builder: (context, menu, _) => OutlinedButton.icon(
                    onPressed: _downloading
                        ? null
                        : () {
                            if (menu.isOpen) {
                              menu.close();
                            } else {
                              menu.open();
                            }
                          },
                    icon: const Icon(Icons.expand_more, size: 17),
                    label: const Text('More formats'),
                  ),
                ),
                TextButton(
                  onPressed: widget.onPreview,
                  child: const Text('Preview'),
                ),
                if (_downloading)
                  const DuoLoader(
                    size: 22,
                    semanticLabel: 'Preparing the file',
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class ReportPreview extends StatelessWidget {
  const ReportPreview({
    super.key,
    required this.title,
    required this.document,
    required this.onClose,
  });

  final String title;
  final Future<ExportDocument> document;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return Material(
      color: tokens.canvas,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ColoredBox(
            color: tokens.surface,
            child: Padding(
              padding: tokens.cardPadding,
              child: Row(
                children: [
                  Expanded(
                    child: Text(title, style: theme.textTheme.titleLarge),
                  ),
                  TextButton(onPressed: onClose, child: const Text('Close')),
                ],
              ),
            ),
          ),
          Divider(height: 1, color: tokens.borderSubtle),
          Expanded(
            child: FutureBuilder<ExportDocument>(
              future: document,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        DuoMark(size: 48, pose: DuoPose.error),
                        SizedBox(height: 8),
                        Text('Could not read the report.'),
                      ],
                    ),
                  );
                }
                if (snapshot.data case final report?) {
                  return SelectionArea(
                    child: ListView(
                      padding: EdgeInsets.all(tokens.spaceLg),
                      children: [
                        for (final block in report.blocks)
                          Padding(
                            padding: EdgeInsets.only(bottom: tokens.spaceMd),
                            child: _block(context, block),
                          ),
                      ],
                    ),
                  );
                }
                return const Center(
                  child: DuoLoader(
                    size: 40,
                    semanticLabel: 'Loading the report',
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _block(BuildContext context, ExportBlock block) {
    final theme = Theme.of(context).textTheme;
    final tokens = AgpThemeTokens.of(context);
    Widget text(String value, [TextStyle? style]) => Text(
      value,
      textDirection: isRtlParagraph(value)
          ? TextDirection.rtl
          : TextDirection.ltr,
      style: style ?? theme.bodyLarge,
    );

    return switch (block) {
      ExportHeading(:final text, :final level) => _heading(text, level, theme),
      ExportParagraph(text: final value) ||
      ExportCodeBlock(text: final value) => text(value),
      ExportList(:final items, :final numbered) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, item) in items.indexed)
            text('${numbered ? '${i + 1}.' : '•'} $item'),
        ],
      ),
      ExportTable(:final headers, :final rows) => Table(
        border: TableBorder.all(color: tokens.borderSubtle),
        children: [
          for (final row in [headers, ...rows])
            TableRow(
              children: [
                for (final cell in row)
                  Padding(
                    padding: EdgeInsets.all(tokens.spaceSm),
                    child: text(cell),
                  ),
              ],
            ),
        ],
      ),
      ExportQuote(text: final value) => text(
        value,
        theme.bodyLarge?.copyWith(color: tokens.textSecondary),
      ),
      ExportFootnote(:final label, :final attribution, :final quote) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          text('$label $attribution', theme.titleSmall),
          if (quote != null) text(quote),
        ],
      ),
    };
  }

  Widget _heading(String value, int level, TextTheme theme) => Text(
    value,
    style: level <= 2 ? theme.titleLarge : theme.titleMedium,
    textDirection: isRtlParagraph(value)
        ? TextDirection.rtl
        : TextDirection.ltr,
  );
}
