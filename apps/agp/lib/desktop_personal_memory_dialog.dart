import 'package:flutter/material.dart';

import 'desktop_controller.dart';
import 'desktop_personal_memory.dart';
import 'desktop_settings_form.dart';

Future<void> showPersonalMemorySettings(
  BuildContext context,
  DesktopController controller,
) => showDialog<void>(
  context: context,
  builder: (_) => PersonalMemorySettingsPanel(controller),
);

/// Shows the personal memory entries an answer relied on.
Future<void> showPersonalReplyEvidence(
  BuildContext context,
  DesktopPersonalMemory memory,
  List<PersonalEvidence> evidence,
) {
  final entries = [
    for (final ref in evidence)
      if (memory.entry(ref.id) case final entry?)
        if (personalFingerprint(entry.toItem()) == ref.fingerprint) entry,
  ];
  final dates = MaterialLocalizations.of(context);
  return openSettingsDetail<void>(
    context: context,
    builder: (context) => SettingsForm(
      showPageTitle: true,
      scrollable: true,
      title: const Text('From personal memory'),
      content: SizedBox(
        width: 485,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (entries.length < evidence.length)
              const Text(
                'Some cited entries were edited, forgotten, or are unavailable.',
              ),
            for (final entry in entries)
              Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SelectableText(entry.statement),
                    Text(
                      [
                        entry.topic ?? 'General',
                        dates.formatMediumDate(entry.recordedAt.toLocal()),
                        if (entry.edited) 'edited',
                        if (!entry.current) 'replaced since',
                      ].join(' · '),
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    ),
  );
}

class PersonalMemorySettingsPanel extends StatelessWidget {
  const PersonalMemorySettingsPanel(this.controller, {super.key});
  final DesktopController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final connected = controller.configuration != null;
      final enabled = controller.personalMemoryEnabled;
      final all = controller.personalMemory.entries();
      final byId = {for (final e in all) e.id: e};
      // Group current entries by topic; replaced versions follow the entry
      // that replaced them.
      final groups = <String, List<PersonalMemoryEntry>>{};
      for (final entry in all.where((e) => e.current)) {
        groups.putIfAbsent(entry.topic ?? '', () => []).add(entry);
      }
      final orphans = all.where(
        (e) =>
            !e.current && (e.replacedBy == null || byId[e.replacedBy] == null),
      );
      final topics = groups.keys.toList()
        ..sort((a, b) {
          if (a.isEmpty != b.isEmpty) return a.isEmpty ? -1 : 1;
          return a.toLowerCase().compareTo(b.toLowerCase());
        });
      final theme = Theme.of(context);
      return SettingsForm(
        scrollable: true,
        title: const Text('Personal memory'),
        content: SizedBox(
          width: 624,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Remember what I tell you'),
                subtitle: Text(
                  connected
                      ? 'Permission resets when you reconnect or restart AGP.'
                      : 'Connect a chat provider to turn on personal memory.',
                ),
                value: enabled,
                onChanged:
                    !connected || controller.busy || controller.changingProvider
                    ? null
                    : controller.setPersonalMemoryEnabled,
              ),
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'Entries stay on this device. When you ask something that '
                  'depends on your preferences, the assistant can look them up '
                  'and send the relevant entries to your chat provider. While '
                  'this is on, it saves lasting preferences you state in chat.',
                  style: theme.textTheme.bodySmall,
                ),
              ),
              const SizedBox(height: 18),
              if (all.isEmpty)
                const Text(
                  'Nothing saved yet. Tell the assistant a lasting preference to get started.',
                ),
              for (final topic in topics) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 8, bottom: 4),
                  child: Text(
                    topic.isEmpty ? 'General' : topic,
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                for (final entry in groups[topic]!)
                  _EntryTile(
                    controller: controller,
                    entry: entry,
                    history: _history(entry, all),
                  ),
              ],
              for (final entry in orphans)
                _EntryTile(controller: controller, entry: entry, history: []),
            ],
          ),
        ),
        actions: [
          if (!SettingsSurface.contains(context))
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
        ],
      );
    },
  );

  /// Older versions this entry replaced, newest first.
  static List<PersonalMemoryEntry> _history(
    PersonalMemoryEntry entry,
    List<PersonalMemoryEntry> all,
  ) {
    final chain = <PersonalMemoryEntry>[];
    var cursor = entry.id;
    while (true) {
      final older = all.where((e) => e.replacedBy == cursor).firstOrNull;
      if (older == null || chain.contains(older)) return chain;
      chain.add(older);
      cursor = older.id;
    }
  }
}

class _EntryTile extends StatelessWidget {
  const _EntryTile({
    required this.controller,
    required this.entry,
    required this.history,
  });
  final DesktopController controller;
  final PersonalMemoryEntry entry;
  final List<PersonalMemoryEntry> history;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dates = MaterialLocalizations.of(context);
    String meta(PersonalMemoryEntry e) => [
      dates.formatMediumDate(e.recordedAt.toLocal()),
      if (e.edited) 'edited',
      if (!e.current) 'replaced',
    ].join(' · ');
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SelectableText(entry.statement),
                      Text(meta(entry), style: theme.textTheme.labelSmall),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Edit',
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () => _edit(context),
                ),
                if (!entry.current)
                  IconButton(
                    tooltip: 'Make current again',
                    icon: const Icon(Icons.restore),
                    onPressed: () => _mutate(
                      context,
                      () => controller.restorePersonalMemory(entry.id),
                    ),
                  ),
                IconButton(
                  tooltip: 'Forget',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => _forget(context, entry),
                ),
              ],
            ),
            if (history.isNotEmpty)
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: Text(
                  'Earlier: ${history.length} replaced',
                  style: theme.textTheme.labelMedium,
                ),
                children: [
                  for (final old in history)
                    ListTile(
                      dense: true,
                      title: Text(old.statement),
                      subtitle: Text(meta(old)),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: 'Make current again',
                            icon: const Icon(Icons.restore),
                            onPressed: () => _mutate(
                              context,
                              () => controller.restorePersonalMemory(old.id),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Forget',
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () => _forget(context, old),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _edit(BuildContext context) async {
    final changes = await openSettingsDetail<(String, String?)>(
      context: context,
      builder: (_) => _EditMemoryDialog(entry: entry),
    );
    if (changes == null || !context.mounted) return;
    _mutate(
      context,
      () => controller.editPersonalMemory(entry.id, changes.$1, changes.$2),
    );
  }

  Future<void> _forget(BuildContext context, PersonalMemoryEntry target) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Forget this?'),
        content: Text(
          '“${target.statement}” will be permanently deleted from this device.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Forget'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    _mutate(context, () => controller.forgetPersonalMemory(target.id));
  }

  void _mutate(BuildContext context, VoidCallback update) {
    try {
      update();
    } catch (_) {
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Could not update personal memory'),
          content: const Text('Reopen Personal memory and try again.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        ),
      );
    }
  }
}

class _EditMemoryDialog extends StatefulWidget {
  const _EditMemoryDialog({required this.entry});
  final PersonalMemoryEntry entry;

  @override
  State<_EditMemoryDialog> createState() => _EditMemoryDialogState();
}

class _EditMemoryDialogState extends State<_EditMemoryDialog> {
  final _form = GlobalKey<FormState>();
  late final _statement = TextEditingController(text: widget.entry.statement);
  late final _topic = TextEditingController(text: widget.entry.topic ?? '');

  @override
  void dispose() {
    _statement.dispose();
    _topic.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SettingsForm(
    showPageTitle: true,
    scrollable: true,
    title: const Text('Edit memory'),
    content: SizedBox(
      width: 485,
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              autofocus: true,
              controller: _statement,
              maxLength: 500,
              maxLines: null,
              decoration: const InputDecoration(labelText: 'Statement'),
              validator: (value) => (value?.trim().isEmpty ?? true)
                  ? 'Enter what to remember.'
                  : null,
            ),
            TextFormField(
              controller: _topic,
              maxLength: 80,
              decoration: const InputDecoration(
                labelText: 'Project or topic (optional)',
              ),
            ),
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
        onPressed: () {
          if (_form.currentState!.validate()) {
            final topic = _topic.text.trim();
            Navigator.pop(context, (
              _statement.text.trim(),
              topic.isEmpty ? null : topic,
            ));
          }
        },
        child: const Text('Save changes'),
      ),
    ],
  );
}
