import 'dart:convert';
import 'dart:io';

import 'package:agp_memory/agp_memory.dart';
import 'package:path/path.dart' as p;

import 'desktop_heads_up.dart';
import 'desktop_notes.dart';
import 'desktop_provider_profiles.dart';

enum DataReset {
  audio,
  meetings,
  chat,
  assistant,
  integrations,
  settings,
  everything;

  bool get clearsProviderKeys => this == settings || this == everything;
}

enum StorageCategory { recordings, meetings, chat, notes, models, other }

typedef WorkspaceStorage = ({
  Map<StorageCategory, int> bytes,
  Map<DataReset, ResetUsage> reset,
  ({int count, int bytes}) recordings,
});

typedef DataUsage = ({int files, int bytes});
typedef ResetUsage = ({DataUsage affected, DataUsage removed, DataUsage audio});
typedef _DiskEntry = ({String path, int bytes});

/// Pending work lives outside the reset's deletion targets. Recovery runs
/// under the desktop lock, before any app-owned database or settings is opened.
final class DesktopDataReset {
  DesktopDataReset(this.workspace);
  final Directory workspace;

  static const _markerName = '.pending-data-reset';
  File get _marker => File(p.join(workspace.path, _markerName));

  Future<void> stage(DataReset action) async {
    if (await _marker.exists()) throw StateError('A reset is already pending.');
    await writeDataFile(_marker, action.name);
  }

  Future<void> recover(
    ProviderKeyring keyring, {
    void Function(String boundary)? afterStep,
  }) async {
    if (!await _marker.exists()) return;
    final action = DataReset.values.byName(await _marker.readAsString());

    if (action.clearsProviderKeys) {
      final profiles = ProviderProfiles(workspace, keyring);
      await profiles.load();
      if (profiles.loadError != null) {
        throw StateError('The provider key inventory could not be read.');
      }
      for (final profile in profiles.profiles) {
        await profiles.delete(profile.id);
      }
      await profiles.cleanUp();
      afterStep?.call('provider keys');
    }

    if (action == DataReset.meetings) {
      await _retireArchive();
      afterStep?.call('archive');
    }

    if (action == DataReset.assistant) {
      final notes = DesktopNotes.open(workspace);
      try {
        notes.clearAssistantNotes();
      } finally {
        notes.close();
      }
      afterStep?.call('assistant notes');
    }

    if (action == DataReset.settings) {
      final headsUp = DesktopHeadsUp(workspace, connection: () => null);
      try {
        headsUp.resetSettings();
      } finally {
        headsUp.dispose();
      }
      afterStep?.call('Heads Up settings');
    }

    await for (final entity in workspace.list(followLinks: false)) {
      if (!_removes(action, p.basename(entity.path))) continue;
      await entity.delete(recursive: true);
      afterStep?.call(p.basename(entity.path));
    }
    await _marker.delete();
  }

  Future<void> _retireArchive() async {
    final archive = MemoryStore.open(
      File(p.join(workspace.path, 'memory.sqlite')),
    );
    final notes = DesktopNotes.open(workspace);
    final headsUp = DesktopHeadsUp(workspace, connection: () => null);
    try {
      // Deletion changes the live list. Repeatedly take its first page.
      while (true) {
        final page = await archive.listMeetings();
        if (page.isEmpty) break;
        for (final meeting in page) {
          await archive.deleteMeeting(meeting.id, keepAudio: true);
        }
      }
      for (final id in {...notes.meetingIds, ...headsUp.meetings}) {
        await archive.deleteMeeting(id, keepAudio: true);
      }
      await archive.deleteUnassignedTranscripts();
    } finally {
      headsUp.dispose();
      notes.close();
      await archive.close();
    }
    // Desktop open replays the tombstones into notes, Heads Up and chat.
  }

  Future<Map<DataReset, ResetUsage>> usage() async => (await storage()).reset;

  Future<WorkspaceStorage> storage() async {
    final entries = <_DiskEntry>[];
    await for (final entity in workspace.list(
      recursive: true,
      followLinks: false,
    )) {
      if (entity is! File) continue;
      final relative = p.relative(entity.path, from: workspace.path);
      final stat = await entity.stat();
      if (stat.type == FileSystemEntityType.file) {
        entries.add((path: relative, bytes: stat.size));
      }
    }
    final bytes = {for (final category in StorageCategory.values) category: 0};
    final recordingIds = <String>{};
    var recordingBytes = 0;
    for (final entry in entries) {
      final parts = p.split(entry.path);
      final root = parts.first;
      if (!_removes(DataReset.everything, root)) continue;
      final category = _category(root);
      bytes.update(category, (value) => value + entry.bytes);
      if (root == 'media' &&
          parts.length > 1 &&
          (entry.path.endsWith('.wav') ||
              entry.path.endsWith('.wav.partial'))) {
        recordingIds.add(parts[1].replaceFirst(RegExp(r'\.partial$'), ''));
        recordingBytes += entry.bytes;
      }
    }
    return (
      bytes: bytes,
      reset: {
        for (final action in DataReset.values)
          action: _usageFor(action, entries),
      },
      recordings: (count: recordingIds.length, bytes: recordingBytes),
    );
  }

  static StorageCategory _category(String root) {
    if (_removes(DataReset.audio, root)) return StorageCategory.recordings;
    if (_removes(DataReset.chat, root)) return StorageCategory.chat;
    if (_removes(DataReset.assistant, root) ||
        _db(root, 'meeting-notes.sqlite')) {
      return StorageCategory.notes;
    }
    if (_removes(DataReset.meetings, root) ||
        _db(root, 'memory.sqlite') ||
        _db(root, 'heads-up-v1.sqlite')) {
      return StorageCategory.meetings;
    }
    if (root == 'embedding-models') return StorageCategory.models;
    return StorageCategory.other;
  }

  static ResetUsage _usageFor(DataReset action, List<_DiskEntry> entries) {
    var files = 0;
    var bytes = 0;
    var removedFiles = 0;
    var removedBytes = 0;
    var audioFiles = 0;
    var audioBytes = 0;
    for (final entry in entries) {
      final root = p.split(entry.path).first;
      final removed = _removes(action, root);
      if (removed) {
        removedFiles++;
        removedBytes += entry.bytes;
        if (_removes(DataReset.audio, root) &&
            (entry.path.endsWith('.wav') ||
                entry.path.endsWith('.wav.partial'))) {
          audioFiles++;
          audioBytes += entry.bytes;
        }
      }
      if (removed ||
          (action == DataReset.meetings &&
              (_db(root, 'memory.sqlite') ||
                  _db(root, 'meeting-notes.sqlite') ||
                  _db(root, 'heads-up-v1.sqlite'))) ||
          (action == DataReset.assistant &&
              _db(root, 'meeting-notes.sqlite')) ||
          (action == DataReset.settings && _db(root, 'heads-up-v1.sqlite'))) {
        files++;
        bytes += entry.bytes;
      }
    }
    return (
      affected: (files: files, bytes: bytes),
      removed: (files: removedFiles, bytes: removedBytes),
      audio: (files: audioFiles, bytes: audioBytes),
    );
  }

  static bool _db(String name, String base) =>
      name == base ||
      name == '$base-wal' ||
      name == '$base-shm' ||
      name == '$base-journal';

  static bool _removes(DataReset action, String name) => switch (action) {
    DataReset.audio => name == 'media' || name.startsWith('speech-batch-'),
    DataReset.meetings =>
      _db(name, 'meeting-records-v1.sqlite') ||
          name.startsWith('synthesis-') && name.endsWith('.jsonl') ||
          name == 'heads-up-requests' ||
          name.startsWith('note-suggestion-') && name.endsWith('.jsonl'),
    DataReset.chat =>
      _db(name, 'chat.sqlite') ||
          (name.startsWith('request-') || name.startsWith('compaction-')) &&
              name.endsWith('.jsonl'),
    DataReset.assistant =>
      _db(name, 'personal-memory.sqlite') ||
          name.startsWith('note-suggestion-') && name.endsWith('.jsonl'),
    DataReset.integrations => _db(name, 'integrations-v1.sqlite3'),
    DataReset.settings =>
      const {
            'ui-preferences.json',
            'background-synthesis.json',
            'provider-profiles-v1.json',
            'transcription-profiles-v1.json',
            'embeddings.json',
            'retention.json',
            'capture-routes-v1.json',
            'capture-preferences',
          }.any((file) => name == file || name == '$file.tmp') ||
          name.startsWith('catalog-') ||
          name.startsWith('.capture-'),
    DataReset.everything => name != 'desktop.lock' && name != _markerName,
  };
}

/// Publish a complete journal or policy even if the process stops mid-write.
Future<void> writeDataFile(File file, String content) async {
  final temporary = File('${file.path}.tmp');
  await temporary.writeAsBytes(utf8.encode(content), flush: true);
  await temporary.rename(file.path);
}
