import 'dart:async';
import 'dart:math' as math;

import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../desktop_workspace.dart';
import '../theme/agp_theme_tokens.dart';
import 'markdown_block_view.dart';

/// Optional custom renderer hook for [VisualCanvasBlock]s (e.g., future
/// sandboxed WebView or native SVG renderer).
typedef VisualCanvasRenderer =
    Widget Function(BuildContext context, VisualCanvasBlock block);

/// An item rendered inside an [EvidenceCardBlock].
@immutable
class EvidenceCardItem {
  const EvidenceCardItem({
    required this.title,
    required this.quote,
    this.metadata,
    this.citationNumber,
    this.sourceRef,
    this.historical = false,
  });

  final String title;
  final String quote;
  final String? metadata;
  final int? citationNumber;
  final SourceRef? sourceRef;
  final bool historical;
}

/// A standalone key-value row rendered in a [KeyValueTableBlock] when not
/// backed by [AnswerPresentationRow]s.
@immutable
class KeyValueEntry {
  const KeyValueEntry({required this.label, required this.value});

  final String label;
  final String value;
}

/// Composable block model for assistant answers.
sealed class AnswerBlock {
  const AnswerBlock();
}

/// Rich Markdown prose block with inline citation pills, tables, lists & code.
final class MarkdownBlock extends AnswerBlock {
  const MarkdownBlock(this.markdown);

  final String markdown;
}

/// Structured evidence card listing verified transcript or note quotes.
final class EvidenceCardBlock extends AnswerBlock {
  const EvidenceCardBlock({
    required this.title,
    this.subtitle,
    required this.items,
  });

  final String title;
  final String? subtitle;
  final List<EvidenceCardItem> items;
}

/// Structured timeline of dated statements from verified meeting evidence.
final class TimelineBlock extends AnswerBlock {
  const TimelineBlock({
    this.title = 'Dates mentioned',
    required this.rows,
  });

  final String title;
  final List<AnswerPresentationRow> rows;
}

/// Structured key-value or evidence comparison table.
final class KeyValueTableBlock extends AnswerBlock {
  const KeyValueTableBlock({
    this.title = 'Evidence table',
    this.columns = const ['Meeting', 'Original statement'],
    this.rows = const [],
    this.entries = const [],
  });

  final String title;
  final List<String> columns;
  final List<AnswerPresentationRow> rows;
  final List<KeyValueEntry> entries;
}

/// Structured numeric bar comparison from verified meeting evidence.
final class MetricChartBlock extends AnswerBlock {
  const MetricChartBlock({
    required this.title,
    required this.metric,
    required this.rows,
  });

  final String title;
  final String metric;
  final List<AnswerPresentationRow> rows;
}

/// Extensible block slot for T3-style sandboxed HTML/SVG visual canvases.
///
/// Renders structured metadata and an inspectable source preview natively by
/// default, and delegates to [VisualCanvasRenderer] when provided.
final class VisualCanvasBlock extends AnswerBlock {
  const VisualCanvasBlock({
    required this.title,
    required this.format,
    required this.source,
    this.summary,
    this.metadata = const <String, Object?>{},
  });

  final String title;
  final String format;
  final String source;
  final String? summary;
  final Map<String, Object?> metadata;
}

final _canvasFenceStartRe = RegExp(
  r'^(`{3,}|~{3,})\s*(svg|html-canvas|agp-visual|canvas)(?:\s+(.*))?$',
  caseSensitive: false,
);
final _anyFenceStartRe = RegExp(r'^(`{3,}|~{3,})');

/// Parses raw answer [markdown] and an optional typed [presentation] into a
/// sequence of composable [AnswerBlock]s.
List<AnswerBlock> parseAnswerBlocks(
  String markdown, {
  AnswerPresentation? presentation,
}) {
  final blocks = <AnswerBlock>[];
  final lines = markdown.replaceAll('\r\n', '\n').split('\n');
  final buffer = <String>[];

  void flushMarkdown() {
    final text = buffer.join('\n').trim();
    buffer.clear();
    if (text.isNotEmpty) {
      blocks.add(MarkdownBlock(text));
    }
  }

  var i = 0;
  while (i < lines.length) {
    final trimmedLeft = lines[i].trimLeft();
    final canvasMatch = _canvasFenceStartRe.firstMatch(trimmedLeft);
    if (canvasMatch != null) {
      flushMarkdown();
      final marker = canvasMatch.group(1)!;
      final rawFormat = canvasMatch.group(2)!.toLowerCase();
      final explicitTitle = canvasMatch.group(3)?.trim();
      final sourceLines = <String>[];
      i++;
      while (i < lines.length) {
        final cur = lines[i].trim();
        if (cur.startsWith(marker[0] * marker.length) &&
            cur.replaceAll(marker[0], '').isEmpty) {
          i++;
          break;
        }
        sourceLines.add(lines[i]);
        i++;
      }
      final source = sourceLines.join('\n').trim();
      blocks.add(_buildVisualCanvasBlock(rawFormat, source, explicitTitle));
      continue;
    }

    // Track regular fenced blocks so embedded ```svg inside another fence
    // isn't mistakenly split.
    final regularFence = _anyFenceStartRe.firstMatch(trimmedLeft);
    if (regularFence != null) {
      final marker = regularFence.group(1)!;
      buffer.add(lines[i]);
      i++;
      while (i < lines.length) {
        buffer.add(lines[i]);
        final cur = lines[i].trim();
        i++;
        if (cur.startsWith(marker[0] * marker.length) &&
            cur.replaceAll(marker[0], '').isEmpty) {
          break;
        }
      }
      continue;
    }

    buffer.add(lines[i]);
    i++;
  }

  flushMarkdown();

  if (presentation != null) {
    blocks.add(answerBlockFromPresentation(presentation));
  }

  return blocks;
}

/// Converts a verified [AnswerPresentation] into its native [AnswerBlock].
AnswerBlock answerBlockFromPresentation(AnswerPresentation presentation) =>
    switch (presentation.kind) {
      AnswerPresentationKind.timeline => TimelineBlock(rows: presentation.rows),
      AnswerPresentationKind.table => KeyValueTableBlock(
        rows: presentation.rows,
      ),
      AnswerPresentationKind.chart => MetricChartBlock(
        title: 'Reported ${presentation.metric ?? 'values'}',
        metric: presentation.metric ?? 'values',
        rows: presentation.rows,
      ),
    };

VisualCanvasBlock _buildVisualCanvasBlock(
  String rawFormat,
  String source,
  String? explicitTitle,
) {
  final isSvg = rawFormat == 'svg' || source.contains('<svg');
  final format = isSvg ? 'SVG' : 'HTML Canvas';
  final metadata = <String, Object?>{
    'lines': source.isEmpty ? 0 : source.split('\n').length,
    'bytes': source.length,
  };

  String? extractedTitle;
  final titleMatch = RegExp(
    r'<title[^>]*>([^<]+)</title>',
    caseSensitive: false,
  ).firstMatch(source);
  if (titleMatch != null) {
    extractedTitle = titleMatch.group(1)?.trim();
  }

  final viewBoxMatch = RegExp(
    r'viewBox\s*=\s*"([^"]+)"',
    caseSensitive: false,
  ).firstMatch(source);
  if (viewBoxMatch != null) {
    metadata['viewBox'] = viewBoxMatch.group(1)!.trim();
  }

  final title = (explicitTitle != null && explicitTitle.isNotEmpty)
      ? explicitTitle
      : (extractedTitle != null && extractedTitle.isNotEmpty)
      ? extractedTitle
      : isSvg
      ? 'Vector visual canvas'
      : 'Interactive visual canvas';

  return VisualCanvasBlock(
    title: title,
    format: format,
    source: source,
    summary: isSvg
        ? 'Sandboxed SVG graphic ready for canvas rendering.'
        : 'Sandboxed HTML visual preview ready for canvas rendering.',
    metadata: metadata,
  );
}

/// Renders a list of composable [AnswerBlock]s in a unified editorial flow.
class AnswerBlocksView extends StatelessWidget {
  const AnswerBlocksView({
    super.key,
    required this.blocks,
    this.onCitationTap,
    this.citationCount,
    this.citationLabel,
    this.onLinkTap,
    this.sourceLabel,
    this.onOpenSource,
    this.onCopy,
    this.onFollowUp,
    this.onOpenEvidenceItem,
    this.visualCanvasBuilder,
    this.selectable = true,
  });

  final List<AnswerBlock> blocks;
  final CitationTapCallback? onCitationTap;
  final int? citationCount;
  final CitationLabelBuilder? citationLabel;
  final ValueChanged<String>? onLinkTap;
  final String Function(AnswerPresentationRow)? sourceLabel;
  final ValueChanged<AnswerPresentationRow>? onOpenSource;
  final ValueChanged<AnswerPresentationRow>? onCopy;
  final ValueChanged<AnswerPresentationRow>? onFollowUp;
  final ValueChanged<EvidenceCardItem>? onOpenEvidenceItem;
  final VisualCanvasRenderer? visualCanvasBuilder;
  final bool selectable;

  @override
  Widget build(BuildContext context) {
    if (blocks.isEmpty) return const SizedBox.shrink();
    final tokens = AgpThemeTokens.of(context);
    final resolveLabel = sourceLabel ?? (row) => row.source.sourceId;

    final children = <Widget>[];
    for (var i = 0; i < blocks.length; i++) {
      if (i > 0) children.add(SizedBox(height: tokens.spaceMd));
      final block = blocks[i];
      children.add(
        switch (block) {
          MarkdownBlock(:final markdown) => MarkdownBlockView(
            markdown: markdown,
            onCitationTap: onCitationTap,
            citationCount: citationCount,
            citationLabel: citationLabel,
            onLinkTap: onLinkTap,
            selectable: false,
          ),
          EvidenceCardBlock() => EvidenceCardBlockView(
            block: block,
            onOpenItem: onOpenEvidenceItem,
          ),
          TimelineBlock(:final title, :final rows) => PresentationBlockCard(
            kind: AnswerPresentationKind.timeline,
            title: title,
            rows: rows,
            sourceLabel: resolveLabel,
            onOpenSource: onOpenSource,
            onCopy: onCopy,
            onFollowUp: onFollowUp,
          ),
          KeyValueTableBlock(
            :final title,
            :final columns,
            :final rows,
            :final entries,
          ) =>
            rows.isNotEmpty
                ? PresentationBlockCard(
                    kind: AnswerPresentationKind.table,
                    title: title,
                    columns: columns,
                    rows: rows,
                    sourceLabel: resolveLabel,
                    onOpenSource: onOpenSource,
                    onCopy: onCopy,
                    onFollowUp: onFollowUp,
                  )
                : KeyValueEntriesCard(
                    title: title,
                    columns: columns,
                    entries: entries,
                  ),
          MetricChartBlock(:final title, :final rows) => PresentationBlockCard(
            kind: AnswerPresentationKind.chart,
            title: title,
            rows: rows,
            sourceLabel: resolveLabel,
            onOpenSource: onOpenSource,
            onCopy: onCopy,
            onFollowUp: onFollowUp,
          ),
          VisualCanvasBlock() => VisualCanvasBlockView(
            block: block,
            customBuilder: visualCanvasBuilder,
          ),
        },
      );
    }

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
    return selectable ? SelectionArea(child: content) : content;
  }
}

// ---------------------------------------------------------------------------
// Native Presentation Card (Timeline / Table / Metric Chart)
// ---------------------------------------------------------------------------

/// Upgraded native structured card for [AnswerPresentation]s (timeline, table,
/// and metric chart), styled with [AgpThemeTokens] and zero A2UI boilerplate.
class PresentationBlockCard extends StatefulWidget {
  const PresentationBlockCard({
    super.key,
    required this.kind,
    required this.title,
    required this.rows,
    required this.sourceLabel,
    this.columns = const ['Meeting', 'Original statement'],
    this.onOpenSource,
    this.onCopy,
    this.onFollowUp,
  });

  final AnswerPresentationKind kind;
  final String title;
  final List<String> columns;
  final List<AnswerPresentationRow> rows;
  final String Function(AnswerPresentationRow) sourceLabel;
  final ValueChanged<AnswerPresentationRow>? onOpenSource;
  final ValueChanged<AnswerPresentationRow>? onCopy;
  final ValueChanged<AnswerPresentationRow>? onFollowUp;

  @override
  State<PresentationBlockCard> createState() => _PresentationBlockCardState();
}

class _PresentationBlockCardState extends State<PresentationBlockCard> {
  String _filter = '';
  int? _selected;

  @override
  void didUpdateWidget(covariant PresentationBlockCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.kind != widget.kind || oldWidget.rows != widget.rows) {
      _selected = null;
    }
  }

  void _select(int index) => setState(() {
    _selected = _selected == index ? null : index;
  });

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final rows = widget.rows;
    final visible = [
      for (final (index, row) in rows.indexed)
        if ([
          widget.sourceLabel(row),
          row.quote,
          row.value ?? '',
        ].any((field) => field.toLowerCase().contains(_filter)))
          index,
    ];
    final selected = _selected;
    final icon = switch (widget.kind) {
      AnswerPresentationKind.timeline => Icons.timeline_rounded,
      AnswerPresentationKind.table => Icons.table_chart_outlined,
      AnswerPresentationKind.chart => Icons.bar_chart_rounded,
    };

    return Container(
      margin: EdgeInsets.only(bottom: tokens.spaceSm),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(tokens.radiusLg),
        border: Border.all(color: tokens.borderSubtle),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          tokens.spaceLg,
          tokens.spaceMd + 2,
          tokens.spaceLg,
          tokens.spaceMd,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            LayoutBuilder(
              builder: (context, size) {
                final heading = Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: tokens.accentSoft,
                        borderRadius: BorderRadius.circular(tokens.radiusSm),
                      ),
                      child: Icon(icon, size: 17, color: tokens.accent),
                    ),
                    SizedBox(width: tokens.spaceSm + 2),
                    Expanded(
                      child: Text(
                        widget.title,
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: tokens.textPrimary,
                        ),
                      ),
                    ),
                  ],
                );
                final filter = TextField(
                  onChanged: (value) => setState(() {
                    _filter = value.trim().toLowerCase();
                    _selected = null;
                  }),
                  decoration: InputDecoration(
                    prefixIcon: Icon(
                      Icons.search,
                      size: 17,
                      color: tokens.textMuted,
                    ),
                    labelText: 'Filter entries',
                    isDense: true,
                    fillColor: tokens.surfaceSubtle.withValues(alpha: 0.55),
                  ),
                );
                return size.maxWidth >= 440
                    ? Row(
                        children: [
                          Expanded(child: heading),
                          SizedBox(width: tokens.spaceMd),
                          SizedBox(width: 196, child: filter),
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          heading,
                          SizedBox(height: tokens.spaceSm),
                          filter,
                        ],
                      );
              },
            ),
            SizedBox(height: tokens.spaceMd),
            if (visible.isEmpty)
              Padding(
                padding: EdgeInsets.symmetric(vertical: tokens.spaceMd),
                child: Text(
                  'No matching entries',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: tokens.textMuted,
                  ),
                ),
              )
            else if (widget.kind == AnswerPresentationKind.table)
              _buildTable(context, tokens, rows, visible, selected)
            else
              for (final (offset, index) in visible.indexed)
                _buildEntry(context, tokens, rows, index, offset, visible.length),
            if (widget.kind == AnswerPresentationKind.table &&
                selected != null &&
                selected < rows.length)
              Padding(
                padding: EdgeInsets.only(top: tokens.spaceSm),
                child: _actions(rows[selected]),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildTable(
    BuildContext context,
    AgpThemeTokens tokens,
    List<AnswerPresentationRow> rows,
    List<int> visible,
    int? selected,
  ) {
    final theme = Theme.of(context);
    final col0 = widget.columns.isNotEmpty ? widget.columns[0] : 'Meeting';
    final col1 = widget.columns.length > 1
        ? widget.columns[1]
        : 'Original statement';

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(tokens.radiusMd),
        border: Border.all(color: tokens.borderSubtle),
      ),
      clipBehavior: Clip.antiAlias,
      child: Table(
        columnWidths: const {
          0: FlexColumnWidth(1.05),
          1: FlexColumnWidth(2.35),
        },
        defaultVerticalAlignment: TableCellVerticalAlignment.middle,
        border: TableBorder(
          horizontalInside: BorderSide(color: tokens.borderSubtle),
        ),
        children: [
          TableRow(
            decoration: BoxDecoration(color: tokens.surfaceSubtle),
            children: [
              _tableHeading(theme, tokens, col0),
              _tableHeading(theme, tokens, col1),
            ],
          ),
          for (final index in visible)
            TableRow(
              decoration: BoxDecoration(
                color: selected == index
                    ? tokens.surfaceSelected
                    : tokens.surface,
              ),
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () => _select(index),
                    style: TextButton.styleFrom(
                      alignment: Alignment.centerLeft,
                      foregroundColor: tokens.accent,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                    ),
                    child: Text(
                      widget.sourceLabel(rows[index]),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 10,
                  ),
                  child: SelectableText(
                    rows[index].quote,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: tokens.textPrimary,
                      height: 1.48,
                    ),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _tableHeading(
    ThemeData theme,
    AgpThemeTokens tokens,
    String label,
  ) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
    child: Text(
      label,
      style: theme.textTheme.labelMedium?.copyWith(
        color: tokens.textSecondary,
        fontWeight: FontWeight.w700,
      ),
    ),
  );

  Widget _actions(AnswerPresentationRow row) => Wrap(
    spacing: 4,
    runSpacing: 4,
    children: [
      if (widget.onOpenSource case final open?)
        TextButton.icon(
          onPressed: () => open(row),
          icon: const Icon(Icons.source_outlined, size: 16),
          label: const Text('Open source'),
        ),
      if (widget.onCopy case final copy?)
        TextButton.icon(
          onPressed: () => copy(row),
          icon: const Icon(Icons.copy_outlined, size: 15),
          label: const Text('Copy excerpt'),
        ),
      if (widget.onFollowUp case final followUp?)
        TextButton.icon(
          onPressed: () => followUp(row),
          icon: const Icon(Icons.reply_rounded, size: 17),
          label: const Text('Draft follow-up'),
        ),
    ],
  );

  Widget _buildEntry(
    BuildContext context,
    AgpThemeTokens tokens,
    List<AnswerPresentationRow> rows,
    int index,
    int offset,
    int length,
  ) {
    final row = rows[index];
    final theme = Theme.of(context);
    final active = _selected == index;
    final chart = widget.kind == AnswerPresentationKind.chart;

    final content = Semantics(
      expanded: active,
      child: Material(
        color: active ? tokens.surfaceSelected : Colors.transparent,
        borderRadius: BorderRadius.circular(tokens.radiusMd),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _select(index),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        widget.sourceLabel(row),
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: tokens.textPrimary,
                        ),
                      ),
                    ),
                    if (chart && row.value != null) ...[
                      const SizedBox(width: 8),
                      Text(
                        row.value!,
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: tokens.accent,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                    const SizedBox(width: 6),
                    Icon(
                      active ? Icons.expand_less : Icons.expand_more,
                      size: 18,
                      color: tokens.textMuted,
                    ),
                  ],
                ),
                const SizedBox(height: 5),
                if (chart)
                  _bar(tokens, rows, row)
                else
                  Text(
                    row.quote,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: tokens.textSecondary,
                      height: 1.48,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );

    final entry = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        content,
        if (active)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (chart)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: SelectableText(
                      row.quote,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: tokens.textPrimary,
                      ),
                    ),
                  ),
                _actions(row),
              ],
            ),
          ),
      ],
    );

    return chart
        ? Padding(padding: const EdgeInsets.only(bottom: 4), child: entry)
        : TimelineLane(
            label: row.value ?? '',
            active: active,
            first: offset == 0,
            last: offset == length - 1,
            child: entry,
          );
  }

  Widget _bar(
    AgpThemeTokens tokens,
    List<AnswerPresentationRow> rows,
    AnswerPresentationRow row,
  ) {
    final values = rows.map((item) => double.tryParse(item.value ?? '') ?? 0.0);
    final min = values.fold<double>(0, math.min);
    final max = values.fold<double>(0, math.max);
    final range = max - min;
    final value = double.tryParse(row.value ?? '') ?? 0.0;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final zero = range == 0 ? 0.0 : width * (-min / range);
        final extent = range == 0 ? 0.0 : width * (value / range);
        return ExcludeSemantics(
          child: SizedBox(
            height: 14,
            child: Stack(
              children: [
                Positioned.fill(
                  top: 3,
                  bottom: 3,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: tokens.surfaceSubtle,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
                Positioned(
                  left: zero + math.min(0, extent),
                  width: extent.abs(),
                  top: 3,
                  bottom: 3,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: tokens.accent,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
                Positioned(
                  left: zero.clamp(0, math.max(0, width - 1)),
                  width: 1,
                  top: 0,
                  bottom: 0,
                  child: ColoredBox(color: tokens.borderStrong),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Standalone Key-Value Entries Card
// ---------------------------------------------------------------------------

class KeyValueEntriesCard extends StatelessWidget {
  const KeyValueEntriesCard({
    super.key,
    required this.title,
    this.columns = const ['Field', 'Value'],
    required this.entries,
  });

  final String title;
  final List<String> columns;
  final List<KeyValueEntry> entries;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final col0 = columns.isNotEmpty ? columns[0] : 'Field';
    final col1 = columns.length > 1 ? columns[1] : 'Value';

    return Container(
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(tokens.radiusLg),
        border: Border.all(color: tokens.borderSubtle),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: EdgeInsets.symmetric(
              horizontal: tokens.spaceLg,
              vertical: tokens.spaceMd,
            ),
            child: Text(
              title,
              style: theme.textTheme.titleMedium?.copyWith(
                color: tokens.textPrimary,
              ),
            ),
          ),
          Divider(height: 1, color: tokens.borderSubtle),
          Table(
            columnWidths: const {
              0: FlexColumnWidth(1),
              1: FlexColumnWidth(2),
            },
            border: TableBorder(
              horizontalInside: BorderSide(color: tokens.borderSubtle),
            ),
            children: [
              TableRow(
                decoration: BoxDecoration(color: tokens.surfaceSubtle),
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    child: Text(col0, style: theme.textTheme.labelMedium),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    child: Text(col1, style: theme.textTheme.labelMedium),
                  ),
                ],
              ),
              for (final entry in entries)
                TableRow(
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      child: Text(
                        entry.label,
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: tokens.textSecondary,
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      child: Text(
                        entry.value,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: tokens.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Evidence Card Block View
// ---------------------------------------------------------------------------

class EvidenceCardBlockView extends StatelessWidget {
  const EvidenceCardBlockView({
    super.key,
    required this.block,
    this.onOpenItem,
  });

  final EvidenceCardBlock block;
  final ValueChanged<EvidenceCardItem>? onOpenItem;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);

    return Container(
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(tokens.radiusLg),
        border: Border.all(color: tokens.borderSubtle),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              tokens.spaceLg,
              tokens.spaceMd,
              tokens.spaceLg,
              tokens.spaceSm + 2,
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: tokens.citationBg,
                    borderRadius: BorderRadius.circular(tokens.radiusSm),
                    border: Border.all(color: tokens.citationBorder),
                  ),
                  child: Icon(
                    Icons.format_quote_rounded,
                    size: 16,
                    color: tokens.citationText,
                  ),
                ),
                SizedBox(width: tokens.spaceSm + 2),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        block.title,
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: tokens.textPrimary,
                        ),
                      ),
                      if (block.subtitle case final subtitle?)
                        Text(
                          subtitle,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: tokens.textMuted,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: tokens.borderSubtle),
          for (var i = 0; i < block.items.length; i++) ...[
            if (i > 0) Divider(height: 1, color: tokens.borderSubtle),
            _EvidenceCardRow(
              item: block.items[i],
              onTap: onOpenItem == null
                  ? null
                  : () => onOpenItem!(block.items[i]),
            ),
          ],
        ],
      ),
    );
  }
}

class _EvidenceCardRow extends StatelessWidget {
  const _EvidenceCardRow({required this.item, this.onTap});

  final EvidenceCardItem item;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final body = Padding(
      padding: EdgeInsets.symmetric(
        horizontal: tokens.spaceLg,
        vertical: tokens.spaceMd,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (item.citationNumber case final num?) ...[
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 1.5,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.citationBg,
                    borderRadius: BorderRadius.circular(tokens.radiusSm),
                    border: Border.all(color: tokens.citationBorder),
                  ),
                  child: Text(
                    '$num',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: tokens.citationText,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: tokens.textPrimary,
                  ),
                ),
              ),
              if (item.metadata case final meta?) ...[
                const SizedBox(width: 8),
                Text(
                  meta,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.textMuted,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 6),
          DecoratedBox(
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(color: tokens.accent, width: 2.5),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.only(left: 10),
              child: Text(
                item.quote,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: tokens.textSecondary,
                  height: 1.48,
                ),
              ),
            ),
          ),
        ],
      ),
    );
    return onTap == null ? body : InkWell(onTap: onTap, child: body);
  }
}

// ---------------------------------------------------------------------------
// Visual Canvas Block View (extensible T3-style HTML/SVG slot)
// ---------------------------------------------------------------------------

class VisualCanvasBlockView extends StatefulWidget {
  const VisualCanvasBlockView({
    super.key,
    required this.block,
    this.customBuilder,
  });

  final VisualCanvasBlock block;
  final VisualCanvasRenderer? customBuilder;

  @override
  State<VisualCanvasBlockView> createState() => _VisualCanvasBlockViewState();
}

class _VisualCanvasBlockViewState extends State<VisualCanvasBlockView> {
  bool _showSource = false;
  bool _copied = false;
  Timer? _resetTimer;

  @override
  void dispose() {
    _resetTimer?.cancel();
    super.dispose();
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

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final block = widget.block;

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
                        block.format,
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
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextButton.icon(
                      onPressed: () =>
                          setState(() => _showSource = !_showSource),
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 30),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        foregroundColor: tokens.textSecondary,
                      ),
                      icon: Icon(
                        _showSource ? Icons.code_off_rounded : Icons.code,
                        size: 15,
                      ),
                      label: Text(_showSource ? 'Hide source' : 'Inspect'),
                    ),
                    TextButton.icon(
                      onPressed: _copySource,
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 30),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        foregroundColor: _copied
                            ? tokens.success
                            : tokens.textSecondary,
                      ),
                      icon: Icon(
                        _copied
                            ? Icons.check_rounded
                            : Icons.content_copy_rounded,
                        size: 14,
                      ),
                      label: Text(_copied ? 'Copied' : 'Copy'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (widget.customBuilder case final builder?)
            builder(context, block)
          else
            Padding(
              padding: EdgeInsets.all(tokens.spaceLg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.auto_awesome_mosaic_outlined,
                        size: 20,
                        color: tokens.accent,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          block.summary ??
                              'Visual canvas preview (${block.format}).',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: tokens.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (block.metadata.isNotEmpty) ...[
                    SizedBox(height: tokens.spaceSm + 2),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        for (final entry in block.metadata.entries)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: tokens.surfaceSubtle,
                              borderRadius: BorderRadius.circular(
                                tokens.radiusSm,
                              ),
                              border: Border.all(color: tokens.borderSubtle),
                            ),
                            child: Text(
                              '${entry.key}: ${entry.value}',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: tokens.textSecondary,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          if (_showSource) ...[
            Divider(height: 1, color: tokens.codeBorder),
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
            ),
          ],
        ],
      ),
    );
  }
}
