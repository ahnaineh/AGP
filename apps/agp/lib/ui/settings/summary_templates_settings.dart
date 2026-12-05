import 'package:agp_agent/agp_agent.dart' show SummarySection, SummaryTemplate;
import 'package:flutter/material.dart';

import '../../desktop_summary_templates.dart';
import '../theme/agp_theme_tokens.dart';
import 'settings_kit.dart';

/// Settings → Recording & transcription: summary and note templates.
/// One row sets the default; one dense row per template with its sections.
class SummaryTemplatesSettings extends StatelessWidget {
  const SummaryTemplatesSettings({super.key, required this.templates});

  final DesktopSummaryTemplates templates;

  static const defaultKey = ValueKey<String>('summary-template-default');
  static const newKey = ValueKey<String>('summary-template-new');
  static ValueKey<String> editKey(String id) => ValueKey('template-edit-$id');
  static ValueKey<String> duplicateKey(String id) =>
      ValueKey('template-duplicate-$id');
  static ValueKey<String> deleteKey(String id) =>
      ValueKey('template-delete-$id');

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: templates,
    builder: (context, _) {
      final tokens = AgpThemeTokens.of(context);
      final error = templates.saveError ?? templates.loadError;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsGroupTitle(
            'Summary & note templates',
            trailing: TextButton.icon(
              key: newKey,
              onPressed: () => _edit(context, null),
              icon: const Icon(Icons.add, size: 16),
              label: const Text('New template'),
            ),
          ),
          SettingsGroup(
            children: [
              SettingsRow(
                label: 'Default template',
                helper: 'Used by Build summary unless you pick another.',
                info:
                    'Templates only arrange the summary. Every point still '
                    'links to the transcript, and a section with nothing '
                    'said shows “Nothing discussed”.',
                control: SettingsSelect<String>(
                  key: defaultKey,
                  value: templates.defaultId,
                  semanticLabel: 'Default summary template',
                  items: [
                    for (final t in templates.all)
                      DropdownMenuItem(
                        value: t.id,
                        child: Text(t.name, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (id) {
                    if (id != null) templates.setDefault(id);
                  },
                ),
              ),
              if (error != null)
                SettingsRow(
                  label: 'Templates',
                  helper: error,
                  helperColor: tokens.warning,
                ),
              for (final t in templates.all) _row(context, t),
            ],
          ),
        ],
      );
    },
  );

  Widget _row(BuildContext context, SummaryTemplate t) {
    final tokens = AgpThemeTokens.of(context);
    return SettingsRow(
      label: t.name,
      helper: t.sections.isEmpty
          ? 'Free-form summary, as before templates.'
          : t.sections.map((s) => s.name).join(' · '),
      leading: Icon(
        t.builtIn ? Icons.lock_outline : Icons.edit_note,
        size: 16,
        color: tokens.textMuted,
      ),
      control: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!t.builtIn)
            IconButton(
              key: editKey(t.id),
              tooltip: 'Edit',
              visualDensity: VisualDensity.compact,
              iconSize: 18,
              onPressed: () => _edit(context, t),
              icon: const Icon(Icons.edit_outlined),
            ),
          IconButton(
            key: duplicateKey(t.id),
            tooltip: 'Duplicate',
            visualDensity: VisualDensity.compact,
            iconSize: 18,
            onPressed: () => templates.duplicate(t.id),
            icon: const Icon(Icons.copy_outlined),
          ),
          if (!t.builtIn)
            IconButton(
              key: deleteKey(t.id),
              tooltip: 'Delete',
              visualDensity: VisualDensity.compact,
              iconSize: 18,
              onPressed: () => _delete(context, t),
              icon: Icon(Icons.delete_outline, color: tokens.danger),
            ),
        ],
      ),
    );
  }

  Future<void> _delete(BuildContext context, SummaryTemplate t) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete “${t.name}”?'),
        content: const Text(
          'Summaries already built keep their text. New builds use General '
          'where this template was chosen.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok == true) await templates.delete(t.id);
  }

  Future<void> _edit(BuildContext context, SummaryTemplate? t) =>
      showDialog<void>(
        context: context,
        builder: (context) =>
            SummaryTemplateEditor(templates: templates, template: t),
      );
}

/// Name, sections (one per line, "Name: guidance") and instructions.
class SummaryTemplateEditor extends StatefulWidget {
  const SummaryTemplateEditor({
    super.key,
    required this.templates,
    this.template,
  });

  final DesktopSummaryTemplates templates;
  final SummaryTemplate? template;

  static const nameKey = ValueKey<String>('template-name');
  static const sectionsKey = ValueKey<String>('template-sections');
  static const instructionsKey = ValueKey<String>('template-instructions');
  static const saveKey = ValueKey<String>('template-save');

  /// Parses "Name: guidance" lines; blank lines are skipped.
  static List<SummarySection> parseSections(String text) => [
    for (final line in text.split('\n'))
      if (line.trim().isNotEmpty)
        switch (line.indexOf(':')) {
          final i when i > 0 => SummarySection(
            line.substring(0, i).trim(),
            line.substring(i + 1).trim(),
          ),
          _ => SummarySection(line.trim()),
        },
  ];

  @override
  State<SummaryTemplateEditor> createState() => _SummaryTemplateEditorState();
}

class _SummaryTemplateEditorState extends State<SummaryTemplateEditor> {
  late final _name = TextEditingController(text: widget.template?.name);
  late final _sections = TextEditingController(
    text: widget.template?.sections
        .map((s) => s.guidance.isEmpty ? s.name : '${s.name}: ${s.guidance}')
        .join('\n'),
  );
  late final _instructions = TextEditingController(
    text: widget.template?.instructions,
  );
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _sections.dispose();
    _instructions.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final sections = SummaryTemplateEditor.parseSections(_sections.text);
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (widget.template case final t?) {
        await widget.templates.update(
          t.copyWith(
            name: _name.text,
            sections: sections,
            instructions: _instructions.text,
          ),
        );
      } else {
        await widget.templates.create(
          name: _name.text,
          sections: sections,
          instructions: _instructions.text,
        );
      }
      if (mounted) Navigator.pop(context);
    } on ArgumentError catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '${e.message}';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    return AlertDialog(
      title: Text(widget.template == null ? 'New template' : 'Edit template'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: SummaryTemplateEditor.nameKey,
                controller: _name,
                autofocus: true,
                maxLength: SummaryTemplate.maxNameLength,
                decoration: const InputDecoration(labelText: 'Name'),
              ),
              SizedBox(height: tokens.spaceSm),
              TextField(
                key: SummaryTemplateEditor.sectionsKey,
                controller: _sections,
                minLines: 3,
                maxLines: 8,
                decoration: const InputDecoration(
                  labelText: 'Sections',
                  helperText: 'One per line. Optional guidance after a colon.',
                  hintText: 'Decisions: what was agreed and why',
                ),
              ),
              SizedBox(height: tokens.spaceSm),
              TextField(
                key: SummaryTemplateEditor.instructionsKey,
                controller: _instructions,
                minLines: 1,
                maxLines: 4,
                maxLength: SummaryTemplate.maxInstructionsLength,
                decoration: const InputDecoration(
                  labelText: 'Instructions (optional)',
                  helperText: 'Tone or focus. Evidence rules always apply.',
                ),
              ),
              if (_error case final error?) ...[
                SizedBox(height: tokens.spaceSm),
                Text(error, style: TextStyle(color: tokens.danger)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: SummaryTemplateEditor.saveKey,
          onPressed: _saving ? null : _save,
          child: const Text('Save'),
        ),
      ],
    );
  }
}
