import 'dart:convert';
import 'dart:io';

import 'package:agp_memory/agp_memory.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' show OpenMode, sqlite3;

import 'desktop_agent_actions.dart';
import 'desktop_summary_templates.dart';
import 'desktop_heads_up.dart';
import 'desktop_mcp.dart';
import 'desktop_mcp_server.dart';
import 'integrations/journal.dart';
import 'desktop_notes.dart';
import 'desktop_provider_profiles.dart';
import 'desktop_retention_clock.dart';
import 'desktop_saved_recordings.dart'
    show captureStartedAt, recordingIdForMeeting;
import 'desktop_speech_scratch.dart';
import 'desktop_transcription_vocabulary.dart' show TranscriptionVocabulary;
import 'desktop_web_search.dart';
import 'workspace_store_paths.dart';

export 'workspace_store_paths.dart' show UnsafeWorkspacePath;

enum DataReset {
  audio,
  meetings,
  chat,
  assistant,
  integrations,
  settings,
  everything;

  bool get clearsProviderKeys => this == settings || this == everything;
  bool get clearsIntegrationTokens =>
      this == integrations || this == everything;
}

/// Remembered consents, by the reset category that covers them.
const _personalMemoryConsent = 'personal-memory-sharing.json';
const _settingsConsents = {
  _personalMemoryConsent,
  'note-suggestions-consent.json',
  'transcription-dispatch-v1.json',
};

enum StorageCategory { recordings, meetings, chat, notes, models, other }

typedef WorkspaceStorage = ({
  Map<StorageCategory, int> bytes,
  Map<DataReset, ResetUsage> reset,
  Map<DataReset, UnsafeWorkspacePath> blocked,
  ({int count, int bytes}) recordings,
});

typedef DataUsage = ({int files, int bytes});
typedef ResetUsage = ({DataUsage affected, DataUsage removed, DataUsage audio});
typedef _DiskEntry = ({String path, int bytes});

final class PendingErase implements Exception {
  const PendingErase();
  static const message =
      "Erase didn't finish. Unlock your keyring, then retry.";
}

typedef _ResetPlan = ({
  List<String> paths,
  Map<String, SpeechScratchKind> speechScratch,
  Set<String> credentials,
  Set<String> integrationCredentials,
  Set<String> deferredRecordings,
});

Future<FileSystemEntityType> _lstat(String path) =>
    FileSystemEntity.type(path, followLinks: false);

Future<void> _unlinkTree(String path) async {
  switch (await _lstat(path)) {
    case FileSystemEntityType.link:
      await Link(path).delete();
    case FileSystemEntityType.directory:
      await for (final child in Directory(path).list(followLinks: false)) {
        await _unlinkTree(child.path);
      }
      await Directory(path).delete();
    case FileSystemEntityType.file:
    case FileSystemEntityType.pipe:
    case FileSystemEntityType.unixDomainSock:
      await File(path).delete();
    case FileSystemEntityType.notFound:
      break;
  }
}

/// Pending work lives outside the reset's deletion targets. Recovery runs
/// under the desktop lock, before any app-owned database or settings is opened.
final class DesktopDataReset {
  DesktopDataReset(this.workspace);
  final Directory workspace;

  static const _markerName = '.pending-data-reset';
  File get _marker => File(p.join(workspace.path, _markerName));

  Future<void> requireRealWorkspace() async {
    if (await _lstat(workspace.path) == FileSystemEntityType.link) {
      throw const UnsafeWorkspacePath(
        'Duo cannot open or erase a workspace folder that is a symbolic link.',
      );
    }
  }

  Future<void> cleanOrphanedSpeech() async {
    await requireRealWorkspace();
    final scratch = await orphanedSpeechScratch(
      workspace,
      retryUnreadableNextStart: true,
    );
    for (final entry in scratch.entries) {
      await deleteSpeechScratch(entry.key, entry.value, retryNextStart: true);
    }
  }

  Future<void> stage(DataReset action) async {
    await requireRealWorkspace();
    await _plan(action, const DesktopProviderKeyring());
    final type = await _lstat(_marker.path);
    if (type == FileSystemEntityType.link) {
      await Link(_marker.path).delete();
    } else if (type != FileSystemEntityType.notFound) {
      throw StateError('A reset is already pending.');
    }
    await writeDataFile(_marker, action.name);
  }

  Future<void> recover(
    ProviderKeyring keyring, {
    void Function(String boundary)? afterStep,
  }) async {
    await requireRealWorkspace();
    final markerType = await _lstat(_marker.path);
    if (markerType == FileSystemEntityType.link) {
      await Link(_marker.path).delete();
      return;
    }
    if (markerType != FileSystemEntityType.file) return;
    final markerValue = await _marker.readAsString();
    final action = DataReset.values
        .where((value) => value.name == markerValue)
        .firstOrNull;
    if (action == null) {
      await _marker.delete();
      return;
    }
    try {
      final plan = await _plan(action, keyring, offline: true);
      await _apply(action, plan, keyring, afterStep);
      await _marker.delete();
    } catch (error) {
      if (action == DataReset.everything && error is! UnsafeWorkspacePath) {
        throw const PendingErase();
      }
      rethrow;
    }
  }

  Future<_ResetPlan> _plan(
    DataReset action,
    ProviderKeyring keyring, {
    bool offline = false,
  }) async {
    final paths = <String>[];
    await for (final entity in workspace.list(followLinks: false)) {
      final name = p.basename(entity.path);
      if (_inScope(action, name) &&
          await _lstat(entity.path) == FileSystemEntityType.link) {
        throw UnsafeWorkspacePath.linked(name);
      }
      if (_removes(action, name)) paths.add(entity.path);
    }
    final speechScratch = <String, SpeechScratchKind>{};
    if (action == DataReset.audio ||
        action == DataReset.meetings ||
        action == DataReset.everything) {
      for (final entry in (await orphanedSpeechScratch(workspace)).entries) {
        if (action == DataReset.everything ||
            (action == DataReset.audio) ==
                (entry.value == SpeechScratchKind.batch)) {
          speechScratch[entry.key] = entry.value;
        }
      }
    }
    final profiles = ProviderProfiles(workspace, keyring);
    if (action.clearsProviderKeys) {
      await profiles.load();
      if (profiles.loadError != null) {
        throw StateError('Reset could not read the provider key inventory.');
      }
    }
    final integrationCredentials = action.clearsIntegrationTokens
        ? {
            ...IntegrationJournal.credentialSlots(workspace),
            ...mcpSecretSlots(workspace),
            ...mcpServerSecretSlots(workspace),
          }
        : const <String>{};
    final deferred = <String>{};
    if (offline) {
      for (final name in [
        if (action == DataReset.meetings) 'memory.sqlite',
        if (action == DataReset.meetings || action == DataReset.settings)
          'heads-up-v1.sqlite',
        if (action == DataReset.audio ||
            action == DataReset.meetings ||
            action == DataReset.assistant)
          'meeting-notes.sqlite',
      ]) {
        final path = p.join(workspace.path, name);
        if (await _lstat(path) != FileSystemEntityType.file) continue;
        final db = sqlite3.open(path, mode: OpenMode.readOnly);
        try {
          final version =
              db.select('PRAGMA user_version').single['user_version'] as int;
          if (name == 'memory.sqlite' && version > archiveFormatVersion) {
            throw StateError(
              'The meeting archive requires a newer Duo version.',
            );
          }
          final tables = {
            for (final row in db.select(
              "SELECT name FROM sqlite_master WHERE type='table'",
            ))
              row['name'],
          };
          if (action == DataReset.audio &&
              tables.contains('recording_transcription')) {
            deferred.addAll([
              for (final row in db.select(
                "SELECT capture_id FROM recording_transcription WHERE state IN ('running','retry','damaged')",
              ))
                row['capture_id'] as String,
            ]);
            final media = Directory(p.join(workspace.path, 'media'));
            if (await _lstat(media.path) == FileSystemEntityType.directory) {
              final classified = {
                for (final row in db.select(
                  'SELECT capture_id FROM recording_transcription',
                ))
                  row['capture_id'],
              };
              await for (final entry in media.list(followLinks: false)) {
                final id = p.basename(entry.path);
                if (entry is Directory &&
                    captureStartedAt(id) != null &&
                    !classified.contains(id)) {
                  deferred.add(id);
                }
              }
            }
          }
        } finally {
          db.close();
        }
      }
    }
    return (
      paths: paths,
      speechScratch: speechScratch,
      credentials: {
        ...profiles.credentialIds,
        if (action.clearsProviderKeys) ...webSearchKeySlots(workspace),
      },
      integrationCredentials: integrationCredentials,
      deferredRecordings: deferred,
    );
  }

  Future<void> _apply(
    DataReset action,
    _ResetPlan plan,
    ProviderKeyring keyring,
    void Function(String)? afterStep,
  ) async {
    if (plan.deferredRecordings.isNotEmpty &&
        plan.paths.contains(p.join(workspace.path, 'media'))) {
      final notes = DesktopNotes.open(workspace);
      try {
        notes.giveRetentionGrace(
          plan.deferredRecordings,
          processRetentionClock
              .sample(preview: true)
              .time
              .add(const Duration(days: 7)),
        );
      } finally {
        notes.close();
      }
    }

    if (action.clearsProviderKeys) {
      for (final id in plan.credentials) {
        try {
          await keyring.remove(id);
        } on ProviderKeyringException catch (error) {
          if (error.problem != KeyringProblem.missing) rethrow;
        }
      }
      afterStep?.call('provider keys');
    }

    if (action.clearsIntegrationTokens) {
      for (final id in plan.integrationCredentials) {
        try {
          await keyring.remove(id);
        } on ProviderKeyringException catch (error) {
          if (error.problem != KeyringProblem.missing) rethrow;
        }
      }
      afterStep?.call('integration tokens');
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

    for (final path in plan.paths) {
      await _unlinkTree(path);
      afterStep?.call(p.basename(path));
    }
    for (final entry in plan.speechScratch.entries) {
      await deleteSpeechScratch(entry.key, entry.value);
      afterStep?.call(p.basename(entry.key));
    }
  }

  Future<void> _retireArchive() async {
    final archive = MemoryStore.open(
      File(p.join(workspace.path, 'memory.sqlite')),
    );
    final notes = DesktopNotes.open(workspace);
    final headsUp = DesktopHeadsUp(workspace, connection: () => null);
    try {
      final resetRecordings = notes.resetAllRecordingTranscriptions();
      // Deletion changes the live list. Repeatedly take its first page.
      while (true) {
        final page = await archive.listMeetings();
        if (page.isEmpty) break;
        for (final meeting in page) {
          final recordingId = recordingIdForMeeting(meeting);
          if (captureStartedAt(recordingId) != null) {
            resetRecordings.add(recordingId);
          }
          await archive.deleteMeeting(meeting.id, keepAudio: true);
        }
      }
      for (final id in {...notes.meetingIds, ...headsUp.meetings}) {
        await archive.deleteMeeting(id, keepAudio: true);
      }
      await archive.deleteUnassignedTranscripts();
      await archive.clearCaptureWavBindings(resetRecordings: resetRecordings);
    } finally {
      headsUp.dispose();
      notes.close();
      await archive.close();
    }
    // Desktop open replays the tombstones into notes, Heads Up and chat.
  }

  Future<Map<DataReset, ResetUsage>> usage() async => (await storage()).reset;

  Future<WorkspaceStorage> storage() async {
    await requireRealWorkspace();
    final blocked = <DataReset, UnsafeWorkspacePath>{};
    await for (final entity in workspace.list(followLinks: false)) {
      if (await _lstat(entity.path) != FileSystemEntityType.link) continue;
      final name = p.basename(entity.path);
      for (final action in DataReset.values) {
        if (_inScope(action, name)) {
          blocked.putIfAbsent(action, () => UnsafeWorkspacePath.linked(name));
        }
      }
    }
    final entries = <_DiskEntry>[];
    final scratch = await orphanedSpeechScratch(workspace);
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
      if (root == 'desktop.lock' || root == _markerName) continue;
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
          action: _usageFor(action, entries, scratch),
      },
      blocked: blocked,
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

  ResetUsage _usageFor(
    DataReset action,
    List<_DiskEntry> entries,
    Map<String, SpeechScratchKind> scratch,
  ) {
    var files = 0;
    var bytes = 0;
    var removedFiles = 0;
    var removedBytes = 0;
    var audioFiles = 0;
    var audioBytes = 0;
    for (final entry in entries) {
      final root = p.split(entry.path).first;
      final path = p.join(workspace.path, entry.path);
      final removed =
          _removes(action, root) ||
          scratch.entries.any(
            (run) =>
                p.isWithin(run.key, path) &&
                (action == DataReset.everything ||
                    (action == DataReset.audio &&
                        run.value == SpeechScratchKind.batch) ||
                    (action == DataReset.meetings &&
                        run.value == SpeechScratchKind.local)),
          );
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

  static bool _inScope(DataReset action, String name) =>
      (_removes(action, name) && name != '$_markerName.tmp') ||
      ((action == DataReset.audio ||
              action == DataReset.meetings ||
              action == DataReset.assistant) &&
          _db(name, 'meeting-notes.sqlite')) ||
      ((action == DataReset.meetings || action == DataReset.settings) &&
          _db(name, 'heads-up-v1.sqlite')) ||
      (action == DataReset.meetings && _db(name, 'memory.sqlite')) ||
      ((action == DataReset.audio ||
              action == DataReset.meetings ||
              action == DataReset.everything) &&
          name == speechScratchFolder);

  static bool _removes(DataReset action, String name) => switch (action) {
    DataReset.audio => name == 'media',
    DataReset.meetings =>
      _db(name, 'meeting-records-v1.sqlite') ||
          name.startsWith('synthesis-') && name.endsWith('.jsonl') ||
          name == 'heads-up-requests' ||
          name.startsWith('note-suggestion-') && name.endsWith('.jsonl'),
    DataReset.chat =>
      _db(name, 'chat.sqlite') ||
          (name.startsWith('request-') ||
                  name.startsWith('compaction-') ||
                  // Learning requests quote chat turns.
                  name.startsWith('personal-learning-')) &&
              name.endsWith('.jsonl'),
    DataReset.assistant =>
      _db(name, 'personal-memory.sqlite') ||
          name == _personalMemoryConsent ||
          name == '$_personalMemoryConsent.tmp' ||
          (name.startsWith('note-suggestion-') ||
                  name.startsWith('personal-learning-')) &&
              name.endsWith('.jsonl'),
    DataReset.integrations =>
      _db(name, 'integrations-v1.sqlite3') ||
          name == DesktopMcp.fileName ||
          name == '${DesktopMcp.fileName}.tmp' ||
          name == DesktopMcpServer.fileName ||
          name == '${DesktopMcpServer.fileName}.tmp',
    DataReset.settings =>
      const {
            'ui-preferences.json',
            'background-synthesis.json',
            'chatgpt-accounts',
            'personal-memory-learning.json',
            'provider-profiles-v1.json',
            'transcription-profiles-v1.json',
            TranscriptionVocabulary.fileName,
            'embeddings.json',
            'retention.json',
            'capture-routes-v1.json',
            'capture-preferences',
            'call-detection-v1.json',
            DesktopAgentActions.fileName,
            DesktopWebSearch.fileName,
            DesktopSummaryTemplates.fileName,
            ..._settingsConsents,
          }.any((file) => name == file || name == '$file.tmp') ||
          name.startsWith('catalog-') ||
          name.startsWith('.capture-'),
    DataReset.everything =>
      name != 'desktop.lock' &&
          name != _markerName &&
          !protectedSpeechPath(name),
  };
}

/// Publish a complete journal or policy even if the process stops mid-write.
Future<void> writeDataFile(File file, String content) async {
  final temporary = File('${file.path}.tmp');
  final existing = await _lstat(temporary.path);
  if (existing == FileSystemEntityType.link) {
    await Link(temporary.path).delete();
  } else if (existing == FileSystemEntityType.file) {
    await temporary.delete(); // A crash may have left an unpublished write.
  }
  await temporary.create(exclusive: true);
  await temporary.writeAsBytes(utf8.encode(content), flush: true);
  if (await _lstat(file.path) == FileSystemEntityType.link) {
    await Link(file.path).delete();
  }
  await temporary.rename(file.path);
}
