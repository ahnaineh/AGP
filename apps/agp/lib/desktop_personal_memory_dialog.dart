import 'package:agp_agent/agp_agent.dart';
import 'package:flutter/material.dart';

import 'desktop_settings_form.dart';

import 'desktop_controller.dart';
import 'desktop_personal_memory.dart';
import 'desktop_provider_profiles.dart';

Future<void> showPersonalMemorySettings(
  BuildContext context,
  DesktopController controller,
) => showDialog<void>(
  context: context,
  builder: (_) => PersonalMemorySettingsPanel(controller),
);

Future<void> showPersonalReplyEvidence(
  BuildContext context,
  DesktopPersonalMemory memory,
  List<PersonalMemoryCitation> citations,
) => _showPersonalEvidence(context, [
  for (final citation in citations) ?memory.readCitation(citation),
]);

Future<void> _showPersonalEvidence(
  BuildContext context,
  List<({PersonalMemoryEntry entry, List<PersonalMemorySource> sources})>
  evidence,
) {
  final dates = MaterialLocalizations.of(context);
  return openSettingsDetail<void>(
    context: context,
    builder: (context) => SettingsForm(
      showPageTitle: true,
      scrollable: true,
      title: Text(
        evidence.length == 1
            ? evidence.single.entry.title
            : 'Preference evidence',
      ),
      content: SizedBox(
        width: 485,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (evidence.isEmpty)
              const Text('This preference evidence is no longer available.'),
            for (final (entry: entry, sources: sources) in evidence)
              Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SelectableText(entry.statement),
                    if (entry.edited) const Text('Edited in Personal memory'),
                    for (final source in sources)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              dates.formatMediumDate(
                                source.recordedAt.toLocal(),
                              ),
                              style: Theme.of(context).textTheme.labelMedium,
                            ),
                            SelectableText(source.quote),
                          ],
                        ),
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
      final configuration = controller.providerForRole(ProviderRole.memory);
      final enabled = controller.personalMemoryEnabled;
      final groups =
          <(PersonalMemoryScope, String), List<PersonalMemoryEntry>>{};
      final unresolved = controller.personalMemory.unresolvedCorrectionSlots();
      for (final entry in controller.personalMemory.entries()) {
        final label = personalMemoryWords(entry.label).join(' ');
        groups.putIfAbsent((entry.scope, label), () => []).add(entry);
      }
      final sections = groups.values.toList()
        ..sort((a, b) {
          final scope = a.first.scope.index.compareTo(b.first.scope.index);
          return scope == 0
              ? a.first.label.toLowerCase().compareTo(
                  b.first.label.toLowerCase(),
                )
              : scope;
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
                title: const Text('Learn and recall in this session'),
                subtitle: Text(
                  configuration == null || controller.configuration == null
                      ? 'Connect chat and memory providers to turn on personal memory.'
                      : 'Permission resets when you reconnect or restart AGP.',
                ),
                value: enabled,
                onChanged:
                    configuration == null ||
                        controller.configuration == null ||
                        controller.busy ||
                        controller.changingProvider
                    ? null
                    : controller.setPersonalMemoryEnabled,
              ),
              if (configuration != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    'AGP saves entries and chat quotes on this device. After a '
                    'successful answer, it can send your message and related '
                    'entries to ${configuration.routeLabel} for one extra request. Relevant '
                    'entries can also be sent with chat and investigation requests. '
                    'Provider charges may apply.',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              const SizedBox(height: 8),
              Text(
                'Ordinary chat continues in the same thread. Messages linked '
                'to saved claims and replies that use personal recall stay '
                'visible here and are excluded from automatic history replay.',
                style: theme.textTheme.bodySmall,
              ),
              if (controller.personalMemoryLearning)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: LinearProgressIndicator(),
                ),
              if (controller.personalMemoryError case final error?)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    error,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
              const SizedBox(height: 18),
              if (sections.isEmpty)
                const Text(
                  'No saved entries. Share a lasting preference or routine in chat to get started.',
                ),
              for (final entries in sections)
                _MemorySection(
                  controller: controller,
                  entries: entries,
                  unresolved: unresolved,
                ),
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
}

class _MemorySection extends StatelessWidget {
  const _MemorySection({
    required this.controller,
    required this.entries,
    required this.unresolved,
  });

  final DesktopController controller;
  final List<PersonalMemoryEntry> entries;
  final Set<String> unresolved;

  @override
  Widget build(BuildContext context) {
    final first = entries.first;
    final subjects = <String, List<PersonalMemoryEntry>>{};
    for (final entry in entries) {
      subjects.putIfAbsent(entry.subjectId, () => []).add(entry);
    }
    final heading = switch (first.scope) {
      PersonalMemoryScope.global => 'General',
      PersonalMemoryScope.project => 'Project · ${first.label}',
      PersonalMemoryScope.topic => 'Topic · ${first.label}',
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 5),
            child: Text(heading, style: Theme.of(context).textTheme.titleSmall),
          ),
          for (final versions in subjects.values)
            _MemoryCard(
              key: ValueKey(versions.first.subjectId),
              controller: controller,
              versions: versions,
              unresolved: unresolved.contains(versions.first.subjectId),
            ),
        ],
      ),
    );
  }
}

class _MemoryCard extends StatelessWidget {
  const _MemoryCard({
    super.key,
    required this.controller,
    required this.versions,
    required this.unresolved,
  });

  final DesktopController controller;
  final List<PersonalMemoryEntry> versions;
  final bool unresolved;

  @override
  Widget build(BuildContext context) {
    final active = versions
        .where((entry) => entry.status != PersonalMemoryStatus.superseded)
        .toList();
    final current = active
        .where((entry) => entry.status == PersonalMemoryStatus.current)
        .firstOrNull;
    final entry = current ?? active.firstOrNull ?? versions.first;
    final conflicting = active.any(
      (entry) => entry.status == PersonalMemoryStatus.conflict,
    );
    final theme = Theme.of(context);
    return Card.outlined(
      margin: const EdgeInsets.only(bottom: 5),
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        dense: true,
        tilePadding: const EdgeInsets.symmetric(horizontal: 14),
        title: Text(entry.title, style: theme.textTheme.titleMedium),
        subtitle: Text(
          unresolved
              ? 'Unresolved correction · review evidence'
              : conflicting
              ? 'Conflicting values · choose which to use'
              : current == null
              ? 'Earlier values · nothing used for recall'
              : entry.statement,
        ),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
        children: [
          if (conflicting)
            for (final value in active)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SelectableText(value.statement),
                    Wrap(
                      spacing: 8,
                      children: [
                        TextButton(
                          onPressed: () => _showEvidence(context, value),
                          child: const Text('Evidence'),
                        ),
                        TextButton(
                          onPressed: () => _mutate(
                            context,
                            () => controller.resolvePersonalMemory(value.id),
                          ),
                          child: const Text('Keep this value'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
          Wrap(
            spacing: 8,
            children: [
              if (!conflicting)
                TextButton(
                  onPressed: () => _showEvidence(context, entry),
                  child: const Text('Evidence'),
                ),
              if (active.isNotEmpty)
                TextButton(
                  onPressed: () => _edit(context, entry),
                  child: const Text('Edit'),
                ),
              TextButton(
                onPressed: () => _forget(context, entry),
                child: Text(
                  'Forget',
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
            ],
          ),
          if (versions.any(
            (entry) =>
                entry.status == PersonalMemoryStatus.superseded &&
                (current != null || entry.id != versions.first.id),
          ))
            ExpansionTile(
              dense: true,
              tilePadding: EdgeInsets.zero,
              title: const Text('Earlier values'),
              children: [
                for (final version in versions.where(
                  (value) =>
                      value.status == PersonalMemoryStatus.superseded &&
                      (current != null || value.id != versions.first.id),
                ))
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(version.statement),
                    trailing: TextButton(
                      onPressed: () => _showEvidence(context, version),
                      child: const Text('Evidence'),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Future<void> _showEvidence(BuildContext context, PersonalMemoryEntry entry) =>
      _showPersonalEvidence(context, [
        (entry: entry, sources: controller.personalMemory.sources(entry.id)),
      ]);

  Future<void> _edit(BuildContext context, PersonalMemoryEntry entry) async {
    final changes = await openSettingsDetail<(String, String)>(
      context: context,
      builder: (context) => _EditMemoryDialog(entry: entry),
    );
    if (changes == null || !context.mounted) return;
    _mutate(
      context,
      () => controller.editPersonalMemory(entry.id, changes.$1, changes.$2),
    );
  }

  Future<void> _forget(BuildContext context, PersonalMemoryEntry entry) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Forget ${entry.title}?'),
        content: const Text(
          'AGP removes all saved versions of this subject. Linked messages '
          'stay visible in chat and are excluded from automatic context. '
          'Copies already shared with a provider are outside AGP’s control.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Forget subject'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    _mutate(context, () => controller.forgetPersonalMemory(entry.id));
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
  late final _title = TextEditingController(text: widget.entry.title);
  late final _statement = TextEditingController(text: widget.entry.statement);

  @override
  void dispose() {
    _title.dispose();
    _statement.dispose();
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
              controller: _title,
              maxLength: PersonalMemoryProposal.maxTitle,
              decoration: const InputDecoration(labelText: 'Title'),
              validator: (value) =>
                  _validate(value, PersonalMemoryProposal.maxTitle),
            ),
            TextFormField(
              controller: _statement,
              maxLength: PersonalMemoryProposal.maxStatement,
              decoration: const InputDecoration(labelText: 'Saved statement'),
              validator: (value) =>
                  _validate(value, PersonalMemoryProposal.maxStatement),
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
            Navigator.pop(context, (
              _title.text.trim(),
              _statement.text.trim(),
            ));
          }
        },
        child: const Text('Save changes'),
      ),
    ],
  );

  String? _validate(String? value, int limit) =>
      validMemoryText(value?.trim() ?? '', limit)
      ? null
      : 'Enter text on one line.';
}
