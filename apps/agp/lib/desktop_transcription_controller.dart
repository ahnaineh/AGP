import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:agp_media/agp_media.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:agp_transcription/agp_transcription.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

typedef LocalWhisperSelection = ({
  String executable,
  String weights,
  SpeechLanguage language,
});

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
    WhisperTransport Function(String executable, String weights)? transport,
  }) : _transport = transport ?? _localTransport;

  final MemoryStore memory;
  final Directory mediaRoot;
  final Future<MediaCatalog?> Function() inspectMedia;
  final WhisperTransport Function(String executable, String weights) _transport;

  Future<void>? _running;
  bool get isRunning => _running != null;
  bool _stop = false;
  bool get stopping => _stop;
  TranscriptionProgress? progress;

  static const _windowSeconds = 25;
  static const _decoderVersion = 'agp-pcm16-window-v1';
  static final _sessionId = RegExp(r'^capture-(\d+)-[a-f0-9]+$');

  Future<List<SavedCapture>> recordings() async {
    final catalog = await inspectMedia();
    if (catalog == null) return [];
    final recordings = <SavedCapture>[];
    for (final session
        in catalog.segments.map((e) => e.spec.sessionId).toSet()) {
      final startedAt = _startedAt(session);
      if (startedAt == null) continue;
      final entries = catalog.segments.where(
        (e) => e.spec.sessionId == session,
      );
      final available = entries.where(_available).length;
      if (available == 0) continue;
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

  Future<void> transcribe(String captureId, LocalWhisperSelection selection) {
    if (isRunning) throw StateError('Local transcription is already running.');
    _stop = false;
    progress = null;
    final run = _transcribe(captureId, selection).whenComplete(() {
      _running = null;
      _stop = false;
      notifyListeners();
    });
    _running = run;
    notifyListeners();
    return run;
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
    LocalWhisperSelection selection,
  ) async {
    final startedAt = _startedAt(captureId);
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

    final executable = await _selectedFile(selection.executable);
    if (_stop) return;
    final weights = await _selectedFile(selection.weights);
    final decoder = _digest([
      _decoderVersion,
      _windowSeconds,
      executable.digest,
      weights.digest,
      selection.language.code,
    ]);
    final meeting = Meeting(
      id: captureId,
      title: 'Recording • ${startedAt.toIso8601String()}',
      startedAt: startedAt,
      timezone: 'UTC',
    );
    await memory.checkCaptureTranscription(captureId, decoder);
    if (_stop) return;

    final adapter = WhisperTranscriptionAdapter(
      transport: _transport(executable.file.path, weights.file.path),
      modelId: 'whisper.cpp/multilingual',
      modelRevision: decoder,
      requireMultilingual: true,
      maxAudioBytes: 44 + _windowSeconds * 16000 * 2,
    );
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
      _FileIdentity? audio;
      try {
        for (final (start, end) in _windows(entry)) {
          if (_stop) break;
          final windowId = '${spec.identity}/$start';
          final fingerprint = _digest([
            spec.toJson(),
            entry.sha256,
            entry.frames,
            start,
            end,
          ]);
          var receipt = await memory.readCaptureWindow(windowId, fingerprint);
          if (receipt != null) {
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
              audio = await _FileIdentity.read(file);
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
            await executable.check();
            await weights.check();
            await audio!.check();
            if (_stop) break;
            final window = await service.finalizeWindow(
              TranscriptionRequest(
                model: adapter.model,
                audioId: spec.identity,
                windowId: windowId,
                language: selection.language,
                openWav: () => Stream.value(wav),
              ),
            );
            await executable.check();
            await weights.check();
            await audio.check();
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
        }
      } finally {
        await pcm?.close();
      }
    }
  }

  static DateTime? _startedAt(String id) {
    final match = _sessionId.firstMatch(id);
    final micros = int.tryParse(match?[1] ?? '');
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
          start + _windowSeconds * spec.format.sampleRate,
        );
        yield (start, end);
        start = end;
      }
    }
  }
}

WhisperTransport _localTransport(String executable, String weights) =>
    WhisperCliTransport(executablePath: executable, modelPath: weights);

String _digest(List<Object?> values) =>
    sha256.convert(utf8.encode(jsonEncode(values))).toString();

Future<_FileIdentity> _selectedFile(String path) async {
  if (!p.isAbsolute(path)) {
    throw ArgumentError(
      'Select an installed Whisper executable and weights file.',
    );
  }
  final file = File(await File(path).resolveSymbolicLinks());
  return _FileIdentity.read(file);
}

final class _FileIdentity {
  _FileIdentity(this.file, this.stat, this.digest);

  final File file;
  final FileStat stat;
  final String digest;

  static Future<_FileIdentity> read(File file) async {
    final stat = await file.stat();
    if (stat.type != FileSystemEntityType.file || stat.size == 0) {
      throw const FormatException('Select existing, nonempty local files.');
    }
    final digest = await sha256.bind(file.openRead()).first;
    final identity = _FileIdentity(file, stat, digest.toString());
    await identity.check();
    return identity;
  }

  Future<void> check() async {
    final latest = await file.stat();
    if (latest.type != stat.type ||
        latest.size != stat.size ||
        latest.modified != stat.modified ||
        latest.changed != stat.changed) {
      throw const FormatException(
        'A selected file changed during transcription.',
      );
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
  const targetRate = 16000;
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
