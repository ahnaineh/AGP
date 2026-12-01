import 'dart:io';
import 'dart:math';

import 'package:agp_media/agp_media.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:agp_transcription/agp_transcription.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'desktop_transcription_engines.dart';

typedef TranscriptionProgress = ({
  int completed,
  int total,
  int resumed,
  int segments,
});

typedef SavedCapture = ({
  String id,
  DateTime startedAt,
  int available,
  int unavailable,
  int gaps,
});

final class DesktopTranscriptionController extends ChangeNotifier {
  DesktopTranscriptionController({
    required this.memory,
    required this.mediaRoot,
    required this.inspectMedia,
    required this.engines,
    this.runSourceBatch,
    this.onWindowSaved,
  });

  final MemoryStore memory;
  final Directory mediaRoot;
  final Future<MediaCatalog?> Function() inspectMedia;
  final DesktopTranscriptionRegistry engines;
  final Future<void> Function(Future<void> Function())? runSourceBatch;

  final Future<void> Function(String sourceId, int revision)? onWindowSaved;

  Future<void>? _running;
  bool get isRunning => _running != null;
  bool _stop = false;
  String? _activeCapture;
  bool get stopping => _stop;
  TranscriptionProgress? progress;

  static String _windowFingerprint(RecoveryEntry entry, int start, int end) =>
      transcriptionDigest([
        entry.spec.toJson(),
        entry.sha256,
        entry.frames,
        start,
        end,
      ]);

  Future<List<SavedCapture>> recordings({
    bool unfinishedWhisper = false,
  }) async {
    final catalog = await inspectMedia();
    if (catalog == null) return [];
    final recordings = <SavedCapture>[];
    for (final session
        in catalog.segments.map((e) => e.spec.sessionId).toSet()) {
      final startedAt = _startedAt(session);
      if (startedAt == null || await memory.isMeetingDeleted(session)) continue;
      final entries = catalog.segments.where(
        (e) => e.spec.sessionId == session,
      );
      final available = entries.where(_available).length;
      if (available == 0) continue;
      if (unfinishedWhisper) {
        var completed = 0;
        var pending = 0;
        var changed = false;
        for (final entry in entries.where(_available)) {
          for (final (start, end) in _windows(entry)) {
            try {
              final receipt = await memory.readCaptureWindow(
                '${entry.spec.identity}/$start',
                _windowFingerprint(entry, start, end),
              );
              if (receipt == null) {
                pending++;
              } else {
                completed++;
              }
            } on MemoryException {
              changed = true;
              break;
            }
          }
          if (changed) break;
        }
        if (changed || completed == 0 || pending == 0) continue;
      }
      recordings.add((
        id: session,
        startedAt: startedAt,
        available: available,
        unavailable: entries.length - available,
        gaps:
            entries.fold(0, (count, e) => count + e.spec.gaps.length) +
            catalog.tracks
                .where((t) => t.sessionId == session && t.gap != null)
                .length,
      ));
    }
    return recordings..sort((a, b) => b.startedAt.compareTo(a.startedAt));
  }

  Future<void> transcribe(
    String captureId,
    DesktopTranscriptionSelection selection, {
    bool resumeOnly = false,
  }) {
    if (isRunning) throw StateError('Local transcription is already running.');
    _stop = false;
    progress = null;
    final selected = (
      engineId: selection.engineId,
      modelId: selection.modelId,
      language: selection.language,
      options: Map<String, String>.unmodifiable(selection.options),
    );
    _activeCapture = captureId;
    Future<void> save() => _transcribe(captureId, selected, resumeOnly);
    final run = (runSourceBatch?.call(save) ?? save()).whenComplete(() {
      _running = null;
      _activeCapture = null;
      _stop = false;
      notifyListeners();
    });
    _running = run;
    notifyListeners();
    return run;
  }

  void stopMeeting(String id) {
    if (_activeCapture == id) requestStop();
  }

  void requestStop() {
    if (!isRunning || _stop) return;
    _stop = true;
    notifyListeners();
  }

  Future<void> stopAndWait() async {
    requestStop();
    try {
      await _running;
    } catch (_) {
      // The caller that started the run receives its error.
    }
  }

  Future<void> _transcribe(
    String captureId,
    DesktopTranscriptionSelection selection,
    bool resumeOnly,
  ) async {
    final startedAt = _startedAt(captureId);
    if (await memory.isMeetingDeleted(captureId)) {
      throw StateError('This meeting was deleted.');
    }
    final catalog = await inspectMedia();
    if (_stop) return;
    final entries =
        catalog?.segments
            .where((e) => e.spec.sessionId == captureId && _available(e))
            .toList() ??
        [];
    if (startedAt == null || entries.isEmpty) {
      throw ArgumentError('Choose a recording with finalized WAV files.');
    }
    entries.sort((a, b) {
      final left = a.spec;
      final right = b.spec;
      final track = left.trackId.compareTo(right.trackId);
      if (track != 0) return track;
      final epoch = left.epochId.compareTo(right.epochId);
      return epoch != 0 ? epoch : left.startFrame.compareTo(right.startFrame);
    });

    final prepared = await engines.prepare(selection);
    final binding = prepared.binding;
    final decoder = prepared.checkpoint;
    if (_stop) return;
    final meeting = Meeting(
      id: captureId,
      title: 'Recording • ${startedAt.toIso8601String()}',
      startedAt: startedAt,
      timezone: 'UTC',
    );
    final hasCheckpoint = await memory.checkCaptureTranscription(
      captureId,
      decoder,
    );
    if (resumeOnly && !hasCheckpoint) {
      throw const TranscriptionException(
        TranscriptionFailure.configuration,
        'This recording has no legacy Whisper checkpoint. Use a provider with diarization.',
      );
    }
    if (_stop) return;

    final adapter = binding.adapter;
    final service = TranscriptionService([adapter]);
    final root = await mediaRoot.resolveSymbolicLinks();
    final total = entries.fold(
      0,
      (count, entry) => count + _windows(entry).length,
    );
    var completed = 0;
    var resumed = 0;
    var segments = 0;
    progress = (
      completed: completed,
      total: total,
      resumed: resumed,
      segments: segments,
    );
    notifyListeners();

    for (final entry in entries) {
      if (_stop) break;
      final spec = entry.spec;
      final rate = spec.format.sampleRate;
      RandomAccessFile? pcm;
      TranscriptionFileIdentity? audio;
      try {
        for (final (start, end) in _windows(entry)) {
          if (_stop) break;
          final windowId = '${spec.identity}/$start';
          final fingerprint = _windowFingerprint(entry, start, end);
          await binding.checkConfiguration?.call();
          var receipt = await memory.readCaptureWindow(windowId, fingerprint);
          if (receipt != null) {
            // A concurrent writer may have committed since the initial check.
            await memory.checkCaptureTranscription(captureId, decoder);
            resumed++;
          } else {
            if (_stop) break;
            if (pcm == null) {
              final path = p.joinAll([
                root,
                ...p.posix.split(spec.relativePath),
              ]);
              final file = File(path);
              if (!p.equals(path, await file.resolveSymbolicLinks())) {
                throw const FormatException('The saved audio path changed.');
              }
              audio = await TranscriptionFileIdentity.read(file);
              if (audio.digest != entry.sha256 ||
                  await file.length() !=
                      44 + entry.frames! * spec.format.bytesPerFrame) {
                throw const FormatException(
                  'The saved audio changed. Inspect saved media.',
                );
              }
              pcm = await file.open();
            }
            final wav = await _readWindow(pcm, spec, start, end);
            await binding.checkConfiguration?.call();
            await audio!.check();
            if (_stop) break;
            final window = await service.finalizeWindow(
              TranscriptionRequest(
                model: prepared.model,
                audioId: spec.identity,
                windowId: windowId,
                language: selection.language,
                openWav: () => Stream.value(wav),
              ),
            );
            await binding.checkConfiguration?.call();
            await audio.check();
            final durationMs =
                (wav.length - 44) * 1000 ~/ (transcriptionSampleRate * 2);
            if (window.segments.any((segment) => segment.endMs > durationMs)) {
              throw const TranscriptionException(
                TranscriptionFailure.invalidResult,
                'The engine returned a timestamp outside the audio window.',
              );
            }
            final baseMs = (start * 1000 + rate - 1) ~/ rate;
            final ingestedAt = DateTime.now().toUtc();
            receipt = await memory.commitCaptureWindow(
              meeting: meeting,
              decoder: decoder,
              windowId: windowId,
              fingerprint: fingerprint,
              segments: [
                for (final segment in window.segments)
                  SourceInput(
                    eventId: 'asr-ingest/$windowId/${segment.ordinal}',
                    sourceId: 'asr/$windowId/${segment.ordinal}',
                    revision: 1,
                    kind: SourceKind.transcript,
                    content: segment.text,
                    recordedAt: startedAt,
                    ingestedAt: ingestedAt,
                    finalized: true,
                    meetingId: meeting.id,
                    startMs: baseMs + segment.startMs,
                    endMs: baseMs + segment.endMs,
                  ),
              ],
            );
          }
          completed++;
          segments += receipt.changedRevisions.length;
          progress = (
            completed: completed,
            total: total,
            resumed: resumed,
            segments: segments,
          );
          notifyListeners();
          if (onWindowSaved case final onSaved?) {
            final sourceIds = receipt.changedRevisions.keys.toList()..sort();
            if (sourceIds.firstOrNull case final sourceId?) {
              await onSaved(sourceId, receipt.changedRevisions[sourceId]!);
            }
          }
        }
      } finally {
        await pcm?.close();
      }
    }
  }

  static DateTime? _startedAt(String id) {
    final micros = _captureMicros(id);
    return micros == null
        ? null
        : DateTime.fromMicrosecondsSinceEpoch(micros, isUtc: true);
  }

  static bool _available(RecoveryEntry e) =>
      e.isPlayable && (e.frames ?? 0) > 0 && e.sha256 != null;

  static Iterable<(int, int)> _windows(RecoveryEntry e) sync* {
    final spec = e.spec;
    final limit = spec.startFrame + e.frames!;
    final ends = {
      for (final gap in spec.gaps)
        if (gap.beforeFrame > spec.startFrame && gap.beforeFrame < limit)
          gap.beforeFrame,
      limit,
    }.toList()..sort();
    var start = spec.startFrame;
    for (final boundary in ends) {
      while (start < boundary) {
        final end = min(
          boundary,
          start + transcriptionWindowSeconds * spec.format.sampleRate,
        );
        yield (start, end);
        start = end;
      }
    }
  }
}

/// Bound both source reads and 16 kHz PCM buffers to a single window. For
/// downsampling, average source frames in each output bin after downmixing.
Future<Uint8List> _readWindow(
  RandomAccessFile pcm,
  SegmentSpec spec,
  int start,
  int end,
) async {
  const targetRate = transcriptionSampleRate;
  final format = spec.format;
  final frames = end - start;
  final byteCount = frames * format.bytesPerFrame;
  await pcm.setPosition(44 + (start - spec.startFrame) * format.bytesPerFrame);
  final bytes = await pcm.read(byteCount);
  if (bytes.length != byteCount) {
    throw const FormatException('The finalized WAV ended unexpectedly.');
  }
  final input = ByteData.sublistView(bytes);
  final samples = max(1, frames * targetRate ~/ format.sampleRate);
  final data = ByteData(44 + samples * 2);
  void tag(int offset, String value) =>
      data.buffer.asUint8List().setAll(offset, value.codeUnits);
  void short(int offset, int value) =>
      data.setUint16(offset, value, Endian.little);
  void word(int offset, int value) =>
      data.setUint32(offset, value, Endian.little);

  tag(0, 'RIFF');
  word(4, 36 + samples * 2);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  word(16, 16);
  short(20, 1);
  short(22, 1);
  word(24, targetRate);
  word(28, targetRate * 2);
  short(32, 2);
  short(34, 16);
  tag(36, 'data');
  word(40, samples * 2);
  for (var i = 0; i < samples; i++) {
    final first = i * format.sampleRate ~/ targetRate;
    final after = max(first + 1, (i + 1) * format.sampleRate ~/ targetRate);
    var sum = 0;
    for (var frame = first; frame < after && frame < frames; frame++) {
      final offset = frame * format.bytesPerFrame;
      for (var channel = 0; channel < format.channels; channel++) {
        sum += input.getInt16(offset + channel * 2, Endian.little);
      }
    }
    final count = (min(after, frames) - first) * format.channels;
    data.setInt16(44 + i * 2, sum ~/ count, Endian.little);
  }
  return data.buffer.asUint8List();
}

bool _isAsciiDigit(int code) => code >= 0x30 && code <= 0x39;

bool _isLowerHexDigit(int code) =>
    (code >= 0x30 && code <= 0x39) || (code >= 0x61 && code <= 0x66);

int? _captureMicros(String id) {
  const prefix = 'capture-';
  if (!id.startsWith(prefix)) return null;
  final separator = id.indexOf('-', prefix.length);
  if (separator <= prefix.length || separator == id.length - 1) return null;
  final micros = id.substring(prefix.length, separator);
  if (!micros.codeUnits.every(_isAsciiDigit) ||
      !id.codeUnits.skip(separator + 1).every(_isLowerHexDigit)) {
    return null;
  }
  return int.tryParse(micros);
}
