import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;

import '../theme/agp_theme_tokens.dart';

/// Cross-platform bridge for AGP's sandboxed native visual WebView host.
///
/// On Linux desktop, this talks to the dynamically loaded WebKit2GTK 4.1 host
/// registered on `org.agp.notebook/visual_webview`. On Windows desktop, it
/// talks to the sandboxed Microsoft Edge WebView2 host registered on the same
/// channel. On other platforms, unit tests without a mock handler, or systems
/// where the native WebView runtime (`libwebkit2gtk-4.1.so.0` on Linux or Edge
/// WebView2 Runtime on Windows) is unavailable, every method falls back
/// cleanly without throwing.
class VisualWebViewHost {
  const VisualWebViewHost({
    this.channel = defaultChannel,
    @visibleForTesting this.isLinuxOverride,
    @visibleForTesting this.isSupportedPlatformOverride,
  });

  /// Method channel shared with the native desktop runners.
  static const String channelName = 'org.agp.notebook/visual_webview';

  /// Default channel instance.
  static const MethodChannel defaultChannel = MethodChannel(channelName);

  /// Shared default host instance.
  static const VisualWebViewHost instance = VisualWebViewHost();

  final MethodChannel channel;

  @visibleForTesting
  final bool? isLinuxOverride;

  @visibleForTesting
  final bool? isSupportedPlatformOverride;

  /// Returns `true` when the native sandboxed visual WebView host is supported
  /// on the given platform flags (Linux or Windows desktop, never web).
  @visibleForTesting
  static bool isSupportedDesktopPlatform({
    required bool isLinux,
    required bool isWindows,
    bool isWeb = false,
  }) {
    if (isWeb) return false;
    return isLinux || isWindows;
  }

  bool get _isSupportedPlatform {
    final override = isSupportedPlatformOverride ?? isLinuxOverride;
    if (override != null) return override;
    return isSupportedDesktopPlatform(
      isLinux: Platform.isLinux,
      isWindows: Platform.isWindows,
      isWeb: kIsWeb,
    );
  }

  /// Builds the app-owned document before any model markup reaches a WebView.
  static String buildSandboxedHtmlDocument({
    required String bodyHtml,
    required AgpThemeTokens tokens,
    String? title,
    bool allowScripts = true,
  }) {
    final csp =
        "default-src 'none'; style-src 'unsafe-inline'; "
        "${allowScripts ? "script-src 'unsafe-inline'; " : ''}"
        "img-src data:; font-src data:; frame-src 'none'; child-src 'none'; "
        "base-uri 'none'; form-action 'none';";

    final provided = html.parse(bodyHtml);
    final pending = <dom.Element>[provided.documentElement!];
    const blockedTags = {
      'base',
      'frame',
      'frameset',
      'iframe',
      'fencedframe',
      'object',
      'embed',
      'portal',
    };
    while (pending.isNotEmpty) {
      final element = pending.removeLast();
      final tag = element.localName;
      if (blockedTags.contains(tag) ||
          (tag == 'meta' && element.attributes.containsKey('http-equiv')) ||
          (tag == 'input' &&
              element.attributes['type']?.toLowerCase() == 'file')) {
        element.remove();
        continue;
      }
      pending.addAll(element.children);
    }

    final colorScheme = tokens.isDark ? 'dark' : 'light';
    final providedTitle = provided.head!.querySelector('title');
    final appTitle = title?.trim();
    final document = html.parse(
      '<!DOCTYPE html><html><head>'
      '<meta http-equiv="Content-Security-Policy" content="$csp">'
      '<meta charset="utf-8">'
      '<meta name="viewport" content="width=device-width, initial-scale=1">'
      '<title></title>'
      '${_buildThemeStyleBlock(tokens)}</head><body></body></html>',
    );
    document.documentElement!.attributes.addAll(
      provided.documentElement!.attributes,
    );
    document.documentElement!.attributes['data-agp-theme'] = colorScheme;
    document.documentElement!.attributes.putIfAbsent('lang', () => 'en');
    document.head!
        .querySelector('title')!
        .text = appTitle != null && appTitle.isNotEmpty
        ? appTitle
        : providedTitle?.text ?? 'Visual Preview';
    providedTitle?.remove();
    document.head!.nodes.addAll(provided.head!.nodes);
    if (provided.body case final body?) {
      document.body!.attributes.addAll(body.attributes);
      document.body!.nodes.addAll(body.nodes);
    }
    return document.outerHtml;
  }

  /// Returns `true` when the native sandboxed WebView host is available on this
  /// platform and loaded its runtime library cleanly.
  Future<bool> isAvailable() async {
    if (!_isSupportedPlatform) return false;
    try {
      final result = await channel.invokeMethod<bool>('isAvailable');
      return result ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Renders [html] in a sandboxed offscreen WebView and returns PNG bytes, or
  /// `null` when unavailable or on timeout.
  ///
  /// Scripts are disabled by default (`allowScripts = false`) so inline
  /// previews never auto-execute untrusted JavaScript; scripts only run when
  /// the user explicitly opens [openInteractive].
  Future<Uint8List?> renderSnapshot({
    required String html,
    required AgpThemeTokens tokens,
    int width = 760,
    int height = 440,
    bool allowScripts = false,
  }) async {
    if (!_isSupportedPlatform) return null;
    final document = buildSandboxedHtmlDocument(
      bodyHtml: html,
      tokens: tokens,
      allowScripts: allowScripts,
    );
    try {
      final result = await channel.invokeMethod<Object?>(
        'renderSnapshot',
        <String, Object?>{
          'html': document,
          'backgroundHex': AgpThemeTokens.colorToHex(tokens.surface),
          'width': width,
          'height': height,
          'enableJavascript': allowScripts,
        },
      );
      if (result is Uint8List && result.isNotEmpty) {
        return result;
      }
      return null;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// Opens (or updates and presents) the native interactive sandboxed preview
  /// window with [html], returning `true` if opened successfully.
  Future<bool> openInteractive({
    required String title,
    required String html,
    required AgpThemeTokens tokens,
    int width = 920,
    int height = 680,
    bool allowScripts = true,
  }) async {
    if (!_isSupportedPlatform) return false;
    final document = buildSandboxedHtmlDocument(
      bodyHtml: html,
      tokens: tokens,
      title: title,
      allowScripts: allowScripts,
    );
    try {
      final result = await channel.invokeMethod<bool>(
        'openInteractive',
        <String, Object?>{
          'title': title,
          'html': document,
          'backgroundHex': AgpThemeTokens.colorToHex(tokens.surface),
          'width': width,
          'height': height,
          'enableJavascript': allowScripts,
        },
      );
      return result ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Closes or hides the native interactive preview window if open.
  Future<void> closeInteractive() async {
    if (!_isSupportedPlatform) return;
    try {
      await channel.invokeMethod<void>('closeInteractive');
    } on MissingPluginException {
      // No native host registered on this runtime.
    } on PlatformException {
      // Ignore native close failures cleanly.
    }
  }

  static String _buildThemeStyleBlock(AgpThemeTokens tokens) {
    final colorScheme = tokens.isDark ? 'dark' : 'light';
    final hex = AgpThemeTokens.colorToHex;
    return '<style data-agp-theme="1">\n'
        ':root {\n'
        '  color-scheme: $colorScheme;\n'
        '  --canvas: ${hex(tokens.canvas)};\n'
        '  --surface: ${hex(tokens.surface)};\n'
        '  --surface-subtle: ${hex(tokens.surfaceSubtle)};\n'
        '  --surface-elevated: ${hex(tokens.surfaceElevated)};\n'
        '  --border: ${hex(tokens.borderSubtle)};\n'
        '  --border-strong: ${hex(tokens.borderStrong)};\n'
        '  --text: ${hex(tokens.textPrimary)};\n'
        '  --text-secondary: ${hex(tokens.textSecondary)};\n'
        '  --muted: ${hex(tokens.textMuted)};\n'
        '  --accent: ${hex(tokens.accent)};\n'
        '  --accent-soft: ${hex(tokens.accentSoft)};\n'
        '  --accent-fg: ${hex(tokens.accentForeground)};\n'
        '  --success: ${hex(tokens.success)};\n'
        '  --warning: ${hex(tokens.warning)};\n'
        '  --danger: ${hex(tokens.danger)};\n'
        '  --info: ${hex(tokens.info)};\n'
        '}\n'
        '*, *::before, *::after { box-sizing: border-box; }\n'
        'html, body {\n'
        '  margin: 0;\n'
        '  padding: 0;\n'
        '  background: var(--surface);\n'
        '  color: var(--text);\n'
        '  font-family: Lato, system-ui, -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif;\n'
        '  line-height: 1.5;\n'
        '  -webkit-font-smoothing: antialiased;\n'
        '}\n'
        'body {\n'
        '  padding: 16px;\n'
        '  min-height: 100vh;\n'
        '}\n'
        'svg { max-width: 100%; height: auto; }\n'
        '::-webkit-scrollbar { width: 8px; height: 8px; }\n'
        '::-webkit-scrollbar-track { background: transparent; }\n'
        '::-webkit-scrollbar-thumb {\n'
        '  background: var(--border-strong);\n'
        '  border-radius: 999px;\n'
        '  border: 2px solid transparent;\n'
        '  background-clip: content-box;\n'
        '}\n'
        '::-webkit-scrollbar-thumb:hover { background: var(--muted); background-clip: content-box; }\n'
        '</style>';
  }
}
