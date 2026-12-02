import 'dart:math' as math;

import 'package:a2ui_core/a2ui_core.dart';
import 'package:a2ui_flutter/a2ui_flutter.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:flutter/material.dart';
import 'package:json_schema_builder/json_schema_builder.dart';

import 'desktop_workspace.dart';

const _catalogId = 'https://agp.local/catalog/meeting-evidence/v1';

String _componentName(AnswerPresentationKind kind) => switch (kind) {
  AnswerPresentationKind.timeline => 'MeetingTimeline',
  AnswerPresentationKind.table => 'MeetingEvidenceTable',
  AnswerPresentationKind.chart => 'MeetingEvidenceChart',
};

/// Compiles a released answer into a local A2UI surface. The catalog receives
/// typed host data and only invokes the callbacks exposed by the Desktop host.
class DesktopAnswerSurface extends StatefulWidget {
  const DesktopAnswerSurface({
    super.key,
    required this.presentation,
    required this.sourceLabel,
    required this.onOpenSource,
    required this.onCopy,
    required this.onFollowUp,
  });

  final AnswerPresentation presentation;
  final String Function(AnswerPresentationRow) sourceLabel;
  final ValueChanged<AnswerPresentationRow> onOpenSource, onCopy, onFollowUp;

  @override
  State<DesktopAnswerSurface> createState() => _DesktopAnswerSurfaceState();
}

class _DesktopAnswerSurfaceState extends State<DesktopAnswerSurface> {
  late final MessageProcessor<ComponentImplementation> _processor;
  SurfaceModel<ComponentImplementation>? _surface;

  @override
  void initState() {
    super.initState();
    final kind = widget.presentation.kind;
    _processor = MessageProcessor<ComponentImplementation>(
      catalogs: [
        CatalogImplementation(
          id: _catalogId,
          protocolVersion: A2uiProtocolVersion.v1_0,
          components: [
            for (final component in AnswerPresentationKind.values)
              ComponentImplementation(
                name: _componentName(component),
                schema: Schema.object(properties: const <String, Schema>{}),
                builder: (context, node, props, buildChild) =>
                    _MeetingEvidenceCard(host: widget, kind: component),
              ),
          ],
        ),
      ],
    );
    _processor.model.onSurfaceCreated.subscribe((value) => _surface = value);
    try {
      _processor.processMessages([
        {
          'version': '1.0',
          'createSurface': {
            'surfaceId': 'meeting-evidence',
            'catalogId': _catalogId,
            'components': [
              {'id': 'root', 'component': _componentName(kind)},
            ],
          },
        },
      ]);
    } on A2uiError {
      // The main chat bubble always provides the released text and citations.
      _surface = null;
    }
  }

  @override
  void dispose() {
    _processor.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => switch (_surface) {
    final surface? => A2uiSurface(surface: surface),
    null => const SizedBox.shrink(),
  };
}

class _MeetingEvidenceCard extends StatefulWidget {
  const _MeetingEvidenceCard({required this.host, required this.kind});

  final DesktopAnswerSurface host;
  final AnswerPresentationKind kind;

  @override
  State<_MeetingEvidenceCard> createState() => _MeetingEvidenceCardState();
}

class _MeetingEvidenceCardState extends State<_MeetingEvidenceCard> {
  String _filter = '';
  int? _selected;

  DesktopAnswerSurface get host => widget.host;

  void _select(int index) => setState(() {
    _selected = _selected == index ? null : index;
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final presentation = host.presentation;
    final rows = presentation.rows;
    final visible = [
      for (final (index, row) in rows.indexed)
        if ([
          host.sourceLabel(row),
          row.quote,
          row.value ?? '',
        ].any((field) => field.toLowerCase().contains(_filter)))
          index,
    ];
    final selected = _selected;
    final (title, icon) = switch (widget.kind) {
      AnswerPresentationKind.timeline => (
        'Dates mentioned',
        Icons.timeline_outlined,
      ),
      AnswerPresentationKind.table => (
        'Evidence table',
        Icons.table_chart_outlined,
      ),
      AnswerPresentationKind.chart => (
        'Reported ${presentation.metric}',
        Icons.bar_chart_outlined,
      ),
    };

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LayoutBuilder(
              builder: (context, size) {
                final heading = Row(
                  children: [
                    Icon(icon, size: 20, color: colors.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(title, style: theme.textTheme.titleMedium),
                    ),
                  ],
                );
                final filter = TextField(
                  onChanged: (value) => setState(() {
                    _filter = value.trim().toLowerCase();
                    _selected = null;
                  }),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search, size: 18),
                    labelText: 'Filter entries',
                    isDense: true,
                    fillColor: Colors.transparent,
                  ),
                );
                return size.maxWidth >= 440
                    ? Row(
                        children: [
                          Expanded(child: heading),
                          const SizedBox(width: 12),
                          SizedBox(width: 192, child: filter),
                        ],
                      )
                    : Column(
                        children: [heading, const SizedBox(height: 8), filter],
                      );
              },
            ),
            const SizedBox(height: 8),
            if (visible.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text('No matching entries'),
              )
            else if (widget.kind == AnswerPresentationKind.table)
              Table(
                columnWidths: const {
                  0: FlexColumnWidth(1),
                  1: FlexColumnWidth(2.4),
                },
                defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                border: TableBorder(
                  horizontalInside: BorderSide(color: colors.outlineVariant),
                ),
                children: [
                  TableRow(
                    children: [
                      _tableHeading(context, 'Meeting'),
                      _tableHeading(context, 'Original statement'),
                    ],
                  ),
                  for (final index in visible)
                    TableRow(
                      decoration: BoxDecoration(
                        color: selected == index
                            ? colors.secondaryContainer
                            : null,
                      ),
                      children: [
                        TextButton(
                          onPressed: () => _select(index),
                          child: Text(host.sourceLabel(rows[index])),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 10,
                          ),
                          child: SelectableText(rows[index].quote),
                        ),
                      ],
                    ),
                ],
              )
            else
              for (final (offset, index) in visible.indexed)
                _entry(context, rows, index, offset, visible.length),
            if (widget.kind == AnswerPresentationKind.table && selected != null)
              _actions(rows[selected]),
          ],
        ),
      ),
    );
  }

  Widget _actions(AnswerPresentationRow row) => Wrap(
    spacing: 4,
    children: [
      TextButton.icon(
        onPressed: () => host.onOpenSource(row),
        icon: const Icon(Icons.source_outlined, size: 17),
        label: const Text('Open source'),
      ),
      TextButton.icon(
        onPressed: () => host.onCopy(row),
        icon: const Icon(Icons.copy_outlined, size: 16),
        label: const Text('Copy excerpt'),
      ),
      TextButton.icon(
        onPressed: () => host.onFollowUp(row),
        icon: const Icon(Icons.reply, size: 19),
        label: const Text('Draft follow-up'),
      ),
    ],
  );

  Widget _tableHeading(BuildContext context, String label) => Padding(
    padding: const EdgeInsets.all(8),
    child: Text(label, style: Theme.of(context).textTheme.labelMedium),
  );

  Widget _entry(
    BuildContext context,
    List<AnswerPresentationRow> rows,
    int index,
    int offset,
    int length,
  ) {
    final row = rows[index];
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final active = _selected == index;
    final chart = widget.kind == AnswerPresentationKind.chart;
    final content = Semantics(
      expanded: active,
      child: TextButton(
        style: TextButton.styleFrom(
          alignment: Alignment.centerLeft,
          foregroundColor: colors.onSurface,
          backgroundColor: active ? colors.secondaryContainer : null,
        ),
        onPressed: () => _select(index),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    host.sourceLabel(row),
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                if (chart) Text(row.value!, style: theme.textTheme.titleSmall),
                const SizedBox(width: 6),
                Icon(active ? Icons.expand_less : Icons.expand_more, size: 18),
              ],
            ),
            const SizedBox(height: 4),
            if (chart)
              _bar(context, rows, row)
            else
              Text(row.quote, style: theme.textTheme.bodyMedium),
          ],
        ),
      ),
    );
    final entry = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        content,
        if (active)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [if (chart) SelectableText(row.quote), _actions(row)],
            ),
          ),
      ],
    );
    return chart
        ? Padding(padding: const EdgeInsets.only(bottom: 2), child: entry)
        : TimelineLane(
            label: row.value!,
            active: active,
            first: offset == 0,
            last: offset == length - 1,
            child: entry,
          );
  }

  Widget _bar(
    BuildContext context,
    List<AnswerPresentationRow> rows,
    AnswerPresentationRow row,
  ) {
    final colors = Theme.of(context).colorScheme;
    final values = rows.map((item) => double.parse(item.value!));
    final min = values.fold<double>(0, math.min);
    final max = values.fold<double>(0, math.max);
    final range = max - min;
    final value = double.parse(row.value!);

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final zero = range == 0 ? 0.0 : width * (-min / range);
        final extent = range == 0 ? 0.0 : width * (value / range);
        return ExcludeSemantics(
          child: SizedBox(
            height: 12,
            child: Stack(
              children: [
                Positioned.fill(
                  top: 2,
                  bottom: 2,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerHighest,
                    ),
                  ),
                ),
                Positioned(
                  left: zero + math.min(0, extent),
                  width: extent.abs(),
                  top: 2,
                  bottom: 2,
                  child: ColoredBox(color: colors.primary),
                ),
                Positioned(
                  left: zero.clamp(0, math.max(0, width - 1)),
                  width: 1,
                  top: 0,
                  bottom: 0,
                  child: ColoredBox(color: colors.outline),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
