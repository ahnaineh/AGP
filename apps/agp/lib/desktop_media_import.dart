import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:agp_media/agp_media.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'desktop_heads_up.dart';
import 'desktop_speech_profiles.dart';
import 'desktop_speech_provider.dart';
import 'desktop_speech_run.dart';
import 'desktop_speech_scratch.dart';

/// What a picked import file holds, by its extension.
enum MeetingImportKind { text, subtitles, media }

const textImportExtensions = ['txt'];
const subtitleImportExtensions = ['srt', 'vtt'];
const mediaImportExtensions = [
  'wav',
  'mp3',
  'm4a',
  'ogg',
  'opus',
  'flac',
  'webm',
  'mp4',
];

MeetingImportKind? meetingImportKind(String name) {
  final extension = p.extension(name).toLowerCase().replaceFirst('.', '');
  if (textImportExtensions.contains(extension)) return MeetingImportKind.text;
  if (subtitleImportExtensions.contains(extension)) {
    return MeetingImportKind.subtitles;
  }
  if (mediaImportExtensions.contains(extension)) return MeetingImportKind.media;
  return null;
}

/// The meeting title a file name suggests: its name without the extension.
String importTitle(String name) {
  final base = p.basenameWithoutExtension(name).replaceAll('_', ' ').trim();
  return base.isEmpty ? name : base;
}

/// Imported audio is stored as 16 kHz mono PCM16, the rate speech engines use.
const importSampleRate = 16000;

/// Each stored WAV holds at most five minutes (9.6 MB), well inside every
/// engine's upload limit (OpenRouter's is 24 MiB).
const importSegmentFrames = importSampleRate * 300;

/// The longest audio Duo imports: eight hours.
const maxImportFrames = importSampleRate * 60 * 60 * 8;

/// A problem the person can act on, worded for them.
final class MediaImportFailure implements Exception {
  const MediaImportFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Turns a media file into a PCM WAV that [WavNormalizer] can read.
abstract interface class MediaDecoder {
  /// A short name for status lines, such as "Windows Media Foundation".
  String get label;

  /// Writes a PCM or float WAV of [input] to [output]. Throws
  /// [MediaImportFailure] when this decoder cannot read the file.
  Future<void> decode(File input, File output);
}

/// Decodes with Windows Media Foundation in the app's native runner.
///
/// Built into Windows 10 and 11: WAV, MP3, M4A/AAC, MP4 and FLAC. OGG, Opus
/// and WebM need Microsoft's free Web Media Extensions.
final class WindowsMediaDecoder implements MediaDecoder {
  const WindowsMediaDecoder({
    this.channel = const MethodChannel('org.agp.notebook/media_decode'),
  });

  final MethodChannel channel;

  @override
  String get label => 'Windows Media Foundation';

  @override
  Future<void> decode(File input, File output) async {
    try {
      await channel.invokeMethod<Object?>('decode', {
        'input': input.absolute.path,
        'output': output.absolute.path,
        'sampleRate': importSampleRate,
      });
    } on PlatformException catch (error) {
      throw MediaImportFailure(switch (error.code) {
        'unsupported' =>
          'Windows cannot decode ${p.extension(input.path)} files on this PC.',
        'noAudio' => 'This file has no audio track.',
        'cancelled' => 'Import stopped.',
        _ => 'Windows could not read this file (${error.code}).',
      });
    } on MissingPluginException {
      throw const MediaImportFailure(
        'Windows media decoding is not available in this build.',
      );
    }
  }
}

/// Decodes with an ffmpeg found on PATH.
final class FfmpegDecoder implements MediaDecoder {
  FfmpegDecoder(this.executable);

  final String executable;

  @override
  String get label => 'ffmpeg';

  /// Finds ffmpeg on PATH, or returns null.
  static Future<FfmpegDecoder?> find({String executable = 'ffmpeg'}) async {
    try {
      final result = await Process.run(executable, const [
        '-hide_banner',
        '-version',
      ]).timeout(const Duration(seconds: 5));
      return result.exitCode == 0 ? FfmpegDecoder(executable) : null;
    } on ProcessException {
      return null;
    } on TimeoutException {
      return null;
    }
  }

  @override
  Future<void> decode(File input, File output) async {
    final result = await Process.run(executable, [
      '-nostdin',
      '-hide_banner',
      '-loglevel',
      'error',
      '-y',
      '-i',
      input.absolute.path,
      '-vn',
      '-ac',
      '1',
      '-ar',
      '$importSampleRate',
      '-c:a',
      'pcm_s16le',
      '-f',
      'wav',
      output.absolute.path,
    ]);
    if (result.exitCode != 0) {
      final detail = '${result.stderr}'.trim().split('\n').lastOrNull ?? '';
      throw MediaImportFailure(
        detail.contains('does not contain any stream') ||
                detail.contains('Output file #0 does not contain')
            ? 'This file has no audio track.'
            : 'ffmpeg could not read this file.',
      );
    }
  }
}

/// Picks decoders for this platform: WAV is always read directly; other
/// formats use Media Foundation on Windows, then ffmpeg if installed.
final class MediaDecoders {
  MediaDecoders({
    this.platformDecoder,
    this.findFfmpeg = FfmpegDecoder.find,
    this.isWindows = false,
  });

  /// The app's decoders for the current platform.
  factory MediaDecoders.system() => MediaDecoders(
    platformDecoder: Platform.isWindows ? const WindowsMediaDecoder() : null,
    isWindows: Platform.isWindows,
  );

  final MediaDecoder? platformDecoder;
  final Future<MediaDecoder?> Function() findFfmpeg;
  final bool isWindows;

  /// Decoders to try for [file], in order. Empty for WAV: it needs none.
  Future<List<MediaDecoder>> forFile(File file) async {
    if (p.extension(file.path).toLowerCase() == '.wav') return const [];
    return [?platformDecoder, ?await findFfmpeg()];
  }

  /// What to tell the person when no decoder could read [extension].
  String missingDecoderMessage(String extension, {String? lastError}) {
    final ext = extension.toLowerCase();
    if (isWindows) {
      final needsExtensions = const ['.ogg', '.opus', '.webm'].contains(ext);
      return [
        ?lastError,
        if (needsExtensions)
          'Install Web Media Extensions from the Microsoft Store, or install '
              'ffmpeg and add it to PATH, then try again.'
        else
          'Install ffmpeg and add it to PATH, or convert the file to WAV or MP3.',
      ].join(' ');
    }
    return [
      ?lastError,
      'Duo reads WAV directly. For $ext files, install ffmpeg (for example '
          '"sudo apt install ffmpeg") and try again.',
    ].join(' ');
  }
}

/// Reads a WAV (PCM 8/16/24/32-bit or float, any channel count and rate)
/// and streams it out as 16 kHz mono PCM16 chunks.
final class WavNormalizer {
  WavNormalizer._(this._file, this.format, this._dataStart, this._dataBytes);

  final RandomAccessFile _file;
  final ({int tag, int channels, int sampleRate, int bits}) format;
  final int _dataStart;
  final int _dataBytes;

  int get _bytesPerSample => format.bits ~/ 8;
  int get _blockAlign => _bytesPerSample * format.channels;

  /// Source frames in the data chunk.
  int get frames => _dataBytes ~/ _blockAlign;

  /// Frames after conversion to [importSampleRate].
  int get outputFrames =>
      (frames * importSampleRate / format.sampleRate).ceil();

  Duration get duration =>
      Duration(microseconds: frames * 1000000 ~/ format.sampleRate);

  static Future<WavNormalizer> open(File file) async {
    final handle = await file.open();
    try {
      final length = await handle.length();
      final riff = await handle.read(12);
      if (riff.length < 12 ||
          String.fromCharCodes(riff.sublist(0, 4)) != 'RIFF' ||
          String.fromCharCodes(riff.sublist(8, 12)) != 'WAVE') {
        throw const MediaImportFailure('This is not a readable WAV file.');
      }
      ({int tag, int channels, int sampleRate, int bits})? format;
      var position = 12;
      while (position + 8 <= length) {
        await handle.setPosition(position);
        final header = await handle.read(8);
        if (header.length < 8) break;
        final id = String.fromCharCodes(header.sublist(0, 4));
        var size = ByteData.sublistView(header).getUint32(4, Endian.little);
        final body = position + 8;
        if (id == 'fmt ') {
          final fmt = ByteData.sublistView(
            await handle.read(math.min(size, 40)),
          );
          if (fmt.lengthInBytes < 16) break;
          var tag = fmt.getUint16(0, Endian.little);
          if (tag == 0xfffe && fmt.lengthInBytes >= 26) {
            tag = fmt.getUint16(24, Endian.little);
          }
          format = (
            tag: tag,
            channels: fmt.getUint16(2, Endian.little),
            sampleRate: fmt.getUint32(4, Endian.little),
            bits: fmt.getUint16(14, Endian.little),
          );
        } else if (id == 'data') {
          if (format == null) break;
          // Streaming writers leave the size at 0 or 0xFFFFFFFF.
          if (size == 0 || size == 0xffffffff || body + size > length) {
            size = length - body;
          }
          final valid =
              (format.tag == 1 &&
                  const [8, 16, 24, 32].contains(format.bits)) ||
              (format.tag == 3 && const [32, 64].contains(format.bits));
          if (!valid ||
              format.channels < 1 ||
              format.channels > 32 ||
              format.sampleRate < 1000 ||
              format.sampleRate > 384000) {
            throw const MediaImportFailure(
              'This WAV uses an audio encoding Duo cannot read.',
            );
          }
          return WavNormalizer._(handle, format, body, size);
        }
        position = body + size + (size.isOdd ? 1 : 0);
      }
      throw const MediaImportFailure('This WAV file has no audio data.');
    } catch (_) {
      await handle.close();
      rethrow;
    }
  }

  /// Emits 16 kHz mono PCM16 in chunks of whole frames, at most [chunkFrames].
  Stream<Uint8List> pcm({int chunkFrames = 32768}) async* {
    final resampler = _Resampler(format.sampleRate, importSampleRate);
    await _file.setPosition(_dataStart);
    var remaining = frames * _blockAlign;
    final readSize = 8192 * _blockAlign;
    while (remaining > 0) {
      final bytes = await _file.read(math.min(readSize, remaining));
      if (bytes.isEmpty) break;
      final usable = bytes.length - bytes.length % _blockAlign;
      remaining -= bytes.length;
      final mono = _mono(bytes, usable);
      final out = resampler.add(mono);
      for (var i = 0; i < out.length; i += chunkFrames) {
        yield _pcm16(out, i, math.min(out.length, i + chunkFrames));
      }
      if (usable < bytes.length) break;
    }
    final tail = resampler.finish();
    if (tail.isNotEmpty) yield _pcm16(tail, 0, tail.length);
  }

  Float64List _mono(Uint8List bytes, int usable) {
    final view = ByteData.sublistView(bytes);
    final channels = format.channels;
    final size = _bytesPerSample;
    final out = Float64List(usable ~/ _blockAlign);
    for (var frame = 0; frame < out.length; frame++) {
      var sum = 0.0;
      final base = frame * _blockAlign;
      for (var c = 0; c < channels; c++) {
        final at = base + c * size;
        sum += switch ((format.tag, format.bits)) {
          (1, 8) => (view.getUint8(at) - 128) / 128,
          (1, 16) => view.getInt16(at, Endian.little) / 32768,
          (1, 24) =>
            ((view.getUint8(at) |
                    view.getUint8(at + 1) << 8 |
                    view.getInt8(at + 2) << 16)) /
                8388608,
          (1, 32) => view.getInt32(at, Endian.little) / 2147483648,
          (3, 32) => view.getFloat32(at, Endian.little),
          _ => view.getFloat64(at, Endian.little),
        };
      }
      out[frame] = sum / channels;
    }
    return out;
  }

  static Uint8List _pcm16(Float64List samples, int from, int to) {
    final out = ByteData((to - from) * 2);
    for (var i = from; i < to; i++) {
      final value = (samples[i] * 32768).round().clamp(-32768, 32767);
      out.setInt16((i - from) * 2, value, Endian.little);
    }
    return out.buffer.asUint8List();
  }

  Future<void> close() => _file.close();
}

/// Streaming sample-rate conversion: a box low-pass when shrinking, then
/// linear interpolation. Good enough for speech recognition.
final class _Resampler {
  _Resampler(this.from, this.to)
    : _step = from / to,
      _window = from > to ? (from / to).ceil() : 1;

  final int from, to;
  final double _step;
  final int _window;
  final _history = <double>[];
  double _sum = 0;

  // Filtered samples not yet consumed, and the absolute index of the first.
  var _buffer = Float64List(0);
  var _base = 0;

  // Output samples so far. The next one is read at absolute input position
  // `_produced * _step`, computed fresh so rounding never accumulates.
  var _produced = 0;
  double get _position => _produced * _step;

  Float64List add(Float64List samples) {
    final filtered = Float64List(samples.length);
    for (var i = 0; i < samples.length; i++) {
      if (_window == 1) {
        filtered[i] = samples[i];
        continue;
      }
      _history.add(samples[i]);
      _sum += samples[i];
      if (_history.length > _window) _sum -= _history.removeAt(0);
      filtered[i] = _sum / _history.length;
    }
    if (from == to) return filtered;
    _buffer = Float64List.fromList([..._buffer, ...filtered]);
    return _drain(last: false);
  }

  Float64List finish() => from == to ? Float64List(0) : _drain(last: true);

  Float64List _drain({required bool last}) {
    final out = <double>[];
    final end = _base + _buffer.length;
    while (true) {
      final index = _position.floor();
      if (index + 1 >= end) {
        if (last && index < end && index >= _base) {
          out.add(_buffer[index - _base]);
          _produced++;
          continue;
        }
        break;
      }
      final fraction = _position - index;
      final a = _buffer[index - _base], b = _buffer[index + 1 - _base];
      out.add(a + (b - a) * fraction);
      _produced++;
    }
    // Drop only input before the next read position, and advance the base by
    // exactly the frames dropped. The next position may lie past this chunk;
    // it stays absolute, so the next chunk is read from the right place.
    final drop = (_position.floor() - _base).clamp(0, _buffer.length);
    _buffer = Float64List.fromList(Float64List.sublistView(_buffer, drop));
    _base += drop;
    return Float64List.fromList(out);
  }
}

/// Stage of an audio import, for the progress line.
enum MediaImportStage { decoding, transcribing }

/// Decodes [source] into 16 kHz mono PCM chunks for [write].
///
/// WAV is read directly. Other formats go through [decoders] into a WAV in
/// [scratch] first. Returns the number of frames written.
Future<int> decodeMediaForImport(
  File source,
  Directory scratch,
  MediaDecoders decoders,
  Future<void> Function(Uint8List pcm) write, {
  void Function(String decoder)? onDecoder,
  bool Function()? cancelled,
}) async {
  var wav = source;
  if (p.extension(source.path).toLowerCase() != '.wav') {
    final tried = await decoders.forFile(source);
    String? lastError;
    File? decoded;
    for (final decoder in tried) {
      if (cancelled?.call() ?? false) {
        throw const MediaImportFailure('Import stopped.');
      }
      onDecoder?.call(decoder.label);
      final output = File(p.join(scratch.path, 'decoded.wav'));
      try {
        await decoder.decode(source, output);
        decoded = output;
        break;
      } on MediaImportFailure catch (error) {
        lastError = error.message;
        if (await output.exists()) await output.delete();
      }
    }
    if (decoded == null) {
      throw MediaImportFailure(
        decoders.missingDecoderMessage(
          p.extension(source.path),
          lastError: lastError,
        ),
      );
    }
    wav = decoded;
  }
  final normalizer = await WavNormalizer.open(wav);
  try {
    if (normalizer.outputFrames > maxImportFrames) {
      throw const MediaImportFailure('Duo imports up to 8 hours of audio.');
    }
    var frames = 0;
    await for (final chunk in normalizer.pcm()) {
      if (cancelled?.call() ?? false) {
        throw const MediaImportFailure('Import stopped.');
      }
      frames += chunk.length ~/ 2;
      await write(chunk);
    }
    if (frames == 0) {
      throw const MediaImportFailure('This file has no audio.');
    }
    return frames;
  } finally {
    await normalizer.close();
  }
}

/// The track name imported audio is saved under.
const importedTrackId = importedTranscriptTrack;

/// A new recording ID in the capture format, so imported audio sorts, retains
/// and resets with Duo's own recordings.
String newImportedRecordingId(DateTime startedAt) =>
    'capture-${startedAt.toUtc().microsecondsSinceEpoch}-'
    '${math.Random.secure().nextInt(1 << 32).toRadixString(16)}';

/// Saves 16 kHz mono PCM from [decode] into [library] as recording [id], in
/// five-minute WAV segments. On failure every written file is removed.
///
/// Returns the saved frame and segment counts.
Future<({int frames, int segments})> saveImportedAudio(
  MediaLibrary library,
  String id,
  Future<int> Function(Future<void> Function(Uint8List pcm) write) decode,
) async {
  final format = PcmFormat(sampleRate: importSampleRate, channels: 1);
  SegmentSpec segment(int index, int startFrame) => SegmentSpec(
    sessionId: id,
    trackId: importedTrackId,
    epochId: 'initial',
    segmentId: 'part-$index',
    relativePath: '$id/$importedTrackId/part-$index.wav',
    format: format,
    startFrame: startFrame,
    maxFrames: importSegmentFrames,
  );
  final initial = segment(1, 0);
  await library.beginTrack(initial);
  var index = 1;
  var saved = 0;
  var inSegment = 0;
  SegmentWriter? writer;
  try {
    Future<void> write(Uint8List pcm) async {
      var offset = 0;
      while (offset < pcm.length) {
        writer ??= await library.begin(
          index == 1 ? initial : segment(index, saved),
        );
        final room = (importSegmentFrames - inSegment) * 2;
        // The media library takes at most 1 MiB per write.
        final take = math.min(math.min(room, pcm.length - offset), 1024 * 1024);
        await writer!.write(Uint8List.sublistView(pcm, offset, offset + take));
        offset += take;
        inSegment += take ~/ 2;
        if (inSegment == importSegmentFrames) {
          await writer!.finalize();
          writer = null;
          saved += inSegment;
          inSegment = 0;
          index++;
        }
      }
    }

    await decode(write);
    if (writer case final open?) {
      await open.finalize();
      writer = null;
      saved += inSegment;
    } else {
      index--;
    }
    await library.endTrack(initial);
    return (frames: saved, segments: index);
  } catch (error) {
    await writer?.abandon();
    try {
      await library.endTrack(initial, interruption: 'importFailed');
      await library.deleteSession(id);
    } catch (_) {
      // The catalog keeps the reservation; restart recovery cleans it up.
    }
    rethrow;
  }
}

/// Saves audio PCM as a recording and returns its ID; see
/// `DesktopCaptureHost.importAudio`.
typedef SaveImportedAudio = Future<String> Function(
  Future<int> Function(Future<void> Function(Uint8List pcm) write) decode,
);

/// Turns an audio or video file into a transcribed meeting: decode, save in
/// the workspace media library, then run the chosen batch engine.
final class MeetingMediaImport {
  MeetingMediaImport({
    required this.saveAudio,
    required this.speech,
    MediaDecoders? decoders,
    this.onSettings,
  }) : decoders = decoders ?? MediaDecoders.system();

  final SaveImportedAudio saveAudio;
  final DesktopSpeechRun speech;
  final MediaDecoders decoders;

  /// Opens Settings → Connections to pick a transcription engine.
  final VoidCallback? onSettings;

  DesktopSpeechProfiles get profiles => speech.profiles;

  /// The engine imports use, when one is ready.
  SpeechProfile? get engine {
    final provider = profiles.batchProvider;
    if (provider == null || !profiles.ready(provider)) return null;
    return profiles.profile(provider);
  }

  /// Where the audio goes, for the dialog: "on this device" or the service.
  String? get engineLabel {
    final profile = engine;
    if (profile == null) return null;
    if (profile.provider == SpeechProvider.openrouter) {
      return profiles.routerSession?.routeLabel ?? profile.provider.label;
    }
    return profile.provider.label;
  }

  /// Decodes, saves and transcribes [file]. Returns the recording ID, which
  /// is also the meeting ID. [onStage] reports progress.
  ///
  /// When saving succeeds and transcription fails, throws
  /// [MediaTranscriptionFailure] with the saved ID: the audio stays in Saved
  /// recordings to try again.
  Future<String> run(
    File file, {
    required String title,
    required void Function(MediaImportStage stage, String detail) onStage,
  }) async {
    final profile = engine;
    if (profile == null) {
      throw const MediaImportFailure(
        'Choose a transcription engine in Settings → Connections first.',
      );
    }
    if (speech.busy) {
      throw const MediaImportFailure('Wait for the current transcription.');
    }
    final router = profiles.routerSession;
    onStage(MediaImportStage.decoding, 'Reading ${p.basename(file.path)}…');
    final scratch = await createSpeechScratch(
      profiles.workspace,
      SpeechScratchKind.batch,
    );
    final String id;
    try {
      id = await saveAudio(
        (write) => decodeMediaForImport(
          file,
          scratch,
          decoders,
          (pcm) async {
            await write(pcm);
          },
          onDecoder: (label) =>
              onStage(MediaImportStage.decoding, 'Decoding with $label…'),
        ),
      );
    } finally {
      await releaseSpeechScratch(scratch, SpeechScratchKind.batch);
    }
    onStage(
      MediaImportStage.transcribing,
      'Transcribing with ${engineLabel ?? profile.provider.label}…',
    );
    void relay() {
      if (speech.status case final status?) {
        onStage(MediaImportStage.transcribing, status);
      }
    }

    speech.addListener(relay);
    try {
      await speech.batch(id, profile, approvedRouter: router, title: title);
    } on SpeechFailure catch (error) {
      throw MediaTranscriptionFailure(id, error.message);
    } catch (_) {
      throw MediaTranscriptionFailure(id, 'Transcription did not finish.');
    } finally {
      speech.removeListener(relay);
    }
    return id;
  }
}

/// Splits a meeting's timed transcript passages into Heads Up turns, each
/// small enough for one live turn. Word or cue timings set each piece's time;
/// passages without them keep the passage's range.
List<FinalizedSpeechTurn> importedHeadsUpTurns(
  String meetingId,
  Iterable<SourceInput> sources,
) {
  final turns = <FinalizedSpeechTurn>[];
  final ordered =
      sources
          .where(
            (s) =>
                s.meetingId == meetingId &&
                s.kind == SourceKind.transcript &&
                s.startMs != null &&
                s.endMs! > s.startMs!,
          )
          .toList()
        ..sort((a, b) => a.startMs!.compareTo(b.startMs!));
  for (final source in ordered) {
    final speaker = source.speakerLabel ?? 'Unknown speaker';
    FinalizedSpeechTurn turn(String text, int start, int end) => (
      meetingId: meetingId,
      track: importedTrackId,
      epoch: 'initial',
      connection: 1,
      speaker: speaker,
      startMs: start,
      endMs: math.max(end, start + 1),
      text: text,
    );
    final text = source.content.trim();
    if (text.isEmpty) continue;
    if (liveSpeechTurnBytes(text) <= maxLiveSpeechTurnBytes) {
      turns.add(turn(text, source.startMs!, source.endMs!));
      continue;
    }
    final timings = source.wordTimings;
    if (timings.isEmpty) {
      // No timings: split on words and share the range evenly.
      final words = text.split(RegExp(r'\s+'));
      final pieces = <String>[];
      var piece = StringBuffer();
      for (final word in words) {
        final candidate = piece.isEmpty ? word : '$piece $word';
        if (piece.isNotEmpty &&
            liveSpeechTurnBytes(candidate) > maxLiveSpeechTurnBytes) {
          pieces.add(piece.toString());
          piece = StringBuffer(word);
        } else {
          piece = StringBuffer(candidate);
        }
      }
      if (piece.isNotEmpty) pieces.add(piece.toString());
      final span = source.endMs! - source.startMs!;
      for (final (i, piece) in pieces.indexed) {
        turns.add(
          turn(
            piece,
            source.startMs! + span * i ~/ pieces.length,
            source.startMs! + span * (i + 1) ~/ pieces.length,
          ),
        );
      }
      continue;
    }
    var first = 0;
    while (first < timings.length) {
      var last = first;
      while (last + 1 < timings.length &&
          liveSpeechTurnBytes(
                source.content.substring(
                  timings[first].startChar,
                  timings[last + 1].endChar,
                ),
              ) <=
              maxLiveSpeechTurnBytes) {
        last++;
      }
      final piece = source.content
          .substring(timings[first].startChar, timings[last].endChar)
          .trim();
      if (piece.isNotEmpty) {
        turns.add(turn(piece, timings[first].startMs, timings[last].endMs));
      }
      first = last + 1;
    }
  }
  return turns;
}

/// Runs Heads Up over an imported meeting's transcript. Skipped while a
/// recording is live, so the live meeting keeps Heads Up's attention.
/// Where Heads Up would send an imported transcript, or null when it would
/// not run. The import dialog names this route and asks before sending.
String? headsUpReviewRoute(DesktopHeadsUp headsUp) =>
    headsUp.enabled ? headsUp.connection()?.routeLabel : null;

Future<void> reviewImportedMeeting(
  DesktopHeadsUp headsUp,
  MemoryStore memory,
  String meetingId, {
  bool recording = false,
}) async {
  if (recording) return;
  try {
    final sources = <SourceInput>[];
    for (var offset = 0; ; offset += 100) {
      final page = await memory.listSources(
        meetingId: meetingId,
        offset: offset,
      );
      sources.addAll(page.map((row) => row.input));
      if (page.length < 100) break;
    }
    final meeting = await memory.readMeeting(meetingId);
    await headsUp.reviewTranscript(
      importedHeadsUpTurns(meetingId, sources),
      frameZeroAt: meeting?.startedAt,
    );
  } catch (_) {
    // Heads Up is a bonus here: the meeting is already imported.
  }
}

/// The audio was saved but not transcribed.
final class MediaTranscriptionFailure extends MediaImportFailure {
  const MediaTranscriptionFailure(this.recordingId, String reason)
    : super(reason);
  final String recordingId;
}

/// A tiny WAV writer for tests and fixtures: mono or stereo PCM16.
@visibleForTesting
Uint8List pcm16Wav(
  List<int> samples, {
  int sampleRate = 8000,
  int channels = 1,
}) {
  final data = ByteData(samples.length * 2);
  for (final (i, sample) in samples.indexed) {
    data.setInt16(i * 2, sample, Endian.little);
  }
  final header = ByteData(44);
  void tag(int at, String value) {
    for (var i = 0; i < 4; i++) {
      header.setUint8(at + i, value.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  header.setUint32(4, 36 + data.lengthInBytes, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  header.setUint32(16, 16, Endian.little);
  header.setUint16(20, 1, Endian.little);
  header.setUint16(22, channels, Endian.little);
  header.setUint32(24, sampleRate, Endian.little);
  header.setUint32(28, sampleRate * channels * 2, Endian.little);
  header.setUint16(32, channels * 2, Endian.little);
  header.setUint16(34, 16, Endian.little);
  tag(36, 'data');
  header.setUint32(40, data.lengthInBytes, Endian.little);
  return Uint8List.fromList([
    ...header.buffer.asUint8List(),
    ...data.buffer.asUint8List(),
  ]);
}
