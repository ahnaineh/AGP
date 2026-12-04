import 'package:flutter/material.dart';

import 'desktop_controller.dart';
import 'desktop_personal_memory.dart';
import 'desktop_settings_form.dart';
import 'ui/theme/agp_theme_tokens.dart';
import 'ui/duo/duo_mark.dart';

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
    builder: (context) {
      final tokens = AgpThemeTokens.of(context);
      final theme = Theme.of(context);
      return SettingsForm(
        showPageTitle: true,
        scrollable: true,
        title: const Text('From personal memory'),
        content: SizedBox(
          width: 485,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (entries.length < evidence.length)
                Padding(
                  padding: EdgeInsets.only(bottom: tokens.spaceMd),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: tokens.warningSoft,
                      borderRadius: BorderRadius.circular(tokens.radiusMd),
                      border: Border.all(
                        color: tokens.warning.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Padding(
                      padding: EdgeInsets.all(tokens.spaceMd),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            Icons.warning_amber_outlined,
                            size: 16,
                            color: tokens.warning,
                          ),
                          SizedBox(width: tokens.spaceSm),
                          Expanded(
                            child: Text(
                              'Some cited entries were edited, forgotten, or are unavailable.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: tokens.warning,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              for (final entry in entries)
                Padding(
                  padding: EdgeInsets.only(bottom: tokens.spaceSm + 2),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: tokens.surfaceSubtle,
                      borderRadius: BorderRadius.circular(tokens.radiusMd),
                      border: Border.all(color: tokens.borderSubtle),
                    ),
                    child: Padding(
                      padding: EdgeInsets.all(tokens.spaceMd),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SelectableText(
                            entry.statement,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: tokens.textPrimary,
                            ),
                          ),
                          SizedBox(height: tokens.spaceXs + 2),
                          Text(
                            [
                              entry.topic ?? 'General',
                              dates.formatMediumDate(
                                entry.recordedAt.toLocal(),
                              ),
                              if (entry.edited) 'edited',
                              if (!entry.current) 'replaced since',
                            ].join(' · '),
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: tokens.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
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
      );
    },
  );
}

/// "Learn from chat automatically": background learning on/off, its status,
/// and Retry after a failure. The choice is kept across restarts.
class PersonalMemoryLearningTile extends StatelessWidget {
  const PersonalMemoryLearningTile(this.controller, {super.key});
  final DesktopController controller;

  @override
  Widget build(BuildContext context) {
    final learner = controller.personalMemoryLearner;
    return ListenableBuilder(
      listenable: learner,
      builder: (context, _) {
        final theme = Theme.of(context);
        final tokens = AgpThemeTokens.of(context);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                'Learn from chat automatically',
                style: theme.textTheme.titleSmall?.copyWith(
                  color: tokens.textPrimary,
                ),
              ),
              subtitle: Text(
                learner.status,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: learner.error != null
                      ? tokens.warning
                      : tokens.textSecondary,
                ),
              ),
              value: learner.enabled,
              onChanged: learner.setEnabled,
            ),
            if (learner.error != null && learner.active)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: learner.running ? null : learner.retry,
                  icon: const Icon(Icons.refresh, size: 16),
                  label: const Text('Retry now'),
                ),
              ),
          ],
        );
      },
    );
  }
}

class PersonalMemorySettingsPanel extends StatelessWidget {
  const PersonalMemorySettingsPanel(this.controller, {super.key});
  final DesktopController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final tokens = AgpThemeTokens.of(context);
      final theme = Theme.of(context);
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
      return SettingsForm(
        scrollable: true,
        title: const Text('Personal memory'),
        content: SizedBox(
          width: 624,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Material(
                color: tokens.surfaceSubtle,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(tokens.radiusMd),
                  side: BorderSide(color: tokens.borderSubtle),
                ),
                clipBehavior: Clip.antiAlias,
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: tokens.spaceMd,
                    vertical: tokens.spaceXs,
                  ),
                  child: SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      'Remember what I tell you',
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: tokens.textPrimary,
                      ),
                    ),
                    subtitle: Text(
                      connected
                          ? 'Remembered after restart for this chat model. Changing the chat model or its key turns it off. Switch it off here at any time.'
                          : 'Connect a chat provider to turn on personal memory.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.textSecondary,
                      ),
                    ),
                    value: enabled,
                    onChanged:
                        !connected ||
                            controller.busy ||
                            controller.changingProvider
                        ? null
                        : controller.setPersonalMemoryEnabled,
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: tokens.spaceMd),
                child: PersonalMemoryLearningTile(controller),
              ),
              Padding(
                padding: EdgeInsets.only(top: tokens.spaceSm + 2),
                child: Text(
                  'Entries stay on this device. When you ask something that '
                  'depends on your preferences, the assistant can look them up '
                  'and send the relevant entries to your chat provider. While '
                  'this is on, lasting facts you state in chat are learned in '
                  'the background with your memory model, unless you turn off '
                  'learning from chat. The assistant saves directly only when '
                  'you ask it to remember something.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.textSecondary,
                  ),
                ),
              ),
              SizedBox(height: tokens.spaceLg),
              if (all.isEmpty)
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: tokens.surfaceSubtle,
                    borderRadius: BorderRadius.circular(tokens.radiusMd),
                    border: Border.all(color: tokens.borderSubtle),
                  ),
                  child: Padding(
                    padding: EdgeInsets.all(tokens.spaceMd),
                    child: Row(
                      children: [
                        const DuoMark(size: 32, pose: DuoPose.waving),
                        SizedBox(width: tokens.spaceSm),
                        Expanded(
                          child: Text(
                            "Nothing saved yet. Tell me a lasting preference and I'll keep it in mind.",
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: tokens.textMuted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              for (final topic in topics) ...[
                Padding(
                  padding: EdgeInsets.only(
                    top: tokens.spaceSm,
                    bottom: tokens.spaceXs + 2,
                  ),
                  child: Text(
                    topic.isEmpty ? 'General' : topic,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: tokens.accent,
                      letterSpacing: 0.3,
                    ),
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
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final dates = MaterialLocalizations.of(context);
    String meta(PersonalMemoryEntry e) => [
      dates.formatMediumDate(e.recordedAt.toLocal()),
      if (e.edited) 'edited',
      if (!e.current) 'replaced',
    ].join(' · ');
    return Padding(
      padding: EdgeInsets.only(bottom: tokens.spaceSm),
      child: Material(
        color: tokens.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.radiusMd),
          side: BorderSide(color: tokens.borderSubtle),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            tokens.spaceMd + 2,
            tokens.spaceSm + 2,
            tokens.spaceSm,
            tokens.spaceSm + 2,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SelectableText(
                          entry.statement,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: tokens.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          meta(entry),
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: tokens.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Edit',
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    onPressed: () => _edit(context),
                  ),
                  if (!entry.current)
                    IconButton(
                      tooltip: 'Make current again',
                      icon: Icon(Icons.restore, size: 18, color: tokens.accent),
                      onPressed: () => _mutate(
                        context,
                        () => controller.restorePersonalMemory(entry.id),
                      ),
                    ),
                  IconButton(
                    tooltip: 'Forget',
                    icon: Icon(
                      Icons.delete_outline,
                      size: 18,
                      color: tokens.danger,
                    ),
                    onPressed: () => _forget(context, entry),
                  ),
                ],
              ),
              if (history.isNotEmpty)
                ExpansionTile(
                  shape: const Border(),
                  collapsedShape: const Border(),
                  tilePadding: EdgeInsets.zero,
                  title: Text(
                    'Earlier: ${history.length} replaced',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: tokens.textSecondary,
                    ),
                  ),
                  children: [
                    for (final old in history)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          old.statement,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: tokens.textSecondary,
                          ),
                        ),
                        subtitle: Text(
                          meta(old),
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: tokens.textMuted,
                          ),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: 'Make current again',
                              icon: Icon(
                                Icons.restore,
                                size: 18,
                                color: tokens.accent,
                              ),
                              onPressed: () => _mutate(
                                context,
                                () => controller.restorePersonalMemory(old.id),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Forget',
                              icon: Icon(
                                Icons.delete_outline,
                                size: 18,
                                color: tokens.danger,
                              ),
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
      builder: (context) {
        final tokens = AgpThemeTokens.of(context);
        return AlertDialog(
          title: const Text('Forget this?'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Text(
              '“${target.statement}” will be permanently deleted from this device.',
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: tokens.textSecondary),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: tokens.danger,
                foregroundColor: AgpThemeTokens.contrastingForeground(
                  tokens.danger,
                ),
              ),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Forget'),
            ),
          ],
        );
      },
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
        builder: (context) {
          final tokens = AgpThemeTokens.of(context);
          return AlertDialog(
            title: const Text('Could not update personal memory'),
            content: Text(
              'Reopen Personal memory and try again.',
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: tokens.textSecondary),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Close'),
              ),
            ],
          );
        },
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
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    return SettingsForm(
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
              SizedBox(height: tokens.spaceSm),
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
}
