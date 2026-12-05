import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/agp_theme_tokens.dart';

/// Callback fired when a user taps a clickable inline citation pill `[1]`
/// (receives a 0-based citation index).
typedef CitationTapCallback = void Function(int citationIndex);

/// Optional tooltip label resolver for a 0-based citation index.
typedef CitationLabelBuilder = String? Function(int citationIndex);

/// Builds a hover preview for a citation, or `null` for a plain tooltip.
typedef CitationPreviewBuilder = Widget? Function(int citationIndex);

/// Native Flutter rich Markdown renderer tailored for AGP's editorial chat
/// experience.
///
/// Supports headings (`#`/`##`/`###`/`####`), paragraphs, **bold**, *italic*,
/// ~~strikethrough~~, `inline code`, fenced code blocks with syntax tinting and
/// one-click Copy, bullet & numbered lists (with nesting), blockquotes,
/// horizontal rules, GFM tables, and clickable inline `[1]` citation pills.
class MarkdownBlockView extends StatelessWidget {
  const MarkdownBlockView({
    super.key,
    required this.markdown,
    this.onCitationTap,
    this.citationCount,
    this.citationToken,
    this.citationLabel,
    this.citationPreview,
    this.citationDomain,
    this.onLinkTap,
    this.selectable = true,
    this.baseStyle,
  });

  final String markdown;
  final CitationTapCallback? onCitationTap;
  final int? citationCount;
  final String? citationToken;
  final CitationLabelBuilder? citationLabel;
  final CitationPreviewBuilder? citationPreview;

  /// The domain of a web citation, or null for a meeting citation.
  final CitationLabelBuilder? citationDomain;
  final ValueChanged<String>? onLinkTap;
  final bool selectable;
  final TextStyle? baseStyle;

  @override
  Widget build(BuildContext context) {
    final trimmed = markdown.trim();
    if (trimmed.isEmpty) return const SizedBox.shrink();

    final nodes = _parseMarkdownNodes(trimmed);
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final bodyStyle =
        baseStyle ??
        theme.textTheme.bodyLarge?.copyWith(
          color: tokens.textPrimary,
          height: 1.58,
        ) ??
        TextStyle(color: tokens.textPrimary, fontSize: 15.5, height: 1.58);

    final children = <Widget>[];
    for (var i = 0; i < nodes.length; i++) {
      final node = nodes[i];
      if (i > 0) {
        final gap = switch (node) {
          _HeadingNode(:final level) =>
            level <= 2 ? tokens.spaceLg : tokens.spaceMd,
          _CodeBlockNode() ||
          _OversizedTableNode() ||
          _TableNode() ||
          _BlockquoteNode() => tokens.spaceMd,
          _HorizontalRuleNode() => tokens.spaceMd,
          _ => tokens.spaceSm + 2,
        };
        children.add(SizedBox(height: gap));
      }
      children.add(
        _buildNode(context, node, tokens: tokens, bodyStyle: bodyStyle),
      );
    }

    final column = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: children,
    );

    return selectable ? SelectionArea(child: column) : column;
  }

  Widget _buildNode(
    BuildContext context,
    _MdNode node, {
    required AgpThemeTokens tokens,
    required TextStyle bodyStyle,
  }) {
    final theme = Theme.of(context);
    return switch (node) {
      _HeadingNode(:final level, :final text) => _richText(
        context,
        text,
        tokens: tokens,
        style: switch (level) {
          1 =>
            theme.textTheme.titleLarge?.copyWith(
                  color: tokens.textPrimary,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.3,
                  height: 1.28,
                ) ??
                bodyStyle.copyWith(fontSize: 20, fontWeight: FontWeight.w700),
          2 =>
            theme.textTheme.titleMedium?.copyWith(
                  color: tokens.textPrimary,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.2,
                  height: 1.32,
                ) ??
                bodyStyle.copyWith(fontSize: 17, fontWeight: FontWeight.w700),
          3 =>
            theme.textTheme.titleSmall?.copyWith(
                  color: tokens.textPrimary,
                  fontWeight: FontWeight.w700,
                  height: 1.35,
                ) ??
                bodyStyle.copyWith(fontSize: 15, fontWeight: FontWeight.w700),
          _ =>
            theme.textTheme.labelLarge?.copyWith(
                  color: tokens.textSecondary,
                  fontWeight: FontWeight.w700,
                  height: 1.35,
                ) ??
                bodyStyle.copyWith(fontSize: 14, fontWeight: FontWeight.w700),
        },
      ),
      _ParagraphNode(:final text) => _richText(
        context,
        text,
        tokens: tokens,
        style: bodyStyle,
      ),
      _CodeBlockNode(:final language, :final code) => _CodeBlockCard(
        language: language,
        code: code,
      ),
      _BlockquoteNode(:final lines) => Container(
        decoration: BoxDecoration(
          color: tokens.surfaceSubtle.withValues(
            alpha: tokens.isDark ? 0.55 : 0.6,
          ),
          borderRadius: BorderRadius.only(
            topRight: Radius.circular(tokens.radiusMd),
            bottomRight: Radius.circular(tokens.radiusMd),
          ),
          border: Border(left: BorderSide(color: tokens.accent, width: 3)),
        ),
        padding: EdgeInsets.symmetric(
          horizontal: tokens.spaceMd + 2,
          vertical: tokens.spaceSm + 2,
        ),
        child: _richText(
          context,
          lines.join('\n'),
          tokens: tokens,
          style: bodyStyle.copyWith(
            color: tokens.textSecondary,
            fontStyle: FontStyle.italic,
          ),
        ),
      ),
      _HorizontalRuleNode() => Padding(
        padding: EdgeInsets.symmetric(vertical: tokens.spaceXs),
        child: Divider(height: 1, thickness: 1, color: tokens.borderSubtle),
      ),
      _ListNode(:final items) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < items.length; i++)
            Padding(
              padding: EdgeInsets.only(
                left: items[i].indent * 18.0,
                bottom: i == items.length - 1 ? 0 : tokens.spaceXs + 2,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: items[i].ordered ? 26 : 18,
                    child: Padding(
                      padding: EdgeInsets.only(top: items[i].ordered ? 1 : 0),
                      child: Text(
                        items[i].ordered ? '${items[i].number}.' : '•',
                        style: bodyStyle.copyWith(
                          color: tokens.accent,
                          fontWeight: FontWeight.w700,
                          fontFeatures: items[i].ordered
                              ? const [FontFeature.tabularFigures()]
                              : null,
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: _richText(
                      context,
                      items[i].text,
                      tokens: tokens,
                      style: bodyStyle,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
      _OversizedTableNode(:final source) => OversizedRenderSource(
        source: source,
      ),
      _TableNode(:final headers, :final alignments, :final rows) =>
        _MarkdownTable(
          headers: headers,
          alignments: alignments,
          rows: rows,
          cellBuilder: (text, style, align) => _richText(
            context,
            text,
            tokens: tokens,
            style: style,
            textAlign: align,
          ),
        ),
    };
  }

  Widget _richText(
    BuildContext context,
    String text, {
    required AgpThemeTokens tokens,
    required TextStyle style,
    TextAlign textAlign = TextAlign.start,
  }) {
    final spans = _parseInlineSpans(
      context,
      text,
      tokens: tokens,
      baseStyle: style,
      onCitationTap: onCitationTap,
      citationCount: citationCount,
      citationToken: citationToken,
      citationLabel: citationLabel,
      citationPreview: citationPreview,
      citationDomain: citationDomain,
      onLinkTap: onLinkTap,
    );
    final isPlainText = spans.every(
      (span) =>
          span is TextSpan &&
          span.style == null &&
          span.children == null &&
          span.recognizer == null,
    );
    if (isPlainText) {
      return SelectableText(text, style: style, textAlign: textAlign);
    }
    return Text.rich(
      TextSpan(style: style, children: spans),
      textAlign: textAlign,
    );
  }
}

// ---------------------------------------------------------------------------
// Fenced code block widget with subtle syntax tinting & one-click Copy
// ---------------------------------------------------------------------------

class _CodeBlockCard extends StatefulWidget {
  const _CodeBlockCard({required this.language, required this.code});

  final String? language;
  final String code;

  @override
  State<_CodeBlockCard> createState() => _CodeBlockCardState();
}

class _CodeBlockCardState extends State<_CodeBlockCard> {
  bool _copied = false;
  Timer? _resetTimer;

  @override
  void dispose() {
    _resetTimer?.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.code));
    if (!mounted) return;
    setState(() => _copied = true);
    _resetTimer?.cancel();
    _resetTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final langLabel = (widget.language == null || widget.language!.isEmpty)
        ? 'Code'
        : widget.language!;

    final monoStyle = TextStyle(
      fontFamily: 'monospace',
      fontFamilyFallback: const [
        'JetBrains Mono',
        'Fira Code',
        'SF Mono',
        'Consolas',
        'monospace',
      ],
      fontSize: 13.0 * tokens.fontScale,
      height: 1.52,
      color: tokens.codeText,
    );

    return Container(
      decoration: BoxDecoration(
        color: tokens.codeBg,
        borderRadius: BorderRadius.circular(tokens.radiusMd),
        border: Border.all(color: tokens.codeBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: EdgeInsets.symmetric(
              horizontal: tokens.spaceMd,
              vertical: tokens.spaceXs + 2,
            ),
            decoration: BoxDecoration(
              color: tokens.surfaceSubtle.withValues(
                alpha: tokens.isDark ? 0.45 : 0.65,
              ),
              border: Border(bottom: BorderSide(color: tokens.codeBorder)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    langLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: tokens.textMuted,
                      letterSpacing: 0.4,
                    ),
                  ),
                ),
                InkWell(
                  borderRadius: BorderRadius.circular(tokens.radiusSm),
                  onTap: _copy,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _copied
                              ? Icons.check_rounded
                              : Icons.content_copy_rounded,
                          size: 14,
                          color: _copied
                              ? tokens.success
                              : tokens.textSecondary,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          _copied ? 'Copied' : 'Copy',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: _copied
                                ? tokens.success
                                : tokens.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.all(tokens.spaceMd + 2),
            child: Text.rich(
              TextSpan(
                style: monoStyle,
                children: _highlightCode(widget.code, tokens),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Lightweight token highlighter for fenced code blocks using semantic theme
/// tones so code remains crisp in all 11 light & dark palettes.
List<InlineSpan> _highlightCode(String code, AgpThemeTokens tokens) {
  final pattern = RegExp(
    r'(//[^\n]*|#[^\n]*|/\*[\s\S]*?\*/)|' // 1: comment
    r'("(?:\\.|[^"\\])*"|'
    "'(?:\\\\.|[^'\\\\])*')"
    r'|(\b(?:const|final|var|void|class|enum|sealed|extends|implements|with|'
    r'return|if|else|for|while|switch|case|default|break|continue|async|await|'
    r'import|export|from|def|function|let|type|interface|struct|fn|pub|impl|'
    r'true|false|null|None|SELECT|FROM|WHERE|JOIN|INSERT|UPDATE|DELETE|CREATE)\b)' // 3: keyword
    r'|(\b\d+(?:\.\d+)?\b)', // 4: number
  );

  final spans = <InlineSpan>[];
  var cursor = 0;
  for (final match in pattern.allMatches(code)) {
    if (match.start > cursor) {
      spans.add(TextSpan(text: code.substring(cursor, match.start)));
    }
    if (match.group(1) != null) {
      spans.add(
        TextSpan(
          text: match.group(1),
          style: TextStyle(
            color: tokens.textMuted,
            fontStyle: FontStyle.italic,
          ),
        ),
      );
    } else if (match.group(2) != null) {
      spans.add(
        TextSpan(
          text: match.group(2),
          style: TextStyle(color: tokens.success),
        ),
      );
    } else if (match.group(3) != null) {
      spans.add(
        TextSpan(
          text: match.group(3),
          style: TextStyle(color: tokens.accent, fontWeight: FontWeight.w600),
        ),
      );
    } else if (match.group(4) != null) {
      spans.add(
        TextSpan(
          text: match.group(4),
          style: TextStyle(color: tokens.info),
        ),
      );
    }
    cursor = match.end;
  }
  if (cursor < code.length) {
    spans.add(TextSpan(text: code.substring(cursor)));
  }
  return spans.isEmpty ? [TextSpan(text: code)] : spans;
}

// ---------------------------------------------------------------------------
// GFM Table widget (horizontally scrollable for narrow viewports)
// ---------------------------------------------------------------------------

/// Displays over-budget render input as literal source without highlighting.
class OversizedRenderSource extends StatelessWidget {
  const OversizedRenderSource({super.key, required this.source});

  final String source;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Too large to render.'),
        ColoredBox(
          color: tokens.codeBg,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.all(tokens.spaceMd),
            child: Text(
              source,
              style: TextStyle(color: tokens.codeText, fontFamily: 'monospace'),
            ),
          ),
        ),
      ],
    );
  }
}

class _MarkdownTable extends StatelessWidget {
  const _MarkdownTable({
    required this.headers,
    required this.alignments,
    required this.rows,
    required this.cellBuilder,
  });

  final List<String> headers;
  final List<TextAlign> alignments;
  final List<List<String>> rows;
  final Widget Function(String text, TextStyle style, TextAlign align)
  cellBuilder;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final headerStyle =
        theme.textTheme.labelMedium?.copyWith(
          color: tokens.textPrimary,
          fontWeight: FontWeight.w700,
        ) ??
        TextStyle(color: tokens.textPrimary, fontWeight: FontWeight.w700);
    final cellStyle =
        theme.textTheme.bodyMedium?.copyWith(
          color: tokens.textPrimary,
          height: 1.45,
        ) ??
        TextStyle(color: tokens.textPrimary);

    final colCount = headers.length;
    TextAlign alignAt(int col) =>
        col < alignments.length ? alignments[col] : TextAlign.start;

    return LayoutBuilder(
      builder: (context, constraints) {
        final table = Table(
          defaultColumnWidth: const IntrinsicColumnWidth(),
          defaultVerticalAlignment: TableCellVerticalAlignment.middle,
          border: TableBorder(
            horizontalInside: BorderSide(color: tokens.borderSubtle),
          ),
          children: [
            TableRow(
              decoration: BoxDecoration(color: tokens.surfaceSubtle),
              children: [
                for (var c = 0; c < colCount; c++)
                  Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: tokens.spaceMd,
                      vertical: tokens.spaceSm + 1,
                    ),
                    child: cellBuilder(headers[c], headerStyle, alignAt(c)),
                  ),
              ],
            ),
            for (final row in rows)
              TableRow(
                decoration: BoxDecoration(color: tokens.surface),
                children: [
                  for (var c = 0; c < colCount; c++)
                    Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: tokens.spaceMd,
                        vertical: tokens.spaceSm + 1,
                      ),
                      child: cellBuilder(
                        c < row.length ? row[c] : '',
                        cellStyle,
                        alignAt(c),
                      ),
                    ),
                ],
              ),
          ],
        );

        return Container(
          decoration: BoxDecoration(
            color: tokens.surface,
            borderRadius: BorderRadius.circular(tokens.radiusMd),
            border: Border.all(color: tokens.borderSubtle),
          ),
          clipBehavior: Clip.antiAlias,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minWidth: constraints.maxWidth.isFinite
                    ? (constraints.maxWidth - 2).clamp(0.0, double.infinity)
                    : 0.0,
              ),
              child: table,
            ),
          ),
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Clickable inline [1] citation pill widget
// ---------------------------------------------------------------------------

class _InlineCitationPill extends StatelessWidget {
  const _InlineCitationPill({
    required this.number,
    required this.onTap,
    this.tooltip,
    this.preview,
    this.domain,
  });

  final int number;

  /// Set for a web source: the pill shows a globe and the domain, apart
  /// from numbered meeting citations, and opens the page in the browser.
  final String? domain;
  final VoidCallback onTap;
  final String? tooltip;

  /// Shown on hover instead of the plain tooltip text.
  final Widget? preview;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    if (domain case final domain?) return _webPill(tokens, domain);
    final pill = Semantics(
      button: true,
      label: 'Citation $number',
      excludeSemantics: true,
      child: Material(
        color: tokens.citationBg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.radiusSm),
          side: BorderSide(color: tokens.citationBorder),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 1),
            child: Text(
              '$number',
              style: TextStyle(
                fontFamily: 'Lato',
                fontSize: 11.5 * tokens.fontScale,
                fontWeight: FontWeight.w700,
                height: 1.25,
                color: tokens.citationText,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      ),
    );

    final preview = this.preview;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: preview == null
          ? Tooltip(
              excludeFromSemantics: true,
              message: tooltip ?? 'Open source $number',
              child: pill,
            )
          : Tooltip(
              excludeFromSemantics: true,
              waitDuration: const Duration(milliseconds: 250),
              showDuration: const Duration(seconds: 30),
              enableTapToDismiss: false,
              padding: EdgeInsets.zero,
              decoration: const BoxDecoration(),
              richMessage: WidgetSpan(child: preview),
              child: pill,
            ),
    );
  }
}

extension on _InlineCitationPill {
  Widget _webPill(AgpThemeTokens tokens, String domain) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 2),
    child: Tooltip(
      excludeFromSemantics: true,
      message: tooltip ?? 'Open $domain in your browser',
      child: Semantics(
        link: true,
        label: 'Web source $domain',
        excludeSemantics: true,
        child: Material(
          key: ValueKey('web-citation-$number'),
          color: tokens.infoSoft,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(tokens.radiusSm),
            side: BorderSide(color: tokens.info.withValues(alpha: .45)),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.public,
                    size: 11.5 * tokens.fontScale,
                    color: tokens.info,
                  ),
                  const SizedBox(width: 3),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 160),
                    child: Text(
                      domain,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'Lato',
                        fontSize: 11.5 * tokens.fontScale,
                        fontWeight: FontWeight.w600,
                        height: 1.25,
                        color: tokens.info,
                        decoration: TextDecoration.underline,
                        decorationColor: tokens.info.withValues(alpha: .5),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

// ---------------------------------------------------------------------------
// Block-level Markdown parser
// ---------------------------------------------------------------------------

sealed class _MdNode {
  const _MdNode();
}

final class _HeadingNode extends _MdNode {
  const _HeadingNode(this.level, this.text);
  final int level;
  final String text;
}

final class _ParagraphNode extends _MdNode {
  const _ParagraphNode(this.text);
  final String text;
}

final class _CodeBlockNode extends _MdNode {
  const _CodeBlockNode(this.language, this.code);
  final String? language;
  final String code;
}

final class _BlockquoteNode extends _MdNode {
  const _BlockquoteNode(this.lines);
  final List<String> lines;
}

final class _HorizontalRuleNode extends _MdNode {
  const _HorizontalRuleNode();
}

final class _ListItem {
  const _ListItem({
    required this.text,
    required this.ordered,
    required this.indent,
    this.number = 0,
  });
  final String text;
  final bool ordered;
  final int indent;
  final int number;
}

final class _ListNode extends _MdNode {
  const _ListNode(this.items);
  final List<_ListItem> items;
}

final class _TableNode extends _MdNode {
  const _TableNode({
    required this.headers,
    required this.alignments,
    required this.rows,
  });
  final List<String> headers;
  final List<TextAlign> alignments;
  final List<List<String>> rows;
}

final class _OversizedTableNode extends _MdNode {
  const _OversizedTableNode(this.source);

  final String source;
}

const maxRenderedTableColumns = 50;
const maxRenderedTableCells = 2000;

final _headingRe = RegExp(r'^(#{1,4})\s+(.+?)\s*#*$');
final _fenceStartRe = RegExp(r'^(`{3,}|~{3,})\s*([^\s`~]*)\s*$');
final _hrRe = RegExp(r'^\s*(?:[-*_]\s*){3,}$');
final _unorderedRe = RegExp(r'^(\s*)[-*+]\s+(.+)$');
final _orderedRe = RegExp(r'^(\s*)(\d+)\.\s+(.+)$');
final _tableSeparatorCellRe = RegExp(r'^:?-{3,}:?$');

bool _isTableSeparatorLine(String line, int expectedCols) {
  final cells = _splitTableRow(line);
  if (cells == null || cells.length != expectedCols) return false;
  return cells.every((c) => _tableSeparatorCellRe.hasMatch(c.trim()));
}

List<String>? _splitTableRow(String line) =>
    _tableRowContents(line)?.split('|').map((cell) => cell.trim()).toList();

String? _tableRowContents(String line) {
  final trimmed = line.trim();
  if (!trimmed.contains('|')) return null;
  var inner = trimmed;
  if (inner.startsWith('|')) inner = inner.substring(1);
  if (inner.endsWith('|')) inner = inner.substring(0, inner.length - 1);
  if (inner.trim().isEmpty) return null;
  return inner;
}

TextAlign _parseTableAlign(String cell) {
  final t = cell.trim();
  final left = t.startsWith(':');
  final right = t.endsWith(':');
  if (left && right) return TextAlign.center;
  if (right) return TextAlign.right;
  return TextAlign.left;
}

List<_MdNode> _parseMarkdownNodes(String markdown) {
  final lines = markdown.replaceAll('\r\n', '\n').split('\n');
  final nodes = <_MdNode>[];
  var i = 0;

  bool isBlockStarter(int idx) {
    if (idx >= lines.length) return true;
    final l = lines[idx];
    if (l.trim().isEmpty) return true;
    if (_fenceStartRe.hasMatch(l.trimLeft())) return true;
    if (_headingRe.hasMatch(l)) return true;
    if (_hrRe.hasMatch(l)) return true;
    if (l.trimLeft().startsWith('>')) return true;
    if (_unorderedRe.hasMatch(l) || _orderedRe.hasMatch(l)) return true;
    final row = _splitTableRow(l);
    if (row != null &&
        idx + 1 < lines.length &&
        _isTableSeparatorLine(lines[idx + 1], row.length)) {
      return true;
    }
    return false;
  }

  while (i < lines.length) {
    final line = lines[i];
    if (line.trim().isEmpty) {
      i++;
      continue;
    }

    // Fenced code block
    final fenceMatch = _fenceStartRe.firstMatch(line.trimLeft());
    if (fenceMatch != null) {
      final marker = fenceMatch.group(1)!;
      final lang = fenceMatch.group(2);
      final codeLines = <String>[];
      i++;
      while (i < lines.length) {
        final cur = lines[i].trim();
        if (cur.startsWith(marker[0] * marker.length) &&
            cur.replaceAll(marker[0], '').isEmpty) {
          i++;
          break;
        }
        codeLines.add(lines[i]);
        i++;
      }
      nodes.add(
        _CodeBlockNode(
          (lang == null || lang.isEmpty) ? null : lang,
          codeLines.join('\n'),
        ),
      );
      continue;
    }

    // Heading
    final headingMatch = _headingRe.firstMatch(line);
    if (headingMatch != null) {
      nodes.add(
        _HeadingNode(headingMatch.group(1)!.length, headingMatch.group(2)!),
      );
      i++;
      continue;
    }

    // Horizontal rule
    if (_hrRe.hasMatch(line)) {
      nodes.add(const _HorizontalRuleNode());
      i++;
      continue;
    }

    // GFM Table
    final headerCells = _splitTableRow(line);
    if (headerCells != null &&
        i + 1 < lines.length &&
        _isTableSeparatorLine(lines[i + 1], headerCells.length)) {
      final start = i;
      final columns = headerCells.length;
      var cells = columns;
      var tooLarge = columns > maxRenderedTableColumns;
      i += 2;
      final rows = <List<String>>[];
      while (i < lines.length) {
        final contents = _tableRowContents(lines[i]);
        if (contents == null) break;
        if (!tooLarge) {
          var rowColumns = 1;
          for (var j = 0; j < contents.length; j++) {
            if (contents.codeUnitAt(j) == 0x7c) rowColumns++;
          }
          cells += rowColumns > columns ? rowColumns : columns;
          tooLarge =
              rowColumns > maxRenderedTableColumns ||
              cells > maxRenderedTableCells;
          if (!tooLarge) {
            rows.add(contents.split('|').map((cell) => cell.trim()).toList());
          }
        }
        i++;
      }
      nodes.add(
        tooLarge
            ? _OversizedTableNode(lines.sublist(start, i).join('\n'))
            : _TableNode(
                headers: headerCells,
                alignments: _splitTableRow(lines[start + 1])!
                    .map(_parseTableAlign)
                    .toList(),
                rows: rows,
              ),
      );
      continue;
    }

    // Blockquote
    if (line.trimLeft().startsWith('>')) {
      final quoteLines = <String>[];
      while (i < lines.length && lines[i].trimLeft().startsWith('>')) {
        final stripped = lines[i].trimLeft().substring(1);
        quoteLines.add(
          stripped.startsWith(' ') ? stripped.substring(1) : stripped,
        );
        i++;
      }
      nodes.add(_BlockquoteNode(quoteLines));
      continue;
    }

    // Unordered or ordered list
    if (_unorderedRe.hasMatch(line) || _orderedRe.hasMatch(line)) {
      final items = <_ListItem>[];
      while (i < lines.length) {
        final u = _unorderedRe.firstMatch(lines[i]);
        if (u != null) {
          final indent = (u.group(1)!.length ~/ 2).clamp(0, 4);
          items.add(
            _ListItem(text: u.group(2)!, ordered: false, indent: indent),
          );
          i++;
          continue;
        }
        final o = _orderedRe.firstMatch(lines[i]);
        if (o != null) {
          final indent = (o.group(1)!.length ~/ 2).clamp(0, 4);
          items.add(
            _ListItem(
              text: o.group(3)!,
              ordered: true,
              indent: indent,
              number: int.tryParse(o.group(2)!) ?? 1,
            ),
          );
          i++;
          continue;
        }
        break;
      }
      nodes.add(_ListNode(items));
      continue;
    }

    // Paragraph (preserve intentional single line breaks cleanly)
    final paraLines = <String>[line];
    i++;
    while (i < lines.length && !isBlockStarter(i)) {
      paraLines.add(lines[i]);
      i++;
    }
    nodes.add(_ParagraphNode(paraLines.join('\n')));
  }

  return nodes;
}

// ---------------------------------------------------------------------------
// Inline Markdown parser (bold, italic, inline code, strikethrough, links, [N])
// ---------------------------------------------------------------------------

final _inlineTokenRe = RegExp(
  r'`([^`\n]+)`' // 1: inline code
  r'|\*\*\*([^\n*]+?)\*\*\*' // 2: bold + italic
  r'|\*\*([^\n*]+?)\*\*' // 3: bold (**)
  r'|(?<!\w)__([^\n_]+?)__(?!\w)' // 4: bold (__)
  r'|\*([^\s*\n](?:[^\n*]*?[^\s*\n])?)\*' // 5: italic (*)
  r'|(?<!\w)_([^\s_\n](?:[^\n_]*?[^\s_\n])?)_(?!\w)' // 6: italic (_)
  r'|~~([^\n~]+?)~~' // 7: strikethrough
  r'|(?<!!)\[([^\]]+)\]\(([^)\s]+)\)' // 8,9: markdown link [label](url)
  r'|\[(\d+(?:\s*,\s*\d+)*)\]' // 10: legacy numeric citations
  r'|\uE000([a-z0-9-]+):([0-9]+)\uE001', // 11,12: verified display token
);

List<InlineSpan> _parseInlineSpans(
  BuildContext context,
  String text, {
  required AgpThemeTokens tokens,
  required TextStyle baseStyle,
  required CitationTapCallback? onCitationTap,
  required int? citationCount,
  required String? citationToken,
  required CitationLabelBuilder? citationLabel,
  CitationPreviewBuilder? citationPreview,
  CitationLabelBuilder? citationDomain,
  required ValueChanged<String>? onLinkTap,
}) {
  final spans = <InlineSpan>[];
  var cursor = 0;

  for (final match in _inlineTokenRe.allMatches(text)) {
    if (match.start > cursor) {
      spans.add(TextSpan(text: text.substring(cursor, match.start)));
    }

    if (match.group(1) case final code?) {
      spans.add(
        TextSpan(
          text: ' $code ',
          style: TextStyle(
            fontFamily: 'monospace',
            fontFamilyFallback: const [
              'JetBrains Mono',
              'Fira Code',
              'SF Mono',
              'Consolas',
              'monospace',
            ],
            fontSize: (baseStyle.fontSize ?? 15.0) * 0.88,
            color: tokens.codeText,
            backgroundColor: tokens.codeBg,
          ),
        ),
      );
    } else if (match.group(2) case final boldItalic?) {
      spans.add(
        TextSpan(
          style: const TextStyle(
            fontWeight: FontWeight.w700,
            fontStyle: FontStyle.italic,
          ),
          children: _parseInlineSpans(
            context,
            boldItalic,
            tokens: tokens,
            baseStyle: baseStyle.copyWith(
              fontWeight: FontWeight.w700,
              fontStyle: FontStyle.italic,
            ),
            onCitationTap: onCitationTap,
            citationCount: citationCount,
            citationToken: citationToken,
            citationLabel: citationLabel,
            citationPreview: citationPreview,
            citationDomain: citationDomain,
            onLinkTap: onLinkTap,
          ),
        ),
      );
    } else if ((match.group(3) ?? match.group(4)) case final bold?) {
      spans.add(
        TextSpan(
          style: const TextStyle(fontWeight: FontWeight.w700),
          children: _parseInlineSpans(
            context,
            bold,
            tokens: tokens,
            baseStyle: baseStyle.copyWith(fontWeight: FontWeight.w700),
            onCitationTap: onCitationTap,
            citationCount: citationCount,
            citationToken: citationToken,
            citationLabel: citationLabel,
            citationPreview: citationPreview,
            citationDomain: citationDomain,
            onLinkTap: onLinkTap,
          ),
        ),
      );
    } else if ((match.group(5) ?? match.group(6)) case final italic?) {
      spans.add(
        TextSpan(
          style: const TextStyle(fontStyle: FontStyle.italic),
          children: _parseInlineSpans(
            context,
            italic,
            tokens: tokens,
            baseStyle: baseStyle.copyWith(fontStyle: FontStyle.italic),
            onCitationTap: onCitationTap,
            citationCount: citationCount,
            citationToken: citationToken,
            citationLabel: citationLabel,
            citationPreview: citationPreview,
            citationDomain: citationDomain,
            onLinkTap: onLinkTap,
          ),
        ),
      );
    } else if (match.group(7) case final strike?) {
      spans.add(
        TextSpan(
          text: citationToken == null ? strike : null,
          style: TextStyle(
            decoration: TextDecoration.lineThrough,
            color: tokens.textMuted,
          ),
          children: citationToken == null
              ? null
              : _parseInlineSpans(
                  context,
                  strike,
                  tokens: tokens,
                  baseStyle: baseStyle,
                  onCitationTap: onCitationTap,
                  citationCount: citationCount,
                  citationToken: citationToken,
                  citationLabel: citationLabel,
                  citationPreview: citationPreview,
                  citationDomain: citationDomain,
                  onLinkTap: onLinkTap,
                ),
        ),
      );
    } else if (match.group(8) case final linkLabel?) {
      final url = match.group(9)!;
      if (onLinkTap != null) {
        final linkStyle = baseStyle.copyWith(
          color: tokens.accent,
          decoration: TextDecoration.underline,
          decorationColor: tokens.accent.withValues(alpha: 0.55),
        );
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.baseline,
            baseline: TextBaseline.alphabetic,
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: () => onLinkTap(url),
                child: Text(linkLabel, style: linkStyle),
              ),
            ),
          ),
        );
      } else {
        // Model output is untrusted: render Markdown links literally as inert
        // text when no explicit link handler is attached.
        spans.add(TextSpan(text: match.group(0)));
      }
    } else {
      final rawNumbers = citationToken == null
          ? match.group(10)
          : (match.group(11) == citationToken ? match.group(12) : null);
      final numbers = (rawNumbers ?? '')
          .split(',')
          .map((s) => int.tryParse(s.trim()))
          .whereType<int>()
          .toList();
      final valid =
          onCitationTap != null &&
          numbers.isNotEmpty &&
          numbers.every(
            (n) => n >= 1 && (citationCount == null || n <= citationCount),
          );
      if (valid) {
        for (final n in numbers) {
          spans.add(
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: _InlineCitationPill(
                number: n,
                tooltip: citationLabel?.call(n - 1),
                preview: citationPreview?.call(n - 1),
                domain: citationDomain?.call(n - 1),
                onTap: () => onCitationTap(n - 1),
              ),
            ),
          );
        }
      } else {
        spans.add(TextSpan(text: match.group(0)));
      }
    }

    cursor = match.end;
  }

  if (cursor < text.length) {
    spans.add(TextSpan(text: text.substring(cursor)));
  }

  return spans.isEmpty ? [TextSpan(text: text)] : spans;
}
