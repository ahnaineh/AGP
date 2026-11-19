import 'dart:math' as math;

import 'package:agp_media/agp_media.dart';
import 'package:agp_meeting_records/agp_meeting_records.dart';

/// A half-open range in a track epoch. Subtract spec.startFrame for WAV offsets.
typedef RecordingFrames = ({SegmentSpec spec, int startFrame, int endFrame});

final class RecordingAudioTrack {
  RecordingAudioTrack._(this.run, List<RecordingFrames> ranges, this.gap)
    : ranges = List.unmodifiable(ranges);

  final RecoveryTrack run;
  final List<RecordingFrames> ranges;
  final MediaGap? gap;

  int get endFrame => ranges.lastOrNull?.endFrame ?? 0;
  int get durationMs {
    final rate = ranges.firstOrNull?.spec.format.sampleRate;
    return rate == null ? 0 : _ceilDivide(endFrame * 1000, rate);
  }

  /// Select samples whose track-local timestamps fall inside the interval.
  /// Each result stays inside one validated WAV and before any discontinuity.
  Iterable<RecordingFrames> coverage(RecordingInterval interval) sync* {
    final rate = ranges.firstOrNull?.spec.format.sampleRate;
    if (rate == null) return;
    final start = _ceilDivide(interval.startMs * rate, 1000);
    final end = _ceilDivide(interval.endMs * rate, 1000);
    for (final range in ranges) {
      if (range.startFrame >= end) break;
      final first = math.max(start, range.startFrame);
      final afterLast = math.min(end, range.endFrame);
      if (first < afterLast) {
        yield (spec: range.spec, startFrame: first, endFrame: afterLast);
      }
    }
  }

  factory RecordingAudioTrack._fromRun(
    RecoveryTrack run,
    List<RecoveryEntry> entries, {
    required bool mappedEpoch,
  }) {
    if (!mappedEpoch) {
      return RecordingAudioTrack._(
        run,
        [],
        MediaGap(beforeFrame: 0, reason: 'epochUnmapped'),
      );
    }
    entries.sort((a, b) => a.spec.startFrame.compareTo(b.spec.startFrame));
    final ranges = <RecordingFrames>[];
    final format = entries.firstOrNull?.spec.format;
    var nextFrame = 0;
    for (final entry in entries) {
      if (nextFrame >= run.endFrame) break;
      final spec = entry.spec;
      if (!entry.isPlayable ||
          spec.startFrame != nextFrame ||
          spec.format.sampleRate != format!.sampleRate ||
          spec.format.channels != format.channels) {
        break;
      }
      var end = math.min(spec.startFrame + entry.frames!, run.endFrame);
      MediaGap? gap;
      for (final marker in spec.gaps) {
        if (marker.beforeFrame <= end) {
          end = marker.beforeFrame;
          gap = marker;
        }
      }
      if (end > nextFrame) {
        ranges.add((spec: spec, startFrame: nextFrame, endFrame: end));
        nextFrame = end;
      }
      if (gap != null) return RecordingAudioTrack._(run, ranges, gap);
    }
    return RecordingAudioTrack._(
      run,
      ranges,
      nextFrame < run.endFrame
          ? MediaGap(beforeFrame: nextFrame, reason: 'mediaUnavailable')
          : run.gap,
    );
  }
}

/// A rolling capture or a previously supported zero-based WAV.
final class FinalizedMeetingRecording {
  const FinalizedMeetingRecording._(
    this.id,
    this.name,
    this.durationMs, {
    this.tracks = const [],
    this.canChoose = true,
  });

  final String id;
  final String name;
  final int durationMs;
  final List<RecordingAudioTrack> tracks;
  final bool canChoose;
  bool get isCapture => tracks.isNotEmpty;

  static List<FinalizedMeetingRecording> fromCatalog(
    MediaCatalog catalog,
    Set<String> registeredIds,
  ) {
    final entries = <(String, String, String), List<RecoveryEntry>>{};
    for (final entry in catalog.segments) {
      final spec = entry.spec;
      (entries[(spec.sessionId, spec.trackId, spec.epochId)] ??= []).add(entry);
    }
    final tracks = <String, List<RecordingAudioTrack>>{};
    final epochCounts = <(String, String), int>{};
    for (final run in catalog.tracks) {
      epochCounts.update(
        (run.sessionId, run.trackId),
        (count) => count + 1,
        ifAbsent: () => 1,
      );
    }
    final historical = <FinalizedMeetingRecording>[];
    for (final run in catalog.tracks) {
      final key = (run.sessionId, run.trackId, run.epochId);
      final trackEntries = entries.remove(key) ?? [];
      (tracks[run.sessionId] ??= []).add(
        RecordingAudioTrack._fromRun(
          run,
          trackEntries,
          mappedEpoch:
              run.epochId == 'initial' ||
              epochCounts[(run.sessionId, run.trackId)] == 1,
        ),
      );
      // Retain the zero-based view for existing users of the old chunk ID.
      for (final entry in trackEntries) {
        if (registeredIds.contains(entry.spec.identity)) {
          final recording = _fromEntry(entry, canChoose: false);
          if (recording != null) historical.add(recording);
        }
      }
    }

    final captures = <FinalizedMeetingRecording>[];
    final sessions = tracks.keys.toList()..sort((a, b) => b.compareTo(a));
    for (final session in sessions) {
      final audio = tracks[session]!
        ..sort((a, b) {
          final track = a.run.trackId.compareTo(b.run.trackId);
          return track == 0 ? a.run.epochId.compareTo(b.run.epochId) : track;
        });
      final duration = audio.fold(
        0,
        (ms, track) => math.max(ms, track.durationMs),
      );
      if (duration > 0) {
        captures.add(
          FinalizedMeetingRecording._(
            'capture/$session',
            session,
            duration,
            tracks: List.unmodifiable(audio),
          ),
        );
      }
    }
    return [
      ...captures,
      for (final entry in entries.values.expand((items) => items))
        ?_fromEntry(entry),
      ...historical,
    ];
  }

  static FinalizedMeetingRecording? _fromEntry(
    RecoveryEntry entry, {
    bool canChoose = true,
  }) {
    final frames = entry.frames ?? 0;
    if (!entry.isPlayable || frames <= 0) return null;
    final spec = entry.spec;
    return FinalizedMeetingRecording._(
      spec.identity,
      spec.relativePath,
      _ceilDivide(frames * 1000, spec.format.sampleRate),
      canChoose: canChoose,
    );
  }
}

int _ceilDivide(int value, int divisor) => (value + divisor - 1) ~/ divisor;
