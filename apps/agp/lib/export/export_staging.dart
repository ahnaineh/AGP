import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

const _registryName = 'export-staging';
const _ownerName = '.agp-export-owner';
final _uuidPattern = RegExp(r'^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$');
final _random = Random.secure();
Directory? _registry;

Future<void> initializeExportCleanup(Directory workspace) async {
  _registry = await Directory(p.join(workspace.path, _registryName)).create();
  await sweepExportStaging(workspace);
}

Future<void> sweepExportStaging(Directory workspace) async {
  final registry = Directory(p.join(workspace.path, _registryName));
  if (!await registry.exists()) return;
  await for (final file in registry.list(followLinks: false)) {
    if (file is! File || p.extension(file.path) != '.json') continue;
    final id = p.basenameWithoutExtension(file.path);
    if (!_uuidPattern.hasMatch(id)) continue;
    try {
      final Object? entry = jsonDecode(utf8.decode(await file.readAsBytes()));
      if (entry
          case {
            'id': final String recordedId,
            'path': final String path,
            'multipart': final bool multipart,
          }
          when recordedId == id && p.isAbsolute(path)) {
        final stage = ExportStaging._(Directory(path), file, id, multipart);
        if (entry['working'] == stage._working.path) await stage.dispose();
      }
    } on FormatException {
      // Entry files are independent. A corrupt entry has no cleanup authority.
    } on FileSystemException {
      // Retry an inaccessible export at the next startup.
    }
  }
}

final class ExportStaging {
  ExportStaging._(this._root, this._record, this._id, this._multipart);

  static Future<ExportStaging> create(
    String folder, {
    String? multipartStem,
  }) async {
    final registry =
        _registry ?? (throw StateError('Export staging is unavailable.'));
    final multipart = multipartStem != null;
    for (var attempt = 1; ; attempt++) {
      final id = _uuid();
      final name = multipart
          ? '$multipartStem – audio parts${attempt == 1 ? '' : ' ($attempt)'}'
          : '.agp-export-$id';
      final root = Directory(p.absolute(p.join(folder, name)));
      final record = File(p.join(registry.path, '$id.json'));
      final pending = File(p.join(registry.path, '$id.tmp'));
      final stage = ExportStaging._(root, record, id, multipart);
      try {
        await pending.writeAsString(
          jsonEncode({
            'id': id,
            'path': root.path,
            'working': stage._working.path,
            'multipart': multipart,
          }),
          flush: true,
        );
        await pending.rename(record.path);
      } finally {
        if (await pending.exists()) await pending.delete();
      }

      if (!_createDirectoryExclusively(root.path)) {
        await record.delete();
        if (await FileSystemEntity.type(root.path, followLinks: false) ==
            FileSystemEntityType.notFound) {
          throw FileSystemException(
            'Could not create export directory',
            root.path,
          );
        }
        continue;
      }
      try {
        await stage._owner.writeAsString(id, flush: true);
        if (multipart) await stage._working.create();
        return stage;
      } catch (_) {
        // This invocation created the directory exclusively.
        await root.delete(recursive: true);
        await record.delete();
        rethrow;
      }
    }
  }

  final Directory _root;
  final File _record;
  final String _id;
  final bool _multipart;
  File get _owner => File(p.join(_root.path, _ownerName));
  Directory get _working =>
      _multipart ? Directory(p.join(_root.path, '.staging-$_id')) : _root;
  Directory get parts => Directory(p.join(_root.path, 'parts'));

  File fileFor(String target) =>
      File(p.join(_working.path, p.basename(target)));

  Future<void> publishFile(String target) async =>
      fileFor(target).rename(target);

  Future<void> publishParts() async {
    // The parent belongs to this export. Publishing the directory exposes all
    // completed parts at once.
    await _working.rename(parts.path);
  }

  Future<void> dispose() async {
    if (await FileSystemEntity.type(_root.path, followLinks: false) ==
            FileSystemEntityType.directory &&
        await FileSystemEntity.type(_owner.path, followLinks: false) ==
            FileSystemEntityType.file &&
        await _owner.readAsString() == _id) {
      if (_multipart && await parts.exists()) {
        // A crash after publish may leave the entry behind. Keep the export.
        await _owner.delete();
      } else {
        await _root.delete(recursive: true);
      }
    }
    await _record.delete();
  }
}

String _uuid() {
  final bytes = List.generate(16, (_) => _random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

// Directory.create succeeds for existing directories, so use the native
// exclusive operations to claim a name without touching an existing folder.
bool _createDirectoryExclusively(String path) {
  if (Platform.isWindows) {
    final nativePath = switch (p.windows.normalize(path)) {
      final value when value.startsWith(r'\\?\') => value,
      final value when value.startsWith(r'\\') =>
        r'\\?\UNC\' + value.substring(2),
      final value => r'\\?\' + value,
    };
    final name = nativePath.toNativeUtf16();
    try {
      return _createDirectoryW(name, nullptr) != 0;
    } finally {
      malloc.free(name);
    }
  }
  final name = path.toNativeUtf8();
  try {
    return _mkdir(name, 0x1c0) == 0; // 0700
  } finally {
    malloc.free(name);
  }
}

final _createDirectoryW = DynamicLibrary.open('kernel32.dll')
    .lookupFunction<
      Int32 Function(Pointer<Utf16>, Pointer<Void>),
      int Function(Pointer<Utf16>, Pointer<Void>)
    >('CreateDirectoryW');
final _mkdir = DynamicLibrary.process()
    .lookupFunction<
      Int32 Function(Pointer<Utf8>, Uint32),
      int Function(Pointer<Utf8>, int)
    >('mkdir');
