import 'dart:developer' as developer;
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

enum SpeechScratchKind { local, batch, dictation }

const speechScratchFolder = 'speech-scratch';
const _marker = '.agp-speech-run';
final _runId = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
);
// Dart uses mkdtemp on Linux and an unpadded uint32 in hex (or a UUID
// fallback) on Windows. Workspaces can move between platforms.
final _legacyId = RegExp(
  r'^(local-speech|speech-batch)-(?:[A-Za-z0-9]{6}|[0-9a-f]{1,8}|'
  r'[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})$',
);
final _active = <String>{};

String _normalized(String path) {
  final normalized = p.normalize(path);
  return Platform.isWindows ? normalized.toLowerCase() : normalized;
}

String _pathKey(String path) => _normalized(p.absolute(path));
String _name(String path) => p.basename(_normalized(path));

bool protectedSpeechPath(String path) {
  final name = _name(path);
  return name == speechScratchFolder ||
      name.toLowerCase() == 'local-speech-models' ||
      _legacyId.hasMatch(name);
}

Future<Directory> createSpeechScratch(
  Directory workspace,
  SpeechScratchKind kind,
) async {
  final root = Directory(p.join(workspace.path, speechScratchFolder));
  if (await _type(root.path) == FileSystemEntityType.link) {
    throw StateError('The speech scratch folder is a symbolic link.');
  }
  await root.create();
  final random = Random.secure();
  final bytes = List.generate(16, (_) => random.nextInt(256));
  bytes[6] = 0x40 | (bytes[6] & 0x0f);
  bytes[8] = 0x80 | (bytes[8] & 0x3f);
  final hex = bytes
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
  final name = [
    hex.substring(0, 8),
    hex.substring(8, 12),
    hex.substring(12, 16),
    hex.substring(16, 20),
    hex.substring(20),
  ].join('-');
  final dir = Directory(p.join(root.path, name));
  final key = _pathKey(dir.path);
  _active.add(key);
  try {
    await dir.create();
    await _ensureMarker(File(p.join(dir.path, _marker)), kind);
    return dir;
  } catch (_) {
    _active.remove(key);
    rethrow;
  }
}

Future<void> releaseSpeechScratch(Directory dir, SpeechScratchKind kind) async {
  try {
    await deleteSpeechScratch(dir.path, kind, retryNextStart: true);
  } finally {
    _active.remove(_pathKey(dir.path));
  }
}

Future<void> _ensureMarker(File marker, SpeechScratchKind kind) async {
  if (await _type(marker.path) != FileSystemEntityType.notFound) return;
  await marker.create(exclusive: true);
  await marker.writeAsString(kind.name);
}

Future<SpeechScratchKind?> _markerKind(File marker) async {
  if (await _type(marker.path) != FileSystemEntityType.file ||
      await marker.length() > 16) {
    return null;
  }
  final kind = await marker.readAsString();
  return SpeechScratchKind.values
      .where((value) => value.name == kind)
      .firstOrNull;
}

Future<void> deleteSpeechScratch(
  String path,
  SpeechScratchKind kind, {
  bool retryNextStart = false,
}) async {
  final dir = Directory(path);
  final marker = File(p.join(path, _marker));
  for (var attempt = 0; ; attempt++) {
    try {
      if (await _type(path) != FileSystemEntityType.directory) return;
      // Record ownership before deleting any contents, including legacy runs.
      await _ensureMarker(marker, kind);
      final entries = await dir.list(followLinks: false).toList();
      // Finish enumeration before deleting so its Windows handle has closed.
      for (final entry in entries) {
        if (_name(entry.path) != _marker) {
          await entry.delete(recursive: entry is Directory);
        }
      }
      if (await _type(marker.path) == FileSystemEntityType.file) {
        await marker.delete();
      }
      try {
        await dir.delete();
      } on FileSystemException {
        if (await _type(path) == FileSystemEntityType.directory) {
          await _ensureMarker(marker, kind);
        }
        rethrow;
      }
      return;
    } on FileSystemException catch (error, stack) {
      final code = error.osError?.errorCode;
      // Windows can report access denied when a directory handle is open.
      if (Platform.isWindows &&
          attempt < 3 &&
          const {5, 32, 33}.contains(code)) {
        await Future<void>.delayed(Duration(milliseconds: 50 * (attempt + 1)));
        continue;
      }
      _logDeferred(error, stack);
      if (!retryNextStart) rethrow;
      return;
    }
  }
}

void _logDeferred(FileSystemException error, StackTrace stack) {
  developer.log(
    'Speech scratch cleanup did not finish. Duo will retry at startup.',
    name: 'agp.speech',
    error: error,
    stackTrace: stack,
  );
}

Future<Map<String, SpeechScratchKind>> orphanedSpeechScratch(
  Directory workspace, {
  bool retryUnreadableNextStart = false,
}) async {
  final result = <String, SpeechScratchKind>{};
  Future<void> inspect(Future<void> Function() read) async {
    try {
      await read();
    } on FileSystemException catch (error, stack) {
      if (!retryUnreadableNextStart) rethrow;
      _logDeferred(error, stack);
    }
  }

  final root = Directory(p.join(workspace.path, speechScratchFolder));
  if (await _type(root.path) == FileSystemEntityType.directory) {
    await for (final dir in root.list(followLinks: false)) {
      if (dir is! Directory ||
          !_runId.hasMatch(_name(dir.path)) ||
          _active.contains(_pathKey(dir.path))) {
        continue;
      }
      await inspect(() async {
        if (await _markerKind(File(p.join(dir.path, _marker)))
            case final kind?) {
          result[dir.path] = kind;
        }
      });
    }
  }
  await for (final dir in workspace.list(followLinks: false)) {
    if (dir is! Directory) continue;
    final match = _legacyId.firstMatch(_name(dir.path));
    if (match == null) continue;
    final kind = match[1] == 'local-speech'
        ? SpeechScratchKind.local
        : SpeechScratchKind.batch;
    final known = kind == SpeechScratchKind.local
        ? const {'words.json', 'words.json.partial', 'transcribe_local.py'}
        : const {'track.wav', 'track.wav.partial'};
    await inspect(() async {
      final contents = await dir.list(followLinks: false).toList();
      if (contents.isEmpty) return;
      for (final entry in contents) {
        if (entry is! File) return;
        final name = _name(entry.path);
        if (known.contains(name)) continue;
        if (name != _marker || await _markerKind(entry) != kind) return;
      }
      result[dir.path] = kind;
    });
  }
  return result;
}

Future<FileSystemEntityType> _type(String path) =>
    FileSystemEntity.type(path, followLinks: false);
