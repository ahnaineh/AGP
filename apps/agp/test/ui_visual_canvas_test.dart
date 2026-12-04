import 'dart:ui' as ui;

import 'package:agp/ui/chat/answer_blocks.dart';
import 'package:agp/ui/chat/mermaid_renderer.dart';
import 'package:agp/ui/chat/markdown_block_view.dart';
import 'package:agp/ui/chat/visual_canvas_renderer.dart';
import 'package:agp/ui/chat/visual_webview_host.dart';
import 'package:agp/ui/theme/agp_palettes.dart';
import 'package:agp/ui/theme/agp_theme_tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _MockVisualWebViewHost extends VisualWebViewHost {
  _MockVisualWebViewHost({required this.available, this.opens = true});

  final bool available;
  final bool opens;

  int availabilityChecks = 0;
  int snapshotCalls = 0;
  int openInteractiveCalls = 0;
  String? lastInteractiveTitle;
  String? lastInteractiveHtml;
  AgpThemeTokens? lastInteractiveTokens;

  @override
  Future<bool> isAvailable() async {
    availabilityChecks++;
    return available;
  }

  @override
  Future<Uint8List?> renderSnapshot({
    required String html,
    required AgpThemeTokens tokens,
    int width = 760,
    int height = 440,
    bool allowScripts = false,
  }) async {
    snapshotCalls++;
    fail("Automatic previews must never request a WebView snapshot.");
  }

  @override
  Future<bool> openInteractive({
    required String title,
    required String html,
    required AgpThemeTokens tokens,
    int width = 920,
    int height = 680,
    bool allowScripts = true,
  }) async {
    openInteractiveCalls++;
    lastInteractiveTitle = title;
    lastInteractiveHtml = html;
    lastInteractiveTokens = tokens;
    return opens;
  }
}

Widget _wrapWithTokens(Widget child, AgpThemeTokens tokens) => MaterialApp(
  theme: buildAgpThemeData(tokens: tokens),
  themeAnimationDuration: Duration.zero,
  home: Scaffold(
    body: SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: child,
    ),
  ),
);

void main() {
  group('VisualCanvasSanitizer (strict sandbox)', () {
    test(
      'strips dangerous tags, event handlers, unsafe URIs, and unsafe CSS',
      () {
        const hostile = '''
<div onclick="alert(1)" onload=evil() style="background: url(https://evil.test/bg.png); color: var(--text);">
  <script>window.pwn = true;</script>
  <iframe src="https://evil.test/frame"></iframe>
  <object data="https://evil.test/obj.swf"></object>
  <embed src="https://evil.test/emb.swf"/>
  <form action="https://evil.test/steal"><input type="text" name="secret"/></form>
  <style>
    @import url("https://evil.test/a.css");
    .ok { color: var(--accent); background: expression(alert(1)); }
    .bad { background-image: url(https://evil.test/x.png); }
  </style>
  <a href="javascript:alert(2)">Safe Link Text</a>
  <a href="&#106;avascript:alert(3)">Encoded Link</a>
  <a href="data:text/html,<script>alert(4)</script>">Data Link</a>
  <img src="https://evil.test/tracker.gif" onerror="alert(5)"/>
  <svg viewBox="0 0 120 60" onmouseover="alert(6)">
    <defs>
      <linearGradient id="g1"><stop offset="0%" stop-color="var(--accent)"/><stop offset="100%" stop-color="var(--info)"/></linearGradient>
    </defs>
    <foreignObject width="50" height="50"><script>alert(7)</script></foreignObject>
    <rect x="4" y="4" width="112" height="52" fill="url(#g1)"/>
  </svg>
  <p>Clean summary text</p>
</div>
''';

        final result = VisualCanvasSanitizer.sanitize(hostile);
        expect(result.hadStrippedContent, isTrue);
        expect(result.strippedCount, greaterThan(6));

        final lower = result.source.toLowerCase();
        expect(lower, isNot(contains('<script')));
        expect(lower, isNot(contains('<iframe')));
        expect(lower, isNot(contains('<object')));
        expect(lower, isNot(contains('<embed')));
        expect(lower, isNot(contains('<form')));
        expect(lower, isNot(contains('<foreignobject')));
        expect(lower, isNot(contains('<img')));
        expect(lower, isNot(contains('onclick')));
        expect(lower, isNot(contains('onload')));
        expect(lower, isNot(contains('onerror')));
        expect(lower, isNot(contains('onmouseover')));
        expect(lower, isNot(contains('javascript:')));
        expect(lower, isNot(contains('data:text/html')));
        expect(lower, isNot(contains('https://evil.test')));
        expect(lower, isNot(contains('@import')));
        expect(lower, isNot(contains('expression(')));

        // Preserves safe local gradient fragment references and content
        expect(result.source, contains('url(#g1)'));
        expect(result.source, contains('Clean summary text'));
        expect(result.source, contains('var(--accent)'));
      },
    );

    test('parsed DOM drops obfuscated entity-encoded javascript URIs', () {
      final doc = parseCanvasDocument(
        '<a href="&#x6a;&#x61;vascript:alert(1)">Click</a>',
      );
      final anchor = doc.roots.whereType<CanvasElement>().first;
      expect(anchor.attr('href'), isNull);
      expect(anchor.textContent, 'Click');
    });
  });

  group('Theme CSS variable & color resolution', () {
    test(
      'resolves all semantic CSS variables across all 11 Light & Dark palettes',
      () {
        expect(AgpPalettes.all, hasLength(11));

        for (final palette in AgpPalettes.all) {
          for (final brightness in Brightness.values) {
            final tokens = palette.tokensFor(brightness);
            expect(resolveCanvasColor('var(--accent)', tokens), tokens.accent);
            expect(
              resolveCanvasColor('var(--accent-soft)', tokens),
              tokens.accentSoft,
            );
            expect(
              resolveCanvasColor('var(--surface)', tokens),
              tokens.surface,
            );
            expect(
              resolveCanvasColor('var(--surface-subtle)', tokens),
              tokens.surfaceSubtle,
            );
            expect(resolveCanvasColor('var(--canvas)', tokens), tokens.canvas);
            expect(
              resolveCanvasColor('var(--border)', tokens),
              tokens.borderSubtle,
            );
            expect(
              resolveCanvasColor('var(--text)', tokens),
              tokens.textPrimary,
            );
            expect(
              resolveCanvasColor('var(--muted)', tokens),
              tokens.textMuted,
            );
            expect(
              resolveCanvasColor('var(--success)', tokens),
              tokens.success,
            );
            expect(
              resolveCanvasColor('var(--warning)', tokens),
              tokens.warning,
            );
            expect(resolveCanvasColor('var(--danger)', tokens), tokens.danger);
            expect(resolveCanvasColor('var(--info)', tokens), tokens.info);
          }
        }
      },
    );

    test('supports var() fallbacks, hex, rgb/rgba, hsl, and named colors', () {
      const tokens = AgpThemeTokens.warmEditorialLight();
      expect(
        resolveCanvasColor('var(--nonexistent, #123456)', tokens),
        const Color(0xFF123456),
      );
      expect(resolveCanvasColor('#f0a', tokens), const Color(0xFFFF00AA));
      expect(
        resolveCanvasColor('rgba(16, 32, 64, 0.5)', tokens),
        const Color.fromARGB(128, 16, 32, 64),
      );
      expect(resolveCanvasColor('hsl(120, 100%, 25%)', tokens), isNotNull);
      expect(resolveCanvasColor('crimson', tokens), const Color(0xFFDC143C));
      expect(resolveCanvasColor('none', tokens), isNull);
    });
  });

  group('Native Flutter SVG Renderer', () {
    test(
      'parseSvgPathData supports M/m L/l H/h V/v C/c S/s Q/q T/t A/a Z/z',
      () {
        final path = parseSvgPathData(
          'M10 10 L50 10 h20 v20 l-10 10 H40 V30 '
          'C40 50, 70 50, 70 70 s30 20 30 0 '
          'Q110 40 130 70 T170 70 '
          'A15 15 0 01200 70 a10 10 0 10-20 0 Z',
        );
        final bounds = path.getBounds();
        expect(bounds.width, greaterThan(150));
        expect(bounds.height, greaterThan(50));
        expect(bounds.isFinite, isTrue);
      },
    );

    testWidgets(
      'paints rich SVG with shapes, paths, text/tspan, linearGradient, transforms, and theme vars in Light & Dark',
      (tester) async {
        const richSvg = '''
<svg viewBox="0 0 360 180" xmlns="http://www.w3.org/2000/svg">
  <title>Architecture Flow</title>
  <defs>
    <linearGradient id="heroGrad" x1="0%" y1="0%" x2="100%" y2="0%">
      <stop offset="0%" stop-color="var(--accent)"/>
      <stop offset="100%" stop-color="var(--info)" stop-opacity="0.85"/>
    </linearGradient>
  </defs>
  <rect x="8" y="8" width="344" height="164" rx="12" fill="var(--surface)" stroke="var(--border)" stroke-width="1.5"/>
  <g transform="translate(24, 24)">
    <rect x="0" y="0" width="96" height="44" rx="8" fill="url(#heroGrad)"/>
    <text x="48" y="26" text-anchor="middle" font-size="13" font-weight="700" fill="var(--accent-foreground)">Capture</text>
    <line x1="96" y1="22" x2="140" y2="22" stroke="var(--muted)" stroke-width="2" stroke-dasharray="4 3" stroke-linecap="round"/>
    <circle cx="164" cy="22" r="20" fill="var(--accent-soft)" stroke="var(--accent)" stroke-width="2" fill-opacity="0.9"/>
    <ellipse cx="240" cy="22" rx="28" ry="18" fill="var(--success-soft)" stroke="var(--success)" stroke-width="1.5"/>
    <polyline points="10,80 60,65 110,85 160,60" fill="none" stroke="var(--warning)" stroke-width="2.5" stroke-linecap="round"/>
    <polygon points="210,90 230,60 250,90" fill="var(--danger)" opacity="0.8"/>
    <path d="M10 110 Q 90 95 170 110 C 210 118 250 96 290 110" fill="none" stroke="var(--accent)" stroke-width="2"/>
    <g transform="translate(275, 76) rotate(12) scale(0.95)">
      <text x="0" y="0" font-size="11" fill="var(--text)">OK <tspan font-weight="700" fill="var(--success)">100%</tspan></text>
    </g>
  </g>
</svg>
''';

        for (final tokens in const [
          AgpThemeTokens.warmEditorialLight(),
          AgpThemeTokens.warmEditorialDark(),
        ]) {
          final doc = parseCanvasDocument(richSvg);
          expect(doc.rootSvg, isNotNull);

          // Direct paint verification onto PictureRecorder
          final recorder = ui.PictureRecorder();
          final canvas = Canvas(recorder);
          final painter = AgpSvgPainter(
            svgElement: doc.rootSvg!,
            document: doc,
            tokens: tokens,
          );
          painter.paint(canvas, const Size(360, 180));
          final picture = recorder.endRecording();
          expect(picture, isNotNull);
          picture.dispose();

          // Live widget render
          await tester.pumpWidget(
            _wrapWithTokens(
              AgpVisualCanvasContent(source: richSvg, isSvgHint: true),
              tokens,
            ),
          );
          await tester.pumpAndSettle();

          expect(find.byType(AgpSvgCanvas), findsOneWidget);
          expect(
            find.descendant(
              of: find.byType(AgpSvgCanvas),
              matching: find.byType(CustomPaint),
            ),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        }
      },
    );
  });

  group('Sandboxed Declarative HTML Micro-Renderer', () {
    testWidgets(
      'renders KPI grid, flex rows, tables, lists, progress/percent bars, and nested inline SVG',
      (tester) async {
        const htmlDashboard = '''
<section style="display: flex; flex-direction: column; gap: 12px;">
  <header style="display: flex; justify-content: space-between; align-items: center;">
    <h2 style="color: var(--text);">Q3 Launch Dashboard</h2>
    <span style="padding: 4px 8px; border-radius: 999px; background: var(--success-soft); color: var(--success); font-weight: 700;">On Track</span>
  </header>
  <div style="display: grid; grid-template-columns: repeat(3, 1fr); gap: 10px;">
    <article style="padding: 12px; background: var(--surface); border: 1px solid var(--border); border-radius: 10px;">
      <p style="color: var(--muted); font-size: 12px;">Open Decisions</p>
      <h3 style="color: var(--accent);">4</h3>
      <progress value="75" max="100"></progress>
    </article>
    <article style="padding: 12px; background: var(--surface); border: 1px solid var(--border); border-radius: 10px;">
      <p style="color: var(--muted); font-size: 12px;">Confidence</p>
      <h3 style="color: var(--success);">92%</h3>
      <div style="background: var(--surface-subtle); border-radius: 6px; padding: 2px;">
        <div style="width: 92%; height: 8px; background: var(--accent); border-radius: 4px;"></div>
      </div>
    </article>
    <article style="padding: 12px; background: var(--surface); border: 1px solid var(--border); border-radius: 10px;">
      <p style="color: var(--muted); font-size: 12px;">Trend</p>
      <svg viewBox="0 0 100 36" height="36">
        <polyline points="4,30 30,22 60,14 96,6" fill="none" stroke="var(--accent)" stroke-width="2.5"/>
      </svg>
    </article>
  </div>
  <blockquote><p>Verified against <strong>Product Sync</strong> and <code>notes-q3</code>.</p></blockquote>
  <ul>
    <li><em>Audio capture</em> verified on Linux</li>
    <li>Visual canvas <strong>sandboxed</strong></li>
  </ul>
  <ol>
    <li>Review table</li>
    <li>Sign off</li>
  </ol>
  <table>
    <thead><tr><th>Area</th><th>Owner</th><th>Status</th></tr></thead>
    <tbody>
      <tr><td>Audio</td><td>Jon</td><td>Ready</td></tr>
      <tr><td>Canvas</td><td>Mia</td><td>Shipped</td></tr>
    </tbody>
  </table>
  <hr/>
  <pre>status=ok</pre>
  <unknown-widget data-x="1"><p>Graceful fallback text</p></unknown-widget>
</section>
''';

        await tester.pumpWidget(
          _wrapWithTokens(
            const AgpVisualCanvasContent(source: htmlDashboard),
            const AgpThemeTokens.warmEditorialLight(),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Q3 Launch Dashboard'), findsOneWidget);
        expect(find.text('On Track'), findsOneWidget);
        expect(find.text('Open Decisions'), findsOneWidget);
        expect(find.text('92%'), findsOneWidget);
        expect(find.text('Jon'), findsOneWidget);
        expect(find.text('Shipped'), findsOneWidget);
        expect(find.text('Table truncated'), findsNothing);
        expect(find.text('status=ok'), findsOneWidget);
        expect(find.text('Graceful fallback text'), findsOneWidget);
        expect(find.byType(AgpSvgCanvas), findsOneWidget);
        expect(find.byType(FractionallySizedBox), findsAtLeastNWidgets(2));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('caps HTML tables before padding earlier rows', (tester) async {
      const tokens = AgpThemeTokens.warmEditorialLight();
      final wideRow = List.generate(
        75,
        (index) => '<td>Cell $index</td>',
      ).join();
      final narrowRows = List.generate(
        45,
        (index) => '<tr><td>Row $index</td></tr>',
      ).join();
      final source =
          '<table><thead><tr><th>Header</th></tr></thead>'
          '<tbody><tr>$wideRow</tr>$narrowRows</tbody></table>';
      await tester.pumpWidget(
        _wrapWithTokens(AgpVisualCanvasContent(source: source), tokens),
      );

      final table = tester.widget<Table>(find.byType(Table));
      expect(table.children, hasLength(40));
      expect(
        table.children.map((row) => row.children.length),
        everyElement(50),
      );
      expect(find.text('Header'), findsOneWidget);
      expect(find.text('Cell 49'), findsOneWidget);
      expect(find.text('Cell 50'), findsNothing);
      expect(find.text('Row 37'), findsOneWidget);
      expect(find.text('Row 38'), findsNothing);
      expect(find.text('Table truncated'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('AgpVisualCanvasCard interactive controls', () {
    testWidgets(
      'supports Inspect/Rendered toggle, Copy source, and Expand InteractiveViewer dialog',
      (tester) async {
        tester.view.physicalSize = const Size(1024, 768);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        String? copiedText;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              copiedText = (call.arguments as Map)['text'] as String;
            }
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          ),
        );

        const svgSrc =
            '<svg viewBox="0 0 200 100"><rect x="10" y="10" width="180" height="80" fill="var(--accent)"/></svg>';
        const block = VisualCanvasBlock(
          title: 'Sprint Burnup',
          format: 'SVG',
          source: svgSrc,
          metadata: {'viewBox': '0 0 200 100'},
        );

        await tester.pumpWidget(
          _wrapWithTokens(
            const AgpVisualCanvasCard(block: block),
            const AgpThemeTokens.warmEditorialLight(),
          ),
        );
        await tester.pumpAndSettle();

        // Rendered state initially
        expect(find.text('SVG'), findsOneWidget);
        expect(find.text('Sprint Burnup'), findsOneWidget);
        expect(find.byType(AgpSvgCanvas), findsOneWidget);

        // Toggle to Source view
        await tester.tap(find.text('Inspect'));
        await tester.pumpAndSettle();
        expect(find.text('Rendered'), findsOneWidget);
        expect(find.textContaining('width="180"'), findsOneWidget);
        expect(find.byType(AgpSvgCanvas), findsNothing);

        // Toggle back to Rendered view
        await tester.tap(find.text('Rendered'));
        await tester.pumpAndSettle();
        expect(find.byType(AgpSvgCanvas), findsOneWidget);

        // Copy source
        await tester.tap(find.text('Copy'));
        await tester.pump();
        expect(copiedText, svgSrc);
        expect(find.text('Copied'), findsOneWidget);

        // Expand dialog with InteractiveViewer
        await tester.tap(find.text('Expand'));
        await tester.pumpAndSettle();
        expect(find.byType(Dialog), findsOneWidget);
        expect(find.byType(InteractiveViewer), findsOneWidget);
        expect(find.text('100%'), findsOneWidget);

        // Zoom in & reset
        await tester.tap(find.byTooltip('Zoom in'));
        await tester.pump();
        expect(find.text('125%'), findsOneWidget);
        await tester.tap(find.text('125%'));
        await tester.pump();
        expect(find.text('100%'), findsOneWidget);

        // Close dialog
        await tester.tap(find.byTooltip('Close preview'));
        await tester.pumpAndSettle();
        expect(find.byType(Dialog), findsNothing);

        // Let copy reset timer finish cleanly
        await tester.pump(const Duration(seconds: 3));
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('parseAnswerBlocks visual canvas fences', () {
    test(
      'parses ```svg, ```visual-canvas, ```visual, and ```html-visual blocks',
      () {
        const md = '''
Intro prose.

```svg Architecture
<svg viewBox="0 0 120 60"><rect width="120" height="60"/></svg>
```

```visual-canvas Quarterly Metrics
<div style="display:flex"><div><b>12</b> meetings</div></div>
```

```visual
<svg viewBox="0 0 80 40"><title>Mini Sparkline</title><line x1="0" y1="40" x2="80" y2="0"/></svg>
```

```html-visual Status Card
<div><h3>All green</h3><svg viewBox="0 0 20 20"><circle cx="10" cy="10" r="8"/></svg></div>
```

Closing prose.
''';

        final blocks = parseAnswerBlocks(md);
        expect(blocks, hasLength(6));
        expect(blocks[0], isA<MarkdownBlock>());
        expect(blocks[5], isA<MarkdownBlock>());

        final b1 = blocks[1] as VisualCanvasBlock;
        expect(b1.format, 'SVG');
        expect(b1.title, 'Architecture');
        expect(b1.metadata['viewBox'], '0 0 120 60');

        final b2 = blocks[2] as VisualCanvasBlock;
        expect(b2.format, 'HTML Visual');
        expect(b2.title, 'Quarterly Metrics');

        final b3 = blocks[3] as VisualCanvasBlock;
        expect(b3.format, 'SVG');
        expect(b3.title, 'Mini Sparkline');

        // HTML wrapping an inline <svg> stays HTML Visual (not misclassified as pure SVG)
        final b4 = blocks[4] as VisualCanvasBlock;
        expect(b4.format, 'HTML Visual');
        expect(b4.title, 'Status Card');
      },
    );

    test('parses visual ```html fences as format "html" while keeping trivial HTML snippets as Markdown', () {
      const md = '''
Interactive widget:

```html Budget Simulator
<style>.box { padding: 8px; }</style>
<div class="box"><button onclick="run()">Run</button></div>
<script>function run() {}</script>
```

Plain code reference:

```html
<meta charset="utf-8">
```
''';

      final blocks = parseAnswerBlocks(md);
      expect(blocks, hasLength(3));
      expect(blocks[0], isA<MarkdownBlock>());
      expect(blocks[1], isA<VisualCanvasBlock>());
      expect(blocks[2], isA<MarkdownBlock>());

      final htmlVisual = blocks[1] as VisualCanvasBlock;
      expect(htmlVisual.format, 'html');
      expect(htmlVisual.title, 'Budget Simulator');
      expect(htmlVisual.source, contains('<script>'));

      final trailingMd = blocks[2] as MarkdownBlock;
      expect(trailingMd.markdown, contains('<meta charset="utf-8">'));
    });

    test(
      'parses ```mermaid blocks with format "mermaid" and optional titles',
      () {
        const md = '''
Pipeline overview:

```mermaid Release Pipeline
flowchart LR
  A[Build] --> B{Tests Pass?}
  B -->|Yes| C([Deploy])
  B -.->|No| D((Fix))
```

```mermaid
---
title: Auth Handshake
---
sequenceDiagram
  actor U as User
  participant S as Server
  U->>S: Sign in
  S-->>U: Session token
```

```mermaid
stateDiagram-v2
  [*] --> Idle
  Idle --> Active : start
  Active --> [*]
```
''';

        final blocks = parseAnswerBlocks(md);
        expect(blocks, hasLength(4));
        expect(blocks[0], isA<MarkdownBlock>());

        final b1 = blocks[1] as VisualCanvasBlock;
        expect(b1.format, 'mermaid');
        expect(b1.title, 'Release Pipeline');
        expect(b1.metadata['diagram'], 'flowchart');

        final b2 = blocks[2] as VisualCanvasBlock;
        expect(b2.format, 'mermaid');
        expect(b2.title, 'Auth Handshake');
        expect(b2.metadata['diagram'], 'sequence');

        final b3 = blocks[3] as VisualCanvasBlock;
        expect(b3.format, 'mermaid');
        expect(b3.title, 'State diagram');
        expect(b3.metadata['diagram'], 'state');
      },
    );
  });

  group('Native Flutter Mermaid Diagram Renderer', () {
    test(
      'parses flowchart TD/LR, shapes, labeled edges, subgraphs, and cycles',
      () {
        const src = '''
flowchart TD
  %% Comment line
  subgraph ingest [Capture Pipeline]
    A[Mic Audio] --> B(Transcribe)
    B ==>|Finalized| C([Index])
  end
  C --> D{Grounded?}
  D -->|Yes| E((Publish))
  D -.->|Retry| B
  E ---|Audit| F[Log]
''';
        final parsed = parseMermaidDiagram(src);
        expect(parsed, isA<MermaidFlowchartDiagram>());
        final flow = parsed as MermaidFlowchartDiagram;
        expect(flow.direction, MermaidDirection.td);
        expect(flow.subgraphs, hasLength(1));
        expect(flow.subgraphs.single.title, 'Capture Pipeline');
        expect(flow.subgraphs.single.nodeIds, containsAll(['A', 'B', 'C']));

        final byId = {for (final n in flow.nodes) n.id: n};
        expect(byId['A']!.shape, MermaidNodeShape.rect);
        expect(byId['B']!.shape, MermaidNodeShape.rounded);
        expect(byId['C']!.shape, MermaidNodeShape.stadium);
        expect(byId['D']!.shape, MermaidNodeShape.diamond);
        expect(byId['E']!.shape, MermaidNodeShape.circle);

        expect(flow.edges, hasLength(6));
        expect(flow.edges[1].style, MermaidEdgeStyle.thick);
        expect(flow.edges[1].label, 'Finalized');
        expect(flow.edges[3].label, 'Yes');
        expect(flow.edges[4].style, MermaidEdgeStyle.dashed);
        expect(flow.edges[4].label, 'Retry');
        expect(flow.edges[5].hasArrow, isFalse);
        expect(flow.edges[5].label, 'Audit');

        final lrParsed = parseMermaidDiagram('graph LR\n  X[One] --> Y[Two]');
        expect(
          (lrParsed as MermaidFlowchartDiagram).direction,
          MermaidDirection.lr,
        );
      },
    );

    test('parses sequenceDiagram participants, actors, arrows, and notes', () {
      const src = '''
sequenceDiagram
  actor U as User
  participant A as Assistant
  participant M as MemoryStore
  U->>A: Ask about Q3 budget
  Note right of A: Search transcripts
  A->M: agp_search("budget")
  M-->>A: Cited passages
  Note over A,M: Verify citations
  A-->>U: Grounded answer
  Note left of U: Reads response
''';
      final parsed = parseMermaidDiagram(src);
      expect(parsed, isA<MermaidSequenceDiagram>());
      final seq = parsed as MermaidSequenceDiagram;
      expect(seq.participants, hasLength(3));
      expect(seq.participants[0].isActor, isTrue);
      expect(seq.participants[0].label, 'User');
      expect(seq.participants[1].label, 'Assistant');
      expect(seq.participants[2].label, 'MemoryStore');

      final messages = seq.items.whereType<MermaidSequenceMessage>().toList();
      final notes = seq.items.whereType<MermaidSequenceNote>().toList();
      expect(messages, hasLength(4));
      expect(messages[0].dashed, isFalse);
      expect(messages[2].dashed, isTrue);
      expect(notes, hasLength(3));
      expect(notes[0].position, MermaidNotePosition.rightOf);
      expect(notes[1].position, MermaidNotePosition.over);
      expect(notes[1].participants, ['A', 'M']);
      expect(notes[2].position, MermaidNotePosition.leftOf);
    });

    test('parses stateDiagram-v2 start/end dots, aliases, descriptions, and transitions', () {
      const src = '''
stateDiagram-v2
  state "Ready to Record" as Idle
  [*] --> Idle
  Idle --> Recording : press start
  Recording : Capturing audio chunks
  Recording --> Transcribing : stop
  Transcribing --> [*]
''';
      final parsed = parseMermaidDiagram(src);
      expect(parsed, isA<MermaidStateDiagram>());
      final state = parsed as MermaidStateDiagram;
      expect(state.states.any((s) => s.isStart), isTrue);
      expect(state.states.any((s) => s.isEnd), isTrue);
      final idle = state.states.firstWhere((s) => s.id == 'Idle');
      expect(idle.label, 'Ready to Record');
      final rec = state.states.firstWhere((s) => s.id == 'Recording');
      expect(rec.descriptions, ['Capturing audio chunks']);
      expect(state.transitions, hasLength(4));
      expect(state.transitions[1].label, 'press start');
    });

    test(
      'gracefully returns MermaidUnsupportedDiagram for unsupported syntax',
      () {
        const src = '''
pie title Meeting Topics
  "Engineering" : 45
  "Product" : 35
  "Ops" : 20
''';
        final parsed = parseMermaidDiagram(src);
        expect(parsed, isA<MermaidUnsupportedDiagram>());
        final unsupported = parsed as MermaidUnsupportedDiagram;
        expect(unsupported.detectedHeader, 'pie');
        expect(unsupported.reason, contains('not yet rendered natively'));
      },
    );

    testWidgets(
      'renders flowcharts (TD & LR), sequence, state, and fallback cleanly in Light & Dark',
      (tester) async {
        const samples = <String>[
          '''
flowchart TD
  subgraph core [Core Flow]
    A[Start] --> B{Valid?}
    B -->|Yes| C([Ship])
  end
  B -.->|No| D((Fix))
  D --> A
''',
          '''
flowchart LR
  A[Capture] ==>|Stream| B(Transcribe) --> C[Summary]
''',
          '''
sequenceDiagram
  actor U as User
  participant App as Desktop App
  U->>App: Ask question
  Note over U,App: Local search
  App-->>U: Cited reply
''',
          '''
stateDiagram-v2
  [*] --> Idle
  Idle --> Running : start
  Running --> [*] : finish
''',
        ];

        for (final tokens in const [
          AgpThemeTokens.warmEditorialLight(),
          AgpThemeTokens.warmEditorialDark(),
        ]) {
          for (final sample in samples) {
            await tester.pumpWidget(
              _wrapWithTokens(AgpMermaidCanvas(source: sample), tokens),
            );
            await tester.pumpAndSettle();
            expect(find.byType(AgpMermaidCanvas), findsOneWidget);
            expect(
              find.descendant(
                of: find.byType(AgpMermaidCanvas),
                matching: find.byType(CustomPaint),
              ),
              findsOneWidget,
            );
            expect(tester.takeException(), isNull);
          }

          // Fallback widget for unsupported Mermaid diagram type
          await tester.pumpWidget(
            _wrapWithTokens(
              const AgpMermaidCanvas(source: 'gantt\n  title Schedule'),
              tokens,
            ),
          );
          await tester.pumpAndSettle();
          expect(
            find.textContaining('not yet rendered natively'),
            findsOneWidget,
          );
          expect(find.textContaining('title Schedule'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      'AgpVisualCanvasCard renders Mermaid badge, Inspect/Rendered toggle, Copy, and Expand modal',
      (tester) async {
        tester.view.physicalSize = const Size(1024, 768);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        String? copiedText;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              copiedText = (call.arguments as Map)['text'] as String;
            }
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          ),
        );

        const mermaidMd = '''
```mermaid Architecture Flow
flowchart LR
  A[Recorder] --> B{Indexed?}
  B -->|Yes| C[Search]
```
''';
        final blocks = parseAnswerBlocks(mermaidMd);
        final block = blocks.single as VisualCanvasBlock;
        expect(block.format, 'mermaid');

        await tester.pumpWidget(
          _wrapWithTokens(
            AgpVisualCanvasCard(block: block),
            const AgpThemeTokens.warmEditorialLight(),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Mermaid'), findsOneWidget);
        expect(find.text('Architecture Flow'), findsOneWidget);
        expect(find.byType(AgpMermaidCanvas), findsOneWidget);
        // Mermaid syntax must not trigger HTML sanitizer warning badge.
        expect(find.textContaining('Sanitized'), findsNothing);

        // Toggle Inspect -> source view
        await tester.tap(find.text('Inspect'));
        await tester.pumpAndSettle();
        expect(find.text('Rendered'), findsOneWidget);
        expect(find.textContaining('flowchart LR'), findsOneWidget);
        expect(find.byType(AgpMermaidCanvas), findsNothing);

        // Toggle back to Rendered
        await tester.tap(find.text('Rendered'));
        await tester.pumpAndSettle();
        expect(find.byType(AgpMermaidCanvas), findsOneWidget);

        // Copy source
        await tester.tap(find.text('Copy'));
        await tester.pump();
        expect(copiedText, block.source);
        expect(find.text('Copied'), findsOneWidget);

        // Expand fullscreen pan/zoom InteractiveViewer modal
        await tester.tap(find.text('Expand'));
        await tester.pumpAndSettle();
        expect(find.byType(Dialog), findsOneWidget);
        expect(find.byType(InteractiveViewer), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(Dialog),
            matching: find.byType(AgpMermaidCanvas),
          ),
          findsOneWidget,
        );

        await tester.tap(find.byTooltip('Close preview'));
        await tester.pumpAndSettle();
        expect(find.byType(Dialog), findsNothing);

        await tester.pump(const Duration(seconds: 3));
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Responsive viewport sweep (360px..1280px)', () {
    testWidgets(
      'zero RenderFlex overflows across 360, 480, 768, and 1280 widths in Light & Dark',
      (tester) async {
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final overflowErrors = <FlutterErrorDetails>[];
        final prevOnError = FlutterError.onError;
        FlutterError.onError = (details) {
          overflowErrors.add(details);
        };
        addTearDown(() => FlutterError.onError = prevOnError);

        const complexMd = '''
```svg System Dataflow Diagram With A Moderately Long Title
<svg viewBox="0 0 420 140">
  <rect x="10" y="20" width="110" height="50" rx="8" fill="var(--accent-soft)" stroke="var(--accent)"/>
  <text x="65" y="50" text-anchor="middle" fill="var(--text)">Recorder</text>
  <line x1="120" y1="45" x2="180" y2="45" stroke="var(--muted)" stroke-width="2"/>
  <rect x="180" y="20" width="110" height="50" rx="8" fill="var(--surface-subtle)" stroke="var(--border)"/>
  <text x="235" y="50" text-anchor="middle" fill="var(--text)">SQLite</text>
</svg>
```

```visual-canvas Meeting Comparison Overview
<div style="display: grid; grid-template-columns: repeat(4, 1fr); gap: 10px;">
  <div style="padding: 10px; background: var(--surface); border: 1px solid var(--border); border-radius: 8px;">
    <h4>Sync 1</h4><p>14 items</p>
  </div>
  <div style="padding: 10px; background: var(--surface); border: 1px solid var(--border); border-radius: 8px;">
    <h4>Sync 2</h4><p>9 items</p>
  </div>
  <div style="padding: 10px; background: var(--surface); border: 1px solid var(--border); border-radius: 8px;">
    <h4>Sync 3</h4><p>22 items</p>
  </div>
  <div style="padding: 10px; background: var(--surface); border: 1px solid var(--border); border-radius: 8px;">
    <h4>Sync 4</h4><p>5 items</p>
  </div>
</div>
<table style="margin-top: 12px;">
  <thead><tr><th>Meeting</th><th>Owner</th><th>Milestone</th><th>Risk</th><th>Date</th></tr></thead>
  <tbody>
    <tr><td>Kickoff</td><td>Jon</td><td>Prototype</td><td>Low</td><td>2031-04-02</td></tr>
    <tr><td>Review</td><td>Mia</td><td>GA Launch</td><td>Medium</td><td>2031-05-14</td></tr>
  </tbody>
</table>
```

```mermaid Wide Release Flowchart Diagram
flowchart LR
  subgraph prep [Preparation Phase]
    A[Collect Notes] --> B(Review Decisions)
    B --> C{Approved?}
  end
  C -->|Yes| D([Ship Release])
  C -.->|Revise| B
  D ==>|Notify| E((Team))
```

```mermaid Sequence Interaction Overview
sequenceDiagram
  actor U as User
  participant A as Assistant
  participant DB as Local Memory
  U->>A: Summarize Q3 commitments
  A->>DB: Search transcripts
  DB-->>A: Grounded excerpts
  Note over A,DB: Evidence verified
  A-->>U: Structured response
```

```mermaid Recording Lifecycle
stateDiagram-v2
  [*] --> Ready
  Ready --> Recording : start capture
  Recording --> Indexed : finalize
  Indexed --> [*]
```
''';

        final blocks = parseAnswerBlocks(complexMd);

        for (final width in const [360.0, 480.0, 768.0, 1280.0]) {
          for (final tokens in const [
            AgpThemeTokens.warmEditorialLight(),
            AgpThemeTokens.warmEditorialDark(),
          ]) {
            tester.view.physicalSize = Size(width, 900);
            tester.view.devicePixelRatio = 1;

            await tester.pumpWidget(
              _wrapWithTokens(AnswerBlocksView(blocks: blocks), tokens),
            );
            await tester.pumpAndSettle();
          }
        }

        expect(overflowErrors, isEmpty);
      },
    );
  });

  group('AgpVisualCanvasCard VisualWebViewHost integration', () {
    const interactiveHtmlBlock = VisualCanvasBlock(
      title: 'Interactive Counter',
      format: 'html',
      source: '''
<div style="padding: 12px; background: var(--surface);">
  <h3>Counter Widget</h3>
  <button id="inc">Increment</button>
  <script>document.getElementById('inc').onclick = () => {};</script>
</div>
''',
    );

    Future<void> pumpVisual(
      WidgetTester tester,
      _MockVisualWebViewHost host, {
      required Object visualId,
      VisualCanvasBlock block = interactiveHtmlBlock,
    }) async {
      await tester.pumpWidget(
        _wrapWithTokens(
          AgpVisualCanvasCard(
            block: block,
            webViewHost: host,
            visualId: visualId,
          ),
          const AgpThemeTokens.warmEditorialLight(),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('inline and expanded previews create no WebView', (
      tester,
    ) async {
      final host = _MockVisualWebViewHost(available: true);
      await pumpVisual(tester, host, visualId: 'preview');

      expect(host.availabilityChecks, 1);
      expect(find.byType(AgpHtmlVisualView), findsOneWidget);
      expect(find.text('Counter Widget'), findsOneWidget);
      expect(find.text('Interact'), findsOneWidget);
      await tester.tap(find.text('Expand'));
      await tester.pumpAndSettle();

      expect(find.byType(AgpHtmlVisualView), findsNWidgets(2));
      expect(find.byType(Image), findsNothing);
      expect(host.snapshotCalls, 0);
      expect(host.openInteractiveCalls, 0);
    });

    testWidgets('Interact requires consent and remembers each visual', (
      tester,
    ) async {
      final host = _MockVisualWebViewHost(available: true);
      await pumpVisual(tester, host, visualId: 'first');

      await tester.tap(find.text('Interact'));
      await tester.pumpAndSettle();
      expect(host.openInteractiveCalls, 0);
      expect(find.text('Run interactive content?'), findsOneWidget);
      expect(
        find.text(
          'This visual includes interactive content from the assistant. Run it?',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Run'));
      await tester.pumpAndSettle();

      expect(host.openInteractiveCalls, 1);
      expect(host.lastInteractiveTitle, 'Interactive Counter');
      expect(host.lastInteractiveHtml, interactiveHtmlBlock.source);
      expect(host.lastInteractiveTokens?.brightness, Brightness.light);

      await tester.pumpWidget(const SizedBox.shrink());
      await pumpVisual(tester, host, visualId: 'first');
      await tester.tap(find.text('Interact'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(host.openInteractiveCalls, 2);

      await pumpVisual(tester, host, visualId: 'second');
      await tester.tap(find.text('Interact'));
      await tester.pumpAndSettle();
      expect(find.text('Run interactive content?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      await tester.pumpWidget(const SizedBox.shrink());
      await pumpVisual(tester, host, visualId: 'second');
      final button = tester.widget<TextButton>(
        find.widgetWithText(TextButton, 'Interact'),
      );
      expect(button.onPressed, isNull);
      expect(host.openInteractiveCalls, 2);
      expect(host.snapshotCalls, 0);
    });

    testWidgets('a title-only edit requires new Interact consent', (
      tester,
    ) async {
      final host = _MockVisualWebViewHost(available: true);
      const visualId = 'title edit';
      await pumpVisual(tester, host, visualId: visualId);
      await tester.tap(find.text('Interact'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Run'));
      await tester.pumpAndSettle();
      expect(host.openInteractiveCalls, 1);

      const newTitle = 'Renamed counter';
      await pumpVisual(
        tester,
        host,
        visualId: visualId,
        block: VisualCanvasBlock(
          title: newTitle,
          format: interactiveHtmlBlock.format,
          source: interactiveHtmlBlock.source,
        ),
      );
      await tester.tap(find.text('Interact'));
      await tester.pumpAndSettle();
      expect(find.text('Run interactive content?'), findsOneWidget);
      expect(host.openInteractiveCalls, 1);
      await tester.tap(find.text('Run'));
      await tester.pumpAndSettle();
      expect(host.openInteractiveCalls, 2);
      expect(host.lastInteractiveTitle, newTitle);
      expect(host.lastInteractiveHtml, interactiveHtmlBlock.source);
    });

    testWidgets(
      'hides Interact button and renders pure-Dart AgpHtmlVisualView cleanly with zero pending timers when unavailable',
      (tester) async {
        final host = _MockVisualWebViewHost(available: false);

        await tester.pumpWidget(
          _wrapWithTokens(
            AgpVisualCanvasCard(block: interactiveHtmlBlock, webViewHost: host),
            const AgpThemeTokens.warmEditorialLight(),
          ),
        );
        await tester.pumpAndSettle();

        expect(host.availabilityChecks, 1);
        expect(host.snapshotCalls, 0);
        expect(host.openInteractiveCalls, 0);
        expect(find.text('Interact'), findsNothing);
        expect(find.byTooltip('Open interactive visual'), findsNothing);
        expect(find.byType(Image), findsNothing);
        expect(find.byType(AgpHtmlVisualView), findsOneWidget);
        expect(find.text('Counter Widget'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('shows source if Interact cannot start', (tester) async {
      final host = _MockVisualWebViewHost(available: true, opens: false);
      await pumpVisual(tester, host, visualId: 'sandbox unavailable');
      await tester.tap(find.text('Interact'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Run'));
      await tester.pumpAndSettle();

      expect(host.openInteractiveCalls, 1);
      expect(find.text(interactiveHtmlBlock.source), findsOneWidget);
      expect(find.byType(AgpHtmlVisualView), findsNothing);
    });
  });

  group('native render budgets', () {
    test('Mermaid checks grouped edges before expansion and bounds all kinds', () {
      final groupA = List.generate(50, (index) => 'a$index').join(' & ');
      final groupB = List.generate(41, (index) => 'b$index').join(' & ');
      final atLimit = List.generate(40, (index) => 'b$index').join(' & ');
      final nodeNames = List.generate(501, (index) => 'n$index');
      expect(
        (parseMermaidDiagram(
          'flowchart TD\n$groupA --> $atLimit',
        ) as MermaidFlowchartDiagram).edges,
        hasLength(2000),
      );

      for (final source in [
        'flowchart TD\n$groupA --> $groupB',
        'flowchart TD\n${nodeNames.join('\n')}',
        'sequenceDiagram\n${nodeNames.map((n) => 'participant $n').join('\n')}',
        'stateDiagram-v2\n${List.filled(2001, 'A --> B').join('\n')}',
      ]) {
        final result = parseMermaidDiagram(source) as MermaidUnsupportedDiagram;
        expect(result.reason, 'Too large to render.');
        expect(result.rawSource, source);
      }
    });

    testWidgets('bounds Markdown columns and padded table cells', (
      tester,
    ) async {
      const tokens = AgpThemeTokens.warmEditorialLight();
      String markdownTable(int columns, int rows) {
        final header = List.filled(columns, 'Column').join('|');
        final rule = List.filled(columns, '---').join('|');
        return [
          '|$header|',
          '|$rule|',
          ...List.filled(rows, '|A|B|'),
        ].join('\n');
      }

      for (final markdown in [markdownTable(51, 1), markdownTable(50, 40)]) {
        await tester.pumpWidget(
          _wrapWithTokens(MarkdownBlockView(markdown: markdown), tokens),
        );
        expect(find.byType(Table), findsNothing);
        expect(find.text('Too large to render.'), findsOneWidget);
        expect(find.text(markdown), findsOneWidget);
      }

      await tester.pumpWidget(
        _wrapWithTokens(
          MarkdownBlockView(markdown: markdownTable(50, 39)),
          tokens,
        ),
      );
      expect(find.byType(Table), findsOneWidget);
    });

    testWidgets('bounds SVG dash work before painting and shows source', (
      tester,
    ) async {
      const tokens = AgpThemeTokens.warmEditorialLight();
      for (final dash in ['.01 .01', '1 1e-100']) {
        final source =
            '<svg width="200" height="100">'
            '<line x2="200" stroke="red" stroke-dasharray="$dash"/>'
            '</svg>';
        await tester.pumpWidget(
          _wrapWithTokens(AgpVisualCanvasContent(source: source), tokens),
        );
        expect(find.text('Too large to render.'), findsOneWidget);
        expect(find.text(source), findsOneWidget);
        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget is CustomPaint && widget.painter is AgpSvgPainter,
          ),
          findsNothing,
        );
      }
    });
  });
}
