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

Future<void> writeMeetingWav(
  File destination,
  List<RecoveryEntry> entries,
  Future<File> Function(RecoveryEntry) openSegment,
) async {
  final ordered = [...entries]
    ..sort((a, b) {
      final x = a.spec;
      final y = b.spec;
      final epoch = x.epochId.compareTo(y.epochId);
      if (epoch != 0) return epoch;
      final frame = (x.startFrame * y.format.sampleRate).compareTo(
        y.startFrame * x.format.sampleRate,
      );
      return frame == 0 ? x.identity.compareTo(y.identity) : frame;
    });
  final first = ordered.first.spec.format;
  final format = ordered.every((entry) => _sameFormat(first, entry.spec.format))
      ? first
      : PcmFormat(
          sampleRate: 48000,
          channels: ordered
              .map((entry) => entry.spec.format.channels)
              .reduce(math.max),
        );
  final out = await destination.open(mode: FileMode.write);
  final gapsWritten = <(String, String, int)>{};
  final lastEnd = <(String, String), int>{};

  Future<void> silence(int micros) async {
    final frames = micros > 60000000
        ? format.sampleRate * 2
        : (micros * format.sampleRate / 1000000).round();
    final bytes = frames * format.bytesPerFrame;
    final zeros = Uint8List(math.min(bytes, 65536));
    for (var offset = 0; offset < bytes; offset += zeros.length) {
      await out.writeFrom(zeros, 0, math.min(zeros.length, bytes - offset));
    }
  }

  try {
    await out.writeFrom(pcmWavHeader(format, 0));
    for (final entry in ordered) {
      final spec = entry.spec;
      final file = await openSegment(entry);
      await verifyExportAudio(file, entry);
      final track = (spec.trackId, spec.epochId);
      final end = spec.startFrame + entry.frames!;
      final previous = lastEnd[track];
      final gaps = [...spec.gaps]
        ..sort((a, b) => a.beforeFrame.compareTo(b.beforeFrame));
      if (previous != null &&
          previous < spec.startFrame &&
          !gaps.any(
            (gap) =>
                gap.beforeFrame == spec.startFrame &&
                gap.durationMicroseconds != null,
          )) {
        await silence(
          ((spec.startFrame - previous) * 1000000 / spec.format.sampleRate)
              .round(),
        );
      }
      final input = await file.open();
      try {
        var start = spec.startFrame;
        for (final gap in gaps) {
          final duration = gap.durationMicroseconds;
          if (duration == null ||
              gap.beforeFrame > end ||
              !gapsWritten.add((spec.trackId, spec.epochId, gap.beforeFrame))) {
            continue;
          }
          await _copyFrames(input, out, spec, format, start, gap.beforeFrame);
          await silence(duration);
          start = gap.beforeFrame;
        }
        await _copyFrames(input, out, spec, format, start, end);
      } finally {
        await input.close();
      }
      lastEnd[track] = end;
    }
    final bytes = await out.position() - 44;
    if (bytes > 0xffffffff - 36) {
      throw StateError('The meeting exceeds the WAV size limit.');
    }
    await out.setPosition(0);
    await out.writeFrom(pcmWavHeader(format, bytes));
    await out.flush();
  } finally {
    await out.close();
  }
}

Future<void> _copyFrames(
  RandomAccessFile input,
  RandomAccessFile output,
  SegmentSpec spec,
  PcmFormat target,
  int start,
  int end,
) async {
  final format = spec.format;
  final frames = end - start;
  if (frames <= 0) return;
  final converted = (frames * target.sampleRate / format.sampleRate).round();
  int sourceFrame(int frame) => frame * format.sampleRate ~/ target.sampleRate;
  for (var frame = 0; frame < converted; frame += 4096) {
    final count = math.min(converted - frame, 4096);
    final first = sourceFrame(frame);
    final last = sourceFrame(frame + count - 1);
    final length = (last - first + 1) * format.bytesPerFrame;
    await input.setPosition(
      44 + (start - spec.startFrame + first) * format.bytesPerFrame,
    );
    final bytes = await input.read(length);
    if (bytes.length != length) {
      throw const FormatException('The retained WAV ended early.');
    }
    if (_sameFormat(format, target)) {
      await output.writeFrom(bytes);
      continue;
    }
    final data = ByteData.sublistView(bytes);
    final result = ByteData(count * target.bytesPerFrame);
    for (var index = 0; index < count; index++) {
      final offset =
          (sourceFrame(frame + index) - first) * format.bytesPerFrame;
      for (var channel = 0; channel < target.channels; channel++) {
        final sample = data.getInt16(
          offset + math.min(channel, format.channels - 1) * 2,
          Endian.little,
        );
        result.setInt16(
          index * target.bytesPerFrame + channel * 2,
          sample,
          Endian.little,
        );
      }
    }
    await output.writeFrom(result.buffer.asUint8List());
  }
}
