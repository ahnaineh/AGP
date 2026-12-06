import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:agp_capture_linux/agp_capture_linux.dart';
import 'package:agp_media/agp_media.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'ui/preferences/ui_preferences_store.dart';
import 'workspace_store_paths.dart' show requireUnlinkedWorkspaceStores;
import 'desktop_capture.dart';
import 'desktop_notes.dart';
import 'desktop_media_import.dart';
import 'desktop_meeting_records_controller.dart';
import 'desktop_speech_run.dart';
import 'desktop_windows_capture.dart';

typedef _Route = (CaptureTargetKind, int, int, int);

_Route _identity(CaptureTarget target) =>
    (target.kind, target.serverCookie, target.nodeSerial, target.channels);

/// The audio Duo offers before the first recording: the default microphone,
/// plus what others say. That is the system audio on Windows, or on Linux the
/// stream of the meeting app Duo noticed, or the only stream playing.
/// Nothing is saved until the person presses Start.
List<CaptureTarget> suggestedCaptureTargets(
  List<CaptureTarget> targets, {
  String? meetingApplication,
}) {
  bool isDefault(CaptureTarget target) => target.label.endsWith('(default)');
  List<CaptureTarget> of(CaptureTargetKind kind) =>
      targets.where((target) => target.kind == kind).toList();
  final microphones = of(CaptureTargetKind.microphone);
  final playback = of(CaptureTargetKind.playbackStream);
  final app = meetingApplication?.trim().toLowerCase();
  // Detection reports a service name ("Microsoft Teams"); a stream carries
  // the raw app id ("teams-for-linux"), so compare both through the aliases.
  bool fromApp(CaptureTarget target) {
    if (app == null || app.isEmpty) return false;
    return [target.application, target.label].nonNulls.any(
      (name) =>
          name.toLowerCase().contains(app) ||
          meetingServiceForApplication(name)?.toLowerCase() == app,
    );
  }

  final microphone =
      microphones.where(isDefault).firstOrNull ?? microphones.firstOrNull;
  final others =
      playback.where(fromApp).firstOrNull ??
      playback.where(isDefault).firstOrNull ??
      (playback.length == 1 ? playback.single : null);
  return [?microphone, ?others];
}

/// Owns selected routes, detection, recordings, and the workspace media catalog.
final class DesktopCaptureHost extends ChangeNotifier {
  DesktopCaptureHost._(
    Directory workspace,
    this._capture,
    this._segmentFrames,
    this.notes,
    this.onLifecycle,
    this._companionWindowSupported,
  ) : _selectionFile = File(p.join(workspace.path, 'capture-routes-v1.json')),
      mediaRoot = Directory(p.join(workspace.path, 'media'));

  static const _companionChannel = MethodChannel(
    'org.agp.notebook/desktop_capture',
  );
  static const _paletteColorKeys = <String>[
    'background',
    'surface',
    'border',
    'textPrimary',
    'textSecondary',
    'accent',
    'accentForeground',
    'danger',
    'companion',
    'companionInk',
    'recording',
  ];
  static final _hexColorPattern = RegExp(
    r'^#(?:[0-9a-fA-F]{6}|[0-9a-fA-F]{3})$',
  );

  static Future<DesktopCaptureHost> open(
    Directory workspace, {
    CaptureBackend? capture,
    int segmentFrames = 48000 * 30,
    DesktopNotes? notes,
    VoidCallback? onLifecycle,
    UiPreferencesStore? uiPreferences,
    @visibleForTesting bool? companionWindowSupported,
  }) async {
    final host = DesktopCaptureHost._(
      workspace,
      capture ??
          (Platform.isWindows
              ? WindowsCapture()
              : LinuxCapture(remote: Platform.environment['PIPEWIRE_REMOTE'])),
      segmentFrames,
      notes,
      onLifecycle,
      companionWindowSupported,
    );
    await host._restoreRoutes();
    host.controls = await DesktopCaptureController.open(
      preferences: File(p.join(workspace.path, 'capture-preferences')),
      uiPreferences: uiPreferences,
      start: (_) => host._start(),
      stop: host._stop,
      pause: host._pause,
      resume: host._resume,
      notesCommand: notes == null ? null : host._notesCommand,
      routesReady: false,
    );
    return host;
  }

  late final DesktopCaptureController controls;
  final CaptureBackend _capture;
  final File _selectionFile;
  final Directory mediaRoot;
  static const _rate = 48000;
  final int _segmentFrames;
  final DesktopNotes? notes;
  final VoidCallback? onLifecycle;
  final bool? _companionWindowSupported;
  DesktopSpeechRun? speech;
  void Function(NoteLink)? onReviewNote;
  void Function(NoteLink)? onSubmitNote;
  String? Function(NoteLink)? noteSuggestionStatus;
  ({String meeting, String id, RecordingNoteAnchor? anchor})? _draft;

  String? get activeMeetingId => _recording?.id;

  RecordingNoteAnchor? markNow(String meetingId) {
    final recording = _recording;
    final leg = recording?.leg;
    if (recording == null ||
        recording.id != meetingId ||
        leg == null ||
        leg.stopping ||
        controls.state != DesktopCaptureState.recording) {
      return null;
    }
    final primary = leg.tracks.entries.first;
    final count = primary.value.capturedFrames;
    if (count == 0) return null;
    return RecordingNoteAnchor(
      leg.epoch,
      primary.key,
      (recording.frames[primary.key] ?? 0) + count,
      _rate,
    );
  }

  Object? _notesCommand(String command, Object? arguments) {
    if (command == 'notesCapture') return activeMeetingId;
    final args = arguments as Map<Object?, Object?>;
    final meeting = args['meeting'] as String;
    if (command == 'notesBegin' && meeting == activeMeetingId) {
      final previous = _draft;
      final draft = previous?.meeting == meeting
          ? previous!
          : (
              meeting: meeting,
              id: DesktopNotes.newUserId(),
              anchor: markNow(meeting),
            );
      _draft = draft;
      return draft.anchor?.milliseconds;
    }
    if (command == 'notesCancel') {
      if (_draft?.meeting == meeting) _draft = null;
      return null;
    }
    if (command == 'notesSave') {
      final noteId = args['id'] as String?;
      final text = args['text'] as String;
      if (noteId != null) {
        notes!.edit(meeting, noteId, text);
        onSubmitNote?.call((meetingId: meeting, noteId: noteId));
      } else {
        final draft = _draft;
        if (draft == null || draft.meeting != meeting) {
          throw StateError('The recording draft changed.');
        }
        notes!.addUser(
          meeting,
          draft.id,
          text,
          anchor: args['anchored'] == true ? draft.anchor : null,
        );
        onSubmitNote?.call((meetingId: meeting, noteId: draft.id));
      }
      return null;
    }
    if (command == 'notesList') {
      return [
        for (final note in notes!.list(meeting))
          {
            ...note.toOverlay(),
            'suggestion': ?noteSuggestionStatus?.call(note.link),
          },
      ];
    }
    if (command == 'notesReview') {
      final link = (meetingId: meeting, noteId: args['id'] as String);
      if (notes!.readNote(link)?.author != 'user' || onReviewNote == null) {
        throw StateError('The user note is unavailable.');
      }
      onReviewNote!(link);
      return null;
    }
    throw StateError('The recording changed.');
  }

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

  /// See [suggestedCaptureTargets].
  List<CaptureTarget> get suggestedTargets => suggestedCaptureTargets(
    targets,
    meetingApplication: controls.offer?.application,
  );
  bool get needsReselection =>
      hasSelection && selectedTargets.length != _selected.length;
  bool get audioAvailable => _discovery?.audioProbeAvailable ?? false;
  bool get hasProbed => _discovery != null;
  bool get canConfigure =>
      !_closing &&
      _localOperation == null &&
      controls.state == DesktopCaptureState.idle;

  /// Whether the native desktop companion recording window bridge is supported
  /// on the current platform (Linux and Windows).
  bool get supportsCompanionWindow =>
      _companionWindowSupported ??
      (!kIsWeb &&
          (Platform.isLinux || Platform.isWindows) &&
          (defaultTargetPlatform == TargetPlatform.linux ||
              defaultTargetPlatform == TargetPlatform.windows));

  /// Syncs the active AGP theme palette to the native companion window.
  ///
  /// Accepts hex color strings (`#RRGGBB` or `#RGB`) for `background`,
  /// `surface`, `border`, `textPrimary`, `textSecondary`, `accent`,
  /// `accentForeground`, and `danger`, plus an optional boolean `isDark`.
  /// Safely no-ops on unsupported platforms and hosts.
  Future<void> syncThemePalette(Map<String, dynamic> palette) async {
    if (!supportsCompanionWindow || _closing) return;
    final sanitized = _sanitizePalette(palette);
    if (sanitized.isEmpty) return;
    await _invokeCompanionMethod('syncThemePalette', sanitized);
  }

  /// Pops out and presents the native companion recording window.
  ///
  /// Safely no-ops on unsupported platforms and hosts.
  Future<void> showCompanionWindow() async {
    if (!supportsCompanionWindow || _closing) return;
    await _invokeCompanionMethod('showCompanionWindow');
  }

  /// Hides the native companion recording window if visible.
  ///
  /// Safely no-ops on unsupported platforms and hosts.
  Future<void> hideCompanionWindow() async {
    if (!supportsCompanionWindow || _closing) return;
    await _invokeCompanionMethod('hideCompanionWindow');
  }

  Future<void> _invokeCompanionMethod(
    String method, [
    Object? arguments,
  ]) async {
    try {
      await _companionChannel.invokeMethod<void>(method, arguments);
    } on PlatformException {
      // In-app controls remain usable if the native companion bridge fails.
    } on MissingPluginException {
      // Tests and non-runner hosts have no native companion window.
    }
  }

  static Map<String, Object> _sanitizePalette(Map<String, dynamic> palette) {
    final sanitized = <String, Object>{};
    for (final key in _paletteColorKeys) {
      final normalized = _normalizeHexColor(palette[key]);
      if (normalized != null) {
        sanitized[key] = normalized;
      }
    }
    final isDark = palette['isDark'];
    if (isDark is bool) {
      sanitized['isDark'] = isDark;
    }
    return sanitized;
  }

  static String? _normalizeHexColor(Object? value) {
    if (value is! String) return null;
    final trimmed = value.trim();
    if (!_hexColorPattern.hasMatch(trimmed)) return null;
    if (trimmed.length == 4) {
      final r = trimmed[1];
      final g = trimmed[2];
      final b = trimmed[3];
      return '#$r$r$g$g$b$b';
    }
    return trimmed;
  }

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
    requireUnlinkedWorkspaceStores(mediaRoot.parent, const [
      'media',
      'media/.agp-media.sqlite',
      'media/.agp-media.lock',
    ]);
    if (_library case final library?) return library;
    final opening = _openingLibrary ??= MediaLibrary.open(
      libraryRoot: mediaRoot,
    );
    try {
      return _library = await opening;
    } finally {
      if (identical(_openingLibrary, opening)) _openingLibrary = null;
    }
  }

  Future<MediaLibrary>? _openingLibrary;

  Completer<void>? _cancelDictationCapture;

  /// Records only the microphone into a caller-owned speech scratch directory.
  /// The workspace recording catalog and meeting lifecycle are never involved.
  Future<({File wav, int frames, int sampleRate})?> recordDictation(
    Directory scratch, {
    required Future<bool> finish,
    required bool Function() cancelled,
    required VoidCallback onRecording,
    ValueChanged<double>? onLevel,
  }) => _whileIdle(() async {
    final closing = _cancelDictationCapture = Completer<void>();
    try {
      await refresh();
      if (cancelled() || closing.isCompleted) return null;
      final microphones = targets.where(
        (target) => target.kind == CaptureTargetKind.microphone,
      );
      final target =
          selectedTargets
              .where((target) => target.kind == CaptureTargetKind.microphone)
              .firstOrNull ??
          (microphones.length == 1 ? microphones.single : null);
      if (target == null) {
        throw DesktopCaptureFailure(
          microphones.isEmpty
              ? 'No microphone is available.'
              : 'Select a microphone in the audio routes before dictating.',
        );
      }
      final library = await MediaLibrary.open(libraryRoot: scratch);
      try {
        if (cancelled() || closing.isCompleted) return null;
        // One peak per 40 ms of PCM, independent of recorder packet sizes.
        final samplesPerLevel = _rate * target.channels ~/ 25;
        var samples = 0;
        var peak = 0;
        final recording = await _capture.startRolling(
          library: library,
          target: target,
          sessionId: 'dictation',
          trackId: 'microphone',
          format: PcmFormat(sampleRate: _rate, channels: target.channels),
          segmentFrames: _rate * 120,
          epochId: 'initial',
          startFrame: 0,
          onPcm: onLevel == null
              ? null
              : (_, _, pcm, _) {
                  if (cancelled() || closing.isCompleted) return;
                  final bytes = ByteData.sublistView(pcm);
                  for (var i = 0; i + 1 < bytes.lengthInBytes; i += 2) {
                    peak = max(peak, bytes.getInt16(i, Endian.little).abs());
                    if (++samples == samplesPerLevel) {
                      onLevel(peak / 32768);
                      samples = 0;
                      peak = 0;
                    }
                  }
                },
        );
        final bool keep;
        final CaptureResult result;
        try {
          if (!cancelled() && !closing.isCompleted) onRecording();
          keep = await Future.any([
            finish,
            closing.future.then((_) => false),
            recording.completed.then((_) => true),
          ]).timeout(const Duration(minutes: 1), onTimeout: () => true);
        } finally {
          result = await recording.stop();
        }
        if (!keep || cancelled() || closing.isCompleted) return null;
        if (result.issue case final issue?) {
          throw DesktopCaptureFailure(_issueMessage(issue));
        }
        final entry = result.asset;
        if (result.savedSegments != 1 ||
            entry == null ||
            !entry.isPlayable ||
            entry.spec.gaps.isNotEmpty ||
            entry.frames == null) {
          throw const DesktopCaptureFailure(
            'The microphone clip was empty or interrupted. Try again.',
          );
        }
        return (
          wav: File(p.join(scratch.path, entry.spec.relativePath)),
          frames: entry.frames!,
          sampleRate: _rate,
        );
      } finally {
        await library.close();
      }
    } on CaptureException catch (error) {
      throw DesktopCaptureFailure(_issueMessage(error.issue));
    } finally {
      _cancelDictationCapture = null;
    }
  });

  Future<List<RecoveryEntry>> savedAudio(String meetingId) async {
    if (_closing ||
        (_library == null &&
            !await File(p.join(mediaRoot.path, '.agp-media.sqlite'))
                .exists())) {
      return const [];
    }
    if (_closing) return const [];
    return (await _openLibrary()).savedSegments(meetingId);
  }

  Future<MediaCatalog?> inspectMedia() => _whileIdle(() async {
    if (_library == null && !await mediaRoot.exists()) return null;
    final library = await _openLibrary();
    final catalog = await library.reconcileCatalog();
    _catalogInspected = true;
    return catalog;
  });

  Future<T> maintainMedia<T>(
    Future<T> Function(Future<MediaLibrary?> Function()) maintenance,
  ) => _whileIdle(
    () => maintenance(
      () async => await mediaRoot.exists() ? _openLibrary() : null,
    ),
  );

  /// Saves an imported file's audio in the workspace media library as a
  /// finished recording, so transcription, retention and reset treat it like
  /// Duo's own. [decode] streams 16 kHz mono PCM16. Returns the recording ID.
  Future<String> importAudio(
    Future<int> Function(Future<void> Function(Uint8List pcm) write) decode,
  ) => _whileIdle(() async {
    final startedAt = DateTime.now().toUtc();
    final id = newImportedRecordingId(startedAt);
    final library = await _openLibrary();
    notes?.startCapture(id, startedAt);
    try {
      final saved = await saveImportedAudio(library, id, decode);
      notes?.finishEpoch(id, 'initial', {importedTrackId: saved.frames});
      notes?.endCapture(
        id,
        saved.segments,
        saved.frames * 1000 ~/ importSampleRate,
        interrupted: false,
      );
      onLifecycle?.call();
      return id;
    } catch (_) {
      notes?.endCapture(id, 0, 0, interrupted: true);
      rethrow;
    }
  });

  Future<void> prepareWorkspaceReset(Future<void> Function() stage) =>
      _whileIdle(() async {
        await stage();
        _closing = true;
      });

  Future<void> deleteMeetingAudio(String id) => _whileIdle(() async {
    if (!await mediaRoot.exists()) return;
    final organizer = DesktopMeetingRecordsController(
      workspace: mediaRoot.parent,
      inspectMedia: inspectMedia,
    );
    final shared = await organizer.sharedRecordingAssets(id);
    final library = await _openLibrary();
    await library.deleteSession(
      id,
      keepAssets: shared.assets,
      keepEntireSession: shared.entireSession,
    );
  });

  Future<void> _start() async {
    _lastSaved = null;
    final startedAt = DateTime.now().toUtc();
    final recording = _Recording(
      'capture-${startedAt.microsecondsSinceEpoch}-'
      '${Random.secure().nextInt(1 << 32).toRadixString(16)}',
    );
    speech?.startCapture(recording.id);
    try {
      await _startLeg(recording);
      notes?.startCapture(recording.id, startedAt);
    } on DesktopCaptureFailure {
      speech?.abortCapture();
      rethrow;
    } catch (_) {
      speech?.abortCapture();
      await _settleLeg(recording);
      throw const DesktopCaptureFailure(
        'Could not open local notes for this recording.',
      );
    }
    _recording = recording;
    _watch(recording);
    onLifecycle?.call();
  }

  Future<void> _startLeg(_Recording recording) async {
    await refresh();
    final chosen = selectedTargets;
    if (!audioAvailable || chosen.isEmpty || needsReselection) {
      throw const DesktopCaptureFailure(
        'Select current audio routes before starting.',
      );
    }
    final index = recording.nextEpoch++;
    final epoch = index == 0
        ? 'initial'
        : 'resume-${index.toString().padLeft(12, '0')}';
    final tracks = <String, CaptureRecording>{};
    final leg = _CaptureLeg(epoch, tracks);
    recording.leg = leg;
    try {
      final library = await _openLibrary();
      if (!_catalogInspected) {
        await library.reconcile();
        _catalogInspected = true;
      }
      // Use the same primary track throughout the capture.
      chosen.sort((a, b) => a.kind.index.compareTo(b.kind.index));
      for (final target in chosen) {
        final track = target.kind.name;
        final format = PcmFormat(sampleRate: _rate, channels: target.channels);
        tracks[track] = await _capture.startRolling(
          library: library,
          target: target,
          sessionId: recording.id,
          trackId: track,
          format: format,
          onPcm: (wav, frame, pcm, receivedAt) => speech?.addPcm(
            track,
            epoch,
            format,
            frame,
            pcm,
            receivedAt,
            wavId: wav.identity,
          ),
          segmentFrames: _segmentFrames,
          epochId: epoch,
          startFrame: recording.frames[track] ?? 0,
        );
      }
    } catch (error) {
      await _settleLeg(recording);
      throw DesktopCaptureFailure(
        'Could not start all selected routes. ${_issueMessage(error is CaptureException ? error.issue : CaptureIssue.storageFailure)}',
      );
    }
  }

  void _watch(_Recording recording) {
    final leg = recording.leg!;
    unawaited(
      Future.any(leg.tracks.values.map((track) => track.completed)).then((
        _,
      ) async {
        if (!identical(_recording, recording) ||
            !identical(recording.leg, leg) ||
            leg.stopping) {
          return;
        }
        // An unsolicited recorder end closes the meeting. A pause explicitly
        // stops the same recorders without closing the meeting.
        try {
          await _finish(recording, interrupted: true);
        } catch (_) {
          // Keep the recording identity reachable for a stop retry.
          controls.reportIssue(
            'Could not finish local recording metadata. Retry stopping.',
          );
        }
      }),
    );
  }

  Future<void> _pause() async {
    final recording = _recording!;
    final finishing = recording.finishing;
    if (finishing != null) return finishing;
    final issue = await _settleLeg(recording);
    if (issue != null) controls.reportIssue(issue);
    notifyListeners();
  }

  Future<void> _resume() async {
    final recording = _recording!;
    // A previous pause may have stopped the audio before writing its metadata.
    await _settleLeg(recording);
    await _startLeg(recording);
    _watch(recording);
  }

  Future<void> _stop() => _finish(_recording!);

  Future<void> _finish(_Recording recording, {bool interrupted = false}) =>
      recording.finishing ??= _finishTracks(
        recording,
        interrupted,
      ).whenComplete(() => recording.finishing = null);

  Future<void> _finishTracks(_Recording recording, bool interrupted) async {
    final message = await _settleLeg(recording);
    notes?.endCapture(
      recording.id,
      recording.savedSegments,
      recording.frames.values.fold(0, max) * 1000 ~/ _rate,
      interrupted: interrupted || recording.hadIssue,
    );
    if (!identical(_recording, recording)) return;
    _recording = null;
    controls.captureEnded(message: message);
    speech?.endCapture(recording.id, interrupted || recording.hadIssue);
    onLifecycle?.call();
    notifyListeners();
  }

  Future<String?> _settleLeg(_Recording recording) async {
    final leg = recording.leg;
    if (leg == null) return null;
    leg.stopping = true;
    final results = await (leg.results ??= Future.wait(
      leg.tracks.values.map((track) => track.stop()),
    ));
    speech?.pauseEpoch(leg.epoch);
    final frames = {
      for (final (i, track) in leg.tracks.keys.indexed)
        track: (recording.frames[track] ?? 0) + results[i].savedFrames,
    };
    notes?.finishEpoch(recording.id, leg.epoch, frames);
    recording.frames.addAll(frames);
    recording.leg = null;
    recording.savedSegments += results.fold(
      0,
      (sum, result) => sum + result.savedSegments,
    );
    final saved = recording.savedSegments;
    if (saved > 0) {
      _lastSaved = saved == 1 ? 'Saved 1 WAV file.' : 'Saved $saved WAV files.';
    }
    final issues = results
        .map((result) => result.issue)
        .whereType<CaptureIssue>()
        .toSet();
    if (issues.isEmpty) return null;
    recording.hadIssue = true;
    return issues.map(_issueMessage).join(' ');
  }

  Future<void> close() => _closeFuture ??= _close();

  Future<void> _close() async {
    if (!_closing && !await controls.prepareToExit()) {
      _closeFuture = null;
      throw const DesktopCaptureFailure(
        'Could not finish capture before closing.',
      );
    }
    _closing = true;
    _poll?.cancel();
    _cancelDictationCapture?.complete();
    await _probe;
    await _localOperation;
    try {
      await _openingLibrary;
    } catch (_) {
      // The lookup that started opening the library reports this error.
    }
    await _library?.close();
    controls.dispose();
    dispose();
  }
}

final class _Recording {
  _Recording(this.id);

  final String id;
  final frames = <String, int>{};
  _CaptureLeg? leg;
  Future<void>? finishing;
  int nextEpoch = 0;
  int savedSegments = 0;
  bool hadIssue = false;
}

final class _CaptureLeg {
  _CaptureLeg(this.epoch, this.tracks);

  final String epoch;
  final Map<String, CaptureRecording> tracks;
  bool stopping = false;
  Future<List<CaptureResult>>? results;
}

String _issueMessage(CaptureIssue issue) => switch (issue) {
  CaptureIssue.unsupportedPlatform =>
    'Audio capture is unavailable on this platform.',
  CaptureIssue.targetUnavailable || CaptureIssue.routeUnverified => 'A selected audio route changed or disappeared. Check routes before starting again.',
  CaptureIssue.pipeWireUnavailable =>
    'Check that PipeWire and its capture tools are available.',
  CaptureIssue.recorderExited => 'The audio recorder disconnected.',
  CaptureIssue.noAudio => 'No audio frames were saved for a selected route.',
  CaptureIssue.storageFailure =>
    'Check the media library permissions and disk space.',
  CaptureIssue.deviceUnavailable => 'No audio device is available, or it was removed. Connect one and check Sound settings.',
  CaptureIssue.deviceBusy => 'Another app is using the audio device in exclusive mode. Close it or turn off exclusive mode.',
  CaptureIssue.accessDenied => 'Windows blocked microphone access. Allow desktop apps to use the microphone in Privacy settings.',
};
