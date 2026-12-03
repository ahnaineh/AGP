import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../export/export_docx.dart';
import '../../export/export_document.dart';
import '../../export/export_markdown.dart';
import '../../export/export_pdf.dart';

enum ExportFormat {
  markdown('Markdown', 'md'),
  pdf('PDF', 'pdf'),
  docx('Word (DOCX)', 'docx');

  const ExportFormat(this.label, this.extension);

  final String label;
  final String extension;
}

Future<void> downloadReport(
  BuildContext context, {
  required String title,
  required DateTime createdAt,
  required ExportFormat format,
  required Future<ExportDocument> Function() load,
}) async {
  final local = createdAt.toLocal();
  final date = local.toIso8601String().split('T').first;
  try {
    final location = await getSaveLocation(
      acceptedTypeGroups: [
        XTypeGroup(label: format.label, extensions: [format.extension]),
      ],
      suggestedName: '${_fileStem(title)} - $date.${format.extension}',
    );
    if (location == null || !context.mounted) return;
    final path = location.path;
    if (p.extension(path).toLowerCase() != '.${format.extension}') {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Choose a file name ending in .${format.extension}.'),
        ),
      );
      return;
    }
    await writeExportDocument(format, path, await load());
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Exported ${p.basename(path)}')));
    }
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Could not export the report. Check the path and try again.',
          ),
        ),
      );
    }
  }
}

Future<void> writeExportDocument(
  ExportFormat format,
  String path,
  ExportDocument document,
) async {
  final font = format == ExportFormat.markdown
      ? null
      : await rootBundle.load('assets/fonts/DejaVuSans.ttf');
  final bytes = await _render(format, document, font);
  final temp = await Directory(p.dirname(path)).createTemp('.agp-export-');
  try {
    final file = File(p.join(temp.path, 'report'));
    await file.writeAsBytes(bytes, flush: true);
    await file.rename(path);
  } finally {
    await temp.delete(recursive: true);
  }
}

Future<List<int>> _render(
  ExportFormat format,
  ExportDocument document,
  ByteData? font,
) => Isolate.run(
  () async => switch (format) {
    ExportFormat.markdown => utf8.encode(renderMarkdown(document)),
    ExportFormat.pdf => await renderPdf(document, font!),
    ExportFormat.docx => renderDocx(document, font!),
  },
);

String _fileStem(String title) {
  final safe = title
      .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), ' ')
      .trim()
      .replaceAll(RegExp(r'^\.+|\.+$'), '');
  final short = String.fromCharCodes(safe.runes.take(60)).trimRight();
  if (short.isEmpty ||
      RegExp(
        r'^(CON|PRN|AUX|NUL|COM[0-9]|LPT[0-9])(\.|$)',
        caseSensitive: false,
      ).hasMatch(short)) {
    return 'AGP report';
  }
  return short;
}
