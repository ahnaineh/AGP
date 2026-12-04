import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show Variable;
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart'
    show Database, OpenMode, SqlExtendedError, SqliteException, sqlite3;

import 'database.dart';

/// Failure injection boundaries; production callers normally omit this hook.
enum MediaBoundary {
  pending,
  header,
  beforeAppend,
  append,
  validated,
  sealed,
  renamed,
  ready,
  wavDeletionApproved,
}

enum RecoveryState { ready, recovered, interrupted, missing, corrupt }

/// Only interleaved signed little-endian PCM16, mono or stereo, is supported.
final class PcmFormat {
  PcmFormat({required this.sampleRate, required this.channels, int bits = 16}) {
    if (bits != 16 ||
        ![1, 2].contains(channels) ||
        sampleRate < 8000 ||
        sampleRate > 192000) {
      throw ArgumentError('Requires PCM16 LE, 1/2 channels, 8000..192000 Hz');
    }
  }
  final int sampleRate;
  final int channels;
  int get bytesPerFrame => channels * 2;
}

/// A caller-observed frame/time pair. No clock mapping is inferred.
final class TimelineAnchor {
  TimelineAnchor({
    required this.frame,
    required this.clockId,
    required this.microseconds,
  }) {
    if (frame < 0 || clockId.isEmpty) throw ArgumentError('Invalid anchor');
  }
  final int frame;
  final String clockId;
  final int microseconds;
  Map<String, Object> toJson() => {
    'frame': frame,
    'clockId': clockId,
    'microseconds': microseconds,
  };
}

/// A known discontinuity before a frame; unknown loss has a null duration.
final class MediaGap {
  MediaGap({
    required this.beforeFrame,
    required this.reason,
    this.durationMicroseconds,
  }) {
    if (beforeFrame < 0 || reason.isEmpty || (durationMicroseconds ?? 0) < 0) {
      throw ArgumentError('Invalid gap');
    }
  }
  final int beforeFrame;
  final String reason;
  final int? durationMicroseconds;
  Map<String, Object?> toJson() => {
    'beforeFrame': beforeFrame,
    'reason': reason,
    'durationMicroseconds': durationMicroseconds,
  };
}

/// Immutable metadata. Frames are epoch-local; gaps do not insert PCM samples.
final class SegmentSpec {
  SegmentSpec({
    required this.sessionId,
    required this.trackId,
    required this.epochId,
    required this.segmentId,
    required this.relativePath,
    required this.format,
    required this.startFrame,
    required this.maxFrames,
    List<TimelineAnchor> anchors = const [],
    List<MediaGap> gaps = const [],
  }) : anchors = List.unmodifiable(anchors),
       gaps = List.unmodifiable(gaps) {
    for (final id in [sessionId, trackId, epochId, segmentId]) {
      if (id.isEmpty ||
          id.length > 100 ||
          !id.codeUnits.every(_isIdCharacter)) {
        throw ArgumentError('Invalid ID');
      }
    }
    validateAssetPath(relativePath);
    if (startFrame < 0 || maxFrames < 1 || maxFrames > 16000000) {
      throw ArgumentError('Invalid frame bounds');
    }
    if (anchors.any(
          (a) => a.frame < startFrame || a.frame > startFrame + maxFrames,
        ) ||
        gaps.any(
          (g) =>
              g.beforeFrame < startFrame ||
              g.beforeFrame > startFrame + maxFrames,
        )) {
      throw ArgumentError('Timeline outside segment bounds');
    }
  }
  final String sessionId, trackId, epochId, segmentId, relativePath;
  final PcmFormat format;
  final int startFrame, maxFrames;
  final List<TimelineAnchor> anchors;
  final List<MediaGap> gaps;
  String get identity => '$sessionId/$trackId/$epochId/$segmentId';
  Map<String, Object?> toJson() => {
    'sessionId': sessionId,
    'trackId': trackId,
    'epochId': epochId,
    'segmentId': segmentId,
    'relativePath': relativePath,
    'sampleRate': format.sampleRate,
    'channels': format.channels,
    'bits': 16,
    'startFrame': startFrame,
    'maxFrames': maxFrames,
    'anchors': anchors.map((a) => a.toJson()).toList(),
    'gaps': gaps.map((g) => g.toJson()).toList(),
  };
  factory SegmentSpec.fromJson(Map<String, dynamic> j) => SegmentSpec(
    sessionId: j['sessionId'] as String,
    trackId: j['trackId'] as String,
    epochId: j['epochId'] as String,
    segmentId: j['segmentId'] as String,
    relativePath: j['relativePath'] as String,
    format: PcmFormat(
      sampleRate: j['sampleRate'] as int,
      channels: j['channels'] as int,
      bits: j['bits'] as int,
    ),
    startFrame: j['startFrame'] as int,
    maxFrames: j['maxFrames'] as int,
    anchors: (j['anchors'] as List)
        .map(
          (a) => TimelineAnchor(
            frame: a['frame'] as int,
            clockId: a['clockId'] as String,
            microseconds: a['microseconds'] as int,
          ),
        )
        .toList(),
    gaps: (j['gaps'] as List)
        .map(
          (g) => MediaGap(
            beforeFrame: g['beforeFrame'] as int,
            reason: g['reason'] as String,
            durationMicroseconds: g['durationMicroseconds'] as int?,
          ),
        )
        .toList(),
  );
}

void validateAssetPath(String path) {
  final parts = p.posix.split(path);
  if (path.contains('\\') ||
      p.posix.isAbsolute(path) ||
      p.windows.isAbsolute(path) ||
      p.posix.normalize(path) != path ||
      parts.isEmpty ||
      !parts.every(_isAssetPathComponent) ||
      p.posix.extension(path) != '.wav' ||
      path.length > 240) {
    throw ArgumentError('Expected safe relative .wav path');
  }
}

bool _isAsciiDigit(int code) => code >= 0x30 && code <= 0x39;

bool _isIdCharacter(int code) =>
    _isAsciiDigit(code) ||
    (code >= 0x41 && code <= 0x5a) ||
    (code >= 0x61 && code <= 0x7a) ||
    code == 0x5f || // _
    code == 0x2d; // -

bool _isAssetPathComponent(String value) {
  if (value.isEmpty ||
      value.length > 121 ||
      !_isIdCharacter(value.codeUnitAt(0)) ||
      value.endsWith('.') ||
      !value.codeUnits.every((code) => _isIdCharacter(code) || code == 0x2e)) {
    return false;
  }
  final dot = value.indexOf('.');
  final stem = (dot == -1 ? value : value.substring(0, dot)).toUpperCase();
  final isDevice =
      const {'CON', 'PRN', 'AUX', 'NUL'}.contains(stem) ||
      (stem.length == 4 &&
          (stem.startsWith('COM') || stem.startsWith('LPT')) &&
          _isAsciiDigit(stem.codeUnitAt(3)));
  return !isDevice;
}

final class RecoveryEntry {
  const RecoveryEntry(
    this.spec,
    this.state, {
    this.frames,
    this.sha256,
    this.detail,
  });
  final SegmentSpec spec;
  final RecoveryState state;
  final int? frames;
  final String? sha256, detail;

  bool get isPlayable =>
      state == RecoveryState.ready || state == RecoveryState.recovered;
}

/// A tracked capture epoch and the end of its validated, contiguous WAV prefix.
/// An unfinished capture has an unknown-duration gap at that boundary.
final class RecoveryTrack {
  const RecoveryTrack._(
    this.sessionId,
    this.trackId,
    this.epochId,
    this.endFrame,
    this.gap,
  );

  final String sessionId, trackId, epochId;
  final int endFrame;
  final MediaGap? gap;
}

final class MediaCatalog {
  MediaCatalog._(List<RecoveryEntry> segments, List<RecoveryTrack> tracks)
    : segments = List.unmodifiable(segments),
      tracks = List.unmodifiable(tracks);

  final List<RecoveryEntry> segments;
  final List<RecoveryTrack> tracks;
}

typedef MediaInventory = ({
  Map<String, Map<String, int>> files,
  List<RecoveryEntry> segments,
});

/// Exclusive library owner. Call methods sequentially; close before another host opens.
final class MediaLibrary {
  MediaLibrary._(this.root, this._lock, this._db, this._boundary);
  final String root;
  final RandomAccessFile _lock;
  final MediaDatabase _db;
  final void Function(MediaBoundary)? _boundary;
  static final _openRoots = <String>{};
  final _writers = <SegmentWriter>{};
  bool _busy = false, _closed = false;

  static Future<MediaLibrary> open({
    required Directory libraryRoot,
    void Function(MediaBoundary)? onBoundary,
  }) async {
    await libraryRoot.create(recursive: true);
    final root = await libraryRoot.resolveSymbolicLinks();
    if (!_openRoots.add(root)) throw StateError('Library already open');
    RandomAccessFile? lock;
    MediaDatabase? db;
    try {
      for (final name in [
        '.agp-media.lock',
        '.agp-media.sqlite',
        '.agp-media.sqlite-journal',
        '.agp-media.sqlite-wal',
        '.agp-media.sqlite-shm',
      ]) {
        final type = await FileSystemEntity.type(
          p.join(root, name),
          followLinks: false,
        );
        if (type != FileSystemEntityType.notFound &&
            type != FileSystemEntityType.file) {
          throw StateError('Unsafe catalog path');
        }
      }
      lock = await File(
        p.join(root, '.agp-media.lock'),
      ).open(mode: FileMode.append);
      await lock.lock(FileLock.exclusive);
      db = MediaDatabase(
        NativeDatabase(File(p.join(root, '.agp-media.sqlite'))),
      );
      await db.customSelect('SELECT 1 FROM assets LIMIT 1').get();
      await db.customStatement(
        'CREATE TABLE IF NOT EXISTS deleted_sessions (id TEXT PRIMARY KEY)',
      );
      await db.customStatement(
        'CREATE TABLE IF NOT EXISTS wav_deletion_intents ('
        'relative_path TEXT NOT NULL PRIMARY KEY, digest TEXT NOT NULL)',
      );
      final library = MediaLibrary._(root, lock, db, onBoundary);
      await library.recoverWavDeletions();
      return library;
    } catch (_) {
      await db?.close();
      await lock?.close();
      _openRoots.remove(root);
      rethrow;
    }
  }

  Future<T> _run<T>(Future<T> Function() action) async {
    if (_closed || _busy) {
      throw StateError('Library closed or concurrent operation');
    }
    _busy = true;
    try {
      return await action();
    } finally {
      _busy = false;
    }
  }

  Future<File> _file(String relative) => _assetFile(root, relative);

  static Future<File> _assetFile(String root, String relative) async {
    // Partial suffix is internal; validate the managed final name.
    validateAssetPath(
      relative.endsWith('.partial')
          ? relative.substring(0, relative.length - 8)
          : relative,
    );
    final parts = p.posix.split(relative);
    var current = root;
    for (var i = 0; i < parts.length; i++) {
      current = p.join(current, parts[i]);
      final type = await FileSystemEntity.type(current, followLinks: false);
      if (type == FileSystemEntityType.link ||
          (i < parts.length - 1 &&
              type != FileSystemEntityType.directory &&
              type != FileSystemEntityType.notFound)) {
        throw StateError('Unsafe asset component');
      }
    }
    return File(current);
  }

  Future<void> _requireLiveSession(String id) async {
    final deleted = await _db
        .customSelect(
          'SELECT id FROM deleted_sessions WHERE id=?',
          variables: [Variable(id)],
        )
        .getSingleOrNull();
    if (deleted != null) throw StateError('Recording was deleted');
  }

  static const _withoutPendingDeletion =
      'NOT EXISTS ('
      'SELECT 1 FROM wav_deletion_intents d WHERE d.relative_path=assets.relative_path)';

  /// Sizes and known gaps of managed recordings, without decoding the audio.
  Future<({Map<String, Map<String, int>> files, Set<String> incomplete})>
  recordingFiles() => _run(() async {
    final result = <String, Map<String, int>>{};
    final incomplete = {
      for (final row
          in await _db
              .customSelect(
                "SELECT DISTINCT session_id FROM track_runs WHERE state<>'stopped'",
              )
              .get())
        row.read<String>('session_id'),
    };
    for (final row
        in await _db
            .customSelect(
              "SELECT relative_path, state, "
              "json_extract(metadata,'\$.sessionId') AS session, "
              "coalesce(json_array_length(metadata,'\$.gaps'), 0) AS gaps FROM assets "
              'WHERE $_withoutPendingDeletion',
            )
            .get()) {
      final session = row.read<String>('session');
      final path = row.read<String>('relative_path');
      final wav = await (await _file(path)).stat();
      final partial = await (await _file('$path.partial')).stat();
      if (wav.type != FileSystemEntityType.file ||
          partial.type == FileSystemEntityType.file ||
          row.read<String>('state') == 'pending' ||
          row.read<int>('gaps') > 0) {
        incomplete.add(session);
      }
      if (wav.type == FileSystemEntityType.file) {
        (result[session] ??= {})[path] = wav.size;
      }
      if (partial.type == FileSystemEntityType.file) {
        (result[session] ??= {})['$path.partial'] = partial.size;
      }
    }
    return (files: result, incomplete: incomplete);
  });

  /// Inspect managed recordings without opening or modifying the media library.
  static Future<MediaInventory> inspectInventory(
    Directory libraryRoot, {
    String? wavId,
  }) async {
    final rows =
        await _readCatalog(libraryRoot, (db) {
          if (!_hasTable(db, 'assets')) return const <Map<String, Object?>>[];
          final conditions = [
            if (_hasTable(db, 'wav_deletion_intents')) _withoutPendingDeletion,
            if (wavId != null) 'identity=?',
          ];
          final filter = conditions.isEmpty
              ? ''
              : 'WHERE ${conditions.join(' AND ')}';
          return db.select(
            'SELECT metadata,state,frames,digest FROM assets $filter ORDER BY identity',
            [?wavId],
          ).toList();
        }) ??
        const <Map<String, Object?>>[];
    final root = libraryRoot.path;
    final files = <String, Map<String, int>>{};
    final segments = <RecoveryEntry>[];
    for (final row in rows) {
      final spec = SegmentSpec.fromJson(
        jsonDecode(row['metadata'] as String) as Map<String, dynamic>,
      );
      final path = spec.relativePath;
      segments.add(
        await _checkAsset(
          root,
          spec,
          row['state'] as String,
          row['frames'] as int?,
          row['digest'] as String?,
        ),
      );
      for (final name in [path, '$path.partial']) {
        final file = await _assetFile(root, name);
        final stat = await file.stat();
        if (stat.type == FileSystemEntityType.file) {
          (files[spec.sessionId] ??= {})[name] = stat.size;
        }
      }
    }
    return (files: files, segments: segments);
  }

  /// Checks whether replay needs a writable catalog, without modifying it.
  static Future<bool> wavDeletionsNeedRecovery(Directory libraryRoot) async {
    try {
      return await _readCatalog(
            libraryRoot,
            (db) =>
                _hasTable(db, 'wav_deletion_intents') &&
                db
                    .select('SELECT 1 FROM wav_deletion_intents LIMIT 1')
                    .isNotEmpty,
          ) ??
          false;
    } on SqliteException catch (error) {
      // A crash during row retirement can leave SQLite rollback work of its own.
      if (error.extendedResultCode ==
              SqlExtendedError.SQLITE_READONLY_ROLLBACK ||
          error.extendedResultCode ==
              SqlExtendedError.SQLITE_READONLY_RECOVERY) {
        return true;
      }
      rethrow;
    }
  }

  static bool _hasTable(Database db, String table) => db.select(
    "SELECT 1 FROM sqlite_master WHERE type='table' AND name=?",
    [table],
  ).isNotEmpty;

  static Future<T?> _readCatalog<T>(
    Directory libraryRoot,
    T Function(Database) read,
  ) async {
    final root = libraryRoot.path;
    final catalog = p.join(root, '.agp-media.sqlite');
    for (final path in [
      root,
      catalog,
      '$catalog-journal',
      '$catalog-wal',
      '$catalog-shm',
    ]) {
      if (await FileSystemEntity.type(path, followLinks: false) ==
          FileSystemEntityType.link) {
        throw StateError('Unsafe media catalog path');
      }
    }
    if (!await File(catalog).exists()) return null;
    final db = sqlite3.open(catalog, mode: OpenMode.readOnly);
    try {
      return read(db);
    } finally {
      db.close();
    }
  }

  /// Recheck the exact bytes the transcription job processed. An asset that
  /// was skipped, changed, or only partially written cannot be retired here.
  Future<bool> matchesTranscribedWav(String id, String path, String digest) =>
      _run(() => _matchesTranscribedWav(id, path, digest));

  Future<bool> _matchesTranscribedWav(
    String id,
    String path,
    String digest,
  ) async {
    final row = await _db
        .customSelect(
          "SELECT metadata,digest FROM assets WHERE relative_path=? AND state IN ('ready','sealed') "
          "AND json_extract(metadata,'\$.sessionId')=?",
          variables: [Variable(path), Variable(id)],
        )
        .getSingleOrNull();
    if (row == null || row.readNullable<String>('digest') != digest) {
      return false;
    }
    final spec = SegmentSpec.fromJson(
      jsonDecode(row.read<String>('metadata')) as Map<String, dynamic>,
    );
    try {
      if (await (await _file('$path.partial')).exists()) return false;
      return (await _inspect(await _file(path), spec)).$2 == digest;
    } on Exception {
      return false;
    }
  }

  Future<void> deleteTranscribedWav(String id, String path, String digest) =>
      _run(() async {
        if (_writers.isNotEmpty) {
          throw StateError('Stop capture before deleting audio');
        }
        final approved = await _db.transaction(() async {
          if (!await _matchesTranscribedWav(id, path, digest)) return false;
          await _db.customStatement(
            'INSERT INTO wav_deletion_intents VALUES (?, ?) '
            'ON CONFLICT(relative_path) DO UPDATE SET digest=excluded.digest',
            [path, digest],
          );
          return true;
        });
        if (!approved) return;
        _boundary?.call(MediaBoundary.wavDeletionApproved);
        await _finishWavDeletion(path, digest);
      });

  /// Finishes committed WAV deletions before the caller plans new cleanup.
  Future<void> recoverWavDeletions() => _run(() async {
    if (_writers.isNotEmpty) {
      throw StateError('Stop capture before recovering audio deletions');
    }
    final intents = await _db
        .customSelect('SELECT relative_path,digest FROM wav_deletion_intents')
        .get();
    for (final row in intents) {
      await _finishWavDeletion(
        row.read<String>('relative_path'),
        row.read<String>('digest'),
      );
    }
  });

  Future<void> _finishWavDeletion(String path, String digest) async {
    final row = await _db
        .customSelect(
          'SELECT metadata,digest FROM assets WHERE relative_path=?',
          variables: [Variable(path)],
        )
        .getSingleOrNull();
    if (row == null || row.readNullable<String>('digest') != digest) {
      await _clearWavDeletion(path);
      return;
    }
    final file = await _file(path);
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    final partial = await _file('$path.partial');
    if (await FileSystemEntity.type(partial.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      await _clearWavDeletion(path);
      return;
    }
    if (type != FileSystemEntityType.notFound) {
      final spec = SegmentSpec.fromJson(
        jsonDecode(row.read<String>('metadata')) as Map<String, dynamic>,
      );
      var matches = false;
      try {
        matches =
            type == FileSystemEntityType.file &&
            (await _inspect(file, spec)).$2 == digest;
      } on FormatException {
        // A replacement or damaged WAV has not been approved for deletion.
      }
      if (!matches) {
        await _clearWavDeletion(path);
        return;
      }
      await file.delete();
    }
    await _retireAsset(path);
  }

  Future<void> _clearWavDeletion(String path) => _db.customStatement(
    'DELETE FROM wav_deletion_intents WHERE relative_path=?',
    [path],
  );

  Future<void> _retireAsset(String path) => _db.transaction(() async {
    await _db.customStatement('DELETE FROM assets WHERE relative_path=?', [
      path,
    ]);
    await _clearWavDeletion(path);
  });

  /// Retire the recording before unlinking its managed WAV and partial files.
  /// Catalog rows remain until their files are gone so restart can retry.
  /// A separately organized meeting may still use specific recording assets.
  Future<void> deleteSession(
    String id, {
    Set<String> keepAssets = const {},
    bool keepEntireSession = false,
  }) => _run(() async {
    if (_writers.isNotEmpty) {
      throw StateError('Stop capture before deleting audio');
    }
    await _db.customStatement(
      'INSERT OR IGNORE INTO deleted_sessions VALUES (?)',
      [id],
    );
    if (keepEntireSession) return;
    final assets = await _db
        .customSelect(
          "SELECT identity, relative_path FROM assets WHERE json_extract(metadata,'\$.sessionId')=?",
          variables: [Variable(id)],
        )
        .get();
    for (final asset in assets) {
      final identity = asset.read<String>('identity');
      if (keepAssets.contains(identity)) continue;
      final path = asset.read<String>('relative_path');
      for (final name in [path, '$path.partial']) {
        final file = await _file(name);
        if (await file.exists()) await file.delete();
      }
      await _retireAsset(path);
    }
    if (keepAssets.isEmpty) {
      await _db.customStatement('DELETE FROM track_runs WHERE session_id=?', [
        id,
      ]);
    }
  });

  Future<SegmentWriter> begin(SegmentSpec spec) => _run(() async {
    await _requireLiveSession(spec.sessionId);
    final finalFile = await _file(spec.relativePath);
    final partial = await _file('${spec.relativePath}.partial');
    if (await finalFile.exists() || await partial.exists()) {
      throw StateError('Asset exists');
    }
    // Unique identity/path reservation precedes every filesystem write.
    await _db.customStatement(
      'INSERT INTO assets VALUES (?, ?, ?, ?, NULL, NULL)',
      [spec.identity, spec.relativePath, jsonEncode(spec.toJson()), 'pending'],
    );
    _boundary?.call(MediaBoundary.pending);
    await partial.parent.create(recursive: true);
    final handle = await partial.open(mode: FileMode.write);
    final writer = SegmentWriter._(this, spec, handle);
    _writers.add(writer);
    try {
      await handle.writeFrom(pcmWavHeader(spec.format, 0));
      _boundary?.call(MediaBoundary.header);
      return writer;
    } catch (_) {
      await writer._abort();
      rethrow;
    }
  });

  /// Reserve an epoch before capture writes its first segment. An unclosed
  /// reservation survives process death, including between segment writers.
  Future<void> beginTrack(SegmentSpec initial) => _run(() async {
    await _requireLiveSession(initial.sessionId);
    await _db.customStatement(
      "INSERT INTO track_runs VALUES (?, ?, ?, ?, 'recording', NULL)",
      [initial.sessionId, initial.trackId, initial.epochId, initial.startFrame],
    );
  });

  /// Close a reserved epoch after all its segment operations have settled.
  Future<void> endTrack(SegmentSpec initial, {String? interruption}) =>
      _run(() async {
        if (interruption != null && interruption.isEmpty) {
          throw ArgumentError('Interruption reason is empty');
        }
        await _db.customStatement(
          "UPDATE track_runs SET state = ?, reason = ? "
          "WHERE session_id = ? AND track_id = ? AND epoch_id = ? "
          "AND state = 'recording'",
          [
            interruption == null ? 'stopped' : 'interrupted',
            interruption,
            initial.sessionId,
            initial.trackId,
            initial.epochId,
          ],
        );
      });

  /// Revalidates every ready file and promotes only sealed, renamed files.
  /// Never renames or promotes a partial. Approved deletions are omitted.
  Future<List<RecoveryEntry>> reconcile() async =>
      (await reconcileCatalog()).segments;

  /// Read only one session's retained metadata. This does not hash or repair
  /// audio, and it can run while capture writers are open.
  Future<List<RecoveryEntry>> savedSegments(String sessionId) async {
    final rows = await _db
        .customSelect(
          "SELECT metadata, frames, digest FROM assets "
          "WHERE identity >= ? AND identity < ? AND state IN ('sealed', 'ready') "
          "AND frames > 0 ORDER BY identity",
          variables: [Variable('$sessionId/'), Variable('${sessionId}0')],
        )
        .get();
    final entries = <RecoveryEntry>[];
    for (final row in rows) {
      final spec = SegmentSpec.fromJson(
        jsonDecode(row.read<String>('metadata')) as Map<String, dynamic>,
      );
      if (spec.sessionId != sessionId) continue;
      try {
        if (await (await _file(spec.relativePath)).exists()) {
          entries.add(
            RecoveryEntry(
              spec,
              RecoveryState.ready,
              frames: row.read<int>('frames'),
              sha256: row.read<String>('digest'),
            ),
          );
        }
      } on StateError {
        // A missing or displaced managed file cannot be offered for export.
      }
    }
    return entries;
  }

  Future<MediaCatalog> reconcileCatalog() => _run(() async {
    if (_writers.isNotEmpty) {
      throw StateError('Close writers before reconciliation');
    }
    final result = <RecoveryEntry>[];
    for (final row
        in await _db
            .customSelect(
              'SELECT * FROM assets WHERE $_withoutPendingDeletion ORDER BY identity',
            )
            .get()) {
      final spec = SegmentSpec.fromJson(
        jsonDecode(row.read<String>('metadata')) as Map<String, dynamic>,
      );
      final entry = await _checkAsset(
        root,
        spec,
        row.read<String>('state'),
        row.readNullable<int>('frames'),
        row.readNullable<String>('digest'),
      );
      if (entry.state == RecoveryState.recovered) {
        await _db.customStatement(
          "UPDATE assets SET state = 'ready' WHERE identity = ?",
          [spec.identity],
        );
      }
      result.add(entry);
    }
    final byTrack = <(String, String, String), List<RecoveryEntry>>{};
    for (final entry in result) {
      final spec = entry.spec;
      (byTrack[(spec.sessionId, spec.trackId, spec.epochId)] ??= []).add(entry);
    }
    final tracks = <RecoveryTrack>[];
    for (final row in await _db.select(_db.trackRuns).get()) {
      final entries = byTrack[(row.sessionId, row.trackId, row.epochId)] ?? [];
      entries.sort((a, b) => a.spec.startFrame.compareTo(b.spec.startFrame));
      var nextFrame = row.startFrame;
      var unavailable = false;
      for (final entry in entries) {
        if (!entry.isPlayable || entry.spec.startFrame != nextFrame) {
          unavailable = true;
          break;
        }
        nextFrame += entry.frames!;
      }
      final reason = switch (row.state) {
        'recording' => 'captureUnclosed',
        'interrupted' => row.reason!,
        _ => unavailable ? 'mediaUnavailable' : null,
      };
      tracks.add(
        RecoveryTrack._(
          row.sessionId,
          row.trackId,
          row.epochId,
          nextFrame,
          reason == null
              ? null
              : MediaGap(beforeFrame: nextFrame, reason: reason),
        ),
      );
    }
    return MediaCatalog._(result, tracks);
  });

  static Future<RecoveryEntry> _checkAsset(
    String root,
    SegmentSpec spec,
    String state,
    int? frames,
    String? digest,
  ) async {
    try {
      final file = await _assetFile(root, spec.relativePath);
      final partial = await _assetFile(root, '${spec.relativePath}.partial');
      if (!await file.exists()) {
        return RecoveryEntry(
          spec,
          await partial.exists()
              ? RecoveryState.interrupted
              : RecoveryState.missing,
        );
      }
      if (state == 'pending' || await partial.exists()) {
        throw const FormatException('Unsealed or conflicting asset');
      }
      final checked = await _inspect(file, spec);
      if (checked.$1 != frames || checked.$2 != digest) {
        throw const FormatException('Integrity mismatch');
      }
      return RecoveryEntry(
        spec,
        state == 'sealed' ? RecoveryState.recovered : RecoveryState.ready,
        frames: checked.$1,
        sha256: checked.$2,
      );
    } catch (error) {
      return RecoveryEntry(
        spec,
        RecoveryState.corrupt,
        detail: error.toString(),
      );
    }
  }

  Future<void> close() => _run(() async {
    for (final writer in _writers.toList()) {
      await writer._abort();
    }
    await _db.close();
    await _lock.close();
    _openRoots.remove(root);
    _closed = true;
  });
}

final class SegmentWriter {
  SegmentWriter._(this._library, this.spec, this._handle);
  final MediaLibrary _library;
  final SegmentSpec spec;
  final RandomAccessFile _handle;
  int _bytes = 0;
  bool _done = false;

  /// A chunk is at most 1 MiB, must contain whole interleaved frames.
  Future<void> write(Uint8List pcm) => _library._run(() async {
    if (_done) throw StateError('Writer closed');
    try {
      if (pcm.length > 1024 * 1024 ||
          pcm.length % spec.format.bytesPerFrame != 0 ||
          _bytes + pcm.length > spec.maxFrames * spec.format.bytesPerFrame) {
        throw ArgumentError('Chunk/frame bound exceeded');
      }
      _library._boundary?.call(MediaBoundary.beforeAppend);
      await _handle.writeFrom(pcm);
      _bytes += pcm.length;
      _library._boundary?.call(MediaBoundary.append);
    } catch (_) {
      await _abort();
      rethrow;
    }
  });

  Future<RecoveryEntry> finalize({
    TimelineAnchor? captureStart,
  }) => _library._run(() async {
    if (_done) throw StateError('Writer closed');
    try {
      final frames = _bytes ~/ spec.format.bytesPerFrame;
      if (frames == 0 ||
          spec.anchors.any((a) => a.frame > spec.startFrame + frames) ||
          spec.gaps.any((g) => g.beforeFrame > spec.startFrame + frames)) {
        throw StateError('Empty segment or timeline beyond written frames');
      }
      if (captureStart != null && captureStart.frame != spec.startFrame) {
        throw ArgumentError.value(captureStart.frame, 'captureStart.frame');
      }
      final retained = captureStart == null
          ? spec
          : SegmentSpec(
              sessionId: spec.sessionId,
              trackId: spec.trackId,
              epochId: spec.epochId,
              segmentId: spec.segmentId,
              relativePath: spec.relativePath,
              format: spec.format,
              startFrame: spec.startFrame,
              maxFrames: spec.maxFrames,
              anchors: [...spec.anchors, captureStart],
              gaps: spec.gaps,
            );
      await _handle.setPosition(0);
      await _handle.writeFrom(pcmWavHeader(spec.format, _bytes));
      await _handle.flush();
      await _abort(); // close before validation and rename (also on Windows)
      final partial = await _library._file('${spec.relativePath}.partial');
      final checked = await _inspect(partial, spec);
      _library._boundary?.call(MediaBoundary.validated);
      await _library._db.customStatement(
        "UPDATE assets SET state = 'sealed', frames = ?, digest = ?, metadata = ? WHERE identity = ?",
        [checked.$1, checked.$2, jsonEncode(retained.toJson()), spec.identity],
      );
      _library._boundary?.call(MediaBoundary.sealed);
      final destination = await _library._file(spec.relativePath);
      if (await destination.exists()) {
        throw StateError('Destination already exists');
      }
      await partial.rename(destination.path);
      _library._boundary?.call(MediaBoundary.renamed);
      await _library._db.customStatement(
        "UPDATE assets SET state = 'ready' WHERE identity = ?",
        [spec.identity],
      );
      _library._boundary?.call(MediaBoundary.ready);
      return RecoveryEntry(
        retained,
        RecoveryState.ready,
        frames: checked.$1,
        sha256: checked.$2,
      );
    } catch (_) {
      await _abort();
      rethrow;
    }
  });

  Future<void> abandon() => _library._run(_abort);
  Future<void> _abort() async {
    if (!_done) {
      _done = true;
      _library._writers.remove(this);
      await _handle.close();
    }
  }
}

/// Builds a canonical PCM16 WAV header for the declared payload size in bytes.
Uint8List pcmWavHeader(PcmFormat format, int bytes) {
  final b = ByteData(44);
  void tag(int at, String value) {
    b.buffer.asUint8List().setRange(at, at + 4, ascii.encode(value));
  }

  tag(0, 'RIFF');
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  tag(36, 'data');
  b.setUint32(4, bytes + 36, Endian.little);
  b.setUint32(16, 16, Endian.little);
  b.setUint16(20, 1, Endian.little);
  b.setUint16(22, format.channels, Endian.little);
  b.setUint32(24, format.sampleRate, Endian.little);
  b.setUint32(28, format.sampleRate * format.bytesPerFrame, Endian.little);
  b.setUint16(32, format.bytesPerFrame, Endian.little);
  b.setUint16(34, 16, Endian.little);
  b.setUint32(40, bytes, Endian.little);
  return b.buffer.asUint8List();
}

Future<(int, String)> _inspect(File file, SegmentSpec spec) async {
  final length = await file.length();
  final bytes = length - 44;
  if (bytes <= 0 ||
      bytes > spec.maxFrames * spec.format.bytesPerFrame ||
      bytes % spec.format.bytesPerFrame != 0) {
    throw const FormatException('Invalid WAV frame length');
  }
  final handle = await file.open();
  try {
    final header = await handle.read(44);
    final expected = pcmWavHeader(spec.format, bytes);
    if (header.length != 44 ||
        !List.generate(44, (i) => header[i] == expected[i]).every((v) => v)) {
      throw const FormatException('Invalid canonical PCM WAV header');
    }
  } finally {
    await handle.close();
  }
  final digest = await sha256.bind(file.openRead()).first;
  return (bytes ~/ spec.format.bytesPerFrame, digest.toString());
}
