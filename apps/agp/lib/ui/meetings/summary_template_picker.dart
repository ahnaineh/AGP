import 'package:agp_agent/agp_agent.dart' show SummaryTemplate;
import 'package:flutter/material.dart';

import '../../desktop_summary_templates.dart';
import '../settings/settings_kit.dart';
import '../theme/agp_theme_tokens.dart';

/// The compact template dropdown next to "Build summary".
class SummaryTemplatePicker extends StatelessWidget {
  const SummaryTemplatePicker({
    super.key,
    required this.templates,
    required this.value,
    required this.onChanged,
    this.width = 170,
  });

  static const pickerKey = ValueKey<String>('summary-template-picker');

  final DesktopSummaryTemplates templates;
  final String value;

  /// Null disables the picker, for example while a summary is building.
  final ValueChanged<String>? onChanged;
  final double width;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: templates,
    builder: (context, _) {
      final current = templates.contains(value) ? value : templates.defaultId;
      return Tooltip(
        message: 'Summary template',
        child: SettingsSelect<String>(
          key: pickerKey,
          value: current,
          width: width,
          semanticLabel: 'Summary template',
          items: [
            for (final template in templates.all)
              DropdownMenuItem(
                value: template.id,
                child: Text(
                  template.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: onChanged == null
              ? null
              : (id) {
                  if (id != null) onChanged!(id);
                },
        ),
      );
    },
  );
}

/// "From template" in the note composer: inserts a template's section
/// headings into a new note.
class NoteTemplateButton extends StatelessWidget {
  const NoteTemplateButton({
    super.key,
    required this.templates,
    required this.onSelected,
    this.compact = false,
  });

  static const buttonKey = ValueKey<String>('note-from-template');

  final DesktopSummaryTemplates templates;
  final ValueChanged<SummaryTemplate>? onSelected;

  /// Shows only the icon, for narrow panels. The tooltip keeps the name.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    return ListenableBuilder(
      listenable: templates,
      builder: (context, _) {
        final options = [
          for (final t in templates.all)
            if (t.sections.isNotEmpty) t,
        ];
        return PopupMenuButton<SummaryTemplate>(
          key: buttonKey,
          tooltip: 'New note from template',
          enabled: onSelected != null && options.isNotEmpty,
          onSelected: onSelected,
          itemBuilder: (context) => [
            for (final t in options)
              PopupMenuItem(value: t, height: 36, child: Text(t.name)),
          ],
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.view_agenda_outlined,
                  size: 16,
                  color: tokens.accent,
                ),
                if (!compact) ...[
                  const SizedBox(width: 6),
                  Text(
                    'From template',
                    style: Theme.of(context).textTheme.labelLarge
                        ?.copyWith(color: tokens.accent),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}
