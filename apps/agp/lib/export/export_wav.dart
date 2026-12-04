import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:agp_media/agp_media.dart';
import 'package:crypto/crypto.dart';

bool _sameFormat(PcmFormat a, PcmFormat b) =>
    a.sampleRate == b.sampleRate && a.channels == b.channels;

/// Verifies a retained segment before using it. Availability checks only read
/// catalog metadata and leave this work to an explicit playback or export.
Future<void> verifyExportAudio(File file, RecoveryEntry entry) async {
  final expected = pcmWavHeader(
    entry.spec.format,
    entry.frames! * entry.spec.format.bytesPerFrame,
  );
  final handle = await file.open();
  try {
    final header = await handle.read(expected.length);
    final size =
        expected.length + entry.frames! * entry.spec.format.bytesPerFrame;
    if (await handle.length() != size ||
        header.length != expected.length ||
        Iterable<int>.generate(expected.length)
            .any((i) => header[i] != expected[i])) {
      throw const FormatException('The retained WAV changed.');
    }
  } finally {
    await handle.close();
  }
  if (entry.sha256 case final digest?) {
    if ((await sha256.bind(file.openRead()).first).toString() != digest) {
      throw const FormatException('The retained WAV changed.');
    }
  }
}

typedef _Clip = ({
  RecoveryEntry entry,
  int inputStart,
  int outputStart,
  int outputEnd,
});

/// Builds one timeline in output frames. Each timestamp is tied to a named
/// clock, so offsets from incompatible clocks are never compared directly.
({List<_Clip> clips, int end}) _timeline(
  List<RecoveryEntry> entries,
  PcmFormat target,
) {
  final epochs = <String, List<RecoveryEntry>>{};
  final clockCounts = <String, int>{};
  for (final entry in entries) {
    final spec = entry.spec;
    (epochs[spec.epochId] ??= []).add(entry);
    for (final clock in spec.anchors.map((anchor) => anchor.clockId).toSet()) {
      clockCounts.update(clock, (count) => count + 1, ifAbsent: () => 1);
    }
  }
  final clocks = clockCounts.keys.toList()
    ..sort((a, b) {
      final count = clockCounts[b]!.compareTo(clockCounts[a]!);
      return count == 0 ? a.compareTo(b) : count;
    });
  final clock = clocks.firstOrNull;
  final clips = <_Clip>[];
  var timelineEnd = 0;
  int? clockOrigin;
  int outputFrame(int micros) => (micros * target.sampleRate / 1000000).round();
  int frameTime(SegmentSpec spec, int frame) =>
      (frame * 1000000 / spec.format.sampleRate).round();

  for (final (epochIndex, epoch) in (epochs.keys.toList()..sort()).indexed) {
    final parts = epochs[epoch]!;
    final gaps = <String, Map<int, int>>{};
    for (final entry in parts) {
      final spec = entry.spec;
      final known = gaps[spec.trackId] ??= {};
      for (final gap in spec.gaps) {
        if (gap.durationMicroseconds case final duration?) {
          known.update(
            gap.beforeFrame,
            (prior) => math.max(prior, duration),
            ifAbsent: () => duration,
          );
        }
      }
    }

    int localTime(SegmentSpec spec, int frame) =>
        frameTime(spec, frame) +
        gaps[spec.trackId]!.entries
            .where((gap) => gap.key <= frame)
            .fold(0, (time, gap) => time + gap.value);

    final observedOffsets = <RecoveryEntry, int>{};
    final trackOffsets = <String, int>{};
    for (final entry in parts) {
      final spec = entry.spec;
      final anchor = spec.anchors
          .where((anchor) => anchor.clockId == clock)
          .firstOrNull;
      if (anchor != null) {
        final offset = anchor.microseconds - localTime(spec, anchor.frame);
        observedOffsets[entry] = offset;
        // Use a stable offset for older segments without their own anchor.
        trackOffsets.update(
          spec.trackId,
          (prior) => math.min(prior, offset),
          ifAbsent: () => offset,
        );
      }
    }
    final sharedOffset = trackOffsets.values.isEmpty
        ? null
        : trackOffsets.values.reduce(math.min);
    int captureOffset(RecoveryEntry entry) =>
        observedOffsets[entry] ??
        trackOffsets[entry.spec.trackId] ??
        sharedOffset!;

    // Legacy media has only frame counts. Align those tracks by their frame
    // offsets within the epoch, then place the epoch after earlier media.
    final legacyOrigin = epochIndex == 0
        ? 0
        : parts
              .map((e) => frameTime(e.spec, e.spec.startFrame))
              .reduce(math.min);
    if (sharedOffset != null && clockOrigin == null) {
      clockOrigin =
          parts
              .map((entry) {
                final spec = entry.spec;
                return localTime(spec, spec.startFrame) +
                    captureOffset(entry) -
                    (gaps[spec.trackId]![spec.startFrame] ?? 0);
              })
              .reduce(math.min) -
          (timelineEnd * 1000000 / target.sampleRate).round();
    }
    final legacyBase = timelineEnd;
    for (final entry in parts) {
      final spec = entry.spec;
      final end = spec.startFrame + entry.frames!;
      int position(int frame) {
        final local = localTime(spec, frame);
        return sharedOffset == null
            ? legacyBase + outputFrame(local - legacyOrigin)
            : outputFrame(local + captureOffset(entry) - clockOrigin!);
      }

      var start = spec.startFrame;
      void addClip(int stop) {
        if (stop <= start) return;
        final outputStart = position(start);
        final count = math.max(
          1,
          ((stop - start) * target.sampleRate / spec.format.sampleRate).round(),
        );
        clips.add((
          entry: entry,
          inputStart: start - spec.startFrame,
          outputStart: outputStart,
          outputEnd: outputStart + count,
        ));
        timelineEnd = math.max(timelineEnd, outputStart + count);
      }

      final splits =
          gaps[spec.trackId]!.keys
              .where((frame) => frame > start && frame <= end)
              .toList()
            ..sort();
      for (final frame in splits) {
        addClip(frame);
        start = frame;
      }
      addClip(end);
      timelineEnd = math.max(timelineEnd, position(end));
    }
  }
  clips.sort((a, b) => a.outputStart.compareTo(b.outputStart));
  return (clips: clips, end: timelineEnd);
}

Future<void> writeMeetingWav(
  File destination,
  List<RecoveryEntry> entries,
  Future<File> Function(RecoveryEntry) openSegment,
) async {
  final first = entries.first.spec.format;
  final format = entries.every((entry) => _sameFormat(first, entry.spec.format))
      ? first
      : PcmFormat(
          sampleRate: 48000,
          channels: entries
              .map((entry) => entry.spec.format.channels)
              .reduce(math.max),
        );
  final timeline = _timeline(entries, format);
  final clips = timeline.clips;
  final verified = <RecoveryEntry, File>{};
  final active = <_Clip, RandomAccessFile>{};
  final out = await destination.open(mode: FileMode.write);
  final zeros = Uint8List(4096 * format.bytesPerFrame);
  var framesWritten = 0;

  void checkSize(int frames) {
    if ((framesWritten + frames) * format.bytesPerFrame > 0xffffffff - 36) {
      throw StateError('The meeting exceeds the WAV size limit.');
    }
  }

  try {
    await out.writeFrom(pcmWavHeader(format, 0));
    var next = 0;
    var cursor = 0;
    while (cursor < timeline.end) {
      final finished = active.keys
          .where((clip) => clip.outputEnd <= cursor)
          .toList();
      for (final clip in finished) {
        await active.remove(clip)!.close();
      }
      while (next < clips.length && clips[next].outputStart <= cursor) {
        final clip = clips[next++];
        if (clip.outputEnd <= cursor) continue;
        var file = verified[clip.entry];
        if (file == null) {
          file = await openSegment(clip.entry);
          await verifyExportAudio(file, clip.entry);
          verified[clip.entry] = file;
        }
        active[clip] = await file.open();
      }
      final nextStart = next < clips.length
          ? clips[next].outputStart
          : timeline.end;
      if (active.isEmpty) {
        final gap = nextStart - cursor;
        final frames = gap > 60 * format.sampleRate
            ? 2 * format.sampleRate
            : gap;
        checkSize(frames);
        final bytes = frames * format.bytesPerFrame;
        for (var offset = 0; offset < bytes; offset += zeros.length) {
          await out.writeFrom(zeros, 0, math.min(zeros.length, bytes - offset));
        }
        framesWritten += frames;
        cursor = nextStart;
        continue;
      }

      final end = active.keys
          .map((clip) => clip.outputEnd)
          .fold(nextStart, math.min);
      final count = math.min(end - cursor, 4096);
      checkSize(count);
      final sum = Int32List(count * format.channels);
      for (final entry in active.entries) {
        await _addSamples(entry.key, entry.value, cursor, count, format, sum);
      }
      final mixed = ByteData(count * format.bytesPerFrame);
      for (var i = 0; i < sum.length; i++) {
        // Averaging keeps coincident full-scale signals in the PCM16 range.
        mixed.setInt16(i * 2, sum[i] ~/ active.length, Endian.little);
      }
      await out.writeFrom(mixed.buffer.asUint8List());
      framesWritten += count;
      cursor += count;
    }
    await out.setPosition(0);
    await out.writeFrom(
      pcmWavHeader(format, framesWritten * format.bytesPerFrame),
    );
    await out.flush();
  } finally {
    try {
      for (final input in active.values) {
        await input.close();
      }
    } finally {
      await out.close();
    }
  }
}

Future<void> _addSamples(
  _Clip clip,
  RandomAccessFile input,
  int cursor,
  int count,
  PcmFormat target,
  Int32List sum,
) async {
  final format = clip.entry.spec.format;
  final frame = cursor - clip.outputStart;
  int sourceFrame(int value) => value * format.sampleRate ~/ target.sampleRate;
  final first = sourceFrame(frame);
  final last = sourceFrame(frame + count - 1);
  final length = (last - first + 1) * format.bytesPerFrame;
  await input.setPosition(
    44 + (clip.inputStart + first) * format.bytesPerFrame,
  );
  final pcm = await input.read(length);
  if (pcm.length != length) {
    throw const FormatException('The retained WAV ended early.');
  }
  final data = ByteData.sublistView(pcm);
  for (var i = 0; i < count; i++) {
    final offset = (sourceFrame(frame + i) - first) * format.bytesPerFrame;
    for (var channel = 0; channel < target.channels; channel++) {
      sum[i * target.channels + channel] += data.getInt16(
        offset + math.min(channel, format.channels - 1) * 2,
        Endian.little,
      );
    }
  }
}
