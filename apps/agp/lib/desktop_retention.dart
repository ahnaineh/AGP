import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp_media/agp_media.dart';
import 'package:agp_memory/agp_memory.dart' show CaptureTranscription;
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'desktop_capture_host.dart';
import 'desktop_controller.dart';
import 'desktop_data_reset.dart';
import 'desktop_heads_up.dart';
import 'desktop_notes.dart';
import 'desktop_retention_clock.dart';
import 'desktop_saved_recordings.dart';
import 'desktop_transcription_identity.dart';
import 'workspace_store_paths.dart' show requireUnlinkedWorkspaceStores;

export 'desktop_retention_clock.dart' show RetentionClock;

enum AudioRetention {
  afterTranscription("Don't keep audio after transcription", 0),
  day('1 day', 1),
  threeDays('3 days', 3),
  week('1 week', 7),
  month('1 month', 30),
  forever('Forever', null);

  const AudioRetention(this.label, this.days);
  final String label;
  final int? days;
}

enum MeetingRetention {
  forever('Forever', null),
  month('1 month', 30),
  threeMonths('3 months', 90),
  year('1 year', 365);

  const MeetingRetention(this.label, this.days);
  final String label;
  final int? days;
}

typedef RetentionPolicy = ({AudioRetention audio, MeetingRetention meetings});

const RetentionPolicy defaultRetention = (
  audio: AudioRetention.forever,
  meetings: MeetingRetention.forever,
);

typedef RetentionPlan = ({
  Set<String> meetings,
  Map<String, Map<String, int>> audio,
  Map<String, DateTime> keptRecordings,
  DataUsage files,
});

final class DesktopRetention extends ChangeNotifier {
  DesktopRetention({
    required this.controller,
    required this.capture,
    required this.headsUp,
    required this.transcribing,
    DateTime Function()? now,
    Duration Function()? elapsed,
    RetentionClock? clock,
  }) : _clock =
           clock ??
           (now == null && elapsed == null
               ? processRetentionClock
               : RetentionClock(now: now, elapsed: elapsed));

  final DesktopController controller;
  final DesktopCaptureHost? capture;
  final DesktopHeadsUp headsUp;
  final bool Function() transcribing;
  final RetentionClock _clock;

  Future<void>? _operation;
  Timer? _timer;
  bool _stopped = false;
  RetentionPolicy policy = defaultRetention;
  String? error;
  UnsafeWorkspacePath? blockedStore;
  Map<String, DateTime> keptRecordings = const {};

  File _file(String name) => File(p.join(controller.directory.path, name));
  File get _settings => _file('retention.json');
  File get _pending => _file('retention-pending.json');

  bool get running => _operation != null;
  bool get available =>
      !_stopped &&
      !running &&
      !transcribing() &&
      (capture?.canConfigure ?? true);

  Future<void> start() async {
    _timer?.cancel();
    await sweep();
    if (_stopped) return;
    _timer = Timer.periodic(
      const Duration(hours: 1),
      (_) => unawaited(sweep()),
    );
    notifyListeners();
  }

  Future<void> stop() async {
    _stopped = true;
    _timer?.cancel();
    await _operation;
  }

  static bool expired(DateTime date, DateTime now, int? days) =>
      days != null && !date.add(Duration(days: days)).isAfter(now);

  Future<RetentionPlan> preview(RetentionPolicy selection) => _exclusive(
    (_) async =>
        (await _plan(selection, _clock.sample(preview: true).time)).plan,
    reportFailure: false,
  );

  Future<({RetentionPlan plan, Map<String, bool> retries})> _plan(
    RetentionPolicy selection,
    DateTime now,
  ) async {
    final directory = controller.directory;
    requireUnlinkedWorkspaceStores(directory, const ['meeting-notes.sqlite']);
    MediaInventory inventory = (files: {}, segments: []);
    if (capture case final host?) {
      _requireMediaStore();
      inventory = await MediaLibrary.inspectInventory(host.mediaRoot);
    }
    final retries = <String, bool>{};
    final open = <String>{};
    final dates = {
      for (final meeting in controller.meetings) meeting.id: meeting.startedAt,
    };
    final linked = {
      for (final meeting in controller.meetings)
        meeting.id: recordingIdForMeeting(meeting),
    };
    String recording(String meetingId) => linked[meetingId] ?? meetingId;
    for (final capture in controller.notes.captures) {
      if (capture.open) open.add(capture.id);
      dates.putIfAbsent(capture.id, () => capture.startedAt);
    }
    final meetings = {
      for (final entry in dates.entries)
        if (!open.contains(recording(entry.key)) &&
            !(controller.notes
                    .retentionGrace(recording(entry.key))
                    ?.isAfter(now) ??
                false) &&
            expired(entry.value, now, selection.meetings.days))
          entry.key,
    };
    final audio = <String, Map<String, int>>{};
    var files = 0;
    var bytes = 0;
    final kept = <String, DateTime>{};
    final deleted = controller.deletedMeetings;
    final recordings = inventory.files;
    final damaged = <String>{};
    final available = <String, Map<String, String>>{};
    for (final entry in inventory.segments) {
      final id = entry.spec.sessionId;
      if (damagedTranscriptionWav(entry)) damaged.add(id);
      if (playableTranscriptionWav(entry)) {
        (available[id] ??= {})[entry.spec.relativePath] = entry.sha256!;
      }
    }
    for (final id in {...recordings.keys, ...damaged, ...available.keys}) {
      final date = dates[id] ?? captureStartedAt(id);
      if (open.contains(id) || date == null) continue;
      final audioExpired = expired(date, now, selection.audio.days);
      final proofs = controller.notes.transcribedWavs(id);
      var state = controller.notes.transcriptionState(id);
      final hasDamage = damaged.contains(id);
      if (state?.isIncomplete != true &&
          (hasDamage || state?.finished != true)) {
        retries[id] = hasDamage;
        state = controller.notes.projectedRetryState(
          id,
          now,
          damaged: hasDamage,
        );
      }
      if (state?.finished != true) {
        final previousCount = meetings.length;
        meetings.removeWhere((meeting) => recording(meeting) == id);
        if (audioExpired ||
            previousCount != meetings.length ||
            deleted.contains(id)) {
          kept[id] = date;
        }
      }
      if (!audioExpired || !_canDeleteVerifiedAudio(state)) continue;
      final entries = inventory.segments
          .where((entry) => entry.spec.sessionId == id)
          .toList();
      final digests = await controller.memory.boundCaptureWavDigests(id);
      final partial = await controller.memory.recordedPartialWavs(id);
      final meetingId =
          linked.entries
              .where((mapping) => mapping.value == id)
              .firstOrNull
              ?.key ??
          id;
      final legacy = await captureWavBindings(
        controller.memory,
        id,
        meetingId,
        entries,
        notesProofs: proofs,
      );
      final supported = <String>{};
      for (final entry in entries.where(playableTranscriptionWav)) {
        final spec = entry.spec;
        final digest = proofs[spec.relativePath];
        if (digest != entry.sha256 || partial.contains(spec.identity)) continue;
        if (digests[spec.identity] == digest ||
            legacy.trustedProofs.contains(spec.identity) ||
            (digests[spec.identity] == null &&
                await controller.memory.hasCapturePassage(id, spec.identity)) ||
            (digests[spec.identity] == null &&
                await controller.memory.matchesCaptureWindow(
                  '$meetingId/wav/${transcriptionDigest([spec.identity])}',
                  transcriptionDigest([spec.toJson(), digest, entry.frames]),
                ))) {
          supported.add(spec.relativePath);
        }
      }
      for (final file in (recordings[id] ?? const <String, int>{}).entries) {
        final digest = proofs[file.key];
        if (digest == null || !supported.contains(file.key)) {
          kept[id] = date;
          continue;
        }
        (audio[id] ??= {})[file.key] = file.value;
        files++;
        bytes += file.value;
      }
    }
    return (
      plan: (
        meetings: meetings,
        audio: audio,
        keptRecordings: kept,
        files: (files: files, bytes: bytes),
      ),
      retries: retries,
    );
  }

  Future<void> apply(RetentionPolicy selection, RetentionPlan confirmed) =>
      _exclusive((openMedia) async {
        final clock = _clock.sample();
        if (clock.jumped) {
          throw StateError('Retention was skipped after a forward clock jump.');
        }
        await _recoverApprovedAudio(openMedia);
        final (:plan, :retries) = await _plan(selection, clock.time);
        if (!setEquals(plan.meetings, confirmed.meetings) ||
            plan.files != confirmed.files ||
            !mapEquals(plan.keptRecordings, confirmed.keptRecordings) ||
            !setEquals(_fileEntries(plan), _fileEntries(confirmed))) {
          throw StateError(
            'Workspace data changed. Review the updated counts.',
          );
        }
        _checkDeletionStores(plan);
        requireUnlinkedWorkspaceStores(controller.directory, const [
          'retention.json',
        ]);
        final library = plan.audio.isEmpty ? null : await openMedia();
        await writeDataFile(
          _settings,
          jsonEncode({
            'audio': selection.audio.name,
            'meetings': selection.meetings.name,
          }),
        );
        policy = selection;
        await _delete(plan, retries, clock.time, library);
      });

  Future<RetentionPolicy> _loadPolicy() async {
    requireUnlinkedWorkspaceStores(controller.directory, const [
      'retention.json',
    ]);
    if (!await _settings.exists()) return defaultRetention;
    final json = jsonDecode(await _settings.readAsString()) as Map;
    return (
      audio: AudioRetention.values.byName(json['audio'] as String),
      meetings: MeetingRetention.values.byName(json['meetings'] as String),
    );
  }

  Future<void> sweep() async {
    if (!available) return;
    try {
      await _exclusive((openMedia) async {
        policy = await _loadPolicy();
        requireUnlinkedWorkspaceStores(controller.directory, const [
          'retention-pending.json',
        ]);
        final clock = _clock.sample();
        if (!clock.jumped) {
          await _recoverApprovedAudio(openMedia);
          if (policy != defaultRetention || await _pending.exists()) {
            final (:plan, :retries) = await _plan(policy, clock.time);
            _checkDeletionStores(plan);
            final library = plan.audio.isEmpty ? null : await openMedia();
            await _delete(plan, retries, clock.time, library);
          }
        }
        blockedStore = null;
        error = null;
      });
    } catch (_) {
      // The journal and the meeting tombstones outlive this run.
    }
  }

  void _requireMediaStore() => requireUnlinkedWorkspaceStores(
    controller.directory,
    const ['media', 'media/.agp-media.sqlite'],
  );

  Future<void> _recoverApprovedAudio(
    Future<MediaLibrary?> Function() openMedia,
  ) async {
    final host = capture;
    if (host == null) return;
    _requireMediaStore();
    if (await MediaLibrary.wavDeletionsNeedRecovery(host.mediaRoot)) {
      // A cached library can have pending work from an earlier failed sweep.
      await (await openMedia())?.recoverWavDeletions();
    }
  }

  void _checkDeletionStores(RetentionPlan plan) =>
      requireUnlinkedWorkspaceStores(controller.directory, [
        'retention-pending.json',
        if (plan.meetings.isNotEmpty) ...[
          'memory.sqlite',
          'chat.sqlite',
          'heads-up-v1.sqlite',
        ],
      ]);

  Set<(String, String, int)> _fileEntries(RetentionPlan plan) => {
    for (final session in plan.audio.entries)
      for (final file in session.value.entries)
        (session.key, file.key, file.value),
  };

  Future<T> _exclusive<T>(
    Future<T> Function(Future<MediaLibrary?> Function()) operation, {
    bool reportFailure = true,
  }) async {
    if (!available) {
      throw StateError('Finish recording or transcription first.');
    }
    final done = Completer<void>();
    _operation = done.future;
    notifyListeners();
    try {
      final host = capture;
      return host == null
          ? await operation(() async => null)
          : await host.maintainMedia(operation);
    } catch (failure) {
      if (reportFailure && failure is UnsafeWorkspacePath) {
        blockedStore = failure;
        error = failure.message;
      } else if (reportFailure && blockedStore == null) {
        error = 'Some workspace cleanup is pending. AGP will retry.';
      }
      rethrow;
    } finally {
      _operation = null;
      done.complete();
      notifyListeners();
    }
  }

  Future<void> _delete(
    RetentionPlan plan,
    Map<String, bool> retries,
    DateTime now,
    MediaLibrary? library,
  ) async {
    for (final entry in retries.entries) {
      controller.notes.recordRetry(entry.key, now, damaged: entry.value);
    }
    keptRecordings = plan.keptRecordings;
    // A queued file is a hint, never approval to bypass the current plan.
    await _finishAudio(library, plan);
    if (library != null) {
      final journal = {
        for (final session in plan.audio.entries)
          session.key: _proofsFor(session.key, session.value.keys),
      };
      await writeDataFile(_pending, jsonEncode(journal));
      await _finishAudio(library, plan);
    }
    for (final id in plan.meetings) {
      await controller.deleteMeeting(
        id,
        byRetention: true,
        cleanUp: () async {
          headsUp.deleteMeeting(id);
        },
      );
    }
  }

  Map<String, String> _proofsFor(String id, Iterable<String> paths) {
    final proofs = controller.notes.transcribedWavs(id);
    return {for (final path in paths) path: ?proofs[path]};
  }

  Future<void> _finishAudio(MediaLibrary? library, RetentionPlan plan) async {
    if (!await _pending.exists()) return;
    final queued = jsonDecode(await _pending.readAsString());
    for (final session in plan.audio.entries) {
      final id = session.key;
      if (!_canDeleteVerifiedAudio(controller.notes.transcriptionState(id))) {
        continue;
      }
      final proofs = _proofsFor(id, session.value.keys);
      for (final file in proofs.entries) {
        final requested = queued is List
            ? queued.contains(id)
            : queued is Map &&
                  queued[id] is Map &&
                  (queued[id] as Map)[file.key] == file.value;
        if (requested) {
          await library?.deleteTranscribedWav(id, file.key, file.value);
        }
      }
    }
    await _pending.delete();
  }

  static bool _canDeleteVerifiedAudio(RecordingTranscription? state) =>
      state?.finished == true || state == RecordingTranscription.damaged;
}
