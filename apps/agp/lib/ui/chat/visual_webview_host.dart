import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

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

  static final RegExp _fullDocumentPattern = RegExp(
    r'<(?:!doctype\s+html|html)\b',
    caseSensitive: false,
  );
  static final RegExp _headOpenPattern = RegExp(
    r'<head\b[^>]*>',
    caseSensitive: false,
  );
  static final RegExp _htmlOpenPattern = RegExp(
    r'<html\b[^>]*>',
    caseSensitive: false,
  );
  static final RegExp _existingCspPattern = RegExp(
    r'''<meta\b[^>]*\bhttp-equiv\s*=\s*(?:"[^"]*content-security-policy[^"]*"|'[^']*content-security-policy[^']*'|[^\s>]*content-security-policy[^\s>]*)[^>]*>''',
    caseSensitive: false,
    dotAll: true,
  );
  static final RegExp _metaRefreshPattern = RegExp(
    r'''<meta\b[^>]*\bhttp-equiv\s*=\s*(?:"[^"]*refresh[^"]*"|'[^']*refresh[^']*'|[^\s>]*refresh[^\s>]*)[^>]*>''',
    caseSensitive: false,
    dotAll: true,
  );
  static final RegExp _baseTagPattern = RegExp(
    r'<base\b[^>]*>',
    caseSensitive: false,
    dotAll: true,
  );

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

  /// Strips attacker-supplied CSP, refresh redirect, and `<base>` tags from
  /// untrusted HTML before injecting AGP's strict Content-Security-Policy.
  static String _stripUnsafeHeadTags(String html) => html
      .replaceAll(_existingCspPattern, '')
      .replaceAll(_metaRefreshPattern, '')
      .replaceAll(_baseTagPattern, '');

  /// Wraps [bodyHtml] (a raw HTML/SVG/CSS/JS fragment or a full HTML document)
  /// into a self-contained, CSP-sandboxed HTML5 document with AGP theme CSS
  /// variables injected on `:root`.
  ///
  /// Always enforces AGP's strict CSP and strips untrusted CSP,
  /// `<meta http-equiv="refresh">`, and `<base>` tags regardless of any
  /// attributes present in [bodyHtml].
  static String buildSandboxedHtmlDocument({
    required String bodyHtml,
    required AgpThemeTokens tokens,
    String? title,
    bool allowScripts = true,
  }) {
    final csp = allowScripts
        ? "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; img-src data:; font-src data:;"
        : "default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:;";
    final cspMeta =
        '<meta http-equiv="Content-Security-Policy" content="$csp">';
    final themeStyle = _buildThemeStyleBlock(tokens);
    final escapedTitle = _escapeHtml(
      (title == null || title.trim().isEmpty) ? 'Visual Preview' : title.trim(),
    );
    final colorScheme = tokens.isDark ? 'dark' : 'light';
    final sanitizedHtml = _stripUnsafeHeadTags(bodyHtml);

    if (_fullDocumentPattern.hasMatch(sanitizedHtml)) {
      final injection =
          '\n<meta charset="utf-8">\n'
          '$cspMeta\n'
          '$themeStyle\n';

      final headMatch = _headOpenPattern.firstMatch(sanitizedHtml);
      if (headMatch != null) {
        return '${sanitizedHtml.substring(0, headMatch.end)}'
            '$injection'
            '${sanitizedHtml.substring(headMatch.end)}';
      }

      final htmlMatch = _htmlOpenPattern.firstMatch(sanitizedHtml);
      if (htmlMatch != null) {
        return '${sanitizedHtml.substring(0, htmlMatch.end)}'
            '\n<head>$injection<title>$escapedTitle</title></head>\n'
            '${sanitizedHtml.substring(htmlMatch.end)}';
      }

      return '<head>$injection<title>$escapedTitle</title></head>\n$sanitizedHtml';
    }

    return '<!DOCTYPE html>\n'
        '<html lang="en" data-agp-theme="$colorScheme">\n'
        '<head>\n'
        '<meta charset="utf-8">\n'
        '<meta name="viewport" content="width=device-width, initial-scale=1">\n'
        '$cspMeta\n'
        '<title>$escapedTitle</title>\n'
        '$themeStyle\n'
        '</head>\n'
        '<body>\n'
        '$sanitizedHtml\n'
        '</body>\n'
        '</html>\n';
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

  static String _escapeHtml(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&#39;');
}
