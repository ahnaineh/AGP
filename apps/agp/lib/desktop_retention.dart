import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp_media/agp_media.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'desktop_capture_host.dart';
import 'desktop_controller.dart';
import 'desktop_data_reset.dart';
import 'desktop_heads_up.dart';
import 'desktop_notes.dart';
import 'desktop_saved_recordings.dart';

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
  }) : _wall = now ?? DateTime.now,
       _elapsed = elapsed ?? _monotonicClock();

  final DesktopController controller;
  final DesktopCaptureHost? capture;
  final DesktopHeadsUp headsUp;
  final bool Function() transcribing;
  final DateTime Function() _wall;
  final Duration Function() _elapsed;
  DateTime? _clockAnchor;
  Duration _elapsedAnchor = Duration.zero;
  bool _clockAhead = false;

  static Duration Function() _monotonicClock() {
    final clock = Stopwatch()..start();
    return () => clock.elapsed;
  }

  ({DateTime time, bool jumped}) _sampleClock({bool preview = false}) {
    final wall = _wall();
    final elapsed = _elapsed();
    final assumed = _clockAnchor?.add(elapsed - _elapsedAnchor);
    if (assumed != null && wall.difference(assumed) > const Duration(days: 1)) {
      if (preview) return (time: assumed, jumped: false);
      final jumped = !_clockAhead;
      _clockAhead = true;
      if (jumped) {
        debugPrint('AGP skipped retention after a forward clock jump.');
      }
      return (time: assumed, jumped: jumped);
    }
    if (preview) return (time: wall, jumped: false);
    _clockAhead = false;
    _clockAnchor = wall;
    _elapsedAnchor = elapsed;
    return (time: wall, jumped: false);
  }

  Future<void>? _operation;
  Timer? _timer;
  bool _stopped = false;
  RetentionPolicy policy = defaultRetention;
  String? error;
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
    try {
      if (await _settings.exists()) {
        final json = jsonDecode(await _settings.readAsString()) as Map;
        policy = (
          audio: AudioRetention.values.byName(json['audio'] as String),
          meetings: MeetingRetention.values.byName(json['meetings'] as String),
        );
      }
      await sweep();
    } catch (_) {
      error = 'Saved retention settings could not be read.';
    }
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
    () => _withMedia(
      (library) => _plan(selection, library, _sampleClock(preview: true).time),
    ),
  );

  Future<RetentionPlan> _plan(
    RetentionPolicy selection,
    MediaLibrary? library,
    DateTime now,
  ) async {
    final open = <String>{};
    final dates = {
      for (final meeting in controller.meetings) meeting.id: meeting.startedAt,
    };
    for (final capture in controller.notes.captures) {
      if (capture.open) open.add(capture.id);
      dates.putIfAbsent(capture.id, () => capture.startedAt);
    }
    final meetings = {
      for (final entry in dates.entries)
        if (!open.contains(entry.key) &&
            !(controller.notes
                    .retentionGrace(recordingIdForMeeting(entry.key))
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
    final recordings =
        (await library?.recordingFiles())?.files ??
        const <String, Map<String, int>>{};
    for (final entry in recordings.entries) {
      final id = entry.key;
      final date = dates[id] ?? captureStartedAt(id);
      if (open.contains(id) || date == null) continue;
      final audioExpired = expired(date, now, selection.audio.days);
      final proofs = controller.notes.transcribedWavs(id);
      final state = controller.notes.transcriptionState(id);
      if (state?.finished != true ||
          (state != RecordingTranscription.completeWithGaps &&
              proofs.isEmpty)) {
        final deferred = meetings.remove(id);
        final retryDeferred = meetings.any(
          (meeting) => recordingIdForMeeting(meeting) == id,
        );
        meetings.removeWhere((meeting) => recordingIdForMeeting(meeting) == id);
        if (audioExpired || deferred || retryDeferred || deleted.contains(id)) {
          kept[id] = date;
        }
        continue;
      }
      if (!audioExpired) continue;
      for (final file in entry.value.entries) {
        final digest = proofs[file.key];
        if (digest == null ||
            !await library!.matchesTranscribedWav(id, file.key, digest)) {
          kept[id] = date;
          continue;
        }
        (audio[id] ??= {})[file.key] = file.value;
        files++;
        bytes += file.value;
      }
    }
    return (
      meetings: meetings,
      audio: audio,
      keptRecordings: kept,
      files: (files: files, bytes: bytes),
    );
  }

  Future<void> apply(
    RetentionPolicy selection,
    RetentionPlan confirmed,
  ) => _exclusive(
    () => _withMedia((library) async {
      final clock = _sampleClock();
      if (clock.jumped) {
        throw StateError('Retention was skipped after a forward clock jump.');
      }
      final current = await _plan(selection, library, clock.time);
      if (!setEquals(current.meetings, confirmed.meetings) ||
          current.files != confirmed.files ||
          !mapEquals(current.keptRecordings, confirmed.keptRecordings) ||
          !setEquals(_fileEntries(current), _fileEntries(confirmed))) {
        throw StateError('Workspace data changed. Review the updated counts.');
      }
      await writeDataFile(
        _settings,
        jsonEncode({
          'audio': selection.audio.name,
          'meetings': selection.meetings.name,
        }),
      );
      policy = selection;
      await _delete(current, library);
    }),
  );

  Future<void> sweep() async {
    if (!available) return;
    try {
      await _exclusive(() async {
        final clock = _sampleClock();
        if (policy == defaultRetention && !await _pending.exists()) return;
        if (clock.jumped) return;
        await _withMedia((library) async {
          await _delete(await _plan(policy, library, clock.time), library);
        });
      });
    } catch (_) {
      // The journal and the meeting tombstones outlive this run.
    }
  }

  Future<T> _withMedia<T>(Future<T> Function(MediaLibrary?) operation) =>
      capture?.maintainMedia(operation) ?? operation(null);

  Set<(String, String, int)> _fileEntries(RetentionPlan plan) => {
    for (final session in plan.audio.entries)
      for (final file in session.value.entries)
        (session.key, file.key, file.value),
  };

  Future<T> _exclusive<T>(Future<T> Function() operation) async {
    if (!available) {
      throw StateError('Finish recording or transcription first.');
    }
    final done = Completer<void>();
    _operation = done.future;
    error = null;
    notifyListeners();
    try {
      return await operation();
    } catch (_) {
      error = 'Some workspace cleanup is pending. AGP will retry.';
      rethrow;
    } finally {
      _operation = null;
      done.complete();
      notifyListeners();
    }
  }

  Future<void> _delete(RetentionPlan plan, MediaLibrary? library) async {
    keptRecordings = plan.keptRecordings;
    // A queued file is a hint, never approval to bypass the current plan.
    await _finishAudio(library, plan);
    if (plan.audio.isNotEmpty && library != null) {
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
      if (controller.notes.transcriptionState(id)?.finished != true) continue;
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
}
