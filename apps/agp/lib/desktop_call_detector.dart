import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';

/// A call app Duo knows how to name.
@immutable
final class CallApp {
  const CallApp(this.id, this.name, {this.browser = false});

  /// Stable id used for the ignore list, e.g. `zoom` or `chrome`.
  final String id;
  final String name;

  /// A browser using the mic is probably a web call such as Google Meet.
  final bool browser;

  @override
  bool operator ==(Object other) =>
      other is CallApp &&
      other.id == id &&
      other.name == name &&
      other.browser == browser;

  @override
  int get hashCode => Object.hash(id, name, browser);

  @override
  String toString() => 'CallApp($id)';
}

const _zoom = CallApp('zoom', 'Zoom');
const _teams = CallApp('teams', 'Microsoft Teams');
const _webex = CallApp('webex', 'Webex');
const _slack = CallApp('slack', 'Slack');
const _discord = CallApp('discord', 'Discord');
const _skype = CallApp('skype', 'Skype');

/// Program names (lower case, no `.exe`) that are call apps.
const Map<String, CallApp> _programs = {
  'zoom': _zoom,
  'zoom.real': _zoom,
  'teams': _teams,
  'ms-teams': _teams,
  'msteams': _teams,
  'teams-for-linux': _teams,
  'ciscocollabhost': _webex,
  'ciscowebexstart': _webex,
  'webexmta': _webex,
  'atmgr': _webex,
  'webex': _webex,
  'slack': _slack,
  'discord': _discord,
  'discordptb': _discord,
  'discordcanary': _discord,
  'skype': _skype,
  'skypeapp': _skype,
  'skypeforlinux': _skype,
  'chrome': CallApp('chrome', 'Chrome', browser: true),
  'google-chrome': CallApp('chrome', 'Chrome', browser: true),
  'chromium': CallApp('chromium', 'Chromium', browser: true),
  'msedge': CallApp('edge', 'Microsoft Edge', browser: true),
  'microsoft-edge': CallApp('edge', 'Microsoft Edge', browser: true),
  'firefox': CallApp('firefox', 'Firefox', browser: true),
  'brave': CallApp('brave', 'Brave', browser: true),
  'brave-browser': CallApp('brave', 'Brave', browser: true),
  'opera': CallApp('opera', 'Opera', browser: true),
};

/// Matches a program file name or path, e.g. `C:\…\Zoom.exe` or `zoom`.
CallApp? callAppForProgram(String program) {
  var name = program.trim().toLowerCase();
  final slash = name.lastIndexOf(RegExp(r'[\\/#]'));
  if (slash >= 0) name = name.substring(slash + 1);
  if (name.endsWith('.exe')) name = name.substring(0, name.length - 4);
  return _programs[name];
}

/// Matches a Store package family name, e.g. `MSTeams_8wekyb3d8bbwe`.
CallApp? callAppForPackage(String family) {
  final name = family.toLowerCase().split('_').first;
  for (final (marker, app) in const [
    ('teams', _teams),
    ('skype', _skype),
    ('slack', _slack),
    ('zoom', _zoom),
    ('webex', _webex),
    ('discord', _discord),
  ]) {
    if (name.contains(marker)) return app;
  }
  return null;
}

/// One app entry from the Windows microphone consent store.
///
/// Windows writes `LastUsedTimeStart` when an app opens the mic and
/// `LastUsedTimeStop` when it closes it. Stop is 0 while the mic is open.
typedef MicrophoneUsage = ({
  String key,
  bool packaged,
  int lastStart,
  int lastStop,
});

/// The call apps using the mic right now, without [selfPath] (Duo).
List<CallApp> activeCallApps(
  Iterable<MicrophoneUsage> usage, {
  String? selfPath,
}) {
  final self = selfPath == null ? null : _registryPath(selfPath);
  final found = <String, CallApp>{};
  for (final entry in usage) {
    if (entry.lastStart == 0 || entry.lastStop != 0) continue;
    if (!entry.packaged && entry.key.toLowerCase() == self) continue;
    final app = entry.packaged
        ? callAppForPackage(entry.key)
        : callAppForProgram(entry.key);
    if (app != null) found.putIfAbsent(app.id, () => app);
  }
  return List.unmodifiable(found.values);
}

String _registryPath(String path) => path.replaceAll('\\', '#').toLowerCase();

/// Reads which processes have a microphone open.
abstract interface class MicrophoneProbe {
  /// The call apps using the mic now. Throws when the probe cannot run.
  Future<List<CallApp>> read();
}

/// Windows: the CapabilityAccessManager consent store under HKCU.
final class WindowsMicrophoneProbe implements MicrophoneProbe {
  WindowsMicrophoneProbe({String? selfPath})
    : _selfPath = selfPath ?? Platform.resolvedExecutable;

  final String _selfPath;
  _Registry? _registry;

  static const _root =
      r'Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager'
      r'\ConsentStore\microphone';

  @override
  Future<List<CallApp>> read() async {
    final registry = _registry ??= _Registry();
    return activeCallApps([
      ...registry.usage(_root, packaged: true),
      ...registry.usage('$_root\\NonPackaged', packaged: false),
    ], selfPath: _selfPath);
  }
}

typedef _OpenKeyNative = Int32 Function(
  IntPtr,
  Pointer<Utf16>,
  Uint32,
  Uint32,
  Pointer<IntPtr>,
);
typedef _OpenKey = int Function(int, Pointer<Utf16>, int, int, Pointer<IntPtr>);
typedef _EnumKeyNative = Int32 Function(
  IntPtr,
  Uint32,
  Pointer<Utf16>,
  Pointer<Uint32>,
  Pointer<Uint32>,
  Pointer<Utf16>,
  Pointer<Uint32>,
  Pointer<Void>,
);
typedef _EnumKey = int Function(
  int,
  int,
  Pointer<Utf16>,
  Pointer<Uint32>,
  Pointer<Uint32>,
  Pointer<Utf16>,
  Pointer<Uint32>,
  Pointer<Void>,
);
typedef _GetValueNative = Int32 Function(
  IntPtr,
  Pointer<Utf16>,
  Pointer<Utf16>,
  Uint32,
  Pointer<Uint32>,
  Pointer<Void>,
  Pointer<Uint32>,
);
typedef _GetValue = int Function(
  int,
  Pointer<Utf16>,
  Pointer<Utf16>,
  int,
  Pointer<Uint32>,
  Pointer<Void>,
  Pointer<Uint32>,
);
typedef _CloseKeyNative = Int32 Function(IntPtr);
typedef _CloseKey = int Function(int);

/// Minimal advapi32 bindings: enough to list subkeys and read two QWORDs.
final class _Registry {
  _Registry() {
    final api = DynamicLibrary.open('advapi32.dll');
    _open = api.lookupFunction<_OpenKeyNative, _OpenKey>('RegOpenKeyExW');
    _enum = api.lookupFunction<_EnumKeyNative, _EnumKey>('RegEnumKeyExW');
    _get = api.lookupFunction<_GetValueNative, _GetValue>('RegGetValueW');
    _close = api.lookupFunction<_CloseKeyNative, _CloseKey>('RegCloseKey');
  }

  late final _OpenKey _open;
  late final _EnumKey _enum;
  late final _GetValue _get;
  late final _CloseKey _close;

  // (HKEY)(ULONG_PTR)(LONG)0x80000001, sign-extended as in WinReg.h.
  static const _currentUser = -0x7fffffff;
  static const _keyRead = 0x20019;
  static const _qword = 0x48; // RRF_RT_REG_QWORD
  static const _noMoreItems = 259;
  static const _maxName = 512;

  List<MicrophoneUsage> usage(String path, {required bool packaged}) =>
      using((arena) {
        final key = arena<IntPtr>();
        if (_open(
              _currentUser,
              path.toNativeUtf16(allocator: arena),
              0,
              _keyRead,
              key,
            ) !=
            0) {
          return const [];
        }
        try {
          final found = <MicrophoneUsage>[];
          final name = arena<Uint16>(_maxName).cast<Utf16>();
          final length = arena<Uint32>();
          final startName = 'LastUsedTimeStart'.toNativeUtf16(allocator: arena);
          final stopName = 'LastUsedTimeStop'.toNativeUtf16(allocator: arena);
          final value = arena<Uint64>();
          final size = arena<Uint32>();
          int read(Pointer<Utf16> subkey, Pointer<Utf16> field) {
            size.value = 8;
            value.value = 0;
            return _get(
                      key.value,
                      subkey,
                      field,
                      _qword,
                      nullptr,
                      value.cast(),
                      size,
                    ) ==
                    0
                ? value.value
                : 0;
          }

          for (var index = 0; index < 4096; index++) {
            length.value = _maxName;
            final status = _enum(
              key.value,
              index,
              name,
              length,
              nullptr,
              nullptr,
              nullptr,
              nullptr,
            );
            if (status == _noMoreItems) break;
            if (status != 0) continue;
            final subkey = name.toDartString(length: length.value);
            if (subkey == 'NonPackaged') continue;
            found.add((
              key: subkey,
              packaged: packaged,
              lastStart: read(name, startName),
              lastStop: read(name, stopName),
            ));
          }
          return found;
        } finally {
          _close(key.value);
        }
      });
}

/// Linux (best effort): `pactl list source-outputs` lists mic streams.
final class PactlMicrophoneProbe implements MicrophoneProbe {
  PactlMicrophoneProbe({int? selfPid}) : _selfPid = selfPid ?? pid;

  final int _selfPid;

  @override
  Future<List<CallApp>> read() async {
    final result = await Process.run(
      'pactl',
      const ['list', 'source-outputs'],
      environment: const {'LC_ALL': 'C'},
    ).timeout(const Duration(seconds: 2));
    if (result.exitCode != 0) {
      throw ProcessException('pactl', const [], 'exit ${result.exitCode}');
    }
    return parsePactlSourceOutputs(result.stdout as String, selfPid: _selfPid);
  }
}

/// Parses `pactl list source-outputs` (C locale) into call apps.
List<CallApp> parsePactlSourceOutputs(String output, {int? selfPid}) {
  final found = <String, CallApp>{};
  for (final block in output.split(
    RegExp(r'^Source Output #', multiLine: true),
  )) {
    final properties = <String, String>{};
    for (final match in RegExp(
      r'^\s*([a-z0-9_.]+) = "(.*)"\s*$',
      multiLine: true,
    ).allMatches(block)) {
      properties[match[1]!] = match[2]!;
    }
    if (selfPid != null && properties['application.process.id'] == '$selfPid') {
      continue;
    }
    final app = [
      properties['application.process.binary'],
      properties['application.id'],
      properties['application.name'],
    ].nonNulls.map(callAppForProgram).nonNulls.firstOrNull;
    if (app != null) found.putIfAbsent(app.id, () => app);
  }
  return List.unmodifiable(found.values);
}

/// Polls a [MicrophoneProbe] and emits the call apps using the mic.
final class CallDetector {
  CallDetector(this.probe, {this.interval = const Duration(seconds: 3)});

  final MicrophoneProbe probe;
  final Duration interval;

  /// The probe for this platform, or null when Duo cannot detect calls here
  /// (macOS).
  static MicrophoneProbe? probeForPlatform() {
    if (Platform.isWindows) return WindowsMicrophoneProbe();
    if (Platform.isLinux) return PactlMicrophoneProbe();
    return null;
  }

  /// A snapshot every [interval] while listened to. A failed read is skipped,
  /// so a missing `pactl` or registry key never ends a call by itself.
  Stream<List<CallApp>> watch() {
    Timer? timer;
    var reading = false;
    late final StreamController<List<CallApp>> controller;
    Future<void> tick() async {
      if (reading) return;
      reading = true;
      try {
        final apps = await probe.read();
        if (!controller.isClosed) controller.add(apps);
      } catch (_) {
        // Try again on the next tick.
      } finally {
        reading = false;
      }
    }

    controller = StreamController<List<CallApp>>(
      onListen: () {
        timer = Timer.periodic(interval, (_) => unawaited(tick()));
        unawaited(tick());
      },
      onCancel: () => timer?.cancel(),
    );
    return controller.stream;
  }
}
