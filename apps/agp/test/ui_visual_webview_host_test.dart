import 'package:agp/ui/chat/visual_webview_host.dart';
import 'package:agp/ui/theme/agp_theme_tokens.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as html;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const lightTokens = AgpThemeTokens.warmEditorialLight();
  const darkTokens = AgpThemeTokens.warmEditorialDark();

  group('VisualWebViewHost.buildSandboxedHtmlDocument', () {
    test('wraps raw fragment with strict CSP allowing inline scripts', () {
      final doc = VisualWebViewHost.buildSandboxedHtmlDocument(
        bodyHtml: '<div id="chart">Hello</div><script>window.x = 1;</script>',
        tokens: lightTokens,
        title: 'Latency Breakdown',
      );

      expect(doc, startsWith('<!DOCTYPE html>'));
      expect(
        doc,
        contains(
          '<meta http-equiv="Content-Security-Policy" '
          'content="default-src \'none\'; style-src \'unsafe-inline\'; '
          'script-src \'unsafe-inline\'; img-src data:; font-src data:;',
        ),
      );
      expect(doc, contains('<title>Latency Breakdown</title>'));
      expect(doc, contains('<div id="chart">Hello</div>'));
      expect(doc, contains('color-scheme: light;'));
    });

    test('omits script-src from CSP when allowScripts is false', () {
      final doc = VisualWebViewHost.buildSandboxedHtmlDocument(
        bodyHtml: '<svg><circle r="10"/></svg>',
        tokens: lightTokens,
        allowScripts: false,
      );

      expect(
        doc,
        contains(
          '<meta http-equiv="Content-Security-Policy" '
          'content="default-src \'none\'; style-src \'unsafe-inline\'; '
          'img-src data:; font-src data:;',
        ),
      );
      expect(doc, isNot(contains('script-src')));
    });

    test(
      'injects all required :root CSS theme variables for light and dark',
      () {
        for (final tokens in const [lightTokens, darkTokens]) {
          final doc = VisualWebViewHost.buildSandboxedHtmlDocument(
            bodyHtml: '<p>Themed</p>',
            tokens: tokens,
          );

          final hex = AgpThemeTokens.colorToHex;
          expect(
            doc,
            contains('color-scheme: ${tokens.isDark ? 'dark' : 'light'};'),
          );
          expect(doc, contains('--canvas: ${hex(tokens.canvas)};'));
          expect(doc, contains('--surface: ${hex(tokens.surface)};'));
          expect(
            doc,
            contains('--surface-subtle: ${hex(tokens.surfaceSubtle)};'),
          );
          expect(
            doc,
            contains('--surface-elevated: ${hex(tokens.surfaceElevated)};'),
          );
          expect(doc, contains('--border: ${hex(tokens.borderSubtle)};'));
          expect(
            doc,
            contains('--border-strong: ${hex(tokens.borderStrong)};'),
          );
          expect(doc, contains('--text: ${hex(tokens.textPrimary)};'));
          expect(doc, contains('--muted: ${hex(tokens.textMuted)};'));
          expect(doc, contains('--accent: ${hex(tokens.accent)};'));
          expect(doc, contains('--accent-soft: ${hex(tokens.accentSoft)};'));
          expect(
            doc,
            contains('--accent-fg: ${hex(tokens.accentForeground)};'),
          );
          expect(doc, contains('--success: ${hex(tokens.success)};'));
          expect(doc, contains('--warning: ${hex(tokens.warning)};'));
          expect(doc, contains('--danger: ${hex(tokens.danger)};'));
          expect(doc, contains('--info: ${hex(tokens.info)};'));
          expect(doc, contains('font-family: Lato, system-ui'));
        }
      },
    );

    test('injects strict CSP and theme variables into full HTML documents', () {
      const fullDoc = '''
<!DOCTYPE html>
<html>
<head>
  <meta http-equiv="Content-Security-Policy" content="default-src *">
  <title>Custom</title>
</head>
<body><canvas id="c"></canvas></body>
</html>
''';
      final wrapped = VisualWebViewHost.buildSandboxedHtmlDocument(
        bodyHtml: fullDoc,
        tokens: darkTokens,
      );

      expect(wrapped, isNot(contains('default-src *')));
      expect(
        wrapped,
        contains(
          "default-src 'none'; style-src 'unsafe-inline'; "
          "script-src 'unsafe-inline'; img-src data:; font-src data:;",
        ),
      );
      expect(
        wrapped,
        contains('--canvas: ${AgpThemeTokens.colorToHex(darkTokens.canvas)};'),
      );
      expect(wrapped, contains('<canvas id="c"></canvas>'));

      // Re-wrapping with stricter allowScripts: false ALWAYS enforces the new
      // CSP rather than short-circuiting on any marker attribute.
      final downgraded = VisualWebViewHost.buildSandboxedHtmlDocument(
        bodyHtml: wrapped,
        tokens: darkTokens,
        allowScripts: false,
      );
      expect(downgraded, isNot(contains('script-src')));
      expect(
        downgraded,
        contains(
          '<meta http-equiv="Content-Security-Policy" '
          'content="default-src \'none\'; style-src \'unsafe-inline\'; '
          'img-src data:; font-src data:;',
        ),
      );
    });

    test('never bypasses CSP when untrusted HTML contains data-agp-sandbox="1" or unsafe head tags', () {
      const maliciousFragment =
          '<div data-agp-sandbox="1"><img src="https://example.com/leak"></div>';
      final snapshotDoc = VisualWebViewHost.buildSandboxedHtmlDocument(
        bodyHtml: maliciousFragment,
        tokens: lightTokens,
        allowScripts: false,
      );

      expect(snapshotDoc, startsWith('<!DOCTYPE html>'));
      expect(
        snapshotDoc,
        contains(
          '<meta http-equiv="Content-Security-Policy" '
          'content="default-src \'none\'; style-src \'unsafe-inline\'; '
          'img-src data:; font-src data:;',
        ),
      );
      expect(snapshotDoc, isNot(contains('script-src')));

      const maliciousFullDoc = '''
<!DOCTYPE html>
<html data-agp-sandbox="1">
<head>
  <base href="https://evil.example/">
  <meta http-equiv="refresh" content="0;url=https://evil.example/steal">
  <meta content="default-src *; img-src *" http-equiv="Content-Security-Policy">
</head>
<body><img src="https://example.com/leak"></body>
</html>
''';
      final sanitized = VisualWebViewHost.buildSandboxedHtmlDocument(
        bodyHtml: maliciousFullDoc,
        tokens: darkTokens,
        allowScripts: true,
      );
      expect(sanitized, isNot(contains('evil.example')));
      expect(sanitized, isNot(contains('http-equiv="refresh"')));
      expect(sanitized, isNot(contains('<base')));
      expect(sanitized, isNot(contains('default-src *')));
      expect(
        sanitized,
        contains(
          '<meta http-equiv="Content-Security-Policy" '
          'content="default-src \'none\'; style-src \'unsafe-inline\'; '
          'script-src \'unsafe-inline\'; img-src data:; font-src data:;',
        ),
      );
    });

    test('puts CSP first and removes frames and file pickers from markup', () {
      final document = html.parse(
        VisualWebViewHost.buildSandboxedHtmlDocument(
          bodyHtml: """
<!-- <head> is text in this comment -->
<html><head data-attribute=">">
  <meta HTTP-EQUIV="refresh" content="0">
  <style>p { color: red; }</style>
</head><body>
  <iframe src="about:blank"></iframe>
  <object data="data:text/html,test"></object>
  <input id="file" type="&#x46;ILE">
  <input id="search" type="text">
  <script>document.body.dataset.ready = 'true';</script>
</body></html>
""",
          tokens: darkTokens,
        ),
      );

      final policy = document.head!.children.first;
      expect(policy.localName, 'meta');
      expect(policy.attributes['http-equiv'], 'Content-Security-Policy');
      expect(policy.attributes['content'], contains("frame-src 'none'"));
      expect(document.querySelectorAll('[http-equiv]'), hasLength(1));
      expect(document.querySelector('iframe, object, #file'), isNull);
      expect(document.querySelector('#search'), isNotNull);
      expect(document.querySelector('script')!.text, contains('dataset.ready'));
    });

    test('escapes HTML special characters in title', () {
      final doc = VisualWebViewHost.buildSandboxedHtmlDocument(
        bodyHtml: '<p>Safe</p>',
        tokens: lightTokens,
        title: 'Q1 <script> & "Metrics"',
      );
      expect(
        html.parse(doc).head!.querySelector('title')!.text,
        equals('Q1 <script> & "Metrics"'),
      );
    });
  });

  group('VisualWebViewHost method channel bridge', () {
    const channel = MethodChannel(VisualWebViewHost.channelName);
    late List<MethodCall> recordedCalls;

    setUp(() {
      recordedCalls = <MethodCall>[];
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('serializes isAvailable, renderSnapshot, openInteractive, closeInteractive', () async {
      final fakePng = Uint8List.fromList(<int>[
        137,
        80,
        78,
        71,
        13,
        10,
        26,
        10,
      ]);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
            recordedCalls.add(call);
            switch (call.method) {
              case 'isAvailable':
                return true;
              case 'renderSnapshot':
                return fakePng;
              case 'openInteractive':
                return true;
              case 'closeInteractive':
                return null;
              default:
                return null;
            }
          });

      const host = VisualWebViewHost(channel: channel, isLinuxOverride: true);

      expect(await host.isAvailable(), isTrue);

      final bytes = await host.renderSnapshot(
        html: '<div>Metric Card</div>',
        tokens: darkTokens,
        width: 800,
        height: 480,
      );
      expect(bytes, equals(fakePng));

      final opened = await host.openInteractive(
        title: 'Interactive Topology',
        html: '<div id="app">Graph</div>',
        tokens: lightTokens,
        width: 960,
        height: 700,
      );
      expect(opened, isTrue);

      await host.closeInteractive();

      expect(
        recordedCalls.map((c) => c.method).toList(),
        equals(<String>[
          'isAvailable',
          'renderSnapshot',
          'openInteractive',
          'closeInteractive',
        ]),
      );

      final snapshotArgs = recordedCalls[1].arguments as Map<Object?, Object?>;
      expect(snapshotArgs['width'], equals(800));
      expect(snapshotArgs['height'], equals(480));
      expect(snapshotArgs['enableJavascript'], isFalse);
      expect(
        snapshotArgs['backgroundHex'],
        equals(AgpThemeTokens.colorToHex(darkTokens.surface)),
      );
      expect(snapshotArgs['html'], contains('<div>Metric Card</div>'));
      expect(snapshotArgs['html'], contains("default-src 'none'"));
      expect(snapshotArgs['html'], isNot(contains('script-src')));

      final openArgs = recordedCalls[2].arguments as Map<Object?, Object?>;
      expect(openArgs['title'], equals('Interactive Topology'));
      expect(openArgs['width'], equals(960));
      expect(openArgs['height'], equals(700));
      expect(openArgs['enableJavascript'], isTrue);
      expect(
        openArgs['backgroundHex'],
        equals(AgpThemeTokens.colorToHex(lightTokens.surface)),
      );
      expect(openArgs['html'], contains('<div id="app">Graph</div>'));
      expect(openArgs['html'], contains("script-src 'unsafe-inline'"));
      expect(
        openArgs['html'],
        contains('--accent: ${AgpThemeTokens.colorToHex(lightTokens.accent)};'),
      );
    });

    test('supports Linux and Windows desktop platforms only', () {
      expect(
        VisualWebViewHost.isSupportedDesktopPlatform(
          isLinux: true,
          isWindows: false,
        ),
        isTrue,
      );
      expect(
        VisualWebViewHost.isSupportedDesktopPlatform(
          isLinux: false,
          isWindows: true,
        ),
        isTrue,
      );
      expect(
        VisualWebViewHost.isSupportedDesktopPlatform(
          isLinux: false,
          isWindows: false,
        ),
        isFalse,
      );
      expect(
        VisualWebViewHost.isSupportedDesktopPlatform(
          isLinux: false,
          isWindows: true,
          isWeb: true,
        ),
        isFalse,
      );
    });

    test('handles MissingPluginException gracefully when platform override is enabled', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);

      const host = VisualWebViewHost(
        channel: channel,
        isSupportedPlatformOverride: true,
      );

      expect(await host.isAvailable(), isFalse);
      expect(
        await host.renderSnapshot(html: '<p>Test</p>', tokens: lightTokens),
        isNull,
      );
      expect(
        await host.openInteractive(
          title: 'Test',
          html: '<p>Test</p>',
          tokens: lightTokens,
        ),
        isFalse,
      );
      await expectLater(host.closeInteractive(), completes);
    });

    test(
      'falls back cleanly without invoking channel on unsupported platforms',
      () async {
        var invoked = false;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (MethodCall call) async {
              invoked = true;
              return true;
            });

        const host = VisualWebViewHost(
          channel: channel,
          isSupportedPlatformOverride: false,
        );

        expect(await host.isAvailable(), isFalse);
        expect(
          await host.renderSnapshot(html: '<p>Test</p>', tokens: darkTokens),
          isNull,
        );
        expect(
          await host.openInteractive(
            title: 'Test',
            html: '<p>Test</p>',
            tokens: darkTokens,
          ),
          isFalse,
        );
        await host.closeInteractive();

        expect(invoked, isFalse);
      },
    );
  });
}
