import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:xml/xml.dart';

import '../export/export_file.dart';
import '../theme/agp_theme_tokens.dart';
import 'answer_blocks.dart';
import 'mermaid_renderer.dart';
import 'visual_webview_host.dart';

// ---------------------------------------------------------------------------
// 1. Strict Sandbox Sanitizer
// ---------------------------------------------------------------------------

/// Result of running [VisualCanvasSanitizer.sanitize] on untrusted HTML/SVG.
@immutable
class SanitizedCanvasResult {
  const SanitizedCanvasResult({
    required this.source,
    required this.strippedCount,
    this.strippedReasons = const <String>[],
  });

  /// Strictly sanitized local declarative HTML/SVG markup.
  final String source;

  /// Number of dangerous tags, attributes, URIs, or CSS rules removed.
  final int strippedCount;

  /// Short diagnostic labels describing what was removed.
  final List<String> strippedReasons;

  bool get hadStrippedContent => strippedCount > 0;
}

/// Strict sandbox sanitizer for untrusted HTML/SVG visual canvas payloads.
///
/// Strips executable tags (`<script>`, `<iframe>`, `<object>`, `<embed>`,
/// `<form>`, `<foreignObject>`, `<applet>`, `<link>`, `<meta>`, `<base>`),
/// inline `on*` event attributes, `javascript:` / `vbscript:` / `data:` URIs,
/// external `http://` / `https://` / `//` resource URLs, and unsafe CSS rules
/// (`@import`, `expression()`, external `url(...)`, etc.).
abstract final class VisualCanvasSanitizer {
  /// Tags whose entire subtree (opening tag through closing tag) is removed.
  static const Set<String> blockedSubtreeTags = <String>{
    'script',
    'iframe',
    'object',
    'embed',
    'form',
    'foreignobject',
    'applet',
    'audio',
    'video',
    'canvas',
    'noscript',
    'template',
  };

  /// Standalone/void tags that are always stripped.
  static const Set<String> blockedVoidTags = <String>{
    'embed',
    'meta',
    'link',
    'base',
    'input',
    'textarea',
    'select',
    'option',
    'button',
    'source',
    'track',
    'param',
    'frame',
    'frameset',
  };

  /// Attributes that hold URIs or external references.
  static const Set<String> _uriAttributes = <String>{
    'src',
    'href',
    'xlink:href',
    'action',
    'formaction',
    'poster',
    'background',
    'data',
    'codebase',
    'cite',
    'srcset',
    'ping',
  };

  static final RegExp _blockedPairRe = RegExp(
    r'<\s*(script|iframe|object|embed|form|foreignobject|applet|audio|video|noscript|template)\b[^>]*>[\s\S]*?<\s*/\s*\1\s*>',
    caseSensitive: false,
  );

  static final RegExp _blockedSelfOrOpenRe = RegExp(
    r'<\s*/?\s*(script|iframe|object|embed|form|foreignobject|applet|meta|link|base|input|textarea|select|option|button|audio|video|source|track|param|frame|frameset|noscript|template)\b[^>]*>',
    caseSensitive: false,
  );

  static final RegExp _eventAttrRe = RegExp(
    r'''\s+on[a-z0-9_-]+\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>]+)''',
    caseSensitive: false,
  );

  static final RegExp _styleBlockRe = RegExp(
    r'<\s*style\b[^>]*>([\s\S]*?)<\s*/\s*style\s*>',
    caseSensitive: false,
  );

  static final RegExp _cssAtImportRe = RegExp(
    r'@\s*(import|charset|namespace)\b[^;]*;?',
    caseSensitive: false,
  );

  static final RegExp _cssUnsafeFuncRe = RegExp(
    r'(?:expression|behavior|-moz-binding)\s*\([^)]*\)',
    caseSensitive: false,
  );

  static final RegExp _cssUrlRe = RegExp(
    r'''url\s*\(\s*(['"]?)(.*?)\1\s*\)''',
    caseSensitive: false,
  );

  static final RegExp _attrUriRe = RegExp(
    r'''(\s+(?:src|href|xlink:href|action|formaction|poster|background|srcset|data|codebase)\s*=\s*)(?:"([^"]*)"|'([^']*)'|([^\s>]+))''',
    caseSensitive: false,
  );

  static final RegExp _inlineStyleAttrRe = RegExp(
    r'''(\s+style\s*=\s*)(?:"([^"]*)"|'([^']*)')''',
    caseSensitive: false,
  );

  /// Sanitizes raw HTML/SVG [raw] markup for strictly local declarative rendering.
  static SanitizedCanvasResult sanitize(String raw) {
    if (raw.isEmpty) {
      return const SanitizedCanvasResult(source: '', strippedCount: 0);
    }

    var text = raw.replaceAll('\u0000', '');
    var stripped = 0;
    final reasons = <String>{};

    // 1. Strip paired dangerous elements (loop to defeat nested obfuscation).
    var prev = '';
    while (prev != text) {
      prev = text;
      text = text.replaceAllMapped(_blockedPairRe, (m) {
        stripped++;
        reasons.add('blocked <${m.group(1)!.toLowerCase()}>');
        return '';
      });
    }

    // 2. Strip any remaining unclosed/self-closing dangerous tags.
    text = text.replaceAllMapped(_blockedSelfOrOpenRe, (m) {
      stripped++;
      reasons.add('blocked <${m.group(1)!.toLowerCase()}>');
      return '';
    });

    // 3. Sanitize <style> blocks (strip @import, expression(), external url()).
    text = text.replaceAllMapped(_styleBlockRe, (m) {
      final body = m.group(1) ?? '';
      final cleaned = sanitizeCssText(
        body,
        onStrip: (reason) {
          stripped++;
          reasons.add(reason);
        },
      );
      return cleaned.trim().isEmpty ? '' : '<style>$cleaned</style>';
    });

    // 4. Strip all inline on* event attributes.
    text = text.replaceAllMapped(_eventAttrRe, (_) {
      stripped++;
      reasons.add('stripped event handler');
      return '';
    });

    // 5. Strip dangerous or external URIs in URI-bearing attributes.
    text = text.replaceAllMapped(_attrUriRe, (m) {
      final value = m.group(2) ?? m.group(3) ?? m.group(4) ?? '';
      if (isSafeLocalReference(value)) {
        return m.group(0)!;
      }
      stripped++;
      reasons.add('blocked external/unsafe URI');
      return '';
    });

    // 6. Sanitize inline style="..." attributes.
    text = text.replaceAllMapped(_inlineStyleAttrRe, (m) {
      final prefix = m.group(1)!;
      final quote = m.group(2) != null ? '"' : "'";
      final value = m.group(2) ?? m.group(3) ?? '';
      final cleaned = sanitizeCssText(
        value,
        onStrip: (reason) {
          stripped++;
          reasons.add(reason);
        },
      );
      if (cleaned.trim().isEmpty) return '';
      return '$prefix$quote$cleaned$quote';
    });

    // 7. Strip any stray <img> tags referencing external or empty sources.
    text = text.replaceAllMapped(
      RegExp(r'<\s*img\b[^>]*>', caseSensitive: false),
      (m) {
        stripped++;
        reasons.add('blocked <img>');
        return '';
      },
    );

    return SanitizedCanvasResult(
      source: text.trim(),
      strippedCount: stripped,
      strippedReasons: reasons.toList(growable: false),
    );
  }

  /// Returns `true` only for safe local `#fragment` references (e.g. `#grad1`).
  /// Blocks `javascript:`, `vbscript:`, `data:`, `http://`, `https://`, `//`,
  /// `file://`, `ftp://`, and entity-encoded obfuscations.
  static bool isSafeLocalReference(String raw) {
    final decoded = _decodeHtmlEntities(raw)
        .replaceAll(RegExp(r'[\x00-\x20]+'), '')
        .toLowerCase();
    if (decoded.isEmpty) return true;
    if (decoded.startsWith('#')) {
      return !decoded.contains('javascript:') &&
          !decoded.contains('vbscript:') &&
          !decoded.contains('data:');
    }
    return false;
  }

  /// Returns `true` when [rawAttrName] and [rawAttrValue] are safe to keep on a
  /// parsed DOM node.
  static bool isSafeAttribute(String rawAttrName, String rawAttrValue) {
    final name = rawAttrName.trim().toLowerCase();
    if (name.isEmpty) return false;
    if (name.startsWith('on')) return false;
    if (_uriAttributes.contains(name)) {
      return isSafeLocalReference(rawAttrValue);
    }
    final compact = _decodeHtmlEntities(rawAttrValue)
        .replaceAll(RegExp(r'[\x00-\x20]+'), '')
        .toLowerCase();
    if (compact.contains('javascript:') ||
        compact.contains('vbscript:') ||
        compact.contains('data:text/html') ||
        compact.contains('http://') ||
        compact.contains('https://')) {
      return false;
    }
    return true;
  }

  /// Sanitizes a CSS block or inline style declaration string.
  static String sanitizeCssText(
    String css, {
    void Function(String reason)? onStrip,
  }) {
    var out = css;
    out = out.replaceAllMapped(_cssAtImportRe, (_) {
      onStrip?.call('blocked CSS @rule');
      return '';
    });
    out = out.replaceAllMapped(_cssUnsafeFuncRe, (_) {
      onStrip?.call('blocked unsafe CSS function');
      return '';
    });
    out = out.replaceAllMapped(_cssUrlRe, (m) {
      final ref = (m.group(2) ?? '').trim();
      if (isSafeLocalReference(ref)) {
        return 'url($ref)';
      }
      onStrip?.call('blocked external CSS url()');
      return 'none';
    });
    // Strip any property containing behavior or -moz-binding.
    out = out.replaceAllMapped(
      RegExp(
        r'(?:^|;)\s*(?:behavior|-moz-binding)\s*:[^;]*',
        caseSensitive: false,
      ),
      (_) {
        onStrip?.call('blocked unsafe CSS property');
        return '';
      },
    );
    return out;
  }
}

// ---------------------------------------------------------------------------
// 2. Theme Variable & CSS Color Resolution
// ---------------------------------------------------------------------------

/// Resolves CSS colors, `var(--token)` theme variables, hex, `rgb`/`rgba`,
/// `hsl`/`hsla`, and named CSS colors against [AgpThemeTokens].
Color? resolveCanvasColor(
  String? raw,
  AgpThemeTokens tokens, {
  Color? currentColor,
}) {
  if (raw == null) return null;
  var value = raw.trim();
  if (value.isEmpty) return null;
  final lower = value.toLowerCase();
  if (lower == 'none') return null;
  if (lower == 'transparent') return Colors.transparent;
  if (lower == 'currentcolor') return currentColor ?? tokens.textPrimary;

  // CSS var(--name [, fallback])
  if (lower.startsWith('var(') && value.endsWith(')')) {
    final inner = value.substring(4, value.length - 1).trim();
    String varName = inner;
    String? fallback;
    final commaIdx = _findTopLevelComma(inner);
    if (commaIdx != -1) {
      varName = inner.substring(0, commaIdx).trim();
      fallback = inner.substring(commaIdx + 1).trim();
    }
    final resolved = resolveThemeCssVariable(varName, tokens);
    if (resolved != null) return resolved;
    if (fallback != null && fallback.isNotEmpty) {
      return resolveCanvasColor(fallback, tokens, currentColor: currentColor);
    }
    return null;
  }

  // Hex: #RGB, #RGBA, #RRGGBB, #RRGGBBAA
  if (value.startsWith('#')) {
    return _parseHexColor(value);
  }

  // rgb(...) / rgba(...)
  if (lower.startsWith('rgb(') || lower.startsWith('rgba(')) {
    return _parseRgbColor(value);
  }

  // hsl(...) / hsla(...)
  if (lower.startsWith('hsl(') || lower.startsWith('hsla(')) {
    return _parseHslColor(value);
  }

  return _namedCssColors[lower];
}

/// Maps CSS custom properties (e.g. `--accent`, `--surface`, `--text`) to the
/// active [AgpThemeTokens].
Color? resolveThemeCssVariable(String varName, AgpThemeTokens tokens) {
  switch (varName.trim().toLowerCase()) {
    case '--accent':
    case '--primary':
    case '--brand':
      return tokens.accent;
    case '--accent-hover':
      return tokens.accentHover;
    case '--accent-soft':
    case '--primary-soft':
      return tokens.accentSoft;
    case '--accent-foreground':
    case '--accent-fg':
    case '--on-accent':
      return tokens.accentForeground;
    case '--surface':
    case '--card':
    case '--card-bg':
      return tokens.surface;
    case '--surface-elevated':
      return tokens.surfaceElevated;
    case '--surface-subtle':
    case '--surface-alt':
    case '--bg-subtle':
      return tokens.surfaceSubtle;
    case '--surface-hover':
      return tokens.surfaceHover;
    case '--surface-selected':
      return tokens.surfaceSelected;
    case '--canvas':
    case '--bg':
    case '--background':
      return tokens.canvas;
    case '--sidebar':
    case '--sidebar-surface':
      return tokens.sidebarSurface;
    case '--border':
    case '--border-subtle':
    case '--divider':
      return tokens.borderSubtle;
    case '--border-strong':
      return tokens.borderStrong;
    case '--text':
    case '--text-primary':
    case '--fg':
    case '--foreground':
      return tokens.textPrimary;
    case '--text-secondary':
      return tokens.textSecondary;
    case '--muted':
    case '--text-muted':
    case '--subtle':
      return tokens.textMuted;
    case '--success':
      return tokens.success;
    case '--success-soft':
      return tokens.successSoft;
    case '--warning':
      return tokens.warning;
    case '--warning-soft':
      return tokens.warningSoft;
    case '--danger':
    case '--error':
      return tokens.danger;
    case '--danger-soft':
    case '--error-soft':
      return tokens.dangerSoft;
    case '--info':
      return tokens.info;
    case '--info-soft':
      return tokens.infoSoft;
    case '--code-bg':
      return tokens.codeBg;
    case '--code-border':
      return tokens.codeBorder;
    case '--code-text':
      return tokens.codeText;
    default:
      return null;
  }
}

int _findTopLevelComma(String s) {
  var depth = 0;
  for (var i = 0; i < s.length; i++) {
    final c = s[i];
    if (c == '(') {
      depth++;
    } else if (c == ')') {
      depth--;
    } else if (c == ',' && depth == 0) {
      return i;
    }
  }
  return -1;
}

Color? _parseHexColor(String hex) {
  final h = hex.substring(1).trim();
  if (h.length == 3) {
    final r = int.tryParse('${h[0]}${h[0]}', radix: 16);
    final g = int.tryParse('${h[1]}${h[1]}', radix: 16);
    final b = int.tryParse('${h[2]}${h[2]}', radix: 16);
    if (r == null || g == null || b == null) return null;
    return Color.fromARGB(255, r, g, b);
  }
  if (h.length == 4) {
    final r = int.tryParse('${h[0]}${h[0]}', radix: 16);
    final g = int.tryParse('${h[1]}${h[1]}', radix: 16);
    final b = int.tryParse('${h[2]}${h[2]}', radix: 16);
    final a = int.tryParse('${h[3]}${h[3]}', radix: 16);
    if (r == null || g == null || b == null || a == null) return null;
    return Color.fromARGB(a, r, g, b);
  }
  if (h.length == 6) {
    final rgb = int.tryParse(h, radix: 16);
    if (rgb == null) return null;
    return Color(0xFF000000 | rgb);
  }
  if (h.length == 8) {
    final r = int.tryParse(h.substring(0, 2), radix: 16);
    final g = int.tryParse(h.substring(2, 4), radix: 16);
    final b = int.tryParse(h.substring(4, 6), radix: 16);
    final a = int.tryParse(h.substring(6, 8), radix: 16);
    if (r == null || g == null || b == null || a == null) return null;
    return Color.fromARGB(a, r, g, b);
  }
  return null;
}

Color? _parseRgbColor(String raw) {
  final start = raw.indexOf('(');
  final end = raw.lastIndexOf(')');
  if (start == -1 || end <= start) return null;
  final body = raw.substring(start + 1, end).trim();
  final parts = body
      .replaceAll('/', ' ')
      .split(RegExp(r'[\s,]+'))
      .where((p) => p.isNotEmpty)
      .toList();
  if (parts.length < 3) return null;

  int? parseChannel(String s) {
    if (s.endsWith('%')) {
      final pct = double.tryParse(s.substring(0, s.length - 1));
      if (pct == null) return null;
      return (pct.clamp(0, 100) * 2.55).round();
    }
    final v = double.tryParse(s);
    if (v == null) return null;
    return v.round().clamp(0, 255);
  }

  final r = parseChannel(parts[0]);
  final g = parseChannel(parts[1]);
  final b = parseChannel(parts[2]);
  if (r == null || g == null || b == null) return null;

  var a = 1.0;
  if (parts.length >= 4) {
    final alphaStr = parts[3];
    if (alphaStr.endsWith('%')) {
      a =
          ((double.tryParse(alphaStr.substring(0, alphaStr.length - 1)) ??
                      100) /
                  100.0)
              .clamp(0.0, 1.0);
    } else {
      a = (double.tryParse(alphaStr) ?? 1.0).clamp(0.0, 1.0);
    }
  }
  return Color.fromARGB((a * 255).round().clamp(0, 255), r, g, b);
}

Color? _parseHslColor(String raw) {
  final start = raw.indexOf('(');
  final end = raw.lastIndexOf(')');
  if (start == -1 || end <= start) return null;
  final body = raw.substring(start + 1, end).trim();
  final parts = body
      .replaceAll('/', ' ')
      .split(RegExp(r'[\s,]+'))
      .where((p) => p.isNotEmpty)
      .toList();
  if (parts.length < 3) return null;

  final h = double.tryParse(parts[0].replaceAll('deg', ''));
  final s = double.tryParse(parts[1].replaceAll('%', ''));
  final l = double.tryParse(parts[2].replaceAll('%', ''));
  if (h == null || s == null || l == null) return null;

  var a = 1.0;
  if (parts.length >= 4) {
    final alphaStr = parts[3];
    if (alphaStr.endsWith('%')) {
      a =
          ((double.tryParse(alphaStr.substring(0, alphaStr.length - 1)) ??
                      100) /
                  100.0)
              .clamp(0.0, 1.0);
    } else {
      a = (double.tryParse(alphaStr) ?? 1.0).clamp(0.0, 1.0);
    }
  }
  return HSLColor.fromAHSL(
    a,
    ((h % 360) + 360) % 360,
    (s / 100.0).clamp(0.0, 1.0),
    (l / 100.0).clamp(0.0, 1.0),
  ).toColor();
}

const Map<String, Color> _namedCssColors = <String, Color>{
  'black': Color(0xFF000000),
  'white': Color(0xFFFFFFFF),
  'red': Color(0xFFFF0000),
  'green': Color(0xFF008000),
  'blue': Color(0xFF0000FF),
  'yellow': Color(0xFFFFFF00),
  'cyan': Color(0xFF00FFFF),
  'aqua': Color(0xFF00FFFF),
  'magenta': Color(0xFFFF00FF),
  'fuchsia': Color(0xFFFF00FF),
  'gray': Color(0xFF808080),
  'grey': Color(0xFF808080),
  'silver': Color(0xFFC0C0C0),
  'darkgray': Color(0xFFA9A9A9),
  'darkgrey': Color(0xFFA9A9A9),
  'lightgray': Color(0xFFD3D3D3),
  'lightgrey': Color(0xFFD3D3D3),
  'dimgray': Color(0xFF696969),
  'slategray': Color(0xFF708090),
  'orange': Color(0xFFFFA500),
  'darkorange': Color(0xFFFF8C00),
  'coral': Color(0xFFFF7F50),
  'tomato': Color(0xFFFF6347),
  'crimson': Color(0xFFDC143C),
  'gold': Color(0xFFFFD700),
  'amber': Color(0xFFFFBF00),
  'purple': Color(0xFF800080),
  'violet': Color(0xFFEE82EE),
  'indigo': Color(0xFF4B0082),
  'navy': Color(0xFF000080),
  'royalblue': Color(0xFF4169E1),
  'steelblue': Color(0xFF4682B4),
  'dodgerblue': Color(0xFF1E90FF),
  'skyblue': Color(0xFF87CEEB),
  'teal': Color(0xFF008080),
  'emerald': Color(0xFF10B981),
  'seagreen': Color(0xFF2E8B57),
  'forestgreen': Color(0xFF228B22),
  'limegreen': Color(0xFF32CD32),
  'olive': Color(0xFF808000),
  'maroon': Color(0xFF800000),
  'brown': Color(0xFFA52A2A),
  'sienna': Color(0xFFA0522D),
  'chocolate': Color(0xFFD2691E),
  'tan': Color(0xFFD2B48C),
  'beige': Color(0xFFF5F5DC),
  'ivory': Color(0xFFFFFFF0),
  'linen': Color(0xFFFAF0E6),
  'whitesmoke': Color(0xFFF5F5F5),
  'pink': Color(0xFFFFC0CB),
  'hotpink': Color(0xFFFF69B4),
  'salmon': Color(0xFFFA8072),
  'khaki': Color(0xFFF0E68C),
  'plum': Color(0xFFDDA0DD),
  'turquoise': Color(0xFF40E0D0),
};

// ---------------------------------------------------------------------------
// 3. Pure-Dart Lightweight XML / HTML Tree Parser & CSS Rule Support
// ---------------------------------------------------------------------------

/// Base class for parsed declarative canvas DOM nodes.
sealed class CanvasNode {
  const CanvasNode();
}

/// Plain text node inside a declarative HTML/SVG tree.
final class CanvasText extends CanvasNode {
  const CanvasText(this.text);

  final String text;
}

/// Element node inside a declarative HTML/SVG tree.
final class CanvasElement extends CanvasNode {
  CanvasElement({
    required this.tag,
    required this.attributes,
    List<CanvasNode>? children,
  }) : children = children ?? <CanvasNode>[];

  final String tag;
  final Map<String, String> attributes;
  final List<CanvasNode> children;

  String? attr(String name) => attributes[name.toLowerCase()];

  String get id => (attributes['id'] ?? '').trim();

  List<String> get classes => (attributes['class'] ?? '')
      .trim()
      .split(RegExp(r'\s+'))
      .where((c) => c.isNotEmpty)
      .toList(growable: false);

  /// Concatenated plain text of all descendant [CanvasText] nodes.
  String get textContent {
    final buf = StringBuffer();
    void visit(CanvasNode n) {
      if (n is CanvasText) {
        buf.write(n.text);
      } else if (n is CanvasElement) {
        for (final c in n.children) {
          visit(c);
        }
      }
    }

    for (final c in children) {
      visit(c);
    }
    return buf.toString();
  }
}

/// Parsed sanitized document including any safe `<style>` rules extracted.
@immutable
class ParsedCanvasDocument {
  const ParsedCanvasDocument({
    required this.sanitized,
    required this.roots,
    required this.styleRules,
  });

  final SanitizedCanvasResult sanitized;
  final List<CanvasNode> roots;
  final List<CanvasCssRule> styleRules;

  /// First `<svg>` root element, if this document is a standalone SVG.
  CanvasElement? get rootSvg {
    final elements = roots.whereType<CanvasElement>().toList(growable: false);
    if (elements.length == 1 && elements.first.tag == 'svg') {
      return elements.first;
    }
    return null;
  }

  /// Resolves merged CSS style properties for [element] from `<style>` rules
  /// plus its inline `style` attribute.
  Map<String, String> computeStyle(CanvasElement element) {
    final out = <String, String>{};
    for (final rule in styleRules) {
      if (rule.matches(element)) {
        out.addAll(rule.declarations);
      }
    }
    final inline = element.attr('style');
    if (inline != null && inline.isNotEmpty) {
      out.addAll(_parseCssDeclarations(inline));
    }
    return out;
  }
}

/// Simple safe CSS selector rule parsed from an inline `<style>` tag.
@immutable
class CanvasCssRule {
  const CanvasCssRule({required this.selectors, required this.declarations});

  final List<String> selectors;
  final Map<String, String> declarations;

  bool matches(CanvasElement el) {
    for (final rawSel in selectors) {
      final sel = rawSel.trim();
      if (sel.isEmpty) continue;
      if (sel == '*') return true;
      if (sel.startsWith('#')) {
        if (el.id == sel.substring(1)) return true;
      } else if (sel.startsWith('.')) {
        if (el.classes.contains(sel.substring(1))) return true;
      } else if (sel.contains('.')) {
        final parts = sel.split('.');
        if (parts.length == 2 &&
            el.tag == parts[0].toLowerCase() &&
            el.classes.contains(parts[1])) {
          return true;
        }
      } else if (el.tag == sel.toLowerCase()) {
        return true;
      }
    }
    return false;
  }
}

const Set<String> _htmlVoidTags = <String>{
  'br',
  'hr',
  'img',
  'col',
  'wbr',
  'area',
  'base',
  'input',
  'link',
  'meta',
  'param',
  'source',
  'track',
  'embed',
};

const int _maxDomDepth = 64;
const int _maxDomNodes = 4000;

/// Sanitizes and parses HTML or SVG markup into a safe [ParsedCanvasDocument].
ParsedCanvasDocument parseCanvasDocument(String rawSource) {
  final sanitized = VisualCanvasSanitizer.sanitize(rawSource);
  final src = sanitized.source;
  final roots = <CanvasNode>[];
  final stack = <CanvasElement>[];
  final styleRules = <CanvasCssRule>[];
  var nodeCount = 0;

  void appendNode(CanvasNode node) {
    if (nodeCount >= _maxDomNodes) return;
    nodeCount++;
    if (stack.isEmpty) {
      roots.add(node);
    } else {
      stack.last.children.add(node);
    }
  }

  var i = 0;
  final len = src.length;

  while (i < len && nodeCount < _maxDomNodes) {
    final lt = src.indexOf('<', i);
    if (lt == -1) {
      final tail = _decodeHtmlEntities(src.substring(i));
      if (tail.isNotEmpty) appendNode(CanvasText(tail));
      break;
    }

    if (lt > i) {
      final textChunk = _decodeHtmlEntities(src.substring(i, lt));
      if (textChunk.isNotEmpty) appendNode(CanvasText(textChunk));
    }

    // Comment <!-- ... -->
    if (src.startsWith('<!--', lt)) {
      final end = src.indexOf('-->', lt + 4);
      i = end == -1 ? len : end + 3;
      continue;
    }

    // CDATA <![CDATA[ ... ]]>
    if (src.startsWith('<![CDATA[', lt)) {
      final end = src.indexOf(']]>', lt + 9);
      final body = end == -1
          ? src.substring(lt + 9)
          : src.substring(lt + 9, end);
      if (body.isNotEmpty) appendNode(CanvasText(body));
      i = end == -1 ? len : end + 3;
      continue;
    }

    // Processing instruction <?...?> or <!DOCTYPE ...>
    if (lt + 1 < len && (src[lt + 1] == '?' || src[lt + 1] == '!')) {
      final gt = src.indexOf('>', lt + 2);
      i = gt == -1 ? len : gt + 1;
      continue;
    }

    // Find end of tag respecting quoted attributes.
    final gt = _findTagEnd(src, lt + 1);
    if (gt == -1) {
      // Malformed trailing '<': emit as text.
      appendNode(CanvasText(_decodeHtmlEntities(src.substring(lt))));
      break;
    }

    final rawTag = src.substring(lt + 1, gt).trim();
    i = gt + 1;
    if (rawTag.isEmpty) continue;

    // Closing tag </tag>
    if (rawTag.startsWith('/')) {
      final closeName = rawTag
          .substring(1)
          .trim()
          .split(RegExp(r'\s+'))
          .first
          .toLowerCase();
      for (var s = stack.length - 1; s >= 0; s--) {
        if (stack[s].tag == closeName) {
          stack.removeRange(s, stack.length);
          break;
        }
      }
      continue;
    }

    final selfClosing = rawTag.endsWith('/');
    final tagBody = selfClosing
        ? rawTag.substring(0, rawTag.length - 1).trim()
        : rawTag;
    if (tagBody.isEmpty) continue;

    final spaceIdx = tagBody.indexOf(RegExp(r'[\s/]'));
    final tagName = (spaceIdx == -1 ? tagBody : tagBody.substring(0, spaceIdx))
        .toLowerCase();

    // Defense-in-depth: skip any blocked tags even if somehow present.
    if (VisualCanvasSanitizer.blockedSubtreeTags.contains(tagName) ||
        VisualCanvasSanitizer.blockedVoidTags.contains(tagName)) {
      continue;
    }

    // Special handling for <style>...</style>: extract safe CSS rules.
    if (tagName == 'style' && !selfClosing) {
      final closeMatch = RegExp(
        r'<\s*/\s*style\s*>',
        caseSensitive: false,
      ).firstMatch(src.substring(i));
      if (closeMatch != null) {
        final cssBody = src.substring(i, i + closeMatch.start);
        styleRules.addAll(_parseCssRules(cssBody));
        i = i + closeMatch.end;
      }
      continue;
    }

    final attrStr = spaceIdx == -1 ? '' : tagBody.substring(spaceIdx + 1);
    final attrs = _parseAttributes(attrStr);

    final element = CanvasElement(tag: tagName, attributes: attrs);
    appendNode(element);

    final isVoid = selfClosing || _htmlVoidTags.contains(tagName);
    if (!isVoid && stack.length < _maxDomDepth) {
      stack.add(element);
    }
  }

  return ParsedCanvasDocument(
    sanitized: sanitized,
    roots: roots,
    styleRules: styleRules,
  );
}

int _findTagEnd(String src, int start) {
  String? quote;
  for (var i = start; i < src.length; i++) {
    final c = src[i];
    if (quote != null) {
      if (c == quote) quote = null;
    } else if (c == '"' || c == "'") {
      quote = c;
    } else if (c == '>') {
      return i;
    }
  }
  return -1;
}

Map<String, String> _parseAttributes(String raw) {
  final attrs = <String, String>{};
  var i = 0;
  final len = raw.length;
  while (i < len) {
    while (i < len && _isWhitespace(raw.codeUnitAt(i))) {
      i++;
    }
    if (i >= len) break;

    final nameStart = i;
    while (i < len &&
        !_isWhitespace(raw.codeUnitAt(i)) &&
        raw[i] != '=' &&
        raw[i] != '/') {
      i++;
    }
    final name = raw.substring(nameStart, i).trim().toLowerCase();
    if (name.isEmpty) {
      i++;
      continue;
    }

    while (i < len && _isWhitespace(raw.codeUnitAt(i))) {
      i++;
    }

    String value = '';
    if (i < len && raw[i] == '=') {
      i++;
      while (i < len && _isWhitespace(raw.codeUnitAt(i))) {
        i++;
      }
      if (i < len && (raw[i] == '"' || raw[i] == "'")) {
        final q = raw[i];
        i++;
        final valStart = i;
        while (i < len && raw[i] != q) {
          i++;
        }
        value = raw.substring(valStart, i);
        if (i < len && raw[i] == q) i++;
      } else {
        final valStart = i;
        while (i < len && !_isWhitespace(raw.codeUnitAt(i))) {
          i++;
        }
        value = raw.substring(valStart, i);
      }
    }

    final decodedVal = _decodeHtmlEntities(value);
    if (VisualCanvasSanitizer.isSafeAttribute(name, decodedVal)) {
      if (name == 'style') {
        attrs[name] = VisualCanvasSanitizer.sanitizeCssText(decodedVal);
      } else {
        attrs[name] = decodedVal;
      }
    }
  }
  return attrs;
}

bool _isWhitespace(int codeUnit) =>
    codeUnit == 0x20 ||
    codeUnit == 0x09 ||
    codeUnit == 0x0A ||
    codeUnit == 0x0D ||
    codeUnit == 0x0C;

List<CanvasCssRule> _parseCssRules(String css) {
  final cleaned = VisualCanvasSanitizer.sanitizeCssText(
    css.replaceAll(RegExp(r'/\*[\s\S]*?\*/'), ''),
  );
  final rules = <CanvasCssRule>[];
  final ruleRe = RegExp(r'([^{}]+)\{([^{}]*)\}');
  for (final match in ruleRe.allMatches(cleaned)) {
    final selGroup = match.group(1)?.trim() ?? '';
    final declBody = match.group(2)?.trim() ?? '';
    if (selGroup.isEmpty || selGroup.startsWith('@') || declBody.isEmpty) {
      continue;
    }
    final selectors = selGroup
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
    final declarations = _parseCssDeclarations(declBody);
    if (selectors.isNotEmpty && declarations.isNotEmpty) {
      rules.add(
        CanvasCssRule(selectors: selectors, declarations: declarations),
      );
    }
  }
  return rules;
}

Map<String, String> _parseCssDeclarations(String raw) {
  final map = <String, String>{};
  final cleaned = VisualCanvasSanitizer.sanitizeCssText(raw);
  for (final part in cleaned.split(';')) {
    final trimmed = part.trim();
    if (trimmed.isEmpty) continue;
    final colon = trimmed.indexOf(':');
    if (colon <= 0) continue;
    final key = trimmed.substring(0, colon).trim().toLowerCase();
    var value = trimmed.substring(colon + 1).trim();
    if (value.endsWith('!important')) {
      value = value.substring(0, value.length - '!important'.length).trim();
    }
    if (key.isNotEmpty && value.isNotEmpty) {
      map[key] = value;
    }
  }
  return map;
}

String _decodeHtmlEntities(String input) {
  if (!input.contains('&')) return input;
  return input.replaceAllMapped(
    RegExp(r'&(#x[0-9a-fA-F]+|#[0-9]+|[a-zA-Z]+);'),
    (m) {
      final token = m.group(1)!;
      if (token.startsWith('#x') || token.startsWith('#X')) {
        final code = int.tryParse(token.substring(2), radix: 16);
        if (code != null && code > 0 && code <= 0x10FFFF) {
          return String.fromCharCode(code);
        }
        return m.group(0)!;
      }
      if (token.startsWith('#')) {
        final code = int.tryParse(token.substring(1));
        if (code != null && code > 0 && code <= 0x10FFFF) {
          return String.fromCharCode(code);
        }
        return m.group(0)!;
      }
      return switch (token) {
        'amp' => '&',
        'lt' => '<',
        'gt' => '>',
        'quot' => '"',
        'apos' => "'",
        'nbsp' => ' ',
        'mdash' => '—',
        'ndash' => '–',
        'hellip' => '…',
        'bull' => '•',
        'rarr' => '→',
        'larr' => '←',
        'uarr' => '↑',
        'darr' => '↓',
        'times' => '×',
        'middot' => '·',
        'copy' => '©',
        _ => m.group(0)!,
      };
    },
  );
}

// ---------------------------------------------------------------------------
// 4. Native Flutter SVG Renderer (Pure-Dart Path & Paint Engine)
// ---------------------------------------------------------------------------

/// Parses an SVG `d="..."` path string into a Flutter [Path].
///
/// Supports full SVG path commands: `M/m`, `L/l`, `H/h`, `V/v`, `C/c`, `S/s`,
/// `Q/q`, `T/t`, `A/a`, and `Z/z`.
Path parseSvgPathData(String d) {
  final path = Path();
  final tokens = _tokenizeSvgPath(d);
  if (tokens.isEmpty) return path;

  var idx = 0;
  var curX = 0.0;
  var curY = 0.0;
  var startX = 0.0;
  var startY = 0.0;
  double? lastCubicCtrlX;
  double? lastCubicCtrlY;
  double? lastQuadCtrlX;
  double? lastQuadCtrlY;
  String? cmd;

  bool hasNumber() => idx < tokens.length && !_isPathCommand(tokens[idx]);

  double nextNum() {
    if (idx >= tokens.length) return 0.0;
    return double.tryParse(tokens[idx++]) ?? 0.0;
  }

  int nextFlag() {
    if (idx >= tokens.length) return 0;
    final tok = tokens[idx++];
    return tok == '1' || (double.tryParse(tok) ?? 0) != 0 ? 1 : 0;
  }

  while (idx < tokens.length) {
    if (_isPathCommand(tokens[idx])) {
      cmd = tokens[idx++];
    } else if (cmd == null) {
      idx++;
      continue;
    }

    switch (cmd) {
      case 'M':
      case 'm':
        final rel = cmd == 'm';
        var first = true;
        while (hasNumber()) {
          final x = nextNum() + (rel ? curX : 0);
          final y = nextNum() + (rel ? curY : 0);
          if (first) {
            path.moveTo(x, y);
            startX = x;
            startY = y;
            first = false;
            // Per SVG spec, subsequent pairs after M/m are implicit L/l.
            cmd = rel ? 'l' : 'L';
          } else {
            path.lineTo(x, y);
          }
          curX = x;
          curY = y;
          lastCubicCtrlX = null;
          lastCubicCtrlY = null;
          lastQuadCtrlX = null;
          lastQuadCtrlY = null;
        }
        break;

      case 'L':
      case 'l':
        final rel = cmd == 'l';
        while (hasNumber()) {
          final x = nextNum() + (rel ? curX : 0);
          final y = nextNum() + (rel ? curY : 0);
          path.lineTo(x, y);
          curX = x;
          curY = y;
          lastCubicCtrlX = null;
          lastCubicCtrlY = null;
          lastQuadCtrlX = null;
          lastQuadCtrlY = null;
        }
        break;

      case 'H':
      case 'h':
        final rel = cmd == 'h';
        while (hasNumber()) {
          final x = nextNum() + (rel ? curX : 0);
          path.lineTo(x, curY);
          curX = x;
          lastCubicCtrlX = null;
          lastCubicCtrlY = null;
          lastQuadCtrlX = null;
          lastQuadCtrlY = null;
        }
        break;

      case 'V':
      case 'v':
        final rel = cmd == 'v';
        while (hasNumber()) {
          final y = nextNum() + (rel ? curY : 0);
          path.lineTo(curX, y);
          curY = y;
          lastCubicCtrlX = null;
          lastCubicCtrlY = null;
          lastQuadCtrlX = null;
          lastQuadCtrlY = null;
        }
        break;

      case 'C':
      case 'c':
        final rel = cmd == 'c';
        while (hasNumber()) {
          final x1 = nextNum() + (rel ? curX : 0);
          final y1 = nextNum() + (rel ? curY : 0);
          final x2 = nextNum() + (rel ? curX : 0);
          final y2 = nextNum() + (rel ? curY : 0);
          final x = nextNum() + (rel ? curX : 0);
          final y = nextNum() + (rel ? curY : 0);
          path.cubicTo(x1, y1, x2, y2, x, y);
          lastCubicCtrlX = x2;
          lastCubicCtrlY = y2;
          lastQuadCtrlX = null;
          lastQuadCtrlY = null;
          curX = x;
          curY = y;
        }
        break;

      case 'S':
      case 's':
        final rel = cmd == 's';
        while (hasNumber()) {
          final x1 = lastCubicCtrlX != null ? 2 * curX - lastCubicCtrlX : curX;
          final y1 = lastCubicCtrlY != null ? 2 * curY - lastCubicCtrlY : curY;
          final x2 = nextNum() + (rel ? curX : 0);
          final y2 = nextNum() + (rel ? curY : 0);
          final x = nextNum() + (rel ? curX : 0);
          final y = nextNum() + (rel ? curY : 0);
          path.cubicTo(x1, y1, x2, y2, x, y);
          lastCubicCtrlX = x2;
          lastCubicCtrlY = y2;
          lastQuadCtrlX = null;
          lastQuadCtrlY = null;
          curX = x;
          curY = y;
        }
        break;

      case 'Q':
      case 'q':
        final rel = cmd == 'q';
        while (hasNumber()) {
          final x1 = nextNum() + (rel ? curX : 0);
          final y1 = nextNum() + (rel ? curY : 0);
          final x = nextNum() + (rel ? curX : 0);
          final y = nextNum() + (rel ? curY : 0);
          path.quadraticBezierTo(x1, y1, x, y);
          lastQuadCtrlX = x1;
          lastQuadCtrlY = y1;
          lastCubicCtrlX = null;
          lastCubicCtrlY = null;
          curX = x;
          curY = y;
        }
        break;

      case 'T':
      case 't':
        final rel = cmd == 't';
        while (hasNumber()) {
          final x1 = lastQuadCtrlX != null ? 2 * curX - lastQuadCtrlX : curX;
          final y1 = lastQuadCtrlY != null ? 2 * curY - lastQuadCtrlY : curY;
          final x = nextNum() + (rel ? curX : 0);
          final y = nextNum() + (rel ? curY : 0);
          path.quadraticBezierTo(x1, y1, x, y);
          lastQuadCtrlX = x1;
          lastQuadCtrlY = y1;
          lastCubicCtrlX = null;
          lastCubicCtrlY = null;
          curX = x;
          curY = y;
        }
        break;

      case 'A':
      case 'a':
        final rel = cmd == 'a';
        while (hasNumber()) {
          final rx = nextNum().abs();
          final ry = nextNum().abs();
          final rotation = nextNum();
          final largeArc = nextFlag() != 0;
          final sweep = nextFlag() != 0;
          final x = nextNum() + (rel ? curX : 0);
          final y = nextNum() + (rel ? curY : 0);
          if (rx == 0 || ry == 0) {
            path.lineTo(x, y);
          } else if (x != curX || y != curY) {
            path.arcToPoint(
              Offset(x, y),
              radius: Radius.elliptical(rx, ry),
              rotation: rotation,
              largeArc: largeArc,
              clockwise: sweep,
            );
          }
          curX = x;
          curY = y;
          lastCubicCtrlX = null;
          lastCubicCtrlY = null;
          lastQuadCtrlX = null;
          lastQuadCtrlY = null;
        }
        break;

      case 'Z':
      case 'z':
        path.close();
        curX = startX;
        curY = startY;
        lastCubicCtrlX = null;
        lastCubicCtrlY = null;
        lastQuadCtrlX = null;
        lastQuadCtrlY = null;
        cmd = null;
        break;

      default:
        cmd = null;
        break;
    }
  }

  return path;
}

bool _isPathCommand(String tok) =>
    tok.length == 1 && 'MmLlHhVvCcSsQqTtAaZz'.contains(tok);

/// Tokenizes SVG path `d` data, handling compact arc flags (`A10 10 0 0120 20`),
/// chained signs (`10-5`), scientific notation (`1e-4`), and leading dots.
List<String> _tokenizeSvgPath(String d) {
  final tokens = <String>[];
  var i = 0;
  final len = d.length;
  String? currentCmd;
  var arcArgIndex = 0;

  while (i < len) {
    final c = d[i];
    if (c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == ',') {
      i++;
      continue;
    }
    if ('MmLlHhVvCcSsQqTtAaZz'.contains(c)) {
      tokens.add(c);
      currentCmd = c;
      arcArgIndex = 0;
      i++;
      continue;
    }
    // Special SVG arc grammar: arguments 3 and 4 (0-indexed) are single-char
    // flags ('0' or '1') that may be concatenated without delimiters.
    if ((currentCmd == 'A' || currentCmd == 'a') &&
        (arcArgIndex == 3 || arcArgIndex == 4) &&
        (c == '0' || c == '1')) {
      tokens.add(c);
      arcArgIndex = (arcArgIndex + 1) % 7;
      i++;
      continue;
    }
    final numMatch = RegExp(r'^[+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?')
        .firstMatch(d.substring(i));
    if (numMatch != null) {
      tokens.add(numMatch.group(0)!);
      i += numMatch.end;
      if (currentCmd == 'A' || currentCmd == 'a') {
        arcArgIndex = (arcArgIndex + 1) % 7;
      }
      continue;
    }
    i++;
  }
  return tokens;
}

/// Definition of an SVG `<linearGradient>` or `<radialGradient>`.
@immutable
class _SvgGradientDef {
  const _SvgGradientDef({
    required this.id,
    required this.isRadial,
    required this.stops,
    this.x1 = 0.0,
    this.y1 = 0.0,
    this.x2 = 1.0,
    this.y2 = 0.0,
    this.cx = 0.5,
    this.cy = 0.5,
    this.r = 0.5,
    this.userSpaceOnUse = false,
  });

  final String id;
  final bool isRadial;
  final List<_SvgGradientStop> stops;
  final double x1;
  final double y1;
  final double x2;
  final double y2;
  final double cx;
  final double cy;
  final double r;
  final bool userSpaceOnUse;

  Shader? createShader(Rect bounds, AgpThemeTokens tokens, double opacity) {
    if (stops.isEmpty) return null;
    final colors = <Color>[];
    final offsets = <double>[];
    for (final stop in stops) {
      final base = resolveCanvasColor(stop.colorRaw, tokens) ?? tokens.accent;
      final effectiveAlpha = (base.a * stop.opacity * opacity).clamp(0.0, 1.0);
      colors.add(base.withValues(alpha: effectiveAlpha));
      offsets.add(stop.offset.clamp(0.0, 1.0));
    }
    if (colors.length == 1) {
      colors.add(colors.first);
      offsets.add(1.0);
    }

    if (isRadial) {
      final center = userSpaceOnUse
          ? Offset(cx, cy)
          : Offset(
              bounds.left + cx * bounds.width,
              bounds.top + cy * bounds.height,
            );
      final radius = userSpaceOnUse
          ? math.max(1.0, r)
          : math.max(1.0, r * math.max(bounds.width, bounds.height));
      return ui.Gradient.radial(center, radius, colors, offsets);
    }

    final from = userSpaceOnUse
        ? Offset(x1, y1)
        : Offset(
            bounds.left + x1 * bounds.width,
            bounds.top + y1 * bounds.height,
          );
    final to = userSpaceOnUse
        ? Offset(x2, y2)
        : Offset(
            bounds.left + x2 * bounds.width,
            bounds.top + y2 * bounds.height,
          );
    return ui.Gradient.linear(from, to, colors, offsets);
  }
}

@immutable
class _SvgGradientStop {
  const _SvgGradientStop({
    required this.offset,
    required this.colorRaw,
    this.opacity = 1.0,
  });

  final double offset;
  final String colorRaw;
  final double opacity;
}

@immutable
class _SvgInheritedStyle {
  const _SvgInheritedStyle({
    this.fill,
    this.fillSpecified = false,
    this.stroke,
    this.strokeWidth = 1.0,
    this.strokeDashArray,
    this.strokeLineCap = StrokeCap.butt,
    this.strokeLineJoin = StrokeJoin.miter,
    this.opacity = 1.0,
    this.fillOpacity = 1.0,
    this.strokeOpacity = 1.0,
    this.fontSize = 13.0,
    this.fontWeight = FontWeight.w400,
    this.fontStyle = FontStyle.normal,
    this.fontFamily,
    this.textAnchor = 'start',
    this.dominantBaseline = 'alphabetic',
    this.color,
  });

  final String? fill;
  final bool fillSpecified;
  final String? stroke;
  final double strokeWidth;
  final List<double>? strokeDashArray;
  final StrokeCap strokeLineCap;
  final StrokeJoin strokeLineJoin;
  final double opacity;
  final double fillOpacity;
  final double strokeOpacity;
  final double fontSize;
  final FontWeight fontWeight;
  final FontStyle fontStyle;
  final String? fontFamily;
  final String textAnchor;
  final String dominantBaseline;
  final Color? color;

  _SvgInheritedStyle merge(
    CanvasElement el,
    ParsedCanvasDocument doc,
    AgpThemeTokens tokens,
  ) {
    final styleMap = doc.computeStyle(el);
    String? pick(String key) => styleMap[key] ?? el.attr(key);

    final rawColor = pick('color');
    final nextColor = rawColor != null
        ? resolveCanvasColor(rawColor, tokens, currentColor: color) ?? color
        : color;

    final rawFill = pick('fill');
    final rawStroke = pick('stroke');
    final rawStrokeWidth = pick('stroke-width');
    final rawDash = pick('stroke-dasharray');
    final rawCap = pick('stroke-linecap');
    final rawJoin = pick('stroke-linejoin');
    final rawOpacity = pick('opacity');
    final rawFillOpacity = pick('fill-opacity');
    final rawStrokeOpacity = pick('stroke-opacity');
    final rawFontSize = pick('font-size');
    final rawFontWeight = pick('font-weight');
    final rawFontStyle = pick('font-style');
    final rawFontFamily = pick('font-family');
    final rawAnchor = pick('text-anchor');
    final rawBaseline = pick('dominant-baseline');

    return _SvgInheritedStyle(
      fill: rawFill ?? fill,
      fillSpecified: rawFill != null || fillSpecified,
      stroke: rawStroke ?? stroke,
      strokeWidth: rawStrokeWidth != null
          ? (_parseSvgLength(rawStrokeWidth) ?? strokeWidth)
          : strokeWidth,
      strokeDashArray: rawDash != null
          ? _parseDashArray(rawDash)
          : strokeDashArray,
      strokeLineCap: rawCap != null
          ? _parseLineCap(rawCap, strokeLineCap)
          : strokeLineCap,
      strokeLineJoin: rawJoin != null
          ? _parseLineJoin(rawJoin, strokeLineJoin)
          : strokeLineJoin,
      opacity: (opacity * (double.tryParse(rawOpacity ?? '') ?? 1.0)).clamp(
        0.0,
        1.0,
      ),
      fillOpacity: rawFillOpacity != null
          ? (double.tryParse(rawFillOpacity) ?? fillOpacity).clamp(0.0, 1.0)
          : fillOpacity,
      strokeOpacity: rawStrokeOpacity != null
          ? (double.tryParse(rawStrokeOpacity) ?? strokeOpacity).clamp(0.0, 1.0)
          : strokeOpacity,
      fontSize: rawFontSize != null
          ? (_parseSvgLength(rawFontSize, base: fontSize) ?? fontSize)
          : fontSize,
      fontWeight: rawFontWeight != null
          ? _parseFontWeight(rawFontWeight, fontWeight)
          : fontWeight,
      fontStyle: rawFontStyle != null
          ? (rawFontStyle.toLowerCase() == 'italic'
                ? FontStyle.italic
                : FontStyle.normal)
          : fontStyle,
      fontFamily: rawFontFamily ?? fontFamily,
      textAnchor: rawAnchor?.toLowerCase() ?? textAnchor,
      dominantBaseline: rawBaseline?.toLowerCase() ?? dominantBaseline,
      color: nextColor,
    );
  }
}

/// CustomPainter that renders a sanitized SVG [CanvasElement] directly onto a
/// Flutter [Canvas] with live [AgpThemeTokens] CSS variable resolution.
class AgpSvgPainter extends CustomPainter {
  AgpSvgPainter({
    required this.svgElement,
    required this.document,
    required this.tokens,
  }) : viewBox = computeSvgViewBox(svgElement),
       _gradients = _extractGradients(svgElement);

  final CanvasElement svgElement;
  final ParsedCanvasDocument document;
  final AgpThemeTokens tokens;
  final Rect viewBox;
  final Map<String, _SvgGradientDef> _gradients;

  /// Computes the SVG coordinate space (`viewBox` or `width`/`height`).
  static Rect computeSvgViewBox(CanvasElement svg) {
    final vb = svg.attr('viewbox');
    if (vb != null) {
      final nums = _parseNumberList(vb);
      if (nums.length >= 4 && nums[2] > 0 && nums[3] > 0) {
        return Rect.fromLTWH(nums[0], nums[1], nums[2], nums[3]);
      }
    }
    final w = _parseSvgLength(svg.attr('width')) ?? 400.0;
    final h = _parseSvgLength(svg.attr('height')) ?? 240.0;
    return Rect.fromLTWH(0, 0, w > 0 ? w : 400.0, h > 0 ? h : 240.0);
  }

  static Map<String, _SvgGradientDef> _extractGradients(CanvasElement svg) {
    final out = <String, _SvgGradientDef>{};

    void visit(CanvasElement el) {
      if (el.tag == 'lineargradient' || el.tag == 'radialgradient') {
        final id = el.id;
        if (id.isNotEmpty) {
          final isRadial = el.tag == 'radialgradient';
          final userSpace =
              (el.attr('gradientunits') ?? '').toLowerCase() ==
              'userspaceonuse';
          final stops = <_SvgGradientStop>[];
          for (final child in el.children.whereType<CanvasElement>()) {
            if (child.tag != 'stop') continue;
            final stopStyle = _parseCssDeclarations(child.attr('style') ?? '');
            final rawOffset = child.attr('offset') ?? '0';
            final offset = _parseFraction(rawOffset, 0.0);
            final stopColor =
                stopStyle['stop-color'] ?? child.attr('stop-color') ?? '#000';
            final stopOpacity =
                double.tryParse(
                  stopStyle['stop-opacity'] ?? child.attr('stop-opacity') ?? '',
                ) ??
                1.0;
            stops.add(
              _SvgGradientStop(
                offset: offset,
                colorRaw: stopColor,
                opacity: stopOpacity.clamp(0.0, 1.0),
              ),
            );
          }
          out[id] = _SvgGradientDef(
            id: id,
            isRadial: isRadial,
            stops: stops,
            x1: _parseGradientCoord(el.attr('x1'), 0.0, userSpace),
            y1: _parseGradientCoord(el.attr('y1'), 0.0, userSpace),
            x2: _parseGradientCoord(el.attr('x2'), 1.0, userSpace),
            y2: _parseGradientCoord(el.attr('y2'), 0.0, userSpace),
            cx: _parseGradientCoord(el.attr('cx'), 0.5, userSpace),
            cy: _parseGradientCoord(el.attr('cy'), 0.5, userSpace),
            r: _parseGradientCoord(el.attr('r'), 0.5, userSpace),
            userSpaceOnUse: userSpace,
          );
        }
      }
      for (final child in el.children.whereType<CanvasElement>()) {
        visit(child);
      }
    }

    visit(svg);
    return out;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    if (viewBox.width <= 0 || viewBox.height <= 0) return;

    canvas.save();
    canvas.clipRect(Offset.zero & size);

    final scaleX = size.width / viewBox.width;
    final scaleY = size.height / viewBox.height;
    final scale = math.min(scaleX, scaleY);
    final dx =
        (size.width - viewBox.width * scale) / 2.0 - viewBox.left * scale;
    final dy =
        (size.height - viewBox.height * scale) / 2.0 - viewBox.top * scale;

    canvas.translate(dx, dy);
    canvas.scale(scale, scale);

    final rootStyle = const _SvgInheritedStyle().merge(
      svgElement,
      document,
      tokens,
    );

    for (final child in svgElement.children.whereType<CanvasElement>()) {
      _paintElement(canvas, child, rootStyle);
    }

    canvas.restore();
  }

  void _paintElement(
    Canvas canvas,
    CanvasElement el,
    _SvgInheritedStyle parentStyle,
  ) {
    final tag = el.tag;
    if (tag == 'defs' ||
        tag == 'title' ||
        tag == 'desc' ||
        tag == 'metadata' ||
        tag == 'style' ||
        tag == 'lineargradient' ||
        tag == 'radialgradient') {
      return;
    }

    final styleMap = document.computeStyle(el);
    if ((styleMap['display'] ?? el.attr('display'))?.toLowerCase() == 'none' ||
        (styleMap['visibility'] ?? el.attr('visibility'))?.toLowerCase() ==
            'hidden') {
      return;
    }

    final style = parentStyle.merge(el, document, tokens);
    if (style.opacity <= 0) return;

    final transformAttr = styleMap['transform'] ?? el.attr('transform');
    final hasTransform = transformAttr != null && transformAttr.isNotEmpty;
    if (hasTransform) {
      canvas.save();
      _applySvgTransform(canvas, transformAttr);
    }

    switch (tag) {
      case 'g':
      case 'svg':
      case 'a':
        for (final child in el.children.whereType<CanvasElement>()) {
          _paintElement(canvas, child, style);
        }
        break;
      case 'rect':
        _paintRect(canvas, el, style);
        break;
      case 'circle':
        _paintCircle(canvas, el, style);
        break;
      case 'ellipse':
        _paintEllipse(canvas, el, style);
        break;
      case 'line':
        _paintLine(canvas, el, style);
        break;
      case 'polyline':
        _paintPoly(canvas, el, style, close: false);
        break;
      case 'polygon':
        _paintPoly(canvas, el, style, close: true);
        break;
      case 'path':
        _paintPath(canvas, el, style);
        break;
      case 'text':
        _paintText(canvas, el, style);
        break;
      default:
        // Unknown SVG container: gracefully paint child elements if any.
        for (final child in el.children.whereType<CanvasElement>()) {
          _paintElement(canvas, child, style);
        }
        break;
    }

    if (hasTransform) {
      canvas.restore();
    }
  }

  void _paintRect(Canvas canvas, CanvasElement el, _SvgInheritedStyle style) {
    final x = _parseSvgLength(el.attr('x')) ?? 0.0;
    final y = _parseSvgLength(el.attr('y')) ?? 0.0;
    final w = _parseSvgLength(el.attr('width')) ?? 0.0;
    final h = _parseSvgLength(el.attr('height')) ?? 0.0;
    if (w <= 0 || h <= 0) return;

    var rx = _parseSvgLength(el.attr('rx'));
    var ry = _parseSvgLength(el.attr('ry'));
    if (rx != null && ry == null) ry = rx;
    if (ry != null && rx == null) rx = ry;

    final rect = Rect.fromLTWH(x, y, w, h);
    final path = Path();
    if (rx != null && ry != null && (rx > 0 || ry > 0)) {
      path.addRRect(
        RRect.fromRectXY(rect, rx.clamp(0.0, w / 2.0), ry.clamp(0.0, h / 2.0)),
      );
    } else {
      path.addRect(rect);
    }
    _drawShapePath(canvas, path, el, style, defaultFilled: true);
  }

  void _paintCircle(Canvas canvas, CanvasElement el, _SvgInheritedStyle style) {
    final cx = _parseSvgLength(el.attr('cx')) ?? 0.0;
    final cy = _parseSvgLength(el.attr('cy')) ?? 0.0;
    final r = _parseSvgLength(el.attr('r')) ?? 0.0;
    if (r <= 0) return;
    final path = Path()
      ..addOval(Rect.fromCircle(center: Offset(cx, cy), radius: r));
    _drawShapePath(canvas, path, el, style, defaultFilled: true);
  }

  void _paintEllipse(
    Canvas canvas,
    CanvasElement el,
    _SvgInheritedStyle style,
  ) {
    final cx = _parseSvgLength(el.attr('cx')) ?? 0.0;
    final cy = _parseSvgLength(el.attr('cy')) ?? 0.0;
    final rx = _parseSvgLength(el.attr('rx')) ?? 0.0;
    final ry = _parseSvgLength(el.attr('ry')) ?? 0.0;
    if (rx <= 0 || ry <= 0) return;
    final path = Path()
      ..addOval(
        Rect.fromCenter(center: Offset(cx, cy), width: rx * 2, height: ry * 2),
      );
    _drawShapePath(canvas, path, el, style, defaultFilled: true);
  }

  void _paintLine(Canvas canvas, CanvasElement el, _SvgInheritedStyle style) {
    final x1 = _parseSvgLength(el.attr('x1')) ?? 0.0;
    final y1 = _parseSvgLength(el.attr('y1')) ?? 0.0;
    final x2 = _parseSvgLength(el.attr('x2')) ?? 0.0;
    final y2 = _parseSvgLength(el.attr('y2')) ?? 0.0;
    final path = Path()
      ..moveTo(x1, y1)
      ..lineTo(x2, y2);
    _drawShapePath(canvas, path, el, style, defaultFilled: false);
  }

  void _paintPoly(
    Canvas canvas,
    CanvasElement el,
    _SvgInheritedStyle style, {
    required bool close,
  }) {
    final nums = _parseNumberList(el.attr('points') ?? '');
    if (nums.length < 4) return;
    final path = Path()..moveTo(nums[0], nums[1]);
    for (var i = 2; i + 1 < nums.length; i += 2) {
      path.lineTo(nums[i], nums[i + 1]);
    }
    if (close) path.close();
    _drawShapePath(canvas, path, el, style, defaultFilled: close);
  }

  void _paintPath(Canvas canvas, CanvasElement el, _SvgInheritedStyle style) {
    final d = el.attr('d');
    if (d == null || d.trim().isEmpty) return;
    final path = parseSvgPathData(d);
    final fillRule = (el.attr('fill-rule') ?? '').toLowerCase();
    if (fillRule == 'evenodd') {
      path.fillType = PathFillType.evenOdd;
    }
    _drawShapePath(canvas, path, el, style, defaultFilled: true);
  }

  void _drawShapePath(
    Canvas canvas,
    Path path,
    CanvasElement el,
    _SvgInheritedStyle style, {
    required bool defaultFilled,
  }) {
    final bounds = path.getBounds();

    // Fill pass
    final rawFill = style.fill;
    final shouldFill = rawFill != null
        ? rawFill.trim().toLowerCase() != 'none'
        : defaultFilled && (style.stroke == null);

    if (shouldFill) {
      final fillAlpha = (style.opacity * style.fillOpacity).clamp(0.0, 1.0);
      final paint = _buildSvgPaint(
        rawPaint: rawFill,
        fallbackColor: tokens.textPrimary,
        bounds: bounds,
        opacity: fillAlpha,
        isStroke: false,
        style: style,
      );
      if (paint != null) {
        canvas.drawPath(path, paint);
      }
    }

    // Stroke pass
    final rawStroke = style.stroke;
    if (rawStroke != null &&
        rawStroke.trim().toLowerCase() != 'none' &&
        style.strokeWidth > 0) {
      final strokeAlpha = (style.opacity * style.strokeOpacity).clamp(0.0, 1.0);
      final paint = _buildSvgPaint(
        rawPaint: rawStroke,
        fallbackColor: tokens.textPrimary,
        bounds: bounds,
        opacity: strokeAlpha,
        isStroke: true,
        style: style,
      );
      if (paint != null) {
        final targetPath =
            (style.strokeDashArray != null && style.strokeDashArray!.isNotEmpty)
            ? _dashPath(path, style.strokeDashArray!)
            : path;
        canvas.drawPath(targetPath, paint);
      }
    }
  }

  Paint? _buildSvgPaint({
    required String? rawPaint,
    required Color fallbackColor,
    required Rect bounds,
    required double opacity,
    required bool isStroke,
    required _SvgInheritedStyle style,
  }) {
    if (opacity <= 0) return null;
    final paint = Paint()
      ..isAntiAlias = true
      ..style = isStroke ? PaintingStyle.stroke : PaintingStyle.fill;

    if (isStroke) {
      paint
        ..strokeWidth = style.strokeWidth
        ..strokeCap = style.strokeLineCap
        ..strokeJoin = style.strokeLineJoin;
    }

    final trimmed = rawPaint?.trim();
    if (trimmed != null && trimmed.toLowerCase().startsWith('url(')) {
      final refMatch = RegExp(
        r'''url\(\s*['"]?#([^)'"]+)['"]?\s*\)''',
        caseSensitive: false,
      ).firstMatch(trimmed);
      final gradId = refMatch?.group(1);
      final grad = gradId != null ? _gradients[gradId] : null;
      if (grad != null) {
        final shader = grad.createShader(bounds, tokens, opacity);
        if (shader != null) {
          paint.shader = shader;
          return paint;
        }
      }
    }

    final color = trimmed != null
        ? resolveCanvasColor(trimmed, tokens, currentColor: style.color)
        : fallbackColor;
    if (color == null) return null;
    paint.color = color.withValues(alpha: (color.a * opacity).clamp(0.0, 1.0));
    return paint;
  }

  void _paintText(Canvas canvas, CanvasElement el, _SvgInheritedStyle style) {
    final baseX = _parseSvgLength(el.attr('x')) ?? 0.0;
    final baseY = _parseSvgLength(el.attr('y')) ?? 0.0;
    final dx = _parseSvgLength(el.attr('dx')) ?? 0.0;
    final dy = _parseSvgLength(el.attr('dy')) ?? 0.0;

    final hasPositionedTspans = el.children.any(
      (n) =>
          n is CanvasElement &&
          n.tag == 'tspan' &&
          (n.attr('x') != null ||
              n.attr('y') != null ||
              n.attr('dy') != null ||
              n.attr('dx') != null),
    );

    if (hasPositionedTspans) {
      var curX = baseX + dx;
      var curY = baseY + dy;
      for (final child in el.children) {
        if (child is CanvasText) {
          final txt = _collapseSvgWhitespace(child.text);
          if (txt.isEmpty) continue;
          _drawSingleTextRun(canvas, txt, curX, curY, style);
        } else if (child is CanvasElement && child.tag == 'tspan') {
          final tStyle = style.merge(child, document, tokens);
          final tx = _parseSvgLength(child.attr('x'));
          final ty = _parseSvgLength(child.attr('y'));
          final tdx = _parseSvgLength(child.attr('dx')) ?? 0.0;
          final tdy = _parseSvgLength(child.attr('dy')) ?? 0.0;
          curX = (tx ?? curX) + tdx;
          curY = (ty ?? curY) + tdy;
          final txt = _collapseSvgWhitespace(child.textContent);
          if (txt.isNotEmpty) {
            _drawSingleTextRun(canvas, txt, curX, curY, tStyle);
          }
        }
      }
      return;
    }

    // Build RichText span for inline tspans & text nodes.
    final spans = <InlineSpan>[];
    for (final child in el.children) {
      if (child is CanvasText) {
        final txt = _collapseSvgWhitespace(child.text);
        if (txt.isNotEmpty) {
          spans.add(TextSpan(text: txt, style: _svgTextStyle(style)));
        }
      } else if (child is CanvasElement && child.tag == 'tspan') {
        final tStyle = style.merge(child, document, tokens);
        final txt = _collapseSvgWhitespace(child.textContent);
        if (txt.isNotEmpty) {
          spans.add(TextSpan(text: txt, style: _svgTextStyle(tStyle)));
        }
      }
    }
    if (spans.isEmpty) return;

    final painter = TextPainter(
      text: TextSpan(children: spans, style: _svgTextStyle(style)),
      textDirection: TextDirection.ltr,
    )..layout();
    _paintAlignedTextPainter(canvas, painter, baseX + dx, baseY + dy, style);
  }

  void _drawSingleTextRun(
    Canvas canvas,
    String text,
    double x,
    double y,
    _SvgInheritedStyle style,
  ) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: _svgTextStyle(style)),
      textDirection: TextDirection.ltr,
    )..layout();
    _paintAlignedTextPainter(canvas, painter, x, y, style);
  }

  void _paintAlignedTextPainter(
    Canvas canvas,
    TextPainter painter,
    double x,
    double y,
    _SvgInheritedStyle style,
  ) {
    final drawX = switch (style.textAnchor) {
      'middle' => x - painter.width / 2.0,
      'end' => x - painter.width,
      _ => x,
    };

    final drawY = switch (style.dominantBaseline) {
      'middle' || 'central' => y - painter.height / 2.0,
      'hanging' || 'text-before-edge' => y,
      _ => y - painter.computeDistanceToActualBaseline(TextBaseline.alphabetic),
    };

    painter.paint(canvas, Offset(drawX, drawY));
  }

  TextStyle _svgTextStyle(_SvgInheritedStyle style) {
    final fillColor = style.fill != null
        ? (resolveCanvasColor(style.fill, tokens, currentColor: style.color) ??
              tokens.textPrimary)
        : tokens.textPrimary;
    final alpha = (fillColor.a * style.opacity * style.fillOpacity).clamp(
      0.0,
      1.0,
    );
    return TextStyle(
      fontFamily: style.fontFamily?.toLowerCase().contains('mono') == true
          ? 'monospace'
          : 'Lato',
      fontSize: style.fontSize,
      fontWeight: style.fontWeight,
      fontStyle: style.fontStyle,
      color: fillColor.withValues(alpha: alpha),
      height: 1.15,
    );
  }

  @override
  bool shouldRepaint(covariant AgpSvgPainter oldDelegate) =>
      oldDelegate.svgElement != svgElement || oldDelegate.tokens != tokens;
}

void _applySvgTransform(Canvas canvas, String transformStr) {
  final fnRe = RegExp(r'([a-zA-Z]+)\s*\(([^)]*)\)');
  for (final match in fnRe.allMatches(transformStr)) {
    final name = match.group(1)!.toLowerCase();
    final args = _parseNumberList(match.group(2) ?? '');
    switch (name) {
      case 'translate':
        if (args.isNotEmpty) {
          canvas.translate(args[0], args.length > 1 ? args[1] : 0.0);
        }
        break;
      case 'scale':
        if (args.isNotEmpty) {
          canvas.scale(args[0], args.length > 1 ? args[1] : args[0]);
        }
        break;
      case 'rotate':
        if (args.isNotEmpty) {
          final radians = args[0] * math.pi / 180.0;
          if (args.length >= 3) {
            canvas.translate(args[1], args[2]);
            canvas.rotate(radians);
            canvas.translate(-args[1], -args[2]);
          } else {
            canvas.rotate(radians);
          }
        }
        break;
      case 'skewx':
        if (args.isNotEmpty) {
          final t = math.tan(args[0] * math.pi / 180.0);
          canvas.transform(
            Float64List.fromList([
              1, 0, 0, 0, //
              t, 1, 0, 0,
              0, 0, 1, 0,
              0, 0, 0, 1,
            ]),
          );
        }
        break;
      case 'skewy':
        if (args.isNotEmpty) {
          final t = math.tan(args[0] * math.pi / 180.0);
          canvas.transform(
            Float64List.fromList([
              1, t, 0, 0, //
              0, 1, 0, 0,
              0, 0, 1, 0,
              0, 0, 0, 1,
            ]),
          );
        }
        break;
      case 'matrix':
        if (args.length >= 6) {
          final a = args[0];
          final b = args[1];
          final c = args[2];
          final d = args[3];
          final e = args[4];
          final f = args[5];
          canvas.transform(
            Float64List.fromList([
              a, b, 0, 0, //
              c, d, 0, 0,
              0, 0, 1, 0,
              e, f, 0, 1,
            ]),
          );
        }
        break;
    }
  }
}

Path _dashPath(Path source, List<double> pattern) {
  final valid = pattern.where((v) => v > 0).toList(growable: false);
  if (valid.isEmpty) return source;
  final intervals = valid.length.isOdd ? [...valid, ...valid] : valid;
  final dashed = Path();
  for (final metric in source.computeMetrics()) {
    var dist = 0.0;
    var index = 0;
    var draw = true;
    while (dist < metric.length) {
      final segLen = intervals[index % intervals.length];
      final next = math.min(dist + segLen, metric.length);
      if (draw) {
        dashed.addPath(metric.extractPath(dist, next), Offset.zero);
      }
      dist = next;
      draw = !draw;
      index++;
    }
  }
  return dashed;
}

List<double> _parseNumberList(String raw) =>
    RegExp(r'[+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?')
        .allMatches(raw)
        .map((m) => double.tryParse(m.group(0)!) ?? 0.0)
        .toList();

double? _parseSvgLength(String? raw, {double base = 14.0}) {
  if (raw == null) return null;
  final s = raw.trim().toLowerCase();
  if (s.isEmpty) return null;
  if (s.endsWith('px')) {
    return double.tryParse(s.substring(0, s.length - 2).trim());
  }
  if (s.endsWith('pt')) {
    final v = double.tryParse(s.substring(0, s.length - 2).trim());
    return v != null ? v * 1.333 : null;
  }
  if (s.endsWith('rem') || s.endsWith('em')) {
    final suffixLen = s.endsWith('rem') ? 3 : 2;
    final v = double.tryParse(s.substring(0, s.length - suffixLen).trim());
    return v != null ? v * base : null;
  }
  if (s.endsWith('%')) {
    return null;
  }
  return double.tryParse(s);
}

double _parseFraction(String? raw, double fallback) {
  if (raw == null) return fallback;
  final s = raw.trim();
  if (s.endsWith('%')) {
    final v = double.tryParse(s.substring(0, s.length - 1).trim());
    return v != null ? v / 100.0 : fallback;
  }
  return double.tryParse(s) ?? fallback;
}

double _parseGradientCoord(String? raw, double fallback, bool userSpace) {
  if (raw == null) return fallback;
  if (userSpace) {
    return _parseSvgLength(raw) ?? fallback;
  }
  return _parseFraction(raw, fallback);
}

List<double>? _parseDashArray(String raw) {
  final s = raw.trim().toLowerCase();
  if (s.isEmpty || s == 'none') return null;
  final nums = _parseNumberList(s);
  return nums.isEmpty ? null : nums;
}

StrokeCap _parseLineCap(String raw, StrokeCap fallback) =>
    switch (raw.trim().toLowerCase()) {
      'round' => StrokeCap.round,
      'square' => StrokeCap.square,
      'butt' => StrokeCap.butt,
      _ => fallback,
    };

StrokeJoin _parseLineJoin(String raw, StrokeJoin fallback) =>
    switch (raw.trim().toLowerCase()) {
      'round' => StrokeJoin.round,
      'bevel' => StrokeJoin.bevel,
      'miter' => StrokeJoin.miter,
      _ => fallback,
    };

FontWeight _parseFontWeight(String raw, FontWeight fallback) =>
    switch (raw.trim().toLowerCase()) {
      'bold' || '700' => FontWeight.w700,
      'bolder' || '800' => FontWeight.w800,
      '900' => FontWeight.w900,
      '600' || 'semibold' => FontWeight.w600,
      '500' || 'medium' => FontWeight.w500,
      'normal' || '400' => FontWeight.w400,
      '300' || 'light' => FontWeight.w300,
      _ => fallback,
    };

String _collapseSvgWhitespace(String text) => text
    .replaceAll(RegExp(r'[\r\n\t]+'), ' ')
    .replaceAll(RegExp(r' {2,}'), ' ')
    .trim();

/// Widget that renders a parsed `<svg>` [CanvasElement] responsively using
/// [AgpSvgPainter] and [AgpThemeTokens].
class AgpSvgCanvas extends StatelessWidget {
  const AgpSvgCanvas({
    super.key,
    required this.svgElement,
    required this.document,
    this.maxHeight = 440,
  });

  final CanvasElement svgElement;
  final ParsedCanvasDocument document;
  final double maxHeight;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final viewBox = AgpSvgPainter.computeSvgViewBox(svgElement);
    final aspect = viewBox.height > 0 ? viewBox.width / viewBox.height : 1.6;
    final explicitW = _parseSvgLength(svgElement.attr('width'));
    final explicitH = _parseSvgLength(svgElement.attr('height'));

    return LayoutBuilder(
      builder: (context, constraints) {
        final availW = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : (explicitW ?? viewBox.width).clamp(120.0, 720.0);
        final targetW = explicitW != null
            ? math.min(availW, explicitW)
            : availW;
        var targetH = explicitH != null && explicitW != null && explicitW > 0
            ? targetW * (explicitH / explicitW)
            : targetW / aspect.clamp(0.25, 6.0);
        targetH = targetH.clamp(48.0, maxHeight);

        return Align(
          alignment: Alignment.center,
          child: SizedBox(
            width: targetW,
            height: targetH,
            child: CustomPaint(
              painter: AgpSvgPainter(
                svgElement: svgElement,
                document: document,
                tokens: tokens,
              ),
              size: Size(targetW, targetH),
            ),
          ),
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// 5. Sandboxed Declarative HTML Micro-Renderer
// ---------------------------------------------------------------------------

/// Renders a sanitized declarative HTML/SVG [ParsedCanvasDocument] natively
/// using Flutter widgets and [AgpThemeTokens].
class AgpHtmlVisualView extends StatelessWidget {
  const AgpHtmlVisualView({
    super.key,
    required this.document,
    this.expanded = false,
  });

  final ParsedCanvasDocument document;
  final bool expanded;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final baseStyle = (theme.textTheme.bodyMedium ?? const TextStyle())
        .copyWith(color: tokens.textPrimary, height: 1.45);

    final children = _buildNodes(context, document.roots, tokens, baseStyle);
    if (children.isEmpty) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: tokens.spaceSm),
        child: Text(
          'Empty visual canvas.',
          style: theme.textTheme.bodySmall?.copyWith(color: tokens.textMuted),
        ),
      );
    }
    if (children.length == 1) return children.first;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
  }

  List<Widget> _buildNodes(
    BuildContext context,
    List<CanvasNode> nodes,
    AgpThemeTokens tokens,
    TextStyle inheritedTextStyle,
  ) {
    final widgets = <Widget>[];
    final inlineBuffer = <CanvasNode>[];

    void flushInline() {
      if (inlineBuffer.isEmpty) return;
      final spans = <InlineSpan>[];
      for (final n in inlineBuffer) {
        _collectInlineSpans(n, tokens, inheritedTextStyle, spans);
      }
      inlineBuffer.clear();
      final combinedText = _plainTextFromSpans(spans).trim();
      if (combinedText.isNotEmpty) {
        widgets.add(
          Text.rich(
            TextSpan(children: spans, style: inheritedTextStyle),
            softWrap: true,
          ),
        );
      }
    }

    for (final node in nodes) {
      if (node is CanvasText) {
        if (node.text.trim().isNotEmpty || inlineBuffer.isNotEmpty) {
          inlineBuffer.add(node);
        }
        continue;
      }
      if (node is CanvasElement) {
        if (_isPureInlineElement(node) && !_hasBlockStyling(node)) {
          inlineBuffer.add(node);
          continue;
        }
        flushInline();
        final w = _buildElement(context, node, tokens, inheritedTextStyle);
        if (w != null) widgets.add(w);
      }
    }
    flushInline();
    return widgets;
  }

  bool _isPureInlineElement(CanvasElement el) => switch (el.tag) {
    'span' ||
    'strong' ||
    'b' ||
    'em' ||
    'i' ||
    'u' ||
    's' ||
    'del' ||
    'code' ||
    'small' ||
    'mark' ||
    'a' ||
    'br' ||
    'sub' ||
    'sup' => true,
    _ => false,
  };

  bool _hasBlockStyling(CanvasElement el) {
    final style = document.computeStyle(el);
    final display = style['display']?.toLowerCase();
    if (display == 'block' || display == 'flex' || display == 'grid') {
      return true;
    }
    // Styled pills/badges with padding/border/background render better as a
    // decorated container when standing alone among block siblings.
    if (el.tag == 'span' &&
        (style.containsKey('padding') ||
            style.containsKey('border') ||
            style.containsKey('border-radius') ||
            style.containsKey('background') ||
            style.containsKey('background-color'))) {
      return true;
    }
    return false;
  }

  Widget? _buildElement(
    BuildContext context,
    CanvasElement el,
    AgpThemeTokens tokens,
    TextStyle inheritedStyle,
  ) {
    final tag = el.tag;
    if (tag == 'head' ||
        tag == 'title' ||
        tag == 'style' ||
        tag == 'desc' ||
        tag == 'metadata') {
      return null;
    }

    final css = document.computeStyle(el);
    if (css['display']?.toLowerCase() == 'none') return null;

    // Inline <svg>
    if (tag == 'svg') {
      return _wrapBoxStyle(
        AgpSvgCanvas(
          svgElement: el,
          document: document,
          maxHeight: expanded ? 640 : 380,
        ),
        css,
        tokens,
      );
    }

    // Horizontal rule
    if (tag == 'hr') {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: tokens.spaceSm),
        child: Divider(height: 1, color: tokens.borderSubtle),
      );
    }

    // <progress value="" max="">
    if (tag == 'progress') {
      return _wrapBoxStyle(_buildProgressBar(el, css, tokens), css, tokens);
    }

    // Percentage-width bar div (e.g., <div style="width: 72%; height: 8px; background: var(--accent)"></div>)
    final widthPct = _parsePercent(css['width']);
    if (tag == 'div' &&
        widthPct != null &&
        el.children.isEmpty &&
        (css.containsKey('background') ||
            css.containsKey('background-color') ||
            css.containsKey('height'))) {
      return _buildPercentBarDiv(css, tokens, widthPct);
    }

    // Unwrap <html> and <body> transparently.
    if (tag == 'html' || tag == 'body') {
      final children = _buildNodes(
        context,
        el.children,
        tokens,
        inheritedStyle,
      );
      if (children.isEmpty) return null;
      final body = children.length == 1
          ? children.first
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: children,
            );
      return _wrapBoxStyle(body, css, tokens);
    }

    // Headings h1-h6
    if (tag == 'h1' ||
        tag == 'h2' ||
        tag == 'h3' ||
        tag == 'h4' ||
        tag == 'h5' ||
        tag == 'h6') {
      final theme = Theme.of(context);
      final headingBase = switch (tag) {
        'h1' => theme.textTheme.headlineSmall,
        'h2' => theme.textTheme.titleLarge,
        'h3' => theme.textTheme.titleMedium,
        _ => theme.textTheme.titleSmall,
      };
      final effective = _applyTextCss(
        (headingBase ?? inheritedStyle).copyWith(color: tokens.textPrimary),
        css,
        tokens,
      );
      final textAlign = _parseTextAlign(css['text-align']);
      final spans = <InlineSpan>[];
      for (final c in el.children) {
        _collectInlineSpans(c, tokens, effective, spans);
      }
      final widget = Padding(
        padding: EdgeInsets.only(bottom: tokens.spaceXs),
        child: Text.rich(
          TextSpan(children: spans, style: effective),
          textAlign: textAlign,
          softWrap: true,
        ),
      );
      return _wrapBoxStyle(widget, css, tokens);
    }

    // Paragraph
    if (tag == 'p') {
      final effective = _applyTextCss(inheritedStyle, css, tokens);
      final textAlign = _parseTextAlign(css['text-align']);
      final spans = <InlineSpan>[];
      for (final c in el.children) {
        _collectInlineSpans(c, tokens, effective, spans);
      }
      final widget = Padding(
        padding: EdgeInsets.only(bottom: tokens.spaceSm),
        child: Text.rich(
          TextSpan(children: spans, style: effective),
          textAlign: textAlign,
          softWrap: true,
        ),
      );
      return _wrapBoxStyle(widget, css, tokens);
    }

    // Preformatted code block
    if (tag == 'pre') {
      final code = el.textContent.trimRight();
      final widget = Container(
        margin: EdgeInsets.only(bottom: tokens.spaceSm),
        padding: EdgeInsets.all(tokens.spaceMd),
        decoration: BoxDecoration(
          color: tokens.codeBg,
          borderRadius: BorderRadius.circular(tokens.radiusMd),
          border: Border.all(color: tokens.codeBorder),
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Text(
            code,
            style: TextStyle(
              fontFamily: 'monospace',
              fontFamilyFallback: const [
                'JetBrains Mono',
                'Fira Code',
                'Consolas',
                'monospace',
              ],
              fontSize: 12.5 * tokens.fontScale,
              height: 1.48,
              color: tokens.codeText,
            ),
          ),
        ),
      );
      return _wrapBoxStyle(widget, css, tokens);
    }

    // Blockquote
    if (tag == 'blockquote') {
      final nextStyle = _applyTextCss(
        inheritedStyle.copyWith(color: tokens.textSecondary),
        css,
        tokens,
      );
      final inner = _buildNodes(context, el.children, tokens, nextStyle);
      final widget = Container(
        margin: EdgeInsets.only(bottom: tokens.spaceSm),
        padding: EdgeInsets.fromLTRB(
          tokens.spaceMd,
          tokens.spaceSm,
          tokens.spaceMd,
          tokens.spaceSm,
        ),
        decoration: BoxDecoration(
          color: tokens.surfaceSubtle.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(tokens.radiusSm),
          border: Border(left: BorderSide(color: tokens.accent, width: 3)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: inner,
        ),
      );
      return _wrapBoxStyle(widget, css, tokens);
    }

    // Lists (ul / ol)
    if (tag == 'ul' || tag == 'ol') {
      return _wrapBoxStyle(
        _buildList(context, el, tokens, inheritedStyle, ordered: tag == 'ol'),
        css,
        tokens,
      );
    }

    // Tables
    if (tag == 'table') {
      return _wrapBoxStyle(
        _buildTable(context, el, tokens, inheritedStyle),
        css,
        tokens,
      );
    }

    // Styled inline pill/badge <span>
    if (tag == 'span' && _hasBlockStyling(el)) {
      final effective = _applyTextCss(inheritedStyle, css, tokens);
      final spans = <InlineSpan>[];
      for (final c in el.children) {
        _collectInlineSpans(c, tokens, effective, spans);
      }
      return _wrapBoxStyle(
        Text.rich(TextSpan(children: spans, style: effective), softWrap: true),
        css,
        tokens,
      );
    }

    // General containers: div, section, article, header, footer, main, figure, etc.
    final nextTextStyle = _applyTextCss(inheritedStyle, css, tokens);
    final display = (css['display'] ?? '').toLowerCase();

    Widget content;
    if (display == 'grid') {
      content = _buildGridContainer(context, el, css, tokens, nextTextStyle);
    } else if (display == 'flex' || display == 'inline-flex') {
      content = _buildFlexContainer(context, el, css, tokens, nextTextStyle);
    } else {
      final children = _buildNodes(context, el.children, tokens, nextTextStyle);
      final gap = _parseCssLength(css['gap'] ?? css['row-gap']) ?? 0.0;
      if (children.isEmpty) {
        final h = _parseCssLength(css['height']);
        content = h != null ? SizedBox(height: h) : const SizedBox.shrink();
      } else if (children.length == 1) {
        content = children.first;
      } else {
        content = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: _intersperse(children, gap, vertical: true),
        );
      }
    }

    final wrapped = _wrapBoxStyle(content, css, tokens);
    if (widthPct != null) {
      return Align(
        alignment: Alignment.centerLeft,
        child: FractionallySizedBox(
          widthFactor: widthPct.clamp(0.0, 1.0),
          child: wrapped,
        ),
      );
    }
    return wrapped;
  }

  Widget _buildProgressBar(
    CanvasElement el,
    Map<String, String> css,
    AgpThemeTokens tokens,
  ) {
    final value = double.tryParse(el.attr('value') ?? '') ?? 0.0;
    final max = double.tryParse(el.attr('max') ?? '') ?? 100.0;
    final ratio = max > 0 ? (value / max).clamp(0.0, 1.0) : 0.0;
    final barColor =
        resolveCanvasColor(css['accent-color'] ?? css['color'], tokens) ??
        tokens.accent;
    final trackColor =
        resolveCanvasColor(css['background-color'], tokens) ??
        tokens.surfaceSubtle;
    final height = (_parseCssLength(css['height']) ?? 8.0).clamp(4.0, 28.0);
    return ClipRRect(
      borderRadius: BorderRadius.circular(height / 2),
      child: Container(
        height: height,
        color: trackColor,
        alignment: Alignment.centerLeft,
        child: FractionallySizedBox(
          widthFactor: ratio,
          child: Container(
            height: height,
            decoration: BoxDecoration(
              color: barColor,
              borderRadius: BorderRadius.circular(height / 2),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPercentBarDiv(
    Map<String, String> css,
    AgpThemeTokens tokens,
    double widthPct,
  ) {
    final height = (_parseCssLength(css['height']) ?? 8.0).clamp(3.0, 48.0);
    final bgColor =
        resolveCanvasColor(
          css['background-color'] ?? css['background'],
          tokens,
        ) ??
        tokens.accent;
    final gradient = _parseLinearGradient(css['background'], tokens);
    final radius =
        _parseBorderRadius(css['border-radius']) ??
        BorderRadius.circular(height / 2);

    return Align(
      alignment: Alignment.centerLeft,
      child: FractionallySizedBox(
        widthFactor: widthPct.clamp(0.0, 1.0),
        child: Container(
          height: height,
          decoration: BoxDecoration(
            color: gradient == null ? bgColor : null,
            gradient: gradient,
            borderRadius: radius,
          ),
        ),
      ),
    );
  }

  Widget _buildList(
    BuildContext context,
    CanvasElement el,
    AgpThemeTokens tokens,
    TextStyle inheritedStyle, {
    required bool ordered,
  }) {
    final items = el.children
        .whereType<CanvasElement>()
        .where((c) => c.tag == 'li')
        .toList(growable: false);
    if (items.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: EdgeInsets.only(bottom: tokens.spaceSm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < items.length; i++)
            Padding(
              padding: EdgeInsets.only(bottom: i == items.length - 1 ? 0 : 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: ordered ? 24 : 16,
                    child: Text(
                      ordered ? '${i + 1}.' : '•',
                      style: inheritedStyle.copyWith(
                        color: tokens.accent,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: _buildNodes(
                        context,
                        items[i].children,
                        tokens,
                        inheritedStyle,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildTable(
    BuildContext context,
    CanvasElement tableEl,
    AgpThemeTokens tokens,
    TextStyle inheritedStyle,
  ) {
    final rows = <(bool isHeader, List<CanvasElement> cells)>[];

    void collectRows(CanvasElement container, {bool inHeader = false}) {
      for (final child in container.children.whereType<CanvasElement>()) {
        if (child.tag == 'thead') {
          collectRows(child, inHeader: true);
        } else if (child.tag == 'tbody' || child.tag == 'tfoot') {
          collectRows(child, inHeader: false);
        } else if (child.tag == 'tr') {
          final cells = child.children
              .whereType<CanvasElement>()
              .where((c) => c.tag == 'th' || c.tag == 'td')
              .toList(growable: false);
          if (cells.isNotEmpty) {
            final headerRow = inHeader || cells.every((c) => c.tag == 'th');
            rows.add((headerRow, cells));
          }
        }
      }
    }

    collectRows(tableEl);
    if (rows.isEmpty) return const SizedBox.shrink();

    final maxCols = rows.fold<int>(1, (m, r) => math.max(m, r.$2.length));

    return LayoutBuilder(
      builder: (context, constraints) {
        final availW = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 560.0;
        final minTableW = maxCols * 110.0;
        final needsScroll = minTableW > availW;

        final tableWidget = Table(
          defaultVerticalAlignment: TableCellVerticalAlignment.middle,
          border: TableBorder(
            horizontalInside: BorderSide(color: tokens.borderSubtle),
          ),
          columnWidths: {
            for (var c = 0; c < maxCols; c++)
              c: needsScroll
                  ? FixedColumnWidth(math.max(110.0, availW / maxCols))
                  : const FlexColumnWidth(),
          },
          children: [
            for (final (isHeader, cells) in rows)
              TableRow(
                decoration: BoxDecoration(
                  color: isHeader ? tokens.surfaceSubtle : tokens.surface,
                ),
                children: [
                  for (var c = 0; c < maxCols; c++)
                    c < cells.length
                        ? _buildTableCell(
                            context,
                            cells[c],
                            tokens,
                            inheritedStyle,
                            isHeader: isHeader || cells[c].tag == 'th',
                          )
                        : const SizedBox.shrink(),
                ],
              ),
          ],
        );

        final framed = Container(
          margin: EdgeInsets.only(bottom: tokens.spaceSm),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(tokens.radiusMd),
            border: Border.all(color: tokens.borderSubtle),
          ),
          clipBehavior: Clip.antiAlias,
          child: needsScroll
              ? SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: tableWidget,
                )
              : tableWidget,
        );
        return framed;
      },
    );
  }

  Widget _buildTableCell(
    BuildContext context,
    CanvasElement cell,
    AgpThemeTokens tokens,
    TextStyle inheritedStyle, {
    required bool isHeader,
  }) {
    final css = document.computeStyle(cell);
    final cellStyle = _applyTextCss(
      inheritedStyle.copyWith(
        fontWeight: isHeader ? FontWeight.w700 : inheritedStyle.fontWeight,
        color: isHeader ? tokens.textSecondary : tokens.textPrimary,
        fontSize: isHeader
            ? (inheritedStyle.fontSize ?? 13.5) * 0.92
            : inheritedStyle.fontSize,
      ),
      css,
      tokens,
    );
    final align = _parseTextAlign(css['text-align']);
    final children = _buildNodes(context, cell.children, tokens, cellStyle);
    final content = children.isEmpty
        ? const SizedBox.shrink()
        : children.length == 1
        ? children.first
        : Column(
            crossAxisAlignment: align == TextAlign.right
                ? CrossAxisAlignment.end
                : align == TextAlign.center
                ? CrossAxisAlignment.center
                : CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: children,
          );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: align == TextAlign.right
          ? Align(alignment: Alignment.centerRight, child: content)
          : align == TextAlign.center
          ? Align(alignment: Alignment.center, child: content)
          : content,
    );
  }

  Widget _buildGridContainer(
    BuildContext context,
    CanvasElement el,
    Map<String, String> css,
    AgpThemeTokens tokens,
    TextStyle textStyle,
  ) {
    final childElements = el.children.whereType<CanvasElement>().toList();
    final builtChildren = <Widget>[
      for (final child in childElements)
        ?_buildElement(context, child, tokens, textStyle),
    ];
    if (builtChildren.isEmpty) return const SizedBox.shrink();

    final colGap =
        _parseCssLength(css['column-gap'] ?? css['gap']) ?? tokens.spaceMd;
    final rowGap =
        _parseCssLength(css['row-gap'] ?? css['gap']) ?? tokens.spaceMd;
    final desiredCols = _parseGridColumnCount(css['grid-template-columns']);

    return LayoutBuilder(
      builder: (context, constraints) {
        final availW = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 560.0;
        // Ensure each column gets comfortable room so 360px viewports never overflow.
        final maxFittingCols = math.max<int>(
          1,
          ((availW + colGap) / 145.0).floor(),
        );
        final upperCols = math.min<int>(maxFittingCols, builtChildren.length);
        final cols = desiredCols.clamp(1, upperCols);

        final rows = <Widget>[];
        for (var i = 0; i < builtChildren.length; i += cols) {
          final slice = builtChildren.sublist(
            i,
            math.min(i + cols, builtChildren.length),
          );
          rows.add(
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var c = 0; c < cols; c++) ...[
                  if (c > 0) SizedBox(width: colGap),
                  Expanded(
                    child: c < slice.length
                        ? slice[c]
                        : const SizedBox.shrink(),
                  ),
                ],
              ],
            ),
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: _intersperse(rows, rowGap, vertical: true),
        );
      },
    );
  }

  Widget _buildFlexContainer(
    BuildContext context,
    CanvasElement el,
    Map<String, String> css,
    AgpThemeTokens tokens,
    TextStyle textStyle,
  ) {
    final direction = (css['flex-direction'] ?? 'row').toLowerCase();
    final isColumn = direction.startsWith('column');
    final isReverse = direction.endsWith('reverse');
    final gap = _parseCssLength(css['gap']) ?? tokens.spaceSm;
    final wrapMode = (css['flex-wrap'] ?? '').toLowerCase() == 'wrap';

    final entries = <(CanvasElement?, Widget)>[];
    for (final node in el.children) {
      if (node is CanvasElement) {
        final w = _buildElement(context, node, tokens, textStyle);
        if (w != null) entries.add((node, w));
      } else if (node is CanvasText && node.text.trim().isNotEmpty) {
        entries.add((
          null,
          Text(node.text.trim(), style: textStyle, softWrap: true),
        ));
      }
    }
    if (entries.isEmpty) return const SizedBox.shrink();
    if (isReverse) {
      entries.setAll(0, entries.reversed.toList());
    }

    if (isColumn) {
      final cross = _parseCrossAxisAlignment(
        css['align-items'],
        isColumn: true,
      );
      return Column(
        crossAxisAlignment: cross,
        mainAxisSize: MainAxisSize.min,
        children: _intersperse(
          entries.map((e) => e.$2).toList(),
          gap,
          vertical: true,
        ),
      );
    }

    final mainAxis = _parseMainAxisAlignment(css['justify-content']);
    final crossAxis = _parseCrossAxisAlignment(
      css['align-items'],
      isColumn: false,
    );

    if (wrapMode) {
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        alignment: _toWrapAlignment(mainAxis),
        crossAxisAlignment: _toWrapCrossAlignment(crossAxis),
        children: entries.map((e) => e.$2).toList(),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final availW = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 560.0;
        // Stack gracefully when narrow viewport has many flex items.
        if (entries.length >= 3 && availW < entries.length * 115.0) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: _intersperse(
              entries.map((e) => e.$2).toList(),
              gap,
              vertical: true,
            ),
          );
        }

        final rowChildren = <Widget>[];
        for (var i = 0; i < entries.length; i++) {
          if (i > 0 && gap > 0) rowChildren.add(SizedBox(width: gap));
          final (elNode, childWidget) = entries[i];
          final childCss = elNode != null
              ? document.computeStyle(elNode)
              : const <String, String>{};
          final flexFactor = _parseFlexFactor(childCss);
          if (flexFactor != null) {
            rowChildren.add(Expanded(flex: flexFactor, child: childWidget));
          } else {
            rowChildren.add(Flexible(child: childWidget));
          }
        }
        return Row(
          mainAxisAlignment: mainAxis,
          crossAxisAlignment: crossAxis,
          children: rowChildren,
        );
      },
    );
  }

  void _collectInlineSpans(
    CanvasNode node,
    AgpThemeTokens tokens,
    TextStyle base,
    List<InlineSpan> out,
  ) {
    if (node is CanvasText) {
      final collapsed = node.text.replaceAll(RegExp(r'\s+'), ' ');
      if (collapsed.isNotEmpty) {
        out.add(TextSpan(text: collapsed, style: base));
      }
      return;
    }
    if (node is CanvasElement) {
      if (node.tag == 'br') {
        out.add(const TextSpan(text: '\n'));
        return;
      }
      final css = document.computeStyle(node);
      var style = base;
      switch (node.tag) {
        case 'strong':
        case 'b':
          style = style.copyWith(fontWeight: FontWeight.w700);
          break;
        case 'em':
        case 'i':
          style = style.copyWith(fontStyle: FontStyle.italic);
          break;
        case 'u':
          style = style.copyWith(decoration: TextDecoration.underline);
          break;
        case 's':
        case 'del':
          style = style.copyWith(decoration: TextDecoration.lineThrough);
          break;
        case 'small':
          style = style.copyWith(
            fontSize: ((style.fontSize ?? 14.0) * 0.85),
            color: tokens.textMuted,
          );
          break;
        case 'mark':
          style = style.copyWith(
            backgroundColor: tokens.accentSoft,
            color: tokens.textPrimary,
          );
          break;
        case 'code':
          style = style.copyWith(
            fontFamily: 'monospace',
            fontFamilyFallback: const [
              'JetBrains Mono',
              'Consolas',
              'monospace',
            ],
            fontSize: (style.fontSize ?? 14.0) * 0.9,
            backgroundColor: tokens.codeBg,
            color: tokens.codeText,
          );
          break;
        case 'a':
          style = style.copyWith(
            color: tokens.accent,
            decoration: TextDecoration.underline,
          );
          break;
      }
      style = _applyTextCss(style, css, tokens);
      for (final child in node.children) {
        _collectInlineSpans(child, tokens, style, out);
      }
    }
  }

  String _plainTextFromSpans(List<InlineSpan> spans) {
    final buf = StringBuffer();
    for (final span in spans) {
      if (span is TextSpan) {
        if (span.text != null) buf.write(span.text);
        if (span.children != null) {
          buf.write(_plainTextFromSpans(span.children!));
        }
      }
    }
    return buf.toString();
  }

  TextStyle _applyTextCss(
    TextStyle base,
    Map<String, String> css,
    AgpThemeTokens tokens,
  ) {
    var s = base;
    final color = resolveCanvasColor(css['color'], tokens);
    if (color != null) s = s.copyWith(color: color);

    final size = _parseCssLength(css['font-size'], base: base.fontSize ?? 14.0);
    if (size != null) {
      s = s.copyWith(fontSize: (size * tokens.fontScale).clamp(9.0, 44.0));
    }
    if (css['font-weight'] case final fw?) {
      s = s.copyWith(
        fontWeight: _parseFontWeight(fw, s.fontWeight ?? FontWeight.w400),
      );
    }
    if (css['font-style'] case final fs?) {
      if (fs.toLowerCase() == 'italic') {
        s = s.copyWith(fontStyle: FontStyle.italic);
      } else if (fs.toLowerCase() == 'normal') {
        s = s.copyWith(fontStyle: FontStyle.normal);
      }
    }
    if (css['font-family'] case final ff?) {
      if (ff.toLowerCase().contains('mono')) {
        s = s.copyWith(fontFamily: 'monospace');
      }
    }
    if (css['letter-spacing'] case final ls?) {
      final v = _parseCssLength(ls);
      if (v != null) s = s.copyWith(letterSpacing: v);
    }
    return s;
  }

  Widget _wrapBoxStyle(
    Widget child,
    Map<String, String> css,
    AgpThemeTokens tokens,
  ) {
    final padding = _parseEdgeInsets(css, 'padding');
    final margin = _parseEdgeInsets(css, 'margin');
    final bgRaw = css['background-color'] ?? css['background'];
    final gradient = _parseLinearGradient(css['background'], tokens);
    final bgColor = gradient == null ? resolveCanvasColor(bgRaw, tokens) : null;
    final border = _parseCssBorder(css, tokens);
    final radius = _parseBorderRadius(css['border-radius']);
    final maxWidth = _parseCssLength(css['max-width']);
    final explicitWidth = _parseCssLength(css['width']);
    final minHeight = _parseCssLength(css['min-height']);
    final opacity = double.tryParse(css['opacity'] ?? '');

    Widget current = child;

    final hasDecoration =
        bgColor != null || gradient != null || border != null || radius != null;
    if (hasDecoration || padding != null || margin != null) {
      current = Container(
        margin: margin,
        padding: padding,
        decoration: hasDecoration
            ? BoxDecoration(
                color: bgColor,
                gradient: gradient,
                border: border,
                borderRadius: radius,
              )
            : null,
        clipBehavior: radius != null && hasDecoration
            ? Clip.antiAlias
            : Clip.none,
        child: current,
      );
    }

    if (explicitWidth != null || maxWidth != null || minHeight != null) {
      final capW = explicitWidth != null && maxWidth != null
          ? math.min(explicitWidth, maxWidth)
          : (explicitWidth ?? maxWidth ?? double.infinity);
      current = ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: capW,
          minHeight: minHeight ?? 0.0,
        ),
        child: current,
      );
    }

    if (opacity != null && opacity < 1.0) {
      current = Opacity(opacity: opacity.clamp(0.0, 1.0), child: current);
    }

    return current;
  }

  List<Widget> _intersperse(
    List<Widget> items,
    double gap, {
    required bool vertical,
  }) {
    if (gap <= 0 || items.length <= 1) return items;
    final out = <Widget>[];
    for (var i = 0; i < items.length; i++) {
      if (i > 0) {
        out.add(vertical ? SizedBox(height: gap) : SizedBox(width: gap));
      }
      out.add(items[i]);
    }
    return out;
  }
}

// ---------------------------------------------------------------------------
// CSS Layout Helper Parsers
// ---------------------------------------------------------------------------

double? _parseCssLength(String? raw, {double base = 14.0}) {
  if (raw == null) return null;
  final s = raw.trim().toLowerCase();
  if (s.isEmpty || s == 'auto' || s == 'none' || s.endsWith('%')) return null;
  if (s == '0') return 0.0;
  return _parseSvgLength(s, base: base);
}

double? _parsePercent(String? raw) {
  if (raw == null) return null;
  final s = raw.trim();
  if (!s.endsWith('%')) return null;
  final v = double.tryParse(s.substring(0, s.length - 1).trim());
  return v != null ? v / 100.0 : null;
}

EdgeInsets? _parseEdgeInsets(Map<String, String> css, String prefix) {
  double top = 0;
  double right = 0;
  double bottom = 0;
  double left = 0;
  var found = false;

  if (css[prefix] case final shorthand?) {
    final parts = shorthand
        .trim()
        .split(RegExp(r'\s+'))
        .map((p) => _parseCssLength(p) ?? 0.0)
        .toList();
    if (parts.isNotEmpty) {
      found = true;
      if (parts.length == 1) {
        top = right = bottom = left = parts[0];
      } else if (parts.length == 2) {
        top = bottom = parts[0];
        right = left = parts[1];
      } else if (parts.length == 3) {
        top = parts[0];
        right = left = parts[1];
        bottom = parts[2];
      } else {
        top = parts[0];
        right = parts[1];
        bottom = parts[2];
        left = parts[3];
      }
    }
  }
  if (_parseCssLength(css['$prefix-top']) case final v?) {
    top = v;
    found = true;
  }
  if (_parseCssLength(css['$prefix-right']) case final v?) {
    right = v;
    found = true;
  }
  if (_parseCssLength(css['$prefix-bottom']) case final v?) {
    bottom = v;
    found = true;
  }
  if (_parseCssLength(css['$prefix-left']) case final v?) {
    left = v;
    found = true;
  }

  if (!found) return null;
  return EdgeInsets.fromLTRB(
    left.clamp(0.0, 64.0),
    top.clamp(0.0, 64.0),
    right.clamp(0.0, 64.0),
    bottom.clamp(0.0, 64.0),
  );
}

BorderRadius? _parseBorderRadius(String? raw) {
  if (raw == null) return null;
  final s = raw.trim();
  if (s.isEmpty) return null;
  if (s == '50%' || s == '999px' || s == '9999px') {
    return BorderRadius.circular(999);
  }
  final v = _parseCssLength(s.split(RegExp(r'\s+')).first);
  if (v == null || v <= 0) return null;
  return BorderRadius.circular(v.clamp(0.0, 48.0));
}

Border? _parseCssBorder(Map<String, String> css, AgpThemeTokens tokens) {
  BorderSide? parseSide(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed == 'none' || trimmed == '0') return null;
    double width = 1.0;
    Color color = tokens.borderSubtle;
    // Match var(...) or rgb(...) or single tokens.
    final parts = RegExp(
      r'var\([^)]+\)|rgba?\([^)]+\)|hsla?\([^)]+\)|\S+',
      caseSensitive: false,
    ).allMatches(trimmed).map((m) => m.group(0)!).toList();
    for (final p in parts) {
      final len = _parseCssLength(p);
      if (len != null) {
        width = len.clamp(0.5, 8.0);
        continue;
      }
      final col = resolveCanvasColor(p, tokens);
      if (col != null) {
        color = col;
      }
    }
    return BorderSide(color: color, width: width);
  }

  final all = parseSide(css['border']);
  final top = parseSide(css['border-top']);
  final right = parseSide(css['border-right']);
  final bottom = parseSide(css['border-bottom']);
  final left = parseSide(css['border-left']);

  if (all != null &&
      top == null &&
      right == null &&
      bottom == null &&
      left == null) {
    return Border.fromBorderSide(all);
  }
  if (all == null &&
      top == null &&
      right == null &&
      bottom == null &&
      left == null) {
    return null;
  }
  return Border(
    top: top ?? all ?? BorderSide.none,
    right: right ?? all ?? BorderSide.none,
    bottom: bottom ?? all ?? BorderSide.none,
    left: left ?? all ?? BorderSide.none,
  );
}

LinearGradient? _parseLinearGradient(String? raw, AgpThemeTokens tokens) {
  if (raw == null) return null;
  final lower = raw.trim().toLowerCase();
  if (!lower.startsWith('linear-gradient(')) return null;
  final start = raw.indexOf('(');
  final end = raw.lastIndexOf(')');
  if (start == -1 || end <= start) return null;
  final body = raw.substring(start + 1, end);

  // Split by top-level commas.
  final parts = <String>[];
  var depth = 0;
  var tokenStart = 0;
  for (var i = 0; i < body.length; i++) {
    final c = body[i];
    if (c == '(') {
      depth++;
    } else if (c == ')') {
      depth--;
    } else if (c == ',' && depth == 0) {
      parts.add(body.substring(tokenStart, i).trim());
      tokenStart = i + 1;
    }
  }
  parts.add(body.substring(tokenStart).trim());

  var begin = Alignment.topCenter;
  var endAlign = Alignment.bottomCenter;
  var colorStartIdx = 0;

  if (parts.isNotEmpty) {
    final first = parts.first.toLowerCase();
    if (first.contains('to right') || first == '90deg') {
      begin = Alignment.centerLeft;
      endAlign = Alignment.centerRight;
      colorStartIdx = 1;
    } else if (first.contains('to left') || first == '270deg') {
      begin = Alignment.centerRight;
      endAlign = Alignment.centerLeft;
      colorStartIdx = 1;
    } else if (first.contains('to bottom right') || first == '135deg') {
      begin = Alignment.topLeft;
      endAlign = Alignment.bottomRight;
      colorStartIdx = 1;
    } else if (first.contains('to top') || first == '0deg') {
      begin = Alignment.bottomCenter;
      endAlign = Alignment.topCenter;
      colorStartIdx = 1;
    } else if (first.endsWith('deg') || first.startsWith('to ')) {
      colorStartIdx = 1;
    }
  }

  final colors = <Color>[];
  for (var i = colorStartIdx; i < parts.length; i++) {
    final token = RegExp(
      r'var\([^)]+\)|rgba?\([^)]+\)|hsla?\([^)]+\)|#[0-9a-fA-F]{3,8}|[a-zA-Z]+',
    ).firstMatch(parts[i])?.group(0);
    final col = resolveCanvasColor(token, tokens);
    if (col != null) colors.add(col);
  }
  if (colors.length < 2) return null;
  return LinearGradient(begin: begin, end: endAlign, colors: colors);
}

int _parseGridColumnCount(String? raw) {
  if (raw == null || raw.trim().isEmpty) return 2;
  final s = raw.trim().toLowerCase();
  final repeatMatch = RegExp(r'repeat\(\s*(\d+)\s*,').firstMatch(s);
  if (repeatMatch != null) {
    return (int.tryParse(repeatMatch.group(1)!) ?? 2).clamp(1, 6);
  }
  if (s.contains('auto-fit') || s.contains('auto-fill')) {
    return 3;
  }
  final tracks = s.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).length;
  return tracks.clamp(1, 6);
}

int? _parseFlexFactor(Map<String, String> css) {
  final raw = css['flex'] ?? css['flex-grow'];
  if (raw == null) return null;
  final first = raw.trim().split(RegExp(r'\s+')).first;
  final numVal = double.tryParse(first);
  if (numVal == null || numVal <= 0) return null;
  return numVal.round().clamp(1, 12);
}

TextAlign? _parseTextAlign(String? raw) => switch (raw?.trim().toLowerCase()) {
  'center' => TextAlign.center,
  'right' || 'end' => TextAlign.right,
  'justify' => TextAlign.justify,
  'left' || 'start' => TextAlign.left,
  _ => null,
};

MainAxisAlignment _parseMainAxisAlignment(String? raw) =>
    switch (raw?.trim().toLowerCase()) {
      'center' => MainAxisAlignment.center,
      'flex-end' || 'end' => MainAxisAlignment.end,
      'space-between' => MainAxisAlignment.spaceBetween,
      'space-around' => MainAxisAlignment.spaceAround,
      'space-evenly' => MainAxisAlignment.spaceEvenly,
      _ => MainAxisAlignment.start,
    };

CrossAxisAlignment _parseCrossAxisAlignment(
  String? raw, {
  required bool isColumn,
}) => switch (raw?.trim().toLowerCase()) {
  'center' => CrossAxisAlignment.center,
  'flex-end' || 'end' => CrossAxisAlignment.end,
  'flex-start' || 'start' => CrossAxisAlignment.start,
  'stretch' => CrossAxisAlignment.stretch,
  _ => isColumn ? CrossAxisAlignment.stretch : CrossAxisAlignment.center,
};

WrapAlignment _toWrapAlignment(MainAxisAlignment align) => switch (align) {
  MainAxisAlignment.center => WrapAlignment.center,
  MainAxisAlignment.end => WrapAlignment.end,
  MainAxisAlignment.spaceBetween => WrapAlignment.spaceBetween,
  MainAxisAlignment.spaceAround => WrapAlignment.spaceAround,
  MainAxisAlignment.spaceEvenly => WrapAlignment.spaceEvenly,
  MainAxisAlignment.start => WrapAlignment.start,
};

WrapCrossAlignment _toWrapCrossAlignment(CrossAxisAlignment align) =>
    switch (align) {
      CrossAxisAlignment.center => WrapCrossAlignment.center,
      CrossAxisAlignment.end => WrapCrossAlignment.end,
      _ => WrapCrossAlignment.start,
    };

// ---------------------------------------------------------------------------
// 6. Unified Rendered Content Widget & Interactive Canvas Chrome
// ---------------------------------------------------------------------------

/// Renders a native SVG canvas, native Mermaid diagram, or declarative HTML
/// micro-canvas from raw untrusted [source], strictly sandboxed and theme-aware.
class AgpVisualCanvasContent extends StatelessWidget {
  const AgpVisualCanvasContent({
    super.key,
    required this.source,
    this.isSvgHint = false,
    this.isMermaidHint = false,
    this.expanded = false,
    this.document,
  });

  final String source;
  final bool isSvgHint;
  final bool isMermaidHint;
  final bool expanded;
  final ParsedCanvasDocument? document;

  @override
  Widget build(BuildContext context) {
    if (isMermaidHint) {
      return AgpMermaidCanvas(source: source, expanded: expanded);
    }
    final doc = document ?? parseCanvasDocument(source);
    final svgRoot = doc.rootSvg;
    if (svgRoot != null) {
      return AgpSvgCanvas(
        svgElement: svgRoot,
        document: doc,
        maxHeight: expanded ? 680 : 420,
      );
    }
    return AgpHtmlVisualView(document: doc, expanded: expanded);
  }
}

@immutable
final class _SnapshotCacheKey {
  const _SnapshotCacheKey({
    required this.host,
    required this.source,
    required this.brightness,
    required this.accentArgb,
    required this.surfaceArgb,
  });

  final VisualWebViewHost host;
  final String source;
  final Brightness brightness;
  final int accentArgb;
  final int surfaceArgb;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _SnapshotCacheKey &&
          identical(host, other.host) &&
          source == other.source &&
          brightness == other.brightness &&
          accentArgb == other.accentArgb &&
          surfaceArgb == other.surfaceArgb;

  @override
  int get hashCode => Object.hash(
    identityHashCode(host),
    source,
    brightness,
    accentArgb,
    surfaceArgb,
  );
}

String _visualCanvasBadgeLabel(String format) {
  final lower = format.toLowerCase();
  if (lower == 'mermaid') return 'Mermaid';
  if (lower == 'html') return 'HTML';
  return format;
}

/// Interactive T3-style chrome card wrapping a sandboxed HTML/SVG visual canvas.
///
/// Features:
/// - Clean editorial header with format pill (`SVG` / `HTML` / `HTML Visual` / `Mermaid`) and title
/// - **Interact** action (when native sandboxed WebView is available) opening a live interactive preview window
/// - **Rendered / Source** toggle (`Inspect` / `Rendered`)
/// - **Copy** source action with confirmation state
/// - **Expand** action opening a pan/zoom [InteractiveViewer] dialog
/// - Optional [customBuilder] override for custom host hooks or tests
/// - Optional [webViewHost] bridge (defaults to [VisualWebViewHost.instance])
class AgpVisualCanvasCard extends StatefulWidget {
  const AgpVisualCanvasCard({
    super.key,
    required this.block,
    this.customBuilder,
    this.webViewHost,
  });

  final VisualCanvasBlock block;
  final VisualCanvasRenderer? customBuilder;
  final VisualWebViewHost? webViewHost;

  @visibleForTesting
  static void clearSnapshotCache() =>
      _AgpVisualCanvasCardState._snapshotCache.clear();

  @override
  State<AgpVisualCanvasCard> createState() => _AgpVisualCanvasCardState();
}

String _standaloneSvg(ParsedCanvasDocument document, AgpThemeTokens tokens) {
  final root = document.rootSvg;
  if (root == null) throw StateError('No SVG available.');
  const tags = {
    'svg',
    'g',
    'defs',
    'rect',
    'circle',
    'ellipse',
    'line',
    'polyline',
    'polygon',
    'path',
    'text',
    'tspan',
    'lineargradient',
    'radialgradient',
    'stop',
    'title',
    'desc',
  };
  const caseSensitive = {
    'viewbox': 'viewBox',
    'preserveaspectratio': 'preserveAspectRatio',
    'lineargradient': 'linearGradient',
    'radialgradient': 'radialGradient',
    'gradientunits': 'gradientUnits',
    'gradienttransform': 'gradientTransform',
  };
  const attributes = {
    'id',
    'viewbox',
    'preserveaspectratio',
    'width',
    'height',
    'x',
    'y',
    'cx',
    'cy',
    'r',
    'rx',
    'ry',
    'd',
    'points',
    'x1',
    'y1',
    'x2',
    'y2',
    'fx',
    'fy',
    'dx',
    'dy',
    'transform',
    'gradientunits',
    'gradienttransform',
    'offset',
    'fill',
    'stroke',
    'color',
    'stroke-width',
    'fill-opacity',
    'stroke-opacity',
    'opacity',
    'stop-color',
    'stop-opacity',
    'stroke-linecap',
    'stroke-linejoin',
    'stroke-dasharray',
    'fill-rule',
    'font-size',
    'font-weight',
    'font-style',
    'font-family',
    'text-anchor',
    'dominant-baseline',
    'display',
    'visibility',
  };
  const paints = {'fill', 'stroke', 'color', 'stop-color'};
  final localPaint = RegExp(r'^url\(#[a-zA-Z0-9_.-]+\)$');
  final xml = XmlBuilder();
  void visit(CanvasNode node, {bool isRoot = false}) {
    switch (node) {
      case CanvasText(:final text):
        xml.text(text);
      case CanvasElement(:final tag, :final children) when tags.contains(tag):
        final values = {...node.attributes, ...document.computeStyle(node)};
        xml.element(
          caseSensitive[tag] ?? tag,
          nest: () {
            if (isRoot) xml.attribute('xmlns', 'http://www.w3.org/2000/svg');
            for (final name in attributes) {
              var value = values[name]?.trim();
              if (value == null || value.contains(RegExp(r'[\;]'))) continue;
              if (paints.contains(name)) {
                if (value.startsWith('var(')) {
                  final color = resolveCanvasColor(value, tokens);
                  if (color == null) continue;
                  value =
                      '#${(color.toARGB32() & 0xffffff).toRadixString(16).padLeft(6, '0')}';
                }
                if (value.contains('(') &&
                    !localPaint.hasMatch(value) &&
                    resolveCanvasColor(value, tokens) == null) {
                  continue;
                }
              }
              xml.attribute(caseSensitive[name] ?? name, value);
            }
            for (final child in children) {
              visit(child);
            }
          },
        );
      default:
        break;
    }
  }

  visit(root, isRoot: true);
  return xml.buildDocument().toXmlString();
}

class _AgpVisualCanvasCardState extends State<AgpVisualCanvasCard> {
  static const _emptyDoc = ParsedCanvasDocument(
    sanitized: SanitizedCanvasResult(source: '', strippedCount: 0),
    roots: <CanvasNode>[],
    styleRules: <CanvasCssRule>[],
  );

  static const int _maxSnapshotCacheEntries = 32;
  static final Map<_SnapshotCacheKey, Uint8List> _snapshotCache =
      <_SnapshotCacheKey, Uint8List>{};

  static final RegExp _interactiveSvgRe = RegExp(
    r'<\s*(?:script|foreignobject)\b',
    caseSensitive: false,
  );

  static void _putSnapshotCache(_SnapshotCacheKey key, Uint8List bytes) {
    _snapshotCache.remove(key);
    _snapshotCache[key] = bytes;
    while (_snapshotCache.length > _maxSnapshotCacheEntries) {
      _snapshotCache.remove(_snapshotCache.keys.first);
    }
  }

  final _visualBoundary = GlobalKey();
  late ParsedCanvasDocument _doc;
  bool _showSource = false;
  bool _copied = false;
  Timer? _resetTimer;

  bool? _webViewAvailable;
  Uint8List? _snapshotBytes;
  _SnapshotCacheKey? _activeSnapshotKey;
  _SnapshotCacheKey? _inFlightSnapshotKey;
  _SnapshotCacheKey? _pendingSnapshotKey;
  AgpThemeTokens? _pendingSnapshotTokens;
  bool _snapshotAttempted = false;
  int _availabilityCheckGeneration = 0;

  VisualWebViewHost get _host =>
      widget.webViewHost ?? VisualWebViewHost.instance;

  bool get _isMermaid => widget.block.format.toLowerCase() == 'mermaid';

  bool get _isSvg => widget.block.format.toUpperCase() == 'SVG';

  bool get _isWebViewBlock =>
      !_isMermaid &&
      (!_isSvg || _interactiveSvgRe.hasMatch(widget.block.source));

  bool get _canUseWebView =>
      _webViewAvailable == true &&
      _isWebViewBlock &&
      !_showSource &&
      widget.customBuilder == null;

  String get _formatBadgeLabel => _visualCanvasBadgeLabel(widget.block.format);

  @override
  void initState() {
    super.initState();
    _doc = _isMermaid ? _emptyDoc : parseCanvasDocument(widget.block.source);
    if (_isWebViewBlock && widget.customBuilder == null) {
      _probeWebViewAvailability();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_canUseWebView) {
      _ensureSnapshot(AgpThemeTokens.of(context), notifyOnCacheHit: false);
    }
  }

  @override
  void didUpdateWidget(covariant AgpVisualCanvasCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final blockChanged =
        oldWidget.block.source != widget.block.source ||
        oldWidget.block.format != widget.block.format;
    final hostChanged = oldWidget.webViewHost != widget.webViewHost;

    if (blockChanged) {
      _doc = _isMermaid ? _emptyDoc : parseCanvasDocument(widget.block.source);
      _showSource = false;
      _snapshotBytes = null;
      _activeSnapshotKey = null;
      _inFlightSnapshotKey = null;
      _pendingSnapshotKey = null;
      _pendingSnapshotTokens = null;
      _snapshotAttempted = false;
    }
    if ((oldWidget.customBuilder == null) != (widget.customBuilder == null)) {
      _showSource = false;
    }
    if (hostChanged) {
      _webViewAvailable = null;
      _snapshotBytes = null;
      _activeSnapshotKey = null;
      _inFlightSnapshotKey = null;
      _pendingSnapshotKey = null;
      _pendingSnapshotTokens = null;
      _snapshotAttempted = false;
    }

    if (_isWebViewBlock && widget.customBuilder == null) {
      if (_webViewAvailable == null) {
        _probeWebViewAvailability();
      } else if (_canUseWebView) {
        _ensureSnapshot(AgpThemeTokens.of(context), notifyOnCacheHit: false);
      }
    }
  }

  @override
  void dispose() {
    _resetTimer?.cancel();
    super.dispose();
  }

  Future<void> _probeWebViewAvailability() async {
    final gen = ++_availabilityCheckGeneration;
    final host = _host;
    final available = await host.isAvailable();
    if (!mounted ||
        gen != _availabilityCheckGeneration ||
        !identical(host, _host)) {
      return;
    }
    if (_webViewAvailable != available) {
      setState(() {
        _webViewAvailable = available;
        if (!available) {
          _snapshotBytes = null;
          _activeSnapshotKey = null;
          _inFlightSnapshotKey = null;
          _pendingSnapshotKey = null;
          _pendingSnapshotTokens = null;
          _snapshotAttempted = false;
        }
      });
    }
    if (available && _canUseWebView) {
      _ensureSnapshot(AgpThemeTokens.of(context), notifyOnCacheHit: true);
    }
  }

  void _ensureSnapshot(
    AgpThemeTokens tokens, {
    required bool notifyOnCacheHit,
  }) {
    if (!_canUseWebView) return;
    final key = _SnapshotCacheKey(
      host: _host,
      source: widget.block.source,
      brightness: tokens.brightness,
      accentArgb: tokens.accent.toARGB32(),
      surfaceArgb: tokens.surface.toARGB32(),
    );
    if (_activeSnapshotKey == key &&
        (_snapshotBytes != null || _snapshotAttempted)) {
      return;
    }
    if (_inFlightSnapshotKey == key) {
      _pendingSnapshotKey = null;
      _pendingSnapshotTokens = null;
      return;
    }

    final cached = _snapshotCache[key];
    if (cached != null) {
      _pendingSnapshotKey = null;
      _pendingSnapshotTokens = null;
      _putSnapshotCache(key, cached);
      if (notifyOnCacheHit) {
        if (!mounted) return;
        setState(() {
          _activeSnapshotKey = key;
          _snapshotBytes = cached;
          _snapshotAttempted = true;
        });
      } else {
        _activeSnapshotKey = key;
        _snapshotBytes = cached;
        _snapshotAttempted = true;
      }
      return;
    }

    if (_inFlightSnapshotKey != null) {
      // Serialize snapshots so animated theme transitions coalesce cleanly.
      _pendingSnapshotKey = key;
      _pendingSnapshotTokens = tokens;
      return;
    }

    _inFlightSnapshotKey = key;
    final host = _host;
    final source = widget.block.source;
    unawaited(() async {
      final bytes = await host.renderSnapshot(
        html: source,
        tokens: tokens,
        width: 760,
        height: 440,
      );
      if (!mounted || !identical(host, _host)) {
        return;
      }
      final validBytes = (bytes != null && bytes.isNotEmpty) ? bytes : null;
      if (validBytes != null) {
        _putSnapshotCache(key, validBytes);
      }
      final wasCurrent = _inFlightSnapshotKey == key;
      if (wasCurrent) {
        _inFlightSnapshotKey = null;
      }
      final pendingKey = _pendingSnapshotKey;
      final pendingTokens = _pendingSnapshotTokens;
      _pendingSnapshotKey = null;
      _pendingSnapshotTokens = null;

      if (wasCurrent && pendingKey == null) {
        setState(() {
          _activeSnapshotKey = key;
          _snapshotBytes = validBytes;
          _snapshotAttempted = true;
        });
      } else if (wasCurrent && pendingTokens != null && _canUseWebView) {
        _ensureSnapshot(pendingTokens, notifyOnCacheHit: true);
      }
    }());
  }

  Future<void> _openInteractiveWindow() async {
    final tokens = AgpThemeTokens.of(context);
    await _host.openInteractive(
      title: widget.block.title,
      html: widget.block.source,
      tokens: tokens,
    );
  }

  Future<void> _copySource() async {
    await Clipboard.setData(ClipboardData(text: widget.block.source));
    if (!mounted) return;
    setState(() => _copied = true);
    _resetTimer?.cancel();
    _resetTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  Future<Uint8List> _visualPng() async {
    final restoreSource = _showSource;
    if (restoreSource) setState(() => _showSource = false);
    try {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) throw StateError('Visual closed.');
      if (_canUseWebView && _snapshotBytes != null) {
        return _snapshotBytes!;
      }
      final boundary = _visualBoundary.currentContext?.findRenderObject();
      if (boundary is! RenderRepaintBoundary || boundary.size.isEmpty) {
        throw StateError('Visual unavailable.');
      }
      final ratio = math.min(2.0, 2048 / boundary.size.longestSide);
      final image = await boundary.toImage(pixelRatio: ratio);
      try {
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        if (bytes == null) throw StateError('PNG encoding failed.');
        return bytes.buffer.asUint8List(
          bytes.offsetInBytes,
          bytes.lengthInBytes,
        );
      } finally {
        image.dispose();
      }
    } finally {
      if (mounted && restoreSource) setState(() => _showSource = true);
    }
  }

  Future<void> _saveVisual(ExportFormat format) {
    final document = _doc;
    final tokens = AgpThemeTokens.of(context);
    return saveExportFile(
      context,
      title: widget.block.title,
      date: DateTime.now(),
      format: format,
      write: (file) async {
        final bytes = format == ExportFormat.png
            ? await _visualPng()
            : utf8.encode(_standaloneSvg(document, tokens));
        await file.writeAsBytes(bytes, flush: true);
      },
    );
  }

  Future<void> _openExpandedPreview() async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => _VisualCanvasExpandedDialog(
        block: widget.block,
        document: _doc,
        snapshotBytes: _canUseWebView ? _snapshotBytes : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final block = widget.block;
    final usingWebViewSnapshot = _canUseWebView && _snapshotBytes != null;
    final showSanitizedBadge =
        _doc.sanitized.hadStrippedContent &&
        !(_webViewAvailable == true && _isWebViewBlock);

    final actionButtonStyle = TextButton.styleFrom(
      minimumSize: const Size(0, 30),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      foregroundColor: tokens.textSecondary,
    );

    return Container(
      decoration: BoxDecoration(
        color: tokens.surfaceElevated,
        borderRadius: BorderRadius.circular(tokens.radiusLg),
        border: Border.all(color: tokens.borderSubtle),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Header bar
          Container(
            padding: EdgeInsets.symmetric(
              horizontal: tokens.spaceLg,
              vertical: tokens.spaceSm + 2,
            ),
            decoration: BoxDecoration(
              color: tokens.surfaceSubtle,
              border: Border(bottom: BorderSide(color: tokens.borderSubtle)),
            ),
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: tokens.accentSoft,
                          borderRadius: BorderRadius.circular(tokens.radiusSm),
                        ),
                        child: Text(
                          _formatBadgeLabel,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: tokens.accent,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          block.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: tokens.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Wrap(
                  spacing: 2,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (_canUseWebView)
                      Tooltip(
                        message: 'Open interactive visual',
                        child: TextButton.icon(
                          onPressed: _openInteractiveWindow,
                          style: actionButtonStyle.copyWith(
                            foregroundColor: WidgetStatePropertyAll(
                              tokens.accent,
                            ),
                          ),
                          icon: const Icon(Icons.open_in_new_rounded, size: 14),
                          label: const Text('Interact'),
                        ),
                      ),
                    Tooltip(
                      message: _showSource
                          ? 'Show rendered visual'
                          : 'View visual source',
                      child: TextButton.icon(
                        onPressed: () {
                          setState(() => _showSource = !_showSource);
                          if (!_showSource && _canUseWebView) {
                            _ensureSnapshot(
                              AgpThemeTokens.of(context),
                              notifyOnCacheHit: true,
                            );
                          }
                        },
                        style: actionButtonStyle,
                        icon: Icon(
                          _showSource
                              ? Icons.visibility_outlined
                              : Icons.code_rounded,
                          size: 15,
                        ),
                        label: Text(_showSource ? 'Rendered' : 'Inspect'),
                      ),
                    ),
                    Tooltip(
                      message: 'Copy visual source',
                      child: TextButton.icon(
                        onPressed: _copySource,
                        style: actionButtonStyle.copyWith(
                          foregroundColor: WidgetStatePropertyAll(
                            _copied ? tokens.success : tokens.textSecondary,
                          ),
                        ),
                        icon: Icon(
                          _copied
                              ? Icons.check_rounded
                              : Icons.content_copy_rounded,
                          size: 14,
                        ),
                        label: Text(_copied ? 'Copied' : 'Copy'),
                      ),
                    ),
                    TextButton(
                      onPressed: () => _saveVisual(ExportFormat.png),
                      style: actionButtonStyle,
                      child: const Text('Save as PNG'),
                    ),
                    if (_isSvg && _doc.rootSvg != null)
                      TextButton(
                        onPressed: () => _saveVisual(ExportFormat.svg),
                        style: actionButtonStyle,
                        child: const Text('Save as SVG'),
                      ),
                    Tooltip(
                      message: 'Expand interactive preview',
                      child: TextButton.icon(
                        onPressed: _openExpandedPreview,
                        style: actionButtonStyle,
                        icon: const Icon(Icons.open_in_full_rounded, size: 14),
                        label: const Text('Expand'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          // Body: custom hook, source inspector, browser snapshot, or pure-Dart fallback
          if (_showSource)
            Container(
              color: tokens.codeBg,
              padding: EdgeInsets.all(tokens.spaceMd),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Text(
                  block.source,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontFamilyFallback: const [
                      'JetBrains Mono',
                      'Fira Code',
                      'Consolas',
                      'monospace',
                    ],
                    fontSize: 12.5 * tokens.fontScale,
                    height: 1.48,
                    color: tokens.codeText,
                  ),
                ),
              ),
            )
          else
            RepaintBoundary(
              key: _visualBoundary,
              child: ColoredBox(
                color: tokens.surfaceElevated,
                child: switch (widget.customBuilder) {
                  final builder? => builder(context, block),
                  null when usingWebViewSnapshot => Padding(
                    padding: EdgeInsets.all(tokens.spaceLg),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(tokens.radiusMd),
                      child: Container(
                        width: double.infinity,
                        decoration: BoxDecoration(
                          color: tokens.surface,
                          borderRadius: BorderRadius.circular(tokens.radiusMd),
                          border: Border.all(color: tokens.borderSubtle),
                        ),
                        child: Image.memory(
                          _snapshotBytes!,
                          fit: BoxFit.contain,
                          filterQuality: FilterQuality.medium,
                          gaplessPlayback: true,
                          semanticLabel: '${block.title} visual preview',
                          errorBuilder: (context, _, _) =>
                              AgpVisualCanvasContent(
                                source: block.source,
                                isSvgHint: _isSvg,
                                isMermaidHint: _isMermaid,
                                document: _doc,
                              ),
                        ),
                      ),
                    ),
                  ),
                  null => Padding(
                    padding: EdgeInsets.all(tokens.spaceLg),
                    child: AgpVisualCanvasContent(
                      source: block.source,
                      isSvgHint: _isSvg,
                      isMermaidHint: _isMermaid,
                      document: _isMermaid ? null : _doc,
                    ),
                  ),
                },
              ),
            ),

          // Subtle metadata / sandbox notice footer
          if (block.metadata.isNotEmpty || showSanitizedBadge)
            Container(
              padding: EdgeInsets.symmetric(
                horizontal: tokens.spaceLg,
                vertical: tokens.spaceXs + 3,
              ),
              decoration: BoxDecoration(
                color: tokens.surfaceSubtle.withValues(alpha: 0.45),
                border: Border(top: BorderSide(color: tokens.borderSubtle)),
              ),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (showSanitizedBadge)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: tokens.warningSoft,
                        borderRadius: BorderRadius.circular(tokens.radiusSm),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.shield_outlined,
                            size: 12,
                            color: tokens.warning,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            'Sanitized (${_doc.sanitized.strippedCount})',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: tokens.warning,
                            ),
                          ),
                        ],
                      ),
                    ),
                  for (final entry in block.metadata.entries)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: tokens.surface,
                        borderRadius: BorderRadius.circular(tokens.radiusSm),
                        border: Border.all(color: tokens.borderSubtle),
                      ),
                      child: Text(
                        '${entry.key}: ${entry.value}',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: tokens.textMuted,
                        ),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _VisualCanvasExpandedDialog extends StatefulWidget {
  const _VisualCanvasExpandedDialog({
    required this.block,
    required this.document,
    this.snapshotBytes,
  });

  final VisualCanvasBlock block;
  final ParsedCanvasDocument document;
  final Uint8List? snapshotBytes;

  @override
  State<_VisualCanvasExpandedDialog> createState() =>
      _VisualCanvasExpandedDialogState();
}

class _VisualCanvasExpandedDialogState
    extends State<_VisualCanvasExpandedDialog> {
  final TransformationController _transformController =
      TransformationController();
  double _scale = 1.0;

  @override
  void dispose() {
    _transformController.dispose();
    super.dispose();
  }

  void _setScale(double next) {
    final clamped = next.clamp(0.5, 4.0);
    setState(() {
      _scale = clamped;
      _transformController.value = Matrix4.diagonal3Values(
        clamped,
        clamped,
        1.0,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final media = MediaQuery.sizeOf(context);

    return Dialog(
      insetPadding: const EdgeInsets.all(20),
      backgroundColor: tokens.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.radiusXl),
        side: BorderSide(color: tokens.borderSubtle),
      ),
      child: SizedBox(
        width: math.min(media.width - 40, 1020),
        height: math.min(media.height - 40, 740),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: EdgeInsets.symmetric(
                horizontal: tokens.spaceLg,
                vertical: tokens.spaceMd,
              ),
              decoration: BoxDecoration(
                color: tokens.surfaceSubtle,
                borderRadius: BorderRadius.vertical(
                  top: Radius.circular(tokens.radiusXl),
                ),
                border: Border(bottom: BorderSide(color: tokens.borderSubtle)),
              ),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: tokens.accentSoft,
                          borderRadius: BorderRadius.circular(tokens.radiusSm),
                        ),
                        child: Text(
                          _visualCanvasBadgeLabel(widget.block.format),
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: tokens.accent,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(
                          widget.block.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: tokens.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Zoom out',
                        onPressed: () => _setScale(_scale - 0.25),
                        icon: const Icon(Icons.zoom_out_rounded, size: 18),
                      ),
                      TextButton(
                        onPressed: () => _setScale(1.0),
                        style: TextButton.styleFrom(
                          minimumSize: const Size(0, 30),
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                        ),
                        child: Text(
                          '${(_scale * 100).round()}%',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: tokens.textSecondary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Zoom in',
                        onPressed: () => _setScale(_scale + 0.25),
                        icon: const Icon(Icons.zoom_in_rounded, size: 18),
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        tooltip: 'Close preview',
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close_rounded, size: 20),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Expanded(
              child: ColoredBox(
                color: tokens.canvas,
                child: InteractiveViewer(
                  transformationController: _transformController,
                  minScale: 0.5,
                  maxScale: 4.0,
                  boundaryMargin: const EdgeInsets.all(64),
                  onInteractionEnd: (_) {
                    final next = _transformController.value.getMaxScaleOnAxis();
                    if ((next - _scale).abs() > 0.01) {
                      setState(() => _scale = next);
                    }
                  },
                  child: SingleChildScrollView(
                    padding: EdgeInsets.all(tokens.spaceXl),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 880),
                        child: widget.snapshotBytes != null
                            ? Image.memory(
                                widget.snapshotBytes!,
                                fit: BoxFit.contain,
                                filterQuality: FilterQuality.medium,
                                gaplessPlayback: true,
                                errorBuilder: (context, _, _) =>
                                    AgpVisualCanvasContent(
                                      source: widget.block.source,
                                      isSvgHint:
                                          widget.block.format.toUpperCase() ==
                                          'SVG',
                                      isMermaidHint:
                                          widget.block.format.toLowerCase() ==
                                          'mermaid',
                                      expanded: true,
                                      document:
                                          widget.block.format.toLowerCase() ==
                                              'mermaid'
                                          ? null
                                          : widget.document,
                                    ),
                              )
                            : AgpVisualCanvasContent(
                                source: widget.block.source,
                                isSvgHint:
                                    widget.block.format.toUpperCase() == 'SVG',
                                isMermaidHint:
                                    widget.block.format.toLowerCase() ==
                                    'mermaid',
                                expanded: true,
                                document:
                                    widget.block.format.toLowerCase() ==
                                        'mermaid'
                                    ? null
                                    : widget.document,
                              ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
