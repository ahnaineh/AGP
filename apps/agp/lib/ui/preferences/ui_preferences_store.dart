import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import 'ui_preferences.dart';

/// Persisted reactive controller for AGP's local UI preferences.
///
/// Implements both [ChangeNotifier] and [ValueListenable<UiPreferences>] so
/// widgets can rebuild live via `ListenableBuilder` or `ValueListenableBuilder`,
/// and agent tools can apply validated updates with instant UI feedback.
class UiPreferencesStore extends ChangeNotifier
    implements ValueListenable<UiPreferences> {
  UiPreferencesStore._(this._file, UiPreferences initial)
    : _preferences = UiPreferences.validated(
        themeMode: initial.themeMode,
        lightThemeId: initial.lightThemeId,
        darkThemeId: initial.darkThemeId,
        density: initial.density,
        fontScale: initial.fontScale,
        contrast: initial.contrast,
        chatWidth: initial.chatWidth,
        sidebarCollapsed: initial.sidebarCollapsed,
        sendWithEnter: initial.sendWithEnter,
        companionPinned: initial.companionPinned,
        meetingPanelOpen: initial.meetingPanelOpen,
        meetingPanelWidth: initial.meetingPanelWidth,
        customAccentHex: initial.customAccentHex,
        hideFromScreenShare: initial.hideFromScreenShare,
      );

  /// Creates a non-persistent store backed only by memory (ideal for tests).
  factory UiPreferencesStore.inMemory({
    UiPreferences initial = UiPreferences.defaults,
  }) => UiPreferencesStore._(null, initial);

  /// Creates a store persisted to `ui-preferences.json` inside [directory].
  /// Call [load] to restore previously saved preferences from disk.
  factory UiPreferencesStore.forDirectory(
    Directory directory, {
    UiPreferences initial = UiPreferences.defaults,
  }) => UiPreferencesStore._(File(p.join(directory.path, fileName)), initial);

  /// Opens a persistent store inside [directory] and loads any existing file.
  static Future<UiPreferencesStore> open(Directory directory) async {
    final store = UiPreferencesStore.forDirectory(directory);
    await store.load();
    return store;
  }

  static const String fileName = 'ui-preferences.json';
  static const int _maxFileBytes = 64 * 1024;

  final File? _file;
  UiPreferences _preferences;
  String? _loadError;
  String? _saveError;
  bool _disposed = false;
  Future<void> _writeChain = Future<void>.value();

  UiPreferences get preferences => _preferences;

  @override
  UiPreferences get value => _preferences;

  String? get loadError => _loadError;
  String? get saveError => _saveError;
  bool get isPersistent => _file != null;
  File? get storageFile => _file;

  /// Reads persisted preferences from disk if available. Malformed or oversized
  /// files fail safely to [UiPreferences.defaults] and record [loadError].
  Future<void> load() async {
    final file = _file;
    if (file == null) return;
    _loadError = null;
    try {
      if (!await file.exists()) return;
      final length = await file.length();
      if (length > _maxFileBytes) {
        _loadError = 'Saved UI preferences file exceeded size limit.';
        _applyInMemory(UiPreferences.defaults);
        return;
      }
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        _loadError = 'Saved UI preferences file was not a JSON object.';
        _applyInMemory(UiPreferences.defaults);
        return;
      }
      _applyInMemory(UiPreferences.fromJson(decoded));
    } on FormatException {
      _loadError = 'Saved UI preferences could not be parsed.';
      _applyInMemory(UiPreferences.defaults);
    } on FileSystemException {
      _loadError = 'Saved UI preferences could not be read.';
    }
  }

  /// Applies validated partial updates immediately and persists to disk.
  Future<UiPreferences> update({
    ThemeMode? themeMode,
    String? lightThemeId,
    String? darkThemeId,
    UiDensity? density,
    double? fontScale,
    double? contrast,
    AgpChatWidth? chatWidth,
    bool? sidebarCollapsed,
    bool? sendWithEnter,
    bool? companionPinned,
    bool? meetingPanelOpen,
    double? meetingPanelWidth,
    String? customAccentHex,
    bool clearCustomAccent = false,
    bool? hideFromScreenShare,
  }) {
    final next = _preferences.copyWith(
      themeMode: themeMode,
      lightThemeId: lightThemeId,
      darkThemeId: darkThemeId,
      density: density,
      fontScale: fontScale,
      contrast: contrast,
      chatWidth: chatWidth,
      sidebarCollapsed: sidebarCollapsed,
      sendWithEnter: sendWithEnter,
      companionPinned: companionPinned,
      meetingPanelOpen: meetingPanelOpen,
      meetingPanelWidth: meetingPanelWidth,
      customAccentHex: customAccentHex,
      clearCustomAccent: clearCustomAccent,
      hideFromScreenShare: hideFromScreenShare,
    );
    return setPreferences(next);
  }

  /// Replaces preferences with a validated copy of [next] and persists it.
  Future<UiPreferences> setPreferences(UiPreferences next) async {
    final validated = UiPreferences.validated(
      themeMode: next.themeMode,
      lightThemeId: next.lightThemeId,
      darkThemeId: next.darkThemeId,
      density: next.density,
      fontScale: next.fontScale,
      contrast: next.contrast,
      chatWidth: next.chatWidth,
      sidebarCollapsed: next.sidebarCollapsed,
      sendWithEnter: next.sendWithEnter,
      companionPinned: next.companionPinned,
      meetingPanelOpen: next.meetingPanelOpen,
      meetingPanelWidth: next.meetingPanelWidth,
      customAccentHex: next.customAccentHex,
      hideFromScreenShare: next.hideFromScreenShare,
    );
    final changed = _applyInMemory(validated);
    if (changed || _file != null && !_file.existsSync()) {
      await _persist();
    }
    return _preferences;
  }

  /// Resets the look and layout back to [UiPreferences.defaults] and
  /// persists. The screen sharing choice is a privacy setting, not part of
  /// the look, so it is kept.
  Future<UiPreferences> resetToDefaults() => setPreferences(
    UiPreferences.defaults.copyWith(
      hideFromScreenShare: _preferences.hideFromScreenShare,
    ),
  );

  /// Alias for [resetToDefaults].
  Future<UiPreferences> reset() => resetToDefaults();

  Future<void> setThemeMode(ThemeMode mode) => update(themeMode: mode);
  Future<void> flush() => _writeChain;
  Future<void> setLightTheme(String themeId) => update(lightThemeId: themeId);
  Future<void> setDarkTheme(String themeId) => update(darkThemeId: themeId);
  Future<void> setDensity(UiDensity density) => update(density: density);
  Future<void> setFontScale(double scale) => update(fontScale: scale);
  Future<void> setContrast(double contrast) => update(contrast: contrast);
  Future<void> setChatWidth(AgpChatWidth chatWidth) =>
      update(chatWidth: chatWidth);
  Future<void> setSidebarCollapsed(bool collapsed) =>
      update(sidebarCollapsed: collapsed);
  Future<void> toggleSidebar() =>
      update(sidebarCollapsed: !_preferences.sidebarCollapsed);
  Future<void> setSendWithEnter(bool sendWithEnter) =>
      update(sendWithEnter: sendWithEnter);
  Future<void> setHideFromScreenShare(bool hide) =>
      update(hideFromScreenShare: hide);

  /// Sets a custom `#RRGGBB` accent override, or clears it when [hex] is null
  /// or blank.
  Future<void> setCustomAccentHex(String? hex) {
    if (hex == null || hex.trim().isEmpty) {
      return update(clearCustomAccent: true);
    }
    return update(customAccentHex: hex);
  }

  bool _applyInMemory(UiPreferences next) {
    if (next == _preferences) return false;
    _preferences = next;
    if (!_disposed) notifyListeners();
    return true;
  }

  Future<void> _persist() {
    final file = _file;
    if (file == null) return Future<void>.value();
    final snapshot = _preferences;
    final write = _writeChain.then((_) => _writeAtomic(file, snapshot));
    _writeChain = write.catchError((Object _) {});
    return write;
  }

  Future<void> _writeAtomic(File file, UiPreferences snapshot) async {
    try {
      await file.parent.create(recursive: true);
      final encoded = const JsonEncoder.withIndent('  ')
          .convert(snapshot.toJson());
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString('$encoded\n', flush: true);
      await tmp.rename(file.path);
      _saveError = null;
    } on FileSystemException {
      _saveError = 'UI preferences could not be saved locally.';
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
