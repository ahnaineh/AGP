import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:agp_capture_linux/agp_capture_linux.dart';
import 'package:agp_media/agp_media.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'desktop_capture.dart';

typedef _Route = (CaptureTargetKind, int, int, int);

_Route _identity(CaptureTarget target) =>
    (target.kind, target.serverCookie, target.nodeSerial, target.channels);

/// Owns selected routes, detection, recordings, and the workspace media catalog.
final class DesktopCaptureHost extends ChangeNotifier {
  DesktopCaptureHost._(Directory workspace, this._capture)
    : _selectionFile = File(p.join(workspace.path, 'capture-routes-v1.json')),
      mediaRoot = Directory(p.join(workspace.path, 'media'));

  static Future<DesktopCaptureHost> open(Directory workspace) async {
    final host = DesktopCaptureHost._(
      workspace,
      LinuxCapture(remote: Platform.environment['PIPEWIRE_REMOTE']),
    );
    await host._restoreRoutes();
    host.controls = await DesktopCaptureController.open(
      preferences: File(p.join(workspace.path, 'capture-preferences')),
      start: (_) => host._start(),
      stop: host._stop,
      routesReady: false,
    );
    return host;
  }

  late final DesktopCaptureController controls;
  final LinuxCapture _capture;
  final File _selectionFile;
  final Directory mediaRoot;
  static const _rate = 48000;
  static const _maxFrames = 16000000;

  List<_Route> _selected = [];
  CaptureDiscovery? _discovery;
  MediaLibrary? _library;
  _Recording? _recording;
  Timer? _poll;
  Future<void>? _probe;
  Future<void>? _localOperation;
  Future<void>? _closeFuture;
  bool _closing = false;
  bool _catalogInspected = false;
  String? _selectionError;
  String? _lastSaved;
  String? get selectionError => _selectionError;
  String? get lastSaved => _lastSaved;
  DesktopMeetingOffer? _occurrence;
  var _nextOccurrence = 0;
  var _misses = 0;

  List<CaptureTarget> get targets => _discovery?.targets ?? const [];
  List<CaptureTarget> get selectedTargets =>
      targets.where((target) => _selected.contains(_identity(target))).toList();
  bool get hasSelection => _selected.isNotEmpty;
  bool get needsReselection =>
      hasSelection && selectedTargets.length != _selected.length;
  bool get audioAvailable => _discovery?.audioProbeAvailable ?? false;
  bool get hasProbed => _discovery != null;
  bool get canConfigure =>
      !_closing &&
      _localOperation == null &&
      controls.state == DesktopCaptureState.idle;

  Future<void> connect() async {
    if (_closing || _poll != null) return;
    _poll = Timer.periodic(
      const Duration(seconds: 2),
      (_) => unawaited(refresh()),
    );
    await controls.connectLinux();
    await refresh();
  }

  Future<void> refresh() async {
    if (_closing) return;
    await (_probe ??= _discover().whenComplete(() => _probe = null));
  }

  Future<void> _discover() async {
    final discovery = await _capture.discover();
    if (_closing) return;
    _discovery = discovery;
    _updateReadiness();
    _updateOffer(discovery.meetings);
    notifyListeners();
  }

  void _updateReadiness() => controls.setRoutesReady(
    !_closing &&
        _localOperation == null &&
        audioAvailable &&
        hasSelection &&
        !needsReselection,
  );

  void _updateOffer(List<MeetingEvidence> evidence) {
    final applications = evidence
        .whereType<MeetingPresence>()
        .where((presence) => presence.surface == MeetingSurface.native)
        .map((presence) => presence.application)
        .toSet();
    if (_occurrence case final current?) {
      if (applications.contains(current.application)) {
        _misses = 0;
        return;
      }
      if (++_misses < 2) return;
      controls.withdrawOffer(current.occurrenceId);
      _occurrence = null;
    }
    if (applications.isEmpty) return;
    // Keep one foreground offer across overlapping applications and graph polls.
    // This ID groups a run of presence observations, not a provider meeting.
    final occurrence = DesktopMeetingOffer(
      occurrenceId: 'native-${++_nextOccurrence}',
      application: (applications.toList()..sort()).first,
    );
    _occurrence = occurrence;
    _misses = 0;
    controls.observe(occurrence);
  }

  Future<void> _restoreRoutes() async {
    try {
      final type = await FileSystemEntity.type(
        _selectionFile.path,
        followLinks: false,
      );
      if (type == FileSystemEntityType.notFound) return;
      if (type != FileSystemEntityType.file ||
          await _selectionFile.length() > 4096) {
        throw const FormatException();
      }
      final value = jsonDecode(await _selectionFile.readAsString());
      if (value case {'version': 1, 'routes': final List<Object?> routes}) {
        final selected = <_Route>[];
        for (final route in routes) {
          if (route
              case {
                'kind': final String kind,
                'cookie': final int cookie,
                'serial': final int serial,
                'channels': final int channels,
              }
              when cookie >= 0 &&
                  serial >= 0 &&
                  (channels == 1 || channels == 2)) {
            selected.add((
              CaptureTargetKind.values.byName(kind),
              cookie,
              serial,
              channels,
            ));
          } else {
            throw const FormatException();
          }
        }
        if (selected.map((route) => route.$1).toSet().length ==
            selected.length) {
          _selected = selected;
          return;
        }
      }
      throw const FormatException();
    } on Exception {
      _selectionError =
          'Saved audio routes could not be read. Select routes again.';
    } on ArgumentError {
      _selectionError =
          'Saved audio routes could not be read. Select routes again.';
    }
  }

  Future<void> saveRoutes(List<CaptureTarget> chosen) => _whileIdle(() async {
    await refresh();
    final routes = chosen.map(_identity).toList();
    if (routes.map((route) => route.$1).toSet().length != routes.length ||
        !routes.every(
          (route) => targets.any((target) => _identity(target) == route),
        )) {
      throw const DesktopCaptureFailure(
        'Audio routes changed. Review your selection.',
      );
    }
    Directory? staging;
    try {
      staging = await _selectionFile.parent.createTemp('.capture-routes-');
      final file = File(p.join(staging.path, 'routes.json'));
      await file.writeAsString(
        jsonEncode({
          'version': 1,
          'routes': [
            for (final (kind, cookie, serial, channels) in routes)
              {
                'kind': kind.name,
                'cookie': cookie,
                'serial': serial,
                'channels': channels,
              },
          ],
        }),
        flush: true,
      );
      await file.rename(_selectionFile.path);
      _selected = routes;
      _selectionError = null;
    } on FileSystemException {
      throw const DesktopCaptureFailure(
        'Could not save the audio route selection.',
      );
    } finally {
      try {
        await staging?.delete(recursive: true);
      } on FileSystemException {
        // A leftover staging directory is never read as a selection.
      }
    }
  });

  Future<T> _whileIdle<T>(Future<T> Function() action) async {
    if (!canConfigure) {
      throw const DesktopCaptureFailure('Stop capture before continuing.');
    }
    final done = Completer<void>();
    _localOperation = done.future;
    _updateReadiness();
    notifyListeners();
    try {
      return await action();
    } finally {
      _localOperation = null;
      done.complete();
      _updateReadiness();
      notifyListeners();
    }
  }

  Future<MediaLibrary> _openLibrary() async {
    if (_library case final library?) return library;
    final library = await MediaLibrary.open(libraryRoot: mediaRoot);
    _library = library;
    return library;
  }

  Future<List<RecoveryEntry>> inspectMedia() => _whileIdle(() async {
    if (_library == null && !await mediaRoot.exists()) return [];
    final library = await _openLibrary();
    final entries = await library.reconcile();
    _catalogInspected = true;
    return entries.reversed.toList();
  });

  Future<void> _start() async {
    _lastSaved = null;
    await refresh();
    final chosen = selectedTargets;
    if (!audioAvailable || chosen.isEmpty || needsReselection) {
      throw const DesktopCaptureFailure(
        'Select current audio routes before starting.',
      );
    }
    final session =
        'capture-${DateTime.now().toUtc().microsecondsSinceEpoch}-'
        '${Random.secure().nextInt(1 << 32).toRadixString(16)}';
    final recordings = <CaptureRecording>[];
    try {
      final library = await _openLibrary();
      if (!_catalogInspected) {
        await library.reconcile();
        _catalogInspected = true;
      }
      for (final target in chosen) {
        final track = target.kind.name;
        recordings.add(
          await _capture.start(
            library: library,
            target: target,
            segment: SegmentSpec(
              sessionId: session,
              trackId: track,
              epochId: 'initial',
              segmentId: 'audio',
              relativePath: '$session/$track.wav',
              format: PcmFormat(sampleRate: _rate, channels: target.channels),
              startFrame: 0,
              maxFrames: _maxFrames,
            ),
          ),
        );
      }
    } catch (error) {
      // An earlier track may already contain valid audio even if a later track
      // fails setup. Finish it and report any resulting WAV through the catalog.
      _reportResults(
        await Future.wait(recordings.map((track) => track.stop())),
      );
      throw DesktopCaptureFailure(
        'Could not start all selected routes. ${_issueMessage(error is CaptureException ? error.issue : CaptureIssue.storageFailure)}',
      );
    }

    final recording = _recording = _Recording(recordings);
    unawaited(_observeEnd(recording));
  }

  Future<void> _observeEnd(_Recording recording) async {
    await Future.any(recording.tracks.map((track) => track.completed));
    if (!identical(_recording, recording) || recording.finishing != null) {
      return;
    }
    await _finish(recording);
  }

  Future<void> _stop() => _finish(_recording!);

  Future<void> _finish(_Recording recording) =>
      recording.finishing ??= _finishTracks(recording);

  Future<void> _finishTracks(_Recording recording) async {
    final results = await Future.wait(
      recording.tracks.map((track) => track.stop()),
    );
    final message = _reportResults(results);
    await refresh();
    if (!identical(_recording, recording)) return;
    _recording = null;
    controls.captureEnded(message: message);
    // The controller may still be transitioning from stopping to idle.
    notifyListeners();
  }

  String? _reportResults(List<CaptureResult> results) {
    final saved = results.where((result) => result.asset != null).length;
    if (saved > 0) {
      _lastSaved = saved == 1 ? 'Saved 1 WAV file.' : 'Saved $saved WAV files.';
    }
    final issues = results
        .map((result) => result.issue)
        .whereType<CaptureIssue>()
        .toSet();
    if (issues.isNotEmpty) return issues.map(_issueMessage).join(' ');
    if (results.any((result) => result.end == CaptureEnd.frameLimit)) {
      return 'Capture reached its 5 minute 33 second limit.';
    }
    return null;
  }

  Future<void> close() => _closeFuture ??= _close();

  Future<void> _close() async {
    _closing = true;
    _poll?.cancel();
    await _probe;
    await _localOperation;
    await _library?.close();
    controls.dispose();
    dispose();
  }
}

final class _Recording {
  _Recording(this.tracks);

  final List<CaptureRecording> tracks;
  Future<void>? finishing;
}

String _issueMessage(CaptureIssue issue) => switch (issue) {
  CaptureIssue.unsupportedPlatform =>
    'Linux audio capture is unavailable on this platform.',
  CaptureIssue.targetUnavailable || CaptureIssue.routeUnverified => 'A selected audio route changed or disappeared. Check routes before starting again.',
  CaptureIssue.pipeWireUnavailable =>
    'Check that PipeWire and its capture tools are available.',
  CaptureIssue.recorderExited => 'The audio recorder disconnected.',
  CaptureIssue.noAudio => 'No audio frames were saved for a selected route.',
  CaptureIssue.storageFailure =>
    'Check the media library permissions and disk space.',
};
