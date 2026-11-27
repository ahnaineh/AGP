import 'dart:io';

import 'package:agp/desktop_capture.dart';
import 'package:agp/desktop_capture_host.dart';
import 'package:agp/desktop_audio.dart';
import 'package:agp_capture_linux/agp_capture_linux.dart' show LinuxCapture;
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('desktop quit finalizes one recording across short PipeWire segments', () async {
    final temp = await Directory.systemTemp.createTemp('agp-host-rollover-');
    addTearDown(() => temp.delete(recursive: true));
    const remote = 'agp-desktop-test';
    final daemon = await Process.start(
      'pipewire',
      ['-c', File('tool/private_capture_graph.conf').absolute.path],
      environment: {
        'XDG_RUNTIME_DIR': temp.path,
        'PIPEWIRE_RUNTIME_DIR': temp.path,
      },
    );
    daemon.stdout.drain<void>().ignore();
    daemon.stderr.drain<void>().ignore();
    addTearDown(() async {
      daemon.kill(ProcessSignal.sigkill);
      await daemon.exitCode;
    });
    final socket = '${temp.path}/$remote';
    await _waitUntil(
      () async =>
          await FileSystemEntity.type(socket) != FileSystemEntityType.notFound,
    );

    final capture = LinuxCapture(remote: remote, runtimeDirectory: temp.path);
    final workspace = await Directory('${temp.path}/workspace').create();
    const limit = 15001;
    final host = await DesktopCaptureHost.open(
      workspace,
      capture: capture,
      segmentFrames: limit,
    );
    addTearDown(host.close);
    await host.refresh();
    final mic = host.targets.single;
    expect(mic.kind, AudioRouteKind.microphone);
    expect(host.controls.canStart, isFalse);
    await host.saveRoutes([mic]);
    await host.controls.startManual();
    expect(host.controls.state, DesktopCaptureState.recording);
    final library = host.mediaRoot;
    await _waitUntil(() async {
      final session = (await library.list().toList())
          .whereType<Directory>()
          .single;
      final partial = File('${session.path}/microphone/part-4.wav.partial');
      try {
        return await partial.length() > 44;
      } on FileSystemException {
        return false;
      }
    });
    expect(host.controls.state, DesktopCaptureState.recording);
    expect(await host.controls.prepareToExit(), isTrue);
    expect(host.controls.state, DesktopCaptureState.idle);
    expect(host.controls.captureError, isNull);
    expect(host.lastSaved, 'Saved 4 WAV files.');
    await host.close();

    final reopened = await DesktopCaptureHost.open(
      workspace,
      capture: capture,
      segmentFrames: limit,
    );
    addTearDown(reopened.close);
    await reopened.refresh();
    expect(reopened.selectedTargets.single.id, mic.id);
    final catalog = (await reopened.inspectMedia())!;
    expect(
      catalog.segments.map((entry) => entry.spec.sessionId).toSet(),
      hasLength(1),
    );
    expect(catalog.segments.map((entry) => entry.spec.startFrame), [
      0,
      limit,
      2 * limit,
      3 * limit,
    ]);
    expect(
      catalog.segments.map((entry) => entry.isPlayable),
      everyElement(isTrue),
    );
    expect(catalog.segments.last.frames, inInclusiveRange(1, limit - 1));
    expect(catalog.tracks.single.gap, isNull);
    debugPrint(
      'desktop quit/reopen: ${catalog.segments.map((entry) => entry.frames).toList()} frames in one recording',
    );
  });
}

Future<void> _waitUntil(Future<bool> Function() condition) async {
  final timer = Stopwatch()..start();
  do {
    if (await condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 15));
  } while (timer.elapsed < const Duration(seconds: 5));
  throw StateError(
    'Private PipeWire fixture did not reach the expected state.',
  );
}
