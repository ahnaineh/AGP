import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'ui/preferences/ui_preferences.dart';

/// What screen sharing and screen recording see of Duo's windows.
enum ScreenShareProtection {
  /// The native side has not answered yet.
  checking('Checking…'),

  /// Duo's windows are left out of the capture (Windows 10 2004 or later).
  hidden('Hidden from screen share'),

  /// Older Windows shows a black box where Duo's windows are.
  blackBox('Shown as a black box on this Windows version'),

  /// The user turned hiding off.
  visible('Visible when you share your screen'),

  /// No runner support: Linux, macOS without a runner, or a missing channel.
  unsupported('Not supported on this system'),

  /// Windows refused the change for at least one Duo window.
  failed('Windows refused the change. Turn it off and on to retry.');

  const ScreenShareProtection(this.label);

  final String label;
}

/// Hides Duo's windows (main window, recording pop-out, visuals) from screen
/// sharing and screen recording through the Windows runner.
///
/// The runner hides every window before its first frame. [follow] then sends
/// the saved [UiPreferences.hideFromScreenShare] value and keeps it in sync.
/// Only Windows is supported; elsewhere the status is
/// [ScreenShareProtection.unsupported] and nothing is sent.
class ScreenSharePrivacy extends ChangeNotifier {
  ScreenSharePrivacy({MethodChannel? channel, bool? supported})
    : _channel = channel ?? defaultChannel,
      supported = supported ?? Platform.isWindows {
    if (!this.supported) _status = ScreenShareProtection.unsupported;
  }

  static const String channelName = 'org.agp.notebook/screen_privacy';
  static const MethodChannel defaultChannel = MethodChannel(channelName);

  final MethodChannel _channel;

  /// Whether this platform has a runner that can hide windows.
  final bool supported;

  ScreenShareProtection _status = ScreenShareProtection.checking;
  ScreenShareProtection get status => _status;

  int? _windowsBuild;

  /// The Windows build the runner reported, when known.
  int? get windowsBuild => _windowsBuild;

  ValueListenable<UiPreferences>? _source;
  bool? _applied;
  int _serial = 0;
  bool _disposed = false;

  /// Applies [source]'s setting now and again whenever it changes. The
  /// returned future completes after the first apply.
  Future<void> follow(ValueListenable<UiPreferences> source) {
    if (identical(source, _source)) return Future<void>.value();
    _source?.removeListener(_sourceChanged);
    _source = source..addListener(_sourceChanged);
    _applied = null;
    return _sourceChanged();
  }

  /// Stops following the store passed to [follow].
  void unfollow() {
    _source?.removeListener(_sourceChanged);
    _source = null;
  }

  Future<void> _sourceChanged() async {
    final hidden = _source?.value.hideFromScreenShare;
    if (hidden == null || hidden == _applied) return;
    _applied = hidden;
    await apply(hidden);
  }

  /// Hides or shows every Duo window in screen sharing.
  Future<ScreenShareProtection> apply(bool hidden) async {
    if (!supported) return _set(ScreenShareProtection.unsupported);
    final serial = ++_serial;
    ScreenShareProtection next;
    try {
      final reply = await _channel.invokeMapMethod<String, Object?>(
        'setHidden',
        {'hidden': hidden},
      );
      next = _parse(reply, hidden);
    } on MissingPluginException {
      next = ScreenShareProtection.unsupported;
    } on PlatformException {
      next = ScreenShareProtection.failed;
    }
    // A later toggle already answered.
    if (serial != _serial) return _status;
    return _set(next);
  }

  ScreenShareProtection _parse(Map<String, Object?>? reply, bool hidden) {
    if (reply == null) return ScreenShareProtection.failed;
    if (reply['build'] case final int build when build > 0) {
      _windowsBuild = build;
    }
    final failures = reply['failures'];
    if (failures is int && failures > 0) {
      return ScreenShareProtection.failed;
    }
    return switch (reply['mode']) {
      'excludeFromCapture' => ScreenShareProtection.hidden,
      'monitor' => ScreenShareProtection.blackBox,
      'none' when !hidden => ScreenShareProtection.visible,
      _ => ScreenShareProtection.failed,
    };
  }

  ScreenShareProtection _set(ScreenShareProtection next) {
    if (next != _status) {
      _status = next;
      if (!_disposed) notifyListeners();
    }
    return next;
  }

  @override
  void dispose() {
    _disposed = true;
    unfollow();
    super.dispose();
  }
}
