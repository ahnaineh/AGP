import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_audio.dart';
import 'package:agp/desktop_capture_host.dart';
import 'package:agp_media/agp_media.dart';
import 'package:flutter_test/flutter_test.dart';

class _Backend implements DesktopAudioBackend {
  List<AudioTarget> targets = [];
  @override
  String get name => 'Fixture';
  @override
  Future<AudioDiscovery> discover() async => AudioDiscovery(true, targets, []);
  @override
  Future<AudioRecording> startRolling({
    required MediaLibrary library,
    required AudioTarget target,
    required String sessionId,
    required String trackId,
    required PcmFormat format,
    required int segmentFrames,
    required String epochId,
    required int startFrame,
    AudioPcmTap? onPcm,
    void Function(int frame)? onDiscontinuity,
  }) => throw UnimplementedError();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory workspace;
  late _Backend backend;
  setUp(() async {
    workspace = await Directory.systemTemp.createTemp('yari-audio-routes-');
    backend = _Backend();
  });
  tearDown(() => workspace.delete(recursive: true));

  test(
    'legacy Linux selections migrate without changing the selected route',
    () async {
      await File('${workspace.path}/capture-routes-v1.json').writeAsString(
        jsonEncode({
          'version': 1,
          'routes': [
            {'kind': 'microphone', 'cookie': 10, 'serial': 20, 'channels': 1},
          ],
        }),
      );
      backend.targets = [
        const AudioTarget(
          id: 'pipewire:10:20:1',
          kind: AudioRouteKind.microphone,
          label: 'Fixture mic',
          channels: 1,
        ),
      ];
      final host = await DesktopCaptureHost.open(workspace, backend: backend);
      try {
        await host.refresh();
        expect(host.needsReselection, isFalse);
        expect(host.selectedTargets.single.id, 'pipewire:10:20:1');
        await host.saveRoutes(host.selectedTargets);
        final saved = jsonDecode(
          await File('${workspace.path}/capture-routes-v1.json').readAsString(),
        ) as Map;
        expect(saved['version'], 2);
        expect((saved['routes'] as List).single['id'], 'pipewire:10:20:1');
      } finally {
        await host.close();
      }
    },
  );

  test(
    'reused Windows PID does not restore a different process lifetime',
    () async {
      backend.targets = [
        const AudioTarget(
          id: 'process:42:100',
          kind: AudioRouteKind.playbackStream,
          label: 'Zoom',
          channels: 2,
        ),
      ];
      final host = await DesktopCaptureHost.open(workspace, backend: backend);
      await host.refresh();
      await host.saveRoutes(host.targets);
      await host.close();
      backend.targets = [
        const AudioTarget(
          id: 'process:42:200',
          kind: AudioRouteKind.playbackStream,
          label: 'Other app',
          channels: 2,
        ),
      ];
      final reopened = await DesktopCaptureHost.open(
        workspace,
        backend: backend,
      );
      try {
        await reopened.refresh();
        expect(reopened.hasSelection, isTrue);
        expect(reopened.needsReselection, isTrue);
        expect(reopened.selectedTargets, isEmpty);
        expect(reopened.controls.canStart, isFalse);
      } finally {
        await reopened.close();
      }
    },
  );
}
