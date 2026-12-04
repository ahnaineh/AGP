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
import '../../export/export_pdf_fonts.dart';

import '../../export/export_staging.dart';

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
  List<String>? pdfFontPaths,
}) async {
  Future<List<int>> render() async {
    final document = await load();
    final font = format == ExportFormat.markdown
        ? null
        : await rootBundle.load('assets/fonts/DejaVuSans.ttf');
    return _render(format, document, font, pdfFontPaths);
  }

  List<int>? pdf;
  if (format == ExportFormat.pdf) {
    try {
      pdf = await render();
    } on PdfGlyphCoverageException {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text(PdfGlyphCoverageException.message)),
        );
      }
      return;
    } catch (_) {
      if (context.mounted) _showSaveFailure(context);
      return;
    }
  }
  if (!context.mounted) return;
  await saveExportFile(
    context,
    title: title,
    date: date,
    format: format,
    separator: separator,
    write: (file) async =>
        file.writeAsBytes(pdf ?? await render(), flush: true),
  );
}

String exportFileName(
  String title,
  DateTime date,
  ExportFormat format, {
  String separator = ' – ',
}) {
  final suffix =
      '$separator${date.toLocal().toIso8601String().split('T').first}.${format.extension}';
  return '${_fileStem(title, 200 - utf8.encode(suffix).length)}$suffix';
}

Future<void> saveExportFile(
  BuildContext context, {
  required String title,
  required DateTime date,
  required ExportFormat format,
  String separator = ' – ',
  required Future<void> Function(File file) write,
}) => saveExportParts(
  context,
  title: title,
  date: date,
  format: format,
  separator: separator,
  count: 1,
  write: (file, _) => write(file),
);

final _exportsByPath = <String, Future<void>>{};
final _extendedDrivePrefix = RegExp(r'^\\\\\?\\(?=[a-z]:\\)');

String _pathKey(String path) {
  if (!Platform.isWindows) return path;
  // The picker can return the same destination with or without a Win32
  // extended path prefix. Keep that spelling for filesystem operations.
  final key = p.windows.normalize(path).toLowerCase();
  const extendedUnc = r'\\?\unc\';
  if (key.startsWith(extendedUnc)) {
    return r'\\' + key.substring(extendedUnc.length);
  }
  return key.replaceFirst(_extendedDrivePrefix, '');
}

Future<void> _withExportPaths(
  List<String> paths,
  Future<void> Function() save,
) async {
  final keys = paths.map(_pathKey).toSet();
  final preceding = keys
      .map((key) => _exportsByPath[key])
      .whereType<Future<void>>()
      .toSet();
  final done = Completer<void>();
  for (final key in keys) {
    _exportsByPath[key] = done.future;
  }
  try {
    await Future.wait(preceding);
    await save();
  } finally {
    done.complete();
    for (final key in keys) {
      if (identical(_exportsByPath[key], done.future)) {
        _exportsByPath.remove(key);
      }
    }
  }
}

Future<bool> _confirmReplace(BuildContext context, String path) async =>
    await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Replace "${p.basename(path)}"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Replace'),
          ),
        ],
      ),
    ) ??
    false;

Future<void> saveExportParts(
  BuildContext context, {
  required String title,
  required DateTime date,
  required ExportFormat format,
  String separator = ' – ',
  required int count,
  required Future<void> Function(File file, int index) write,
}) async {
  try {
    final location = await getSaveLocation(
      acceptedTypeGroups: [
        XTypeGroup(label: format.label, extensions: [format.extension]),
      ],
      suggestedName: exportFileName(title, date, format, separator: separator),
    );
    if (location == null || !context.mounted) return;
    final chosen = p.absolute(location.path);
    if (p.extension(chosen).toLowerCase() != '.${format.extension}') {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Choose a file name ending in .${format.extension}.'),
        ),
      );
      return;
    }
    final directory = await Directory(p.dirname(chosen)).resolveSymbolicLinks();
    final path = p.join(directory, p.basename(chosen));
    var exportedPath = path;
    if (count > 1) {
      final stem = _fileStem(p.basenameWithoutExtension(path), 170);
      final staging = await ExportStaging.create(
        directory,
        multipartStem: stem,
      );
      try {
        for (var i = 0; i < count; i++) {
          await write(staging.fileFor(_partFileName(path, i + 1, format)), i);
        }
        await staging.publishParts();
        exportedPath = staging.parts.path;
      } finally {
        await staging.dispose();
      }
    } else {
      var saved = false;
      await _withExportPaths([path], () async {
        if (!context.mounted) return;
        final staging = await ExportStaging.create(directory);
        try {
          await write(staging.fileFor(path), 0);
          final type = await FileSystemEntity.type(path, followLinks: false);
          if (type == FileSystemEntityType.directory) {
            throw FileSystemException('Expected a file', path);
          }
          if (type != FileSystemEntityType.notFound &&
              (!context.mounted || !await _confirmReplace(context, path))) {
            return;
          }
          await staging.publishFile(path);
          saved = true;
        } finally {
          await staging.dispose();
        }
      });
      if (!saved) return;
    }
    if (context.mounted) {
      final messenger = ScaffoldMessenger.of(context);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            count == 1
                ? 'Exported ${p.basename(path)}'
                : 'Exported $count WAV parts',
          ),
          action: SnackBarAction(
            label: 'Show in folder',
            onPressed: () => unawaited(
              _showInFolder(
                messenger,
                count == 1 ? p.dirname(path) : exportedPath,
              ),
            ),
          ),
        ),
      );
    }
  } catch (_) {
    if (context.mounted) _showSaveFailure(context);
  }
}

void _showSaveFailure(BuildContext context) {
  ScaffoldMessenger.of(context).showSnackBar(
    const SnackBar(content: Text('Could not save the export. Try again.')),
  );
}

String _partFileName(String path, int part, ExportFormat format) {
  final suffix = ' – part $part.${format.extension}';
  return '${_fileStem(p.basenameWithoutExtension(path), 200 - utf8.encode(suffix).length)}$suffix';
}

Future<void> _showInFolder(
  ScaffoldMessengerState messenger,
  String directory,
) async {
  try {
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
  List<String>? pdfFontPaths,
) => Isolate.run(
  () async => switch (format) {
    ExportFormat.markdown => utf8.encode(renderMarkdown(document)),
    ExportFormat.pdf => await renderPdf(
      document,
      font!,
      fontPaths: pdfFontPaths,
    ),
    ExportFormat.docx => renderDocx(document, font!),
    _ => throw ArgumentError.value(
      format,
      'format',
      'Expected a document format',
    ),
  },
);

String _fileStem(String title, int maxBytes) {
  final safe = title
      .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .replaceAll(RegExp(r'^\.+|\.+$'), '');
  final stem = StringBuffer();
  var bytes = 0;
  for (final grapheme in safe.characters) {
    bytes += utf8.encode(grapheme).length;
    if (bytes > maxBytes) break;
    stem.write(grapheme);
  }
  final short = stem.toString().trimRight().replaceAll(RegExp(r'\.+$'), '');
  if (short.isEmpty ||
      RegExp(
        r'^(CON|PRN|AUX|NUL|COM[0-9]|LPT[0-9])(\.|$)',
        caseSensitive: false,
      ).hasMatch(short)) {
    return 'AGP report';
  }
  return short;
}
