import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

// Directory.createTemp uses letters on Linux and hex or a UUID on Windows.
final _stageName = RegExp(
  r'^\.agp-export-(?:[A-Z]{6}|[0-9a-f]{1,8}|'
  r'[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})$',
);
File? _folderRegistry;
final _knownFolders = <String>{};

/// Remembers export folders for the next launch and sweeps interrupted saves.
Future<void> initializeExportCleanup(Directory workspace) async {
  final registry = File(p.join(workspace.path, 'export-folders.jsonl'));
  _folderRegistry = registry;
  _knownFolders
    ..clear()
    ..addAll(await _readFolders(registry));
  await _sweepFolders({workspace.path, ..._knownFolders}, DateTime.now());
}

Future<Set<String>> _readFolders(File registry) async {
  final folders = <String>{};
  try {
    for (final line in await registry.readAsLines()) {
      try {
        final path = jsonDecode(line);
        if (path is String && p.isAbsolute(path)) folders.add(path);
      } on FormatException {
        // An interrupted append does not invalidate earlier entries.
      }
    }
  } on FileSystemException {
    // The first export will create the registry.
  }
  return folders;
}

Future<void> sweepExportStaging(Directory workspace, {DateTime? now}) async {
  final folders = await _readFolders(
    File(p.join(workspace.path, 'export-folders.jsonl')),
  );
  await _sweepFolders({workspace.path, ...folders}, now ?? DateTime.now());
}

Future<void> _sweepFolders(Set<String> folders, DateTime now) async {
  final cutoff = now.subtract(const Duration(hours: 1));
  for (final folder in folders) {
    try {
      await for (final entry in Directory(folder).list(followLinks: false)) {
        if (entry is Directory &&
            _stageName.hasMatch(p.basename(entry.path)) &&
            (await entry.stat()).modified.isBefore(cutoff)) {
          await ExportStaging._(entry)._recover();
        }
      }
    } on FileSystemException {
      // A removable drive or open file may be available at the next launch.
    }
  }
}

final class ExportStaging {
  ExportStaging._(this._directory);

  static Future<ExportStaging> create(String folder) async {
    final registry = _folderRegistry;
    if (registry != null && _knownFolders.add(folder)) {
      try {
        registry.writeAsStringSync(
          '${jsonEncode(folder)}\n',
          mode: FileMode.append,
          flush: true,
        );
      } on FileSystemException {
        _knownFolders.remove(folder);
      }
    }
    return ExportStaging._(await Directory(folder).createTemp('.agp-export-'));
  }

  final Directory _directory;
  bool _keepForRecovery = false;

  File fileFor(String target) =>
      File(p.join(_directory.path, p.basename(target)));
  File get _journal => fileFor('.agp-multipart.json');
  File get _committed => fileFor('.agp-committed');

  /// Called with the locks for every target held.
  Future<void> publish(List<String> targets, Set<String> replacing) async {
    if (targets.length == 1) {
      final target = targets.single;
      await fileFor(target).rename(target);
      return;
    }

    final originals = {
      for (final (index, target) in targets.indexed)
        if (replacing.contains(target))
          '.agp-backup-$index': p.basename(target),
    };
    if (originals.isNotEmpty) {
      await _journal.writeAsString(jsonEncode(originals), flush: true);
    }
    final parent = _directory.parent.path;
    final backups = <(File, String)>[];
    final installed = <String>[];
    try {
      for (final entry in originals.entries) {
        final target = p.join(parent, entry.value);
        final backup = await File(target).rename(fileFor(entry.key).path);
        backups.add((backup, target));
      }
      for (final target in targets) {
        await fileFor(target).rename(target);
        installed.add(target);
      }
      if (backups.isNotEmpty) await _committed.create(exclusive: true);
    } catch (_) {
      for (final target in installed.reversed) {
        try {
          await File(target).rename(fileFor(target).path);
        } on FileSystemException {
          _keepForRecovery = true;
        }
      }
      for (final (backup, target) in backups.reversed) {
        try {
          if (await _missing(target)) {
            await backup.rename(target);
          } else {
            _keepForRecovery = true;
          }
        } on FileSystemException {
          _keepForRecovery = true;
        }
      }
      rethrow;
    }
  }

  Future<void> dispose() async {
    if (!_keepForRecovery) await _directory.delete(recursive: true);
  }

  Future<void> _recover() async {
    if (await _journal.exists() && !await _committed.exists()) {
      // A crash can leave original parts in staging. Restore missing parts
      // and keep both copies when a file already occupies the original path.
      final Object? journal;
      try {
        journal = jsonDecode(await _journal.readAsString());
      } on FormatException {
        return;
      }
      if (journal is! Map<String, dynamic>) return;
      for (final entry in journal.entries) {
        final name = entry.value;
        if (!RegExp(r'^\.agp-backup-\d+$').hasMatch(entry.key) ||
            name is! String ||
            name != p.basename(name) ||
            name == '..' ||
            name.isEmpty ||
            name == '.') {
          return;
        }
        final backup = fileFor(entry.key);
        if (await _missing(backup.path)) continue;
        final parent = _directory.parent.path;
        final target = p.join(parent, name);
        if (await _missing(target)) {
          await backup.rename(target);
        } else {
          final recovered = await Directory(parent)
              .createTemp('AGP recovered ');
          await backup.rename(p.join(recovered.path, name));
        }
      }
    }
    await dispose();
  }
}

Future<bool> _missing(String path) async =>
    await FileSystemEntity.type(path, followLinks: false) ==
    FileSystemEntityType.notFound;
