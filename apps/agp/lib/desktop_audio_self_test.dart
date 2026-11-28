import 'dart:convert';
import 'dart:io';

import 'package:agp_media/agp_media.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

import 'desktop_audio.dart';
import 'desktop_audio_windows.dart';

/// Explicit developer entry point; never opens the user's workspace or mic.
Future<void> runAudioSelfTest(String outputPath) async {
  WidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dev.yari/audio_capture');
  final output = Directory(outputPath);
  await output.create(recursive: true);
  final media = await output.createTemp('capture-');
  MediaLibrary? library;
  AudioRecording? recording;
  final packets = <Map<Object?, Object?>>[];
  final report = <String, Object?>{
    'kind': 'native-live-to-archive',
    'input': 'Yari generated silence; no microphone or meeting capture',
  };
  var code = 1;
  try {
    library = await MediaLibrary.open(libraryRoot: media);
    final target = (await channel.invokeMethod<String>('diagnosticStart'))!;
    final backend = WindowsAudioBackend(
      channel: channel,
      onPacketDiagnostic: (packet) {
        if (packets.length < 16) packets.add(packet);
      },
    );
    recording = await backend.startRolling(
      library: library,
      target: AudioTarget(
        id: target,
        kind: AudioRouteKind.playbackStream,
        label: 'Yari diagnostic',
        channels: 2,
      ),
      sessionId: 'self-test',
      trackId: 'playbackStream',
      format: PcmFormat(sampleRate: 48000, channels: 2),
      segmentFrames: 48000,
      epochId: 'initial',
      startFrame: 0,
    );
    await Future<void>.delayed(const Duration(seconds: 4));
    final result = await recording.stop();
    await library.close();
    library = await MediaLibrary.open(libraryRoot: media);
    final catalog = await library.reconcileCatalog();
    final frames = catalog.segments.fold(0, (n, s) => n + (s.frames ?? 0));
    final passed =
        result.issue == null &&
        result.discontinuities == 0 &&
        frames >= 48000 * 3 &&
        catalog.segments.length >= 3 &&
        catalog.tracks.every((t) => t.gap == null) &&
        catalog.segments.every((s) => s.spec.gaps.isEmpty);
    report.addAll({
      'passed': passed,
      'framesAfterReopen': frames,
      'durationSeconds': frames / 48000,
      'savedSegments': result.savedSegments,
      'issue': result.issue?.name,
      'discontinuities': result.discontinuities,
      'packetMetadata': packets,
    });
    code = passed ? 0 : 1;
  } catch (error) {
    report.addAll({
      'passed': false,
      'error': error.toString(),
      'packetMetadata': packets,
    });
  } finally {
    await recording?.stop();
    await library?.close();
    await channel.invokeMethod<void>('diagnosticStop');
    await File(p.join(output.path, 'report.json')).writeAsString(
      const JsonEncoder.withIndent('  ').convert(report),
      flush: true,
    );
  }
  exit(code);
}
