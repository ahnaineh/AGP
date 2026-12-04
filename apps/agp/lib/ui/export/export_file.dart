import 'dart:async';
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
  docx('Word', 'docx'),
  wav('WAV audio', 'wav'),
  png('PNG image', 'png'),
  svg('SVG image', 'svg');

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
}) => downloadDocument(
  context,
  title: title,
  date: createdAt,
  format: format,
  separator: ' - ',
  load: load,
);

Future<void> downloadDocument(
  BuildContext context, {
  required String title,
  required DateTime date,
  required ExportFormat format,
  String separator = ' – ',
  required Future<ExportDocument> Function() load,
}) => saveExportFile(
  context,
  title: title,
  date: date,
  format: format,
  separator: separator,
  write: (file) async {
    final document = await load();
    final font = format == ExportFormat.markdown
        ? null
        : await rootBundle.load('assets/fonts/DejaVuSans.ttf');
    final bytes = await _render(format, document, font);
    await file.writeAsBytes(bytes, flush: true);
  },
);

String exportFileName(
  String title,
  DateTime date,
  ExportFormat format, {
  String separator = ' – ',
}) =>
    '${_fileStem(title)}$separator'
    '${date.toLocal().toIso8601String().split('T').first}.${format.extension}';

Future<void> saveExportFile(
  BuildContext context, {
  required String title,
  required DateTime date,
  required ExportFormat format,
  String separator = ' – ',
  required Future<void> Function(File file) write,
}) async {
  try {
    final location = await getSaveLocation(
      acceptedTypeGroups: [
        XTypeGroup(label: format.label, extensions: [format.extension]),
      ],
      suggestedName: exportFileName(title, date, format, separator: separator),
    );
    if (location == null || !context.mounted) return;
    final path = p.absolute(location.path);
    if (p.extension(path).toLowerCase() != '.${format.extension}') {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Choose a file name ending in .${format.extension}.'),
        ),
      );
      return;
    }

    final temp = await Directory(p.dirname(path)).createTemp('.agp-export-');
    try {
      final staged = File(p.join(temp.path, p.basename(path)));
      await write(staged);
      await staged.rename(path);
    } finally {
      await temp.delete(recursive: true);
    }
    if (context.mounted) {
      final messenger = ScaffoldMessenger.of(context);
      messenger.showSnackBar(
        SnackBar(
          content: Text('Exported ${p.basename(path)}'),
          action: SnackBarAction(
            label: 'Show in folder',
            onPressed: () => unawaited(_showInFolder(messenger, path)),
          ),
        ),
      );
    }
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not save the export. Try again.')),
      );
    }
  }
}

Future<void> _showInFolder(
  ScaffoldMessengerState messenger,
  String path,
) async {
  try {
    final directory = p.dirname(path);
    if (Platform.isWindows) {
      await Process.start('explorer.exe', [
        directory,
      ], mode: ProcessStartMode.detached);
    } else {
      final result = await Process.run('xdg-open', [
        Uri.directory(directory).toString(),
      ]);
      if (result.exitCode != 0) throw StateError('File manager unavailable.');
    }
  } catch (_) {
    if (messenger.mounted) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Could not open the folder.')),
      );
    }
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
    _ => throw ArgumentError.value(
      format,
      'format',
      'Expected a document format',
    ),
  },
);

String _fileStem(String title) {
  final safe = title
      .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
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
