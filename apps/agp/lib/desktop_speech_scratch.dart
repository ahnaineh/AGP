import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

enum SpeechScratchKind { local, batch }

const speechScratchFolder = 'speech-scratch';
const _marker = '.agp-speech-run';
final _runId = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
);
final _legacyId = RegExp(r'^(local-speech|speech-batch)-[A-Za-z0-9]{6}$');
final _active = <String>{};

bool protectedSpeechPath(String name) =>
    name == speechScratchFolder ||
    name == 'local-speech-models' ||
    _legacyId.hasMatch(name);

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
  _active.add(dir.path);
  try {
    await dir.create();
    final marker = File(p.join(dir.path, _marker));
    await marker.create(exclusive: true);
    await marker.writeAsString(kind.name);
    return dir;
  } catch (_) {
    _active.remove(dir.path);
    rethrow;
  }
}

Future<void> releaseSpeechScratch(Directory dir) async {
  try {
    await dir.delete(recursive: true);
  } finally {
    _active.remove(dir.path);
  }
}

Future<Map<String, SpeechScratchKind>> orphanedSpeechScratch(
  Directory workspace,
) async {
  final result = <String, SpeechScratchKind>{};
  final root = Directory(p.join(workspace.path, speechScratchFolder));
  if (await _type(root.path) == FileSystemEntityType.directory) {
    await for (final dir in root.list(followLinks: false)) {
      if (dir is! Directory ||
          !_runId.hasMatch(p.basename(dir.path)) ||
          _active.contains(dir.path)) {
        continue;
      }
      final marker = File(p.join(dir.path, _marker));
      if (await _type(marker.path) != FileSystemEntityType.file ||
          await marker.length() > 16) {
        continue;
      }
      final kind = await marker.readAsString();
      for (final value in SpeechScratchKind.values) {
        if (value.name == kind) result[dir.path] = value;
      }
    }
  }
  await for (final dir in workspace.list(followLinks: false)) {
    if (dir is! Directory) continue;
    final match = _legacyId.firstMatch(p.basename(dir.path));
    if (match == null) continue;
    final kind = match[1] == 'local-speech'
        ? SpeechScratchKind.local
        : SpeechScratchKind.batch;
    final contents = await dir.list(followLinks: false).toList();
    final known = kind == SpeechScratchKind.local
        ? const {'words.json', 'words.json.partial', 'transcribe_local.py'}
        : const {'track.wav', 'track.wav.partial'};
    if (contents.isNotEmpty &&
        contents.every(
          (entry) => entry is File && known.contains(p.basename(entry.path)),
        )) {
      result[dir.path] = kind;
    }
  }
  return result;
}

Future<FileSystemEntityType> _type(String path) =>
    FileSystemEntity.type(path, followLinks: false);
