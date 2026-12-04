import 'package:flutter/material.dart';

import '../../desktop_controller.dart';
import '../../desktop_notes_dialog.dart';
import '../../desktop_personal_memory.dart';
import '../../desktop_personal_memory_dialog.dart'
    show PersonalMemoryLearningTile;
import '../theme/agp_theme_tokens.dart';
import '../duo/duo_mark.dart';

/// Top-level Personal Memory workspace promoted out of Settings.
///
/// Offers searchable, topic-grouped cards with inline add, inline edit,
/// version history restore, confirmed forget/delete, and the sharing toggle.
/// Sharing is remembered for the chat model it was given for and resets
/// when that model or its key changes.
class MemoryView extends StatefulWidget {
  const MemoryView({
    super.key,
    required this.controller,
    this.onOpenConnections,
  });

  final DesktopController controller;
  final VoidCallback? onOpenConnections;

  @override
  State<MemoryView> createState() => _MemoryViewState();
}

class _MemoryViewState extends State<MemoryView> {
  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _addStatement = TextEditingController();
  final TextEditingController _addTopic = TextEditingController();
  final GlobalKey<FormState> _addFormKey = GlobalKey<FormState>();

  String _query = '';
  String? _selectedTopic; // null == all, '' == General, otherwise topic name
  bool _adding = false;
  int? _editingId;
  String? _actionError;

  DesktopController get c => widget.controller;

  @override
  void dispose() {
    _searchController.dispose();
    _addStatement.dispose();
    _addTopic.dispose();
    super.dispose();
  }

  void _openAddComposer() {
    setState(() {
      _adding = true;
      _editingId = null;
      _actionError = null;
    });
  }

  void _cancelAddComposer() {
    setState(() {
      _adding = false;
      _addStatement.clear();
      _addTopic.clear();
      _actionError = null;
    });
  }

  void _saveNewMemory() {
    if (!(_addFormKey.currentState?.validate() ?? false)) return;
    final statement = _addStatement.text.trim();
    final rawTopic = _addTopic.text.trim();
    try {
      c.personalMemory.save(
        statement: statement,
        topic: rawTopic.isEmpty ? null : rawTopic,
      );
      setState(() {
        _adding = false;
        _addStatement.clear();
        _addTopic.clear();
        _actionError = null;
      });
    } catch (e) {
      setState(() {
        _actionError = e is ArgumentError ? e.message.toString() : 'Could not save personal memory. Check local storage and try again.';
      });
    }
  }

  void _mutate(VoidCallback update) {
    try {
      update();
      if (mounted) setState(() => _actionError = null);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _actionError =
            'Could not update personal memory. Reopen Memory and try again.';
      });
    }
  }

  Future<void> _confirmForget(PersonalMemoryEntry target) async {
    final tokens = AgpThemeTokens.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Forget this?'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Text(
            '“${target.statement}” will be permanently deleted from this device.',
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
      ),
    );
    if (confirmed != true || !mounted) return;
    _mutate(() {
      c.forgetPersonalMemory(target.id);
      if (_editingId == target.id) _editingId = null;
    });
  }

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

  bool _matchesQuery(
    PersonalMemoryEntry entry,
    List<PersonalMemoryEntry> hist,
  ) {
    if (_query.isEmpty) return true;
    final needle = _query.toLowerCase();
    bool hit(PersonalMemoryEntry e) =>
        e.statement.toLowerCase().contains(needle) ||
        (e.topic?.toLowerCase().contains(needle) ?? false);
    return hit(entry) || hist.any(hit);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final theme = Theme.of(context);
        final tokens = AgpThemeTokens.of(context);
        final connected = c.configuration != null;
        final enabled = c.personalMemoryEnabled;
        final all = c.personalMemory.entries();
        final byId = <int, PersonalMemoryEntry>{for (final e in all) e.id: e};

        // Group current entries by topic; replaced versions follow their head.
        final groups = <String, List<PersonalMemoryEntry>>{};
        for (final entry in all.where((e) => e.current)) {
          groups.putIfAbsent(entry.topic ?? '', () => []).add(entry);
        }
        final orphans = all
            .where(
              (e) =>
                  !e.current &&
                  (e.replacedBy == null || byId[e.replacedBy] == null),
            )
            .toList();

        final allTopics = groups.keys.toList()
          ..sort((a, b) {
            if (a.isEmpty != b.isEmpty) return a.isEmpty ? -1 : 1;
            return a.toLowerCase().compareTo(b.toLowerCase());
          });

        // Reset selected topic filter if that topic no longer exists.
        final activeTopic =
            _selectedTopic != null && !allTopics.contains(_selectedTopic)
            ? null
            : _selectedTopic;

        final visibleGroups = <String, List<PersonalMemoryEntry>>{};
        for (final topic in allTopics) {
          if (activeTopic != null && topic != activeTopic) continue;
          final filtered = groups[topic]!
              .where((e) => _matchesQuery(e, _history(e, all)))
              .toList();
          if (filtered.isNotEmpty) visibleGroups[topic] = filtered;
        }
        final visibleOrphans = activeTopic == null
            ? orphans.where((e) => _matchesQuery(e, const [])).toList()
            : const <PersonalMemoryEntry>[];

        final standaloneTitles = c.notes.standaloneNoteTitles;
        final currentCount = all.where((e) => e.current).length;

        return Material(
          color: tokens.canvas,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 880),
              child: CustomScrollView(
                slivers: [
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      tokens.spaceLg,
                      tokens.spaceLg,
                      tokens.spaceLg,
                      tokens.spaceXl,
                    ),
                    sliver: SliverList.list(
                      children: [
                        _buildHeader(context, currentCount),
                        if (standaloneTitles.isNotEmpty) ...[
                          SizedBox(height: tokens.spaceMd),
                          Text(
                            'Notes from expired meetings',
                            style: theme.textTheme.titleMedium,
                          ),
                          for (final entry in standaloneTitles.entries)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(entry.value),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () async {
                                await showMeetingNotes(
                                  context,
                                  c.notes,
                                  memory: c.memory,
                                  meetingId: entry.key,
                                  title: entry.value,
                                );
                                if (mounted) setState(() {});
                              },
                            ),
                        ],
                        SizedBox(height: tokens.spaceMd),
                        _buildConsentAndBanner(
                          context,
                          connected: connected,
                          enabled: enabled,
                        ),
                        if (_actionError case final error?) ...[
                          SizedBox(height: tokens.spaceMd),
                          DecoratedBox(
                            decoration: BoxDecoration(
                              color: tokens.dangerSoft,
                              borderRadius: BorderRadius.circular(
                                tokens.radiusMd,
                              ),
                              border: Border.all(
                                color: tokens.danger.withValues(alpha: 0.35),
                              ),
                            ),
                            child: Padding(
                              padding: EdgeInsets.all(tokens.spaceMd),
                              child: Text(
                                error,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: tokens.danger,
                                ),
                              ),
                            ),
                          ),
                        ],
                        if (_adding) ...[
                          SizedBox(height: tokens.spaceMd),
                          _buildAddCard(context),
                        ],
                        SizedBox(height: tokens.spaceMd),
                        _buildSearchAndFilters(
                          context,
                          allTopics: allTopics,
                          activeTopic: activeTopic,
                        ),
                        SizedBox(height: tokens.spaceLg),
                        if (all.isEmpty)
                          _buildEmptyState(context)
                        else if (visibleGroups.isEmpty &&
                            visibleOrphans.isEmpty)
                          Padding(
                            padding: EdgeInsets.symmetric(
                              vertical: tokens.spaceXl,
                            ),
                            child: Center(
                              child: Text(
                                'No personal memories match your search.',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: tokens.textMuted,
                                ),
                              ),
                            ),
                          )
                        else ...[
                          for (final topic in visibleGroups.keys) ...[
                            Padding(
                              padding: EdgeInsets.only(
                                top: tokens.spaceSm,
                                bottom: tokens.spaceSm,
                              ),
                              child: Row(
                                children: [
                                  Text(
                                    topic.isEmpty ? 'General' : topic,
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      color: tokens.textSecondary,
                                    ),
                                  ),
                                  SizedBox(width: tokens.spaceSm),
                                  Text(
                                    '${visibleGroups[topic]!.length}',
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: tokens.textMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            for (final entry in visibleGroups[topic]!)
                              Padding(
                                padding: EdgeInsets.only(
                                  bottom: tokens.spaceSm,
                                ),
                                child: _MemoryEntryCard(
                                  entry: entry,
                                  history: _history(entry, all),
                                  editing: _editingId == entry.id,
                                  onStartEdit: () => setState(() {
                                    _editingId = entry.id;
                                    _adding = false;
                                  }),
                                  onCancelEdit: () =>
                                      setState(() => _editingId = null),
                                  onSaveEdit: (statement, topic) => _mutate(() {
                                    c.editPersonalMemory(
                                      entry.id,
                                      statement,
                                      topic,
                                    );
                                    _editingId = null;
                                  }),
                                  onRestore: (id) => _mutate(
                                    () => c.restorePersonalMemory(id),
                                  ),
                                  onForget: _confirmForget,
                                ),
                              ),
                          ],
                          if (visibleOrphans.isNotEmpty) ...[
                            Padding(
                              padding: EdgeInsets.only(
                                top: tokens.spaceMd,
                                bottom: tokens.spaceSm,
                              ),
                              child: Text(
                                'Replaced',
                                style: theme.textTheme.titleSmall?.copyWith(
                                  color: tokens.textMuted,
                                ),
                              ),
                            ),
                            for (final entry in visibleOrphans)
                              Padding(
                                padding: EdgeInsets.only(
                                  bottom: tokens.spaceSm,
                                ),
                                child: _MemoryEntryCard(
                                  entry: entry,
                                  history: const [],
                                  editing: _editingId == entry.id,
                                  onStartEdit: () => setState(() {
                                    _editingId = entry.id;
                                    _adding = false;
                                  }),
                                  onCancelEdit: () =>
                                      setState(() => _editingId = null),
                                  onSaveEdit: (statement, topic) => _mutate(() {
                                    c.editPersonalMemory(
                                      entry.id,
                                      statement,
                                      topic,
                                    );
                                    _editingId = null;
                                  }),
                                  onRestore: (id) => _mutate(
                                    () => c.restorePersonalMemory(id),
                                  ),
                                  onForget: _confirmForget,
                                ),
                              ),
                          ],
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeader(BuildContext context, int currentCount) {
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: tokens.spaceMd,
      runSpacing: tokens.spaceSm,
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: tokens.spaceSm,
          runSpacing: tokens.spaceXs,
          children: [
            Text('Personal memory', style: theme.textTheme.headlineSmall),
            DecoratedBox(
              decoration: BoxDecoration(
                color: tokens.surfaceSubtle,
                borderRadius: BorderRadius.circular(tokens.radiusSm),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                child: Text(
                  '$currentCount saved',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: tokens.textSecondary,
                  ),
                ),
              ),
            ),
          ],
        ),
        FilledButton.icon(
          onPressed: _adding ? null : _openAddComposer,
          icon: const Icon(Icons.add, size: 18),
          label: const Text('Add memory'),
        ),
      ],
    );
  }

  Widget _buildConsentAndBanner(
    BuildContext context, {
    required bool connected,
    required bool enabled,
  }) {
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);
    final canToggle = connected && !c.busy && !c.changingProvider;

    return Material(
      color: tokens.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.radiusLg),
        side: BorderSide(color: tokens.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              tokens.spaceMd,
              tokens.spaceSm,
              tokens.spaceMd,
              tokens.spaceXs,
            ),
            child: SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                'Share personal memory with chat',
                style: theme.textTheme.titleMedium,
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
              onChanged: canToggle ? c.setPersonalMemoryEnabled : null,
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              tokens.spaceMd,
              0,
              tokens.spaceMd,
              tokens.spaceXs,
            ),
            child: PersonalMemoryLearningTile(c),
          ),
          Divider(height: 1, color: tokens.borderSubtle),
          DecoratedBox(
            decoration: BoxDecoration(
              color: tokens.surfaceSubtle.withValues(alpha: 0.65),
              borderRadius: BorderRadius.vertical(
                bottom: Radius.circular(tokens.radiusLg - 1),
              ),
            ),
            child: Padding(
              padding: EdgeInsets.all(tokens.spaceMd),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.lock_outline,
                    size: 17,
                    color: tokens.textSecondary,
                  ),
                  SizedBox(width: tokens.spaceSm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Local-first by default. Entries stay on this device. '
                          'When sharing is on, the assistant can look up '
                          'relevant preferences and send them to your chat provider. '
                          'Lasting facts you state in chat are learned in the '
                          'background after each reply, unless you turn that off.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: tokens.textSecondary,
                          ),
                        ),
                        if (!connected && widget.onOpenConnections != null) ...[
                          SizedBox(height: tokens.spaceXs),
                          TextButton.icon(
                            style: TextButton.styleFrom(
                              padding: EdgeInsets.zero,
                              visualDensity: VisualDensity.compact,
                            ),
                            onPressed: widget.onOpenConnections,
                            icon: const Icon(Icons.hub_outlined, size: 15),
                            label: const Text('Open connection settings'),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAddCard(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.surfaceElevated,
        borderRadius: BorderRadius.circular(tokens.radiusLg),
        border: Border.all(color: tokens.accent.withValues(alpha: 0.45)),
      ),
      child: Padding(
        padding: tokens.cardPadding,
        child: Form(
          key: _addFormKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('New personal memory', style: theme.textTheme.titleMedium),
              SizedBox(height: tokens.spaceMd),
              TextFormField(
                controller: _addStatement,
                autofocus: true,
                maxLength: 500,
                minLines: 2,
                maxLines: 4,
                decoration: const InputDecoration(
                  labelText: 'Statement',
                  hintText: 'e.g. Prefer concise bulleted meeting recaps.',
                  alignLabelWithHint: true,
                ),
                validator: (value) => (value?.trim().isEmpty ?? true)
                    ? 'Enter what to remember.'
                    : null,
              ),
              SizedBox(height: tokens.spaceSm),
              TextFormField(
                controller: _addTopic,
                maxLength: 80,
                decoration: const InputDecoration(
                  labelText: 'Project or topic (optional)',
                  hintText: 'e.g. Communication, Q3 Launch',
                ),
              ),
              SizedBox(height: tokens.spaceSm),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: tokens.spaceSm,
                children: [
                  TextButton(
                    onPressed: _cancelAddComposer,
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    onPressed: _saveNewMemory,
                    child: const Text('Save memory'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSearchAndFilters(
    BuildContext context, {
    required List<String> allTopics,
    required String? activeTopic,
  }) {
    final tokens = AgpThemeTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _searchController,
          decoration: InputDecoration(
            labelText: 'Search personal memories',
            prefixIcon: const Icon(Icons.search, size: 18),
            suffixIcon: _query.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear search',
                    icon: const Icon(Icons.clear, size: 18),
                    onPressed: () {
                      _searchController.clear();
                      setState(() => _query = '');
                    },
                  ),
          ),
          onChanged: (value) => setState(() => _query = value.trim()),
        ),
        if (allTopics.length > 1) ...[
          SizedBox(height: tokens.spaceSm),
          Wrap(
            spacing: tokens.spaceXs,
            runSpacing: tokens.spaceXs,
            children: [
              FilterChip(
                label: const Text('All'),
                selected: activeTopic == null,
                onSelected: (_) => setState(() => _selectedTopic = null),
              ),
              for (final topic in allTopics)
                FilterChip(
                  label: Text(topic.isEmpty ? 'General' : topic),
                  selected: activeTopic == topic,
                  onSelected: (_) => setState(
                    () => _selectedTopic = activeTopic == topic ? null : topic,
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);
    return Material(
      color: tokens.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.radiusLg),
        side: BorderSide(color: tokens.borderSubtle),
      ),
      child: Padding(
        padding: EdgeInsets.all(tokens.spaceXl),
        child: Column(
          children: [
            const DuoMark(
              key: ValueKey('duo-memory-empty'),
              size: 104,
              pose: DuoPose.waving,
            ),
            SizedBox(height: tokens.spaceMd),
            Text(
              'Nothing saved yet',
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            SizedBox(height: tokens.spaceXs),
            Text(
              "Add a lasting preference here, or tell me in chat when sharing is on. I'll keep it in mind.",
              style: theme.textTheme.bodySmall?.copyWith(
                color: tokens.textSecondary,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

class _MemoryEntryCard extends StatefulWidget {
  const _MemoryEntryCard({
    required this.entry,
    required this.history,
    required this.editing,
    required this.onStartEdit,
    required this.onCancelEdit,
    required this.onSaveEdit,
    required this.onRestore,
    required this.onForget,
  });

  final PersonalMemoryEntry entry;
  final List<PersonalMemoryEntry> history;
  final bool editing;
  final VoidCallback onStartEdit;
  final VoidCallback onCancelEdit;
  final void Function(String statement, String? topic) onSaveEdit;
  final ValueChanged<int> onRestore;
  final ValueChanged<PersonalMemoryEntry> onForget;

  @override
  State<_MemoryEntryCard> createState() => _MemoryEntryCardState();
}

class _MemoryEntryCardState extends State<_MemoryEntryCard> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final TextEditingController _statement = TextEditingController(
    text: widget.entry.statement,
  );
  late final TextEditingController _topic = TextEditingController(
    text: widget.entry.topic ?? '',
  );

  @override
  void didUpdateWidget(covariant _MemoryEntryCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((widget.editing && !oldWidget.editing) ||
        oldWidget.entry.id != widget.entry.id) {
      _statement.text = widget.entry.statement;
      _topic.text = widget.entry.topic ?? '';
    }
  }

  @override
  void dispose() {
    _statement.dispose();
    _topic.dispose();
    super.dispose();
  }

  void _submitEdit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final topic = _topic.text.trim();
    widget.onSaveEdit(_statement.text.trim(), topic.isEmpty ? null : topic);
  }

  String _meta(BuildContext context, PersonalMemoryEntry e) {
    final dates = MaterialLocalizations.of(context);
    return [
      dates.formatMediumDate(e.recordedAt.toLocal()),
      if (e.edited) 'edited',
      if (!e.current) 'replaced',
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);
    final entry = widget.entry;

    if (widget.editing) {
      return DecoratedBox(
        decoration: BoxDecoration(
          color: tokens.surfaceElevated,
          borderRadius: BorderRadius.circular(tokens.radiusLg),
          border: Border.all(color: tokens.accent),
        ),
        child: Padding(
          padding: tokens.cardPadding,
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  controller: _statement,
                  autofocus: true,
                  maxLength: 500,
                  minLines: 2,
                  maxLines: 5,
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
                SizedBox(height: tokens.spaceSm),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: tokens.spaceSm,
                  children: [
                    TextButton(
                      onPressed: widget.onCancelEdit,
                      child: const Text('Cancel'),
                    ),
                    FilledButton(
                      onPressed: _submitEdit,
                      child: const Text('Save changes'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Material(
      color: tokens.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.radiusLg),
        side: BorderSide(color: tokens.borderSubtle),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          tokens.spaceLg,
          tokens.spaceMd,
          tokens.spaceSm,
          tokens.spaceMd,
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
                        style: theme.textTheme.bodyLarge,
                      ),
                      SizedBox(height: tokens.spaceXs),
                      Text(
                        _meta(context, entry),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: tokens.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Edit',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  onPressed: widget.onStartEdit,
                ),
                if (!entry.current)
                  IconButton(
                    tooltip: 'Make current again',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.restore, size: 18),
                    onPressed: () => widget.onRestore(entry.id),
                  ),
                IconButton(
                  tooltip: 'Forget',
                  visualDensity: VisualDensity.compact,
                  color: tokens.danger,
                  icon: const Icon(Icons.delete_outline, size: 18),
                  onPressed: () => widget.onForget(entry),
                ),
              ],
            ),
            if (widget.history.isNotEmpty) ...[
              SizedBox(height: tokens.spaceXs),
              Theme(
                data: theme.copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  childrenPadding: EdgeInsets.zero,
                  title: Text(
                    'Earlier: ${widget.history.length} replaced',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: tokens.textSecondary,
                    ),
                  ),
                  children: [
                    for (final old in widget.history)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          old.statement,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: tokens.textSecondary,
                          ),
                        ),
                        subtitle: Text(_meta(context, old)),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: 'Make current again',
                              visualDensity: VisualDensity.compact,
                              icon: const Icon(Icons.restore, size: 18),
                              onPressed: () => widget.onRestore(old.id),
                            ),
                            IconButton(
                              tooltip: 'Forget',
                              visualDensity: VisualDensity.compact,
                              color: tokens.danger,
                              icon: const Icon(Icons.delete_outline, size: 18),
                              onPressed: () => widget.onForget(old),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
