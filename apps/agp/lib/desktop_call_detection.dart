import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'desktop_call_detector.dart';
import 'desktop_capture.dart';
import 'desktop_data_reset.dart' show writeDataFile;

export 'desktop_call_detector.dart' show CallApp;

/// Call detection settings, saved in `call-detection-v1.json`.
///
/// "Start recording automatically" is the existing capture preference
/// ([DesktopCaptureController.autoStart]), so the Record menu and Settings
/// always agree.
final class CallDetectionSettings extends ChangeNotifier {
  CallDetectionSettings._(this._file);

  /// Not saved to disk (tests).
  factory CallDetectionSettings.inMemory({
    bool detect = true,
    bool? stopWhenEnded,
    List<CallApp> ignored = const [],
  }) => CallDetectionSettings._(null)
    .._detect = detect
    .._stopWhenEnded = stopWhenEnded
    .._ignored.addAll({for (final app in ignored) app.id: app});

  static const fileName = 'call-detection-v1.json';

  static Future<CallDetectionSettings> open(Directory workspace) async {
    final settings = CallDetectionSettings._(
      File(p.join(workspace.path, fileName)),
    );
    await settings._load();
    return settings;
  }

  final File? _file;
  bool _detect = true;
  bool? _stopWhenEnded;
  final _ignored = <String, CallApp>{};
  String? _error;
  Future<void> _writes = Future.value();

  bool get detect => _detect;

  /// Null until the user picks a value; it then follows auto-start.
  bool? get stopWhenEndedChoice => _stopWhenEnded;
  bool stopWhenEnded({required bool autoStart}) => _stopWhenEnded ?? autoStart;
  List<CallApp> get ignored => List.unmodifiable(_ignored.values);
  bool isIgnored(String appId) => _ignored.containsKey(appId);
  String? get error => _error;

  Future<void> setDetect(bool value) => _change(() => _detect = value);
  Future<void> setStopWhenEnded(bool value) =>
      _change(() => _stopWhenEnded = value);
  Future<void> ignore(CallApp app) => _change(() => _ignored[app.id] = app);
  Future<void> unignore(String appId) => _change(() => _ignored.remove(appId));

  /// Waits for pending writes.
  Future<void> flush() => _writes;

  Future<void> _load() async {
    final file = _file!;
    try {
      if (!await file.exists()) return;
      final value = jsonDecode(await file.readAsString());
      if (value case {
        'version': 1,
        'detect': final bool detect,
        'ignored': final List<Object?> ignored,
      }) {
        _detect = detect;
        _stopWhenEnded = value['stopWhenEnded'] as bool?;
        for (final item in ignored) {
          if (item case {
            'id': final String id,
            'name': final String name,
            'browser': final bool browser,
          }) {
            _ignored[id] = CallApp(id, name, browser: browser);
          }
        }
      } else {
        _error = 'Call detection settings could not be read.';
      }
    } on Exception {
      _error = 'Call detection settings could not be read.';
    } on TypeError {
      _error = 'Call detection settings could not be read.';
    }
  }

  Future<void> _change(VoidCallback change) {
    change();
    _error = null;
    notifyListeners();
    final file = _file;
    if (file == null) return Future.value();
    final content = jsonEncode({
      'version': 1,
      'detect': _detect,
      'stopWhenEnded': _stopWhenEnded,
      'ignored': [
        for (final app in _ignored.values)
          {'id': app.id, 'name': app.name, 'browser': app.browser},
      ],
    });
    return _writes = _writes.then((_) async {
      try {
        await writeDataFile(file, content);
      } on FileSystemException {
        _error = 'Duo could not save the call detection settings.';
        notifyListeners();
      }
    });
  }
}

enum CallPromptKind {
  /// A call started and Duo is not recording: Record / Not now / Never.
  start,

  /// Duo started recording by itself.
  autoStarted,

  /// The call ended while recording: Stop / Keep recording.
  ended,
}

@immutable
final class CallPrompt {
  const CallPrompt(this.kind, this.app, {this.stopAfter});

  final CallPromptKind kind;
  final CallApp app;

  /// For [CallPromptKind.ended]: Duo stops the recording after this grace.
  final Duration? stopAfter;

  bool get autoStop => stopAfter != null;
}

/// Turns microphone snapshots into call prompts, and optionally starts and
/// stops recording.
///
/// A call must be seen for [confirmAfter] before Duo reacts, and missing for
/// [endAfter] before it counts as ended. "Not now" holds until that call
/// ends. Recording only starts through [DesktopCaptureController], so the
/// audio routes the user chose (their consent) are always required.
final class CallDetection extends ChangeNotifier {
  CallDetection({
    required this.settings,
    required this.capture,
    required this.watch,
    this.onNeedsAudioSetup,
    this.confirmAfter = const Duration(seconds: 5),
    this.endAfter = const Duration(seconds: 6),
    this.stopGrace = const Duration(seconds: 60),
  }) {
    settings.addListener(_settingsChanged);
    capture.addListener(_captureChanged);
    _lastState = capture.state;
    _settingsChanged();
  }

  final CallDetectionSettings settings;
  final DesktopCaptureController capture;

  /// Polls the call apps using the mic. Null where detection is unsupported.
  final Stream<List<CallApp>> Function()? watch;

  /// Record was pressed but no audio routes are chosen yet.
  final VoidCallback? onNeedsAudioSetup;
  final Duration confirmAfter, endAfter, stopGrace;

  StreamSubscription<List<CallApp>>? _subscription;
  final _candidates = <String, (CallApp, Timer)>{};
  final _calls = <String, CallApp>{};
  final _ending = <String, Timer>{};
  final _declined = <String>{};

  /// Confirmed calls waiting for the visible prompt to clear, oldest first.
  final _pending = <String>{};
  Timer? _stopTimer;
  CallPrompt? _prompt;
  bool _disposed = false;
  late DesktopCaptureState _lastState;

  /// False on platforms without a microphone probe (macOS).
  bool get supported => watch != null;
  bool get watching => _subscription != null;
  CallPrompt? get prompt => _prompt;

  /// Confirmed calls that are still going.
  List<CallApp> get calls => List.unmodifiable(_calls.values);

  bool get autoStart => capture.autoStart;
  bool get stopWhenEnded => settings.stopWhenEnded(autoStart: autoStart);

  Future<void> setAutoStart(bool value) => capture.setAutoStart(value);

  /// Starts recording from a [CallPromptKind.start] prompt.
  Future<void> record() async {
    final prompt = _prompt;
    if (prompt?.kind != CallPromptKind.start) return;
    if (!capture.canStart) {
      onNeedsAudioSetup?.call();
      return;
    }
    // Starting hides the prompt (see [_captureChanged]), so a waiting call
    // is not offered while this one starts recording.
    await capture.startManual();
    if (_prompt?.kind == CallPromptKind.start) _setPrompt(null);
  }

  /// Hides the start prompt until this call ends.
  void notNow() {
    final prompt = _prompt;
    if (prompt?.kind != CallPromptKind.start) return;
    _declined.add(prompt!.app.id);
    if (capture.offer case final offer?) {
      capture.dismissOffer(offer.occurrenceId);
    }
    _setPrompt(null);
  }

  /// Never prompts for this app again (until removed in Settings).
  Future<void> neverForApp() async {
    final prompt = _prompt;
    if (prompt == null) return;
    _forget(prompt.app.id);
    _setPrompt(null);
    await settings.ignore(prompt.app);
  }

  Future<void> stopRecording() async {
    _stopTimer?.cancel();
    _stopTimer = null;
    _setPrompt(null);
    await capture.stop();
  }

  /// Keeps recording after the call ended, or closes the auto-start notice.
  void dismiss() {
    if (_prompt?.kind == CallPromptKind.start) return notNow();
    _stopTimer?.cancel();
    _stopTimer = null;
    _setPrompt(null);
  }

  void _settingsChanged() {
    final run = settings.detect && watch != null && !_disposed;
    if (run && _subscription == null) {
      _subscription = watch!().listen(_snapshot);
    } else if (!run && _subscription != null) {
      unawaited(_subscription!.cancel());
      _subscription = null;
      _reset();
    }
    for (final id in [..._calls.keys, ..._candidates.keys]) {
      if (settings.isIgnored(id)) _forget(id);
    }
    if (_prompt case final prompt? when settings.isIgnored(prompt.app.id)) {
      if (prompt.kind == CallPromptKind.start) _setPrompt(null);
    }
    _syncEndPrompt();
    if (!_disposed) notifyListeners();
  }

  void _reset() {
    for (final (_, timer) in _candidates.values) {
      timer.cancel();
    }
    for (final timer in _ending.values) {
      timer.cancel();
    }
    _candidates.clear();
    _ending.clear();
    _calls.clear();
    _declined.clear();
    _pending.clear();
    _stopTimer?.cancel();
    _stopTimer = null;
    _prompt = null;
  }

  void _forget(String id) {
    _candidates.remove(id)?.$2.cancel();
    _ending.remove(id)?.cancel();
    _calls.remove(id);
    _declined.remove(id);
    _pending.remove(id);
  }

  void _snapshot(List<CallApp> apps) {
    if (_disposed || !settings.detect) return;
    final present = {
      for (final app in apps)
        if (!settings.isIgnored(app.id)) app.id: app,
    };
    for (final MapEntry(key: id, value: app) in present.entries) {
      if (_calls.containsKey(id)) {
        _ending.remove(id)?.cancel();
      } else if (!_candidates.containsKey(id)) {
        _candidates[id] = (app, Timer(confirmAfter, () => _confirm(id)));
      }
    }
    for (final id in [..._candidates.keys]) {
      if (!present.containsKey(id)) _candidates.remove(id)!.$2.cancel();
    }
    for (final id in _calls.keys) {
      if (!present.containsKey(id)) {
        _ending.putIfAbsent(id, () => Timer(endAfter, () => _end(id)));
      }
    }
  }

  void _confirm(String id) {
    final candidate = _candidates.remove(id);
    if (_disposed || candidate == null) return;
    final app = candidate.$1;
    _calls[id] = app;
    if (_prompt?.kind == CallPromptKind.ended) {
      // Back in a call before the recording stopped: keep recording.
      _stopTimer?.cancel();
      _stopTimer = null;
      _setPrompt(null);
    }
    if (capture.state != DesktopCaptureState.idle || _declined.contains(id)) {
      notifyListeners();
      return;
    }
    if (_prompt != null) {
      _pending.add(id);
      notifyListeners();
      return;
    }
    _offer(app);
  }

  /// Offers [app]'s call: starts recording in auto mode, else asks.
  void _offer(CallApp app) {
    if (capture.autoStart && capture.canStart) {
      _setPrompt(CallPrompt(CallPromptKind.autoStarted, app));
      unawaited(capture.startManual());
      return;
    }
    _setPrompt(CallPrompt(CallPromptKind.start, app));
  }

  /// Offers the oldest waiting call once no prompt is showing.
  void _offerPending() {
    if (_disposed ||
        _prompt != null ||
        capture.state != DesktopCaptureState.idle) {
      return;
    }
    while (_pending.isNotEmpty) {
      final id = _pending.first;
      _pending.remove(id);
      final app = _calls[id];
      if (app == null || _declined.contains(id) || settings.isIgnored(id)) {
        continue;
      }
      return _offer(app);
    }
  }

  void _end(String id) {
    _ending.remove(id);
    final app = _calls.remove(id);
    _declined.remove(id);
    _pending.remove(id);
    if (_disposed || app == null) return;
    if (_prompt case final prompt?
        when prompt.app.id == id && prompt.kind != CallPromptKind.ended) {
      _prompt = null;
    }
    if (_calls.isNotEmpty || !capture.canStop) {
      _offerPending();
      notifyListeners();
      return;
    }
    _showEnded(app, auto: stopWhenEnded);
  }

  /// Keeps the end prompt and its timer in line with "Stop when the call
  /// ends", which may change during the grace period.
  void _syncEndPrompt() {
    final prompt = _prompt;
    if (prompt == null || prompt.kind != CallPromptKind.ended) return;
    final auto = stopWhenEnded;
    if (auto != prompt.autoStop) _showEnded(prompt.app, auto: auto);
  }

  void _showEnded(CallApp app, {required bool auto}) {
    _stopTimer?.cancel();
    _stopTimer = null;
    _setPrompt(
      CallPrompt(CallPromptKind.ended, app, stopAfter: auto ? stopGrace : null),
    );
    if (auto) {
      _stopTimer = Timer(stopGrace, () {
        _stopTimer = null;
        if (_prompt?.kind == CallPromptKind.ended && capture.canStop) {
          unawaited(stopRecording());
        }
      });
    }
  }

  void _captureChanged() {
    // Auto-start changes "Stop when the call ends" until the user sets it.
    _syncEndPrompt();
    final state = capture.state;
    if (state == _lastState) return;
    _lastState = state;
    // A recording covers any call waiting for a prompt.
    if (state != DesktopCaptureState.idle) _pending.clear();
    final kind = _prompt?.kind;
    if (state == DesktopCaptureState.idle &&
        (kind == CallPromptKind.ended || kind == CallPromptKind.autoStarted)) {
      _stopTimer?.cancel();
      _stopTimer = null;
      _setPrompt(null);
    } else if (state != DesktopCaptureState.idle &&
        kind == CallPromptKind.start) {
      _setPrompt(null);
    }
  }

  void _setPrompt(CallPrompt? prompt) {
    _prompt = prompt;
    if (prompt == null) _offerPending();
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    settings.removeListener(_settingsChanged);
    capture.removeListener(_captureChanged);
    unawaited(_subscription?.cancel());
    _subscription = null;
    _reset();
    super.dispose();
  }
}
