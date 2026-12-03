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
  }) : _now = now ?? DateTime.now;

  final DesktopController controller;
  final DesktopCaptureHost? capture;
  final DesktopHeadsUp headsUp;
  final bool Function() transcribing;
  final DateTime Function() _now;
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

  Future<RetentionPlan> preview(RetentionPolicy selection) =>
      _exclusive(() => _withMedia((library) => _plan(selection, library)));

  Future<RetentionPlan> _plan(
    RetentionPolicy selection,
    MediaLibrary? library,
  ) async {
    final now = _now();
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
            expired(entry.value, now, selection.meetings.days))
          entry.key,
    };
    final audio = <String, Map<String, int>>{};
    var files = 0;
    var bytes = 0;
    final kept = <String, DateTime>{};
    final deleted = controller.deletedMeetings;
    final recordings =
        await library?.recordingFiles() ??
        (
          files: const <String, Map<String, int>>{},
          incomplete: const <String>{},
        );
    for (final entry in recordings.files.entries) {
      final id = entry.key;
      final date = dates[id] ?? captureStartedAt(id);
      if (open.contains(id) || date == null) continue;
      final audioExpired = expired(date, now, selection.audio.days);
      if (controller.notes.transcriptionState(id) !=
              RecordingTranscription.complete ||
          recordings.incomplete.contains(id)) {
        // A retry needs the original meeting ID. Keep it live until
        // transcription finishes and the next retention pass can expire it.
        final meetingDeferred = meetings.remove(id);
        if (audioExpired || meetingDeferred || deleted.contains(id)) {
          kept[id] = date;
        }
        continue;
      }
      if (!audioExpired) continue;
      audio[id] = entry.value;
      files += entry.value.length;
      bytes += entry.value.values.fold(0, (sum, size) => sum + size);
    }
    return (
      meetings: meetings,
      audio: audio,
      keptRecordings: kept,
      files: (files: files, bytes: bytes),
    );
  }

  Future<void> apply(RetentionPolicy selection, RetentionPlan confirmed) =>
      _exclusive(
        () => _withMedia((library) async {
          final current = await _plan(selection, library);
          if (!setEquals(current.meetings, confirmed.meetings) ||
              current.files != confirmed.files ||
              !mapEquals(current.keptRecordings, confirmed.keptRecordings) ||
              !setEquals(_fileEntries(current), _fileEntries(confirmed))) {
            throw StateError(
              'Workspace data changed. Review the updated counts.',
            );
          }
          await writeDataFile(
            _settings,
            jsonEncode({
              'audio': selection.audio.name,
              'meetings': selection.meetings.name,
            }),
          );
          policy = selection;
          await _delete(confirmed, library);
        }),
      );

  Future<void> sweep() async {
    if (!available) return;
    try {
      await _exclusive(() async {
        if (policy == defaultRetention && !await _pending.exists()) return;
        await _withMedia((library) async {
          await _finishAudio(library);
          if (policy != defaultRetention) {
            await _delete(await _plan(policy, library), library);
          }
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
    await _finishAudio(library);
    if (plan.audio.isNotEmpty) {
      await writeDataFile(_pending, jsonEncode(plan.audio.keys.toList()));
      await _finishAudio(library);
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

  Future<void> _finishAudio(MediaLibrary? library) async {
    if (!await _pending.exists()) return;
    final ids = (jsonDecode(await _pending.readAsString()) as List)
        .cast<String>();
    for (final id in ids) {
      await library?.deleteSession(id);
    }
    await _pending.delete();
  }
}
