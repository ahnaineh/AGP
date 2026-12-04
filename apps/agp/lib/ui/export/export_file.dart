import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:file_selector/file_selector.dart';
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart'
    show FileSelectorPlatform;
import 'package:file_selector_windows/file_selector_windows.dart';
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
String _pathKey(String path) => Platform.isWindows ? path.toLowerCase() : path;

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

final _reservationRandom = Random.secure();

Future<bool> _ownsReservation(
  File file,
  String token, {
  bool incomplete = false,
}) async {
  try {
    if (await FileSystemEntity.type(file.path, followLinks: false) !=
            FileSystemEntityType.file ||
        await file.length() > token.length) {
      return false;
    }
    final actual = await file.readAsString();
    return incomplete ? token.startsWith(actual) : actual == token;
  } on FileSystemException {
    return false;
  } on FormatException {
    return false;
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
    final paths = [
      if (count == 1)
        path
      else
        for (var i = 1; i <= count; i++)
          p.join(directory, _partFileName(path, i, format)),
    ];
    // Windows confirms existing files in the native picker. A queued writer
    // can still publish a new file after this picker has accepted the name.
    final nativeConfirmed =
        count == 1 &&
        FileSelectorPlatform.instance is FileSelectorWindows &&
        !_exportsByPath.containsKey(_pathKey(path)) &&
        await FileSystemEntity.type(path, followLinks: false) !=
            FileSystemEntityType.notFound;

    await _withExportPaths(paths, () async {
      if (!context.mounted) return;
      final reserved = <String, String>{};
      String? stamping;
      Directory? temp;
      try {
        for (final target in paths) {
          final file = File(target);
          try {
            await file.create(exclusive: true);
          } on FileSystemException {
            if (await FileSystemEntity.type(target, followLinks: false) ==
                FileSystemEntityType.notFound) {
              rethrow;
            }
            if (!nativeConfirmed) {
              if (!context.mounted || !await _confirmReplace(context, target)) {
                return;
              }
            }
            continue;
          }
          final token = List.generate(
            16,
            (_) => _reservationRandom.nextInt(256),
          ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
          reserved[target] = token;
          stamping = target;
          await file.writeAsString(token, flush: true);
          stamping = null;
        }

        temp = await Directory(directory).createTemp('.agp-export-');
        for (final (index, target) in paths.indexed) {
          await write(File(p.join(temp.path, p.basename(target))), index);
        }
        for (final reservation in reserved.entries) {
          if (!await _ownsReservation(
            File(reservation.key),
            reservation.value,
          )) {
            throw StateError('The export destination changed.');
          }
        }
        for (final target in paths) {
          await File(p.join(temp.path, p.basename(target))).rename(target);
          reserved.remove(target);
        }
      } finally {
        for (final reservation in reserved.entries) {
          if (await _ownsReservation(
            File(reservation.key),
            reservation.value,
            incomplete: reservation.key == stamping,
          )) {
            await File(reservation.key).delete();
          }
        }
        await temp?.delete(recursive: true);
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
              onPressed: () => unawaited(_showInFolder(messenger, path)),
            ),
          ),
        );
      }
    });
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not save the export. Try again.')),
      );
    }
  }
}

String _partFileName(String path, int part, ExportFormat format) {
  final suffix = ' – part $part.${format.extension}';
  return '${_fileStem(p.basenameWithoutExtension(path), 200 - utf8.encode(suffix).length)}$suffix';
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
