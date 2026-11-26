import 'dart:math' as math;

import 'package:a2ui_core/a2ui_core.dart';
import 'package:a2ui_flutter/a2ui_flutter.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:flutter/material.dart';
import 'package:json_schema_builder/json_schema_builder.dart';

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

    return Card.outlined(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      color: colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(icon, size: 20, color: colors.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(title, style: theme.textTheme.titleMedium),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              onChanged: (value) => setState(() {
                _filter = value.trim().toLowerCase();
                _selected = null;
              }),
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search, size: 18),
                labelText: 'Filter entries',
                isDense: true,
                border: OutlineInputBorder(),
              ),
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
              for (final index in visible) _entry(context, rows, index),
            if (selected != null && visible.contains(selected)) ...[
              const Divider(),
              if (widget.kind == AnswerPresentationKind.chart)
                SelectableText(rows[selected].quote),
              Wrap(
                spacing: 4,
                children: [
                  TextButton.icon(
                    onPressed: () => host.onOpenSource(rows[selected]),
                    icon: const Icon(Icons.source_outlined, size: 17),
                    label: const Text('Open source'),
                  ),
                  TextButton.icon(
                    onPressed: () => host.onCopy(rows[selected]),
                    icon: const Icon(Icons.copy_outlined, size: 16),
                    label: const Text('Copy excerpt'),
                  ),
                  TextButton.icon(
                    onPressed: () => host.onFollowUp(rows[selected]),
                    icon: const Icon(Icons.reply, size: 19),
                    label: const Text('Draft follow-up'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _tableHeading(BuildContext context, String label) => Padding(
    padding: const EdgeInsets.all(8),
    child: Text(label, style: Theme.of(context).textTheme.labelMedium),
  );

  Widget _entry(
    BuildContext context,
    List<AnswerPresentationRow> rows,
    int index,
  ) {
    final row = rows[index];
    final chart = widget.kind == AnswerPresentationKind.chart;
    return ListTile(
      selected: _selected == index,
      selectedTileColor: Theme.of(context).colorScheme.secondaryContainer,
      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
      leading: chart ? null : const Icon(Icons.circle_outlined, size: 16),
      onTap: () => _select(index),
      title: Text(chart ? host.sourceLabel(row) : row.value!),
      trailing: chart ? Text(row.value!) : null,
      subtitle: chart
          ? _bar(context, rows, row)
          : Text('${host.sourceLabel(row)}\n${row.quote}'),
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
