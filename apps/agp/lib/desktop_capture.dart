import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'ui/preferences/ui_preferences_store.dart';

/// One detector occurrence. Window, app and stream presence can offer capture.
/// Only independently verified joined-session evidence can start it automatically.
final class DesktopMeetingOffer {
  const DesktopMeetingOffer({
    required this.occurrenceId,
    required this.application,
    this.verifiedJoined = false,
  });

  final String occurrenceId;
  final String application;
  final bool verifiedJoined;
}

final class DesktopCaptureFailure implements Exception {
  const DesktopCaptureFailure(this.message);

  final String message;
}

enum DesktopCaptureState {
  idle,
  starting,
  recording,
  pausing,
  paused,
  resuming,
  stopping,
}

extension DesktopCaptureStatus on DesktopCaptureState {
  String get label => switch (this) {
    DesktopCaptureState.idle => 'Record',
    DesktopCaptureState.starting => 'Starting…',
    DesktopCaptureState.recording => 'Recording',
    DesktopCaptureState.pausing => 'Pausing…',
    DesktopCaptureState.paused => 'Paused',
    DesktopCaptureState.resuming => 'Resuming…',
    DesktopCaptureState.stopping => 'Stopping…',
  };
}

/// A null offer means an explicit manual start outside the detector flow.
typedef StartDesktopCapture = Future<void> Function(DesktopMeetingOffer? offer);
typedef StopDesktopCapture = Future<void> Function();

/// Owns desktop consent and capture controls. The host owns the capture session,
/// detector stream, source selection and persistence of the captured media.
final class DesktopCaptureController extends ChangeNotifier {
  DesktopCaptureController._({
    required this._preferences,
    required UiPreferencesStore? uiPreferences,
    required this._start,
    required this._stop,
    required this._pause,
    required this._resume,
    required this.notesCommand,
    required this._autoStart,
    required this._preferenceError,
    required this._routesReady,
    Stopwatch? elapsedStopwatch,
  }) : _uiPreferences = uiPreferences,
       _companionPinned = uiPreferences?.preferences.companionPinned ?? true,
       _elapsedWatch = elapsedStopwatch ?? Stopwatch();

  static const _linuxChannel = MethodChannel(
    'org.agp.notebook/desktop_capture',
  );
  static const _enabledPreference = 'auto_start_verified_meetings=1\n';
  static const _disabledPreference = 'auto_start_verified_meetings=0\n';

  static Future<DesktopCaptureController> open({
    required File preferences,
    UiPreferencesStore? uiPreferences,
    required StartDesktopCapture start,
    required StopDesktopCapture stop,
    StopDesktopCapture? pause,
    StopDesktopCapture? resume,
    Object? Function(String, Object?)? notesCommand,
    bool routesReady = true,
    @visibleForTesting Stopwatch? elapsedStopwatch,
  }) async {
    var autoStart = false;
    String? preferenceError;
    try {
      if (await preferences.exists()) {
        final value = await preferences.readAsString();
        autoStart = value == _enabledPreference;
        if (!autoStart && value != _disabledPreference) {
          preferenceError = 'Duo could not read the automatic capture setting.';
        }
      }
    } on FileSystemException {
      preferenceError = 'Duo could not read the automatic capture setting.';
    }
    return DesktopCaptureController._(
      preferences: preferences,
      uiPreferences: uiPreferences,
      start: start,
      stop: stop,
      pause: pause,
      resume: resume,
      notesCommand: notesCommand,
      autoStart: autoStart,
      preferenceError: preferenceError,
      routesReady: routesReady,
      elapsedStopwatch: elapsedStopwatch,
    );
  }

  final File _preferences;
  final UiPreferencesStore? _uiPreferences;
  bool _companionPinned;
  final StartDesktopCapture _start;
  final StopDesktopCapture _stop;
  final StopDesktopCapture? _pause, _resume;
  final Object? Function(String, Object?)? notesCommand;
  void Function(String meetingId)? onReviewHeadsUp;
  DesktopMeetingOffer? _offer;
  String? _currentOccurrence;
  bool _consumed = false;
  bool _joinedSeen = false;
  Timer? _offerTimeout;
  Future<void>? _operation;
  Future<bool>? _exitAttempt;
  bool _exiting = false;
  bool _disposed = false;
  bool _endedDuringStart = false;
  bool _linuxConnected = false;
  bool _autoStart;
  bool _routesReady;
  bool _savingPreference = false;
  String? _preferenceError;
  String? _captureError;
  final Stopwatch _elapsedWatch;
  DesktopCaptureState _state = DesktopCaptureState.idle;

  DesktopMeetingOffer? get offer => _offer;
  DesktopCaptureState get state => _state;

  /// Authoritative active recording elapsed duration, paused while capture is
  /// paused and reset when capture returns to [DesktopCaptureState.idle].
  Duration get elapsed => _elapsedWatch.elapsed;
  String? get captureError => _captureError;
  String? get preferenceError => _preferenceError;
  bool get autoStart => _autoStart;
  bool get savingPreference => _savingPreference;
  bool get canStart =>
      !_disposed &&
      !_exiting &&
      _routesReady &&
      state == DesktopCaptureState.idle;
  bool get canStop =>
      !_disposed &&
      !_exiting &&
      (state == DesktopCaptureState.recording ||
          state == DesktopCaptureState.paused);
  bool get canPause =>
      !_disposed &&
      !_exiting &&
      state == DesktopCaptureState.recording &&
      _pause != null;
  bool get canResume =>
      !_disposed &&
      !_exiting &&
      state == DesktopCaptureState.paused &&
      _resume != null;

  void setRoutesReady(bool ready) {
    if (_disposed || _routesReady == ready) return;
    _routesReady = ready;
    notifyListeners();
  }

  Future<void> connectLinux() async {
    if (!(Platform.isLinux || Platform.isWindows) ||
        _linuxConnected ||
        _disposed) {
      return;
    }
    _linuxConnected = true;
    _linuxChannel.setMethodCallHandler(_onLinuxAction);
    addListener(_updateLinux);
    _uiPreferences?.addListener(_syncCompanionPin);
    _companionPinned =
        _uiPreferences?.preferences.companionPinned ?? _companionPinned;
    await _sendLinuxState();
  }

  Future<void> setAutoStart(bool enabled) async {
    if (_savingPreference || _exiting || _disposed) return;
    _savingPreference = true;
    if (!enabled) _autoStart = false;
    _preferenceError = null;
    notifyListeners();
    Directory? staging;
    try {
      await _preferences.parent.create(recursive: true);
      staging = await _preferences.parent.createTemp('.capture-settings-');
      final staged = File('${staging.path}/preference');
      await staged.writeAsString(
        enabled ? _enabledPreference : _disabledPreference,
        flush: true,
      );
      await staged.rename(_preferences.path);
      _autoStart = enabled;
    } on FileSystemException {
      _preferenceError = enabled
          ? 'Duo could not save the automatic capture setting.'
          : 'Automatic capture is off for this run. Duo could not save the setting.';
    } finally {
      try {
        await staging?.delete(recursive: true);
      } on FileSystemException {
        // The preference is committed by rename. The staging directory is empty
        // after a successful write.
      }
      _savingPreference = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// Supply fresh monotonic updates from one detector. Use a distinct occurrence
  /// ID per meeting and call [withdrawOffer] when evidence expires.
  void observe(DesktopMeetingOffer detected) {
    if (_disposed || detected.occurrenceId.isEmpty) return;
    if (detected.occurrenceId != _currentOccurrence) {
      _clearOffer();
      _currentOccurrence = detected.occurrenceId;
      _consumed = false;
      _joinedSeen = false;
    }
    if (_consumed) return;
    if (_exiting || state != DesktopCaptureState.idle) {
      _consumed = true;
      return;
    }

    if (_offer == null) {
      _offerTimeout = Timer(
        const Duration(minutes: 1),
        () => dismissOffer(detected.occurrenceId),
      );
    }
    final previous = _offer;
    final joinedNow = detected.verifiedJoined && !_joinedSeen;
    _joinedSeen |= detected.verifiedJoined;
    _offer = detected;
    if (_autoStart && !_savingPreference && joinedNow && canStart) {
      unawaited(acceptOffer(detected.occurrenceId));
      return;
    }
    if (previous?.application != detected.application ||
        previous?.verifiedJoined != detected.verifiedJoined) {
      notifyListeners();
    }
  }

  void withdrawOffer(String occurrenceId) {
    dismissOffer(occurrenceId);
  }

  void dismissOffer(String occurrenceId) {
    if (_currentOccurrence != occurrenceId || _consumed) return;
    _consumeOffer();
    notifyListeners();
  }

  Future<void> acceptOffer(String occurrenceId) async {
    final offered = _offer;
    if (!canStart || offered?.occurrenceId != occurrenceId) return;
    await _begin(offered);
  }

  Future<void> startManual() async {
    if (!canStart) return;
    await _begin(null);
  }

  Future<void> _begin(DesktopMeetingOffer? offered) async {
    _consumeOffer();
    _endedDuringStart = false;
    await _transition(
      pending: DesktopCaptureState.starting,
      success: DesktopCaptureState.recording,
      failure: DesktopCaptureState.idle,
      action: () => _start(offered),
      failureMessage: 'Could not start capture. Check audio access and retry.',
    );
  }

  /// Report unsolicited completion of the current host-owned capture session.
  /// The host must discard completions from older sessions.
  void captureEnded({String? message}) {
    if (_disposed) return;
    if (state == DesktopCaptureState.starting ||
        state == DesktopCaptureState.resuming ||
        state == DesktopCaptureState.pausing) {
      _endedDuringStart = true;
      _captureError = message;
    } else if (state == DesktopCaptureState.recording) {
      _setState(DesktopCaptureState.idle);
      _captureError = message;
      notifyListeners();
    } else if (state == DesktopCaptureState.stopping) {
      _captureError = message;
    }
  }

  void reportIssue(String message) {
    if (_disposed) return;
    _captureError = message;
    notifyListeners();
  }

  Future<void> stop() async {
    if (!canStop) return;
    await _finishRecording();
  }

  Future<void> pause() async {
    if (!canPause) return;
    _endedDuringStart = false;
    await _transition(
      pending: DesktopCaptureState.pausing,
      success: DesktopCaptureState.paused,
      failure: DesktopCaptureState.paused,
      action: _pause!,
      failureMessage: 'Could not pause capture.',
    );
  }

  Future<void> resume() async {
    if (!canResume) return;
    _endedDuringStart = false;
    await _transition(
      pending: DesktopCaptureState.resuming,
      success: DesktopCaptureState.recording,
      failure: DesktopCaptureState.paused,
      action: _resume!,
      failureMessage: 'Could not resume capture. Check the audio routes.',
    );
  }

  Future<void> _finishRecording() => _transition(
    pending: DesktopCaptureState.stopping,
    success: DesktopCaptureState.idle,
    failure: state,
    action: _stop,
    failureMessage: 'Could not stop capture. Retry before quitting.',
  );

  void _setState(DesktopCaptureState next) {
    _state = next;
    switch (next) {
      case DesktopCaptureState.recording:
        if (!_elapsedWatch.isRunning) {
          _elapsedWatch.start();
        }
      case DesktopCaptureState.paused:
      case DesktopCaptureState.pausing:
      case DesktopCaptureState.resuming:
      case DesktopCaptureState.stopping:
        _elapsedWatch.stop();
      case DesktopCaptureState.idle:
      case DesktopCaptureState.starting:
        _elapsedWatch
          ..stop()
          ..reset();
    }
  }

  Future<void> _transition({
    required DesktopCaptureState pending,
    required DesktopCaptureState success,
    required DesktopCaptureState failure,
    required Future<void> Function() action,
    required String failureMessage,
  }) async {
    final done = Completer<void>();
    _operation = done.future;
    _setState(pending);
    _captureError = null;
    notifyListeners();
    try {
      await action();
      _setState(
        (pending == DesktopCaptureState.starting ||
                    pending == DesktopCaptureState.resuming ||
                    pending == DesktopCaptureState.pausing) &&
                _endedDuringStart
            ? DesktopCaptureState.idle
            : success,
      );
    } catch (error) {
      _setState(failure);
      _captureError = error is DesktopCaptureFailure
          ? error.message
          : failureMessage;
    } finally {
      _operation = null;
      done.complete();
      if (!_disposed) notifyListeners();
    }
  }

  /// A cancelable quit must await this before closing the workspace.
  /// Failure keeps the current recording and allows the user to retry.
  Future<bool> prepareToExit() => _exitAttempt ??= _prepareToExit();

  Future<bool> _prepareToExit() async {
    _exiting = true;
    _consumeOffer();
    notifyListeners();
    await _operation;
    if (state == DesktopCaptureState.recording ||
        state == DesktopCaptureState.paused) {
      await _finishRecording();
    }
    if (state == DesktopCaptureState.idle) {
      await _notifyNativePrepareToExit();
      return true;
    }
    _exiting = false;
    _exitAttempt = null;
    notifyListeners();
    return false;
  }

  void _clearOffer() {
    _offer = null;
    _offerTimeout?.cancel();
    _offerTimeout = null;
  }

  void _consumeOffer() {
    _consumed = true;
    _clearOffer();
  }

  Future<Object?> _onLinuxAction(MethodCall call) async {
    switch (call.method) {
      case 'startManual':
        await startManual();
      case 'acceptOffer':
        await acceptOffer(call.arguments as String);
      case 'dismissOffer':
        dismissOffer(call.arguments as String);
      case 'stop':
        await stop();
      case 'pause':
        await pause();
      case 'resume':
        await resume();
      case 'setCompanionPinned':
        if (call.arguments case final bool pinned) {
          if (_uiPreferences case final preferences?) {
            await preferences.update(companionPinned: pinned);
          } else {
            _companionPinned = pinned;
            await _sendLinuxState();
          }
        } else {
          throw PlatformException(code: 'invalid-companion-pin');
        }
      case 'headsUpReview':
        if (call.arguments case final String meetingId) {
          onReviewHeadsUp?.call(meetingId);
        }
      default:
        if (call.method.startsWith('notes') && notesCommand != null) {
          try {
            return notesCommand!(call.method, call.arguments);
          } catch (_) {
            throw PlatformException(
              code: 'notes-failed',
              message:
                  'Could not save or open the note. Review the note and retry.',
            );
          }
        }
        throw MissingPluginException();
    }
    return null;
  }

  void _updateLinux() => unawaited(_sendLinuxState());

  void _syncCompanionPin() {
    final pinned = _uiPreferences!.preferences.companionPinned;
    if (pinned == _companionPinned) return;
    _companionPinned = pinned;
    _updateLinux();
  }

  /// Updates the companion window's follow-up count. [latest] shows a short
  /// Heads Up line there ("Decision · Book the venue") for a few seconds.
  Future<void> refreshOverlayHeadsUp(
    String meeting,
    int count, {
    ({String kind, String title, bool updated})? latest,
  }) async {
    if (!_linuxConnected) return;
    try {
      await _linuxChannel.invokeMethod<void>('refreshHeadsUp', {
        'meeting': meeting,
        'count': count,
        if (latest != null) ...{
          'latestKind': latest.kind,
          'latestTitle': latest.title,
          'latestUpdated': latest.updated,
        },
      });
    } on PlatformException {
      // The notebook can still open heads-up review.
    } on MissingPluginException {
      // Some hosts have no native overlay.
    }
  }

  Future<void> refreshOverlayNotes() async {
    if (!_linuxConnected) return;
    try {
      await _linuxChannel.invokeMethod<void>('refreshNotes');
    } on PlatformException {
      // Meeting Notes remains available if the native view has closed.
    } on MissingPluginException {
      // Hosts without the Flutter Linux runner use the notebook view.
    }
  }

  Future<void> _notifyNativePrepareToExit() async {
    if (!_linuxConnected) return;
    try {
      await _linuxChannel.invokeMethod<void>('prepareToExit');
    } on PlatformException {
      // Allow exit even if the native bridge rejects or is unavailable.
    } on MissingPluginException {
      // Tests and hosts without a native exit hook can still exit cleanly.
    }
  }

  Future<void> _sendLinuxState() async {
    try {
      await _linuxChannel.invokeMethod<void>('update', {
        'state': state.name,
        'elapsedMs': elapsed.inMilliseconds,
        'offerId': _offer?.occurrenceId,
        'application': _offer?.application,
        'verifiedJoined': _offer?.verifiedJoined,
        'error': _captureError,
        'canStart': canStart,
        'canStop': canStop,
        'canPause': canPause,
        'canResume': canResume,
        'companionPinned': _companionPinned,
        'notesCapture': notesCommand?.call('notesCapture', null),
      });
    } on PlatformException {
      // In-app actions remain usable if the native bridge fails.
    } on MissingPluginException {
      // Flutter tests and non-runner hosts still have the in-app controls.
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _elapsedWatch.stop();
    _clearOffer();
    if (_linuxConnected) {
      _uiPreferences?.removeListener(_syncCompanionPin);
      _linuxChannel.setMethodCallHandler(null);
    }
    super.dispose();
  }
}
