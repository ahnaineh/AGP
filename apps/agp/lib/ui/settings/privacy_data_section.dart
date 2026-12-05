import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../desktop_controller.dart';
import '../../desktop_data_reset.dart';
import '../../desktop_retention.dart';
import '../../desktop_settings_form.dart';
import '../../workspace_store_paths.dart'
    show countWorkspaceRows, hasWorkspaceTable, readWorkspaceStore;
import '../theme/agp_theme_tokens.dart';
import 'settings_kit.dart';

/// Where Duo keeps your data, shown at the top of Settings › Privacy & data.
/// It used to sit in the sidebar footer.
class OnThisDeviceNote extends StatelessWidget {
  const OnThisDeviceNote({super.key});

  static const message =
      'Recordings, transcripts, notes and memory are stored on this '
      'computer. Text is sent to your AI provider only when a feature needs '
      'it, such as answering a question.';

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final style = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: tokens.textSecondary, height: 1.4);
    return Semantics(
      label: 'On this device. $message',
      excludeSemantics: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(
              Icons.lock_outline_rounded,
              size: 15,
              color: tokens.success,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: 'On this device. ',
                    style: TextStyle(
                      color: tokens.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const TextSpan(text: message),
                ],
              ),
              style: style,
            ),
          ),
        ],
      ),
    );
  }
}

class PrivacyDataSection extends StatefulWidget {
  const PrivacyDataSection({
    super.key,
    required this.retention,
    required this.resetWorkspace,
    this.sharing,
    this.screenShare,
  });

  final DesktopRetention retention;
  final Future<void> Function(DataReset) resetWorkspace;

  /// Rows about data sent to AI providers, shown above Reset.
  final Widget? sharing;

  /// The screen sharing switch, shown below storage.
  final Widget? screenShare;

  @override
  State<PrivacyDataSection> createState() => _PrivacyDataSectionState();
}

class _PrivacyDataSectionState extends State<PrivacyDataSection> {
  bool _working = false;
  late final _store = DesktopDataReset(retention.controller.directory);
  late Future<WorkspaceStorage> _storage = _store.storage();

  DesktopRetention get retention => widget.retention;

  Future<void> _change(RetentionPolicy policy) async {
    if (policy == retention.policy) return;
    setState(() => _working = true);
    try {
      final plan = await retention.preview(policy);
      if (!mounted) return;
      final accepted =
          policy == defaultRetention ||
          await showDataConfirmation(
            context,
            title: 'Change retention?',
            description:
                '${_count(plan.meetings.length, 'meeting')} and '
                '${_count(plan.files.files, 'audio file')} '
                '(${formatDataSize(plan.files.bytes)}) will be deleted now. '
                '${_count(plan.keptRecordings.length, 'recording')} will be kept '
                'because some audio has no verified transcription. '
                'This policy also applies to future data.',
            action: 'Apply retention',
          );
      if (accepted && mounted) await retention.apply(policy, plan);
    } catch (failure) {
      if (mounted) {
        showDataError(
          context,
          failure is UnsafeWorkspacePath ? failure.message : retention.error ?? 'Retention could not be changed. Check the workspace and try again.',
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _working = false;
          _storage = _store.storage();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: retention,
    builder: (context, _) {
      final tokens = AgpThemeTokens.of(context);
      final enabled = !_working && !retention.running;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _StorageCard(storage: _storage),
          ?widget.screenShare,
          const SettingsGroupTitle('Retention'),
          SettingsGroup(
            children: [
              _RetentionRow<AudioRetention>(
                title: 'Keep audio recordings',
                description:
                    'Transcripts stay. Audio still being transcribed is kept.',
                selected: retention.policy.audio,
                options: {
                  for (final value in AudioRetention.values) value: value.label,
                },
                onChanged: enabled
                    ? (audio) {
                        if (audio != null) {
                          _change((
                            audio: audio,
                            meetings: retention.policy.meetings,
                          ));
                        }
                      }
                    : null,
              ),
              _RetentionRow<MeetingRetention>(
                title: 'Keep meetings and transcripts',
                description: 'Your own notes are kept.',
                info: 'Deletes the meeting, its transcript and its Heads Up items. Your notes are kept.',
                selected: retention.policy.meetings,
                options: {
                  for (final value in MeetingRetention.values)
                    value: value.label,
                },
                onChanged: enabled
                    ? (meetings) {
                        if (meetings != null) {
                          _change((
                            audio: retention.policy.audio,
                            meetings: meetings,
                          ));
                        }
                      }
                    : null,
              ),
              if (retention.error case final message?)
                SettingsNotice(message, color: tokens.danger),
              if (retention.keptRecordings.isNotEmpty)
                ExpansionTile(
                  dense: true,
                  shape: const Border(),
                  collapsedShape: const Border(),
                  tilePadding: const EdgeInsets.symmetric(horizontal: 14),
                  title: Text(
                    '${retention.keptRecordings.length} recordings kept',
                  ),
                  subtitle: const Text(
                    'Some audio has no verified transcription.',
                  ),
                  children: [
                    for (final date in retention.keptRecordings.values)
                      ListTile(
                        dense: true,
                        title: Text(
                          MaterialLocalizations.of(context)
                              .formatFullDate(date.toLocal()),
                        ),
                        subtitle: Text(
                          TimeOfDay.fromDateTime(date.toLocal())
                              .format(context),
                        ),
                      ),
                  ],
                ),
            ],
          ),
          ?widget.sharing,
          const SettingsGroupTitle('Reset'),
          SettingsGroup(
            children: [
              SettingsRow(
                label: 'Reset and delete data',
                helper: 'Delete specific kinds of data, or erase everything.',
                control: Icon(Icons.chevron_right, color: tokens.textMuted),
                onTap: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => SettingsScroll(
                      maxWidth: 670,
                      child: _ResetPage(
                        controller: retention.controller,
                        resetWorkspace: widget.resetWorkspace,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      );
    },
  );
}

const _storageLabels = {
  StorageCategory.recordings: 'Recordings (audio)',
  StorageCategory.meetings: 'Meetings & transcripts',
  StorageCategory.chat: 'Chat history',
  StorageCategory.notes: 'Notes & memory',
  StorageCategory.models: 'Downloaded models',
  StorageCategory.other: 'Other',
};

class _StorageCard extends StatelessWidget {
  const _StorageCard({required this.storage});
  final Future<WorkspaceStorage> storage;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return FutureBuilder<WorkspaceStorage>(
      future: storage,
      builder: (context, snapshot) {
        final bytes = snapshot.data?.bytes;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SettingsGroupTitle(
              'Storage',
              trailing: Text(
                bytes == null
                    ? (snapshot.hasError
                          ? 'Storage size unavailable'
                          : 'Measuring storage…')
                    : 'Duo is using ${formatDataSize(bytes.values.fold(0, (total, size) => total + size))} on this computer',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: tokens.textSecondary,
                ),
              ),
            ),
            SettingsGroup(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      // Two columns of compact rows when there is room.
                      final columns = constraints.maxWidth >= 520 ? 2 : 1;
                      final width =
                          (constraints.maxWidth - (columns - 1) * 28) / columns;
                      return Wrap(
                        spacing: 28,
                        children: [
                          for (final category in _storageLabels.entries)
                            SizedBox(
                              width: width,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 5,
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        category.value,
                                        style: theme.textTheme.bodyMedium
                                            ?.copyWith(
                                              color: tokens.textPrimary,
                                            ),
                                      ),
                                    ),
                                    Text(
                                      bytes == null
                                          ? '—'
                                          : formatDataSize(
                                              bytes[category.key]!,
                                            ),
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(color: tokens.textMuted),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _RetentionRow<T> extends StatelessWidget {
  const _RetentionRow({
    required this.title,
    required this.description,
    this.info,
    required this.selected,
    required this.options,
    required this.onChanged,
  });

  final String title, description;
  final String? info;
  final T selected;
  final Map<T, String> options;
  final ValueChanged<T?>? onChanged;

  @override
  Widget build(BuildContext context) => SettingsRow(
    label: title,
    helper: description,
    info: info,
    control: SettingsSelect<T>(
      semanticLabel: title,
      width: 180,
      value: selected,
      items: [
        for (final item in options.entries)
          DropdownMenuItem(value: item.key, child: Text(item.value)),
      ],
      onChanged: onChanged,
    ),
  );
}

typedef _ResetCopy = ({
  String title,
  String summary,
  String question,
  String confirm,
});
const _resetCopy = <DataReset, _ResetCopy>{
  DataReset.audio: (
    title: 'Recordings (audio only)',
    summary: 'Delete saved audio and keep your transcripts and notes.',
    question: 'Delete all recordings?',
    confirm: 'Delete recordings',
  ),
  DataReset.meetings: (
    title: 'Meetings & transcripts',
    summary: 'Delete meetings, transcripts and their notes and Heads Up items.',
    question: 'Delete all meetings and transcripts?',
    confirm: 'Delete meetings',
  ),
  DataReset.chat: (
    title: 'Chat history',
    summary: 'Delete your chats and bookmarked answers.',
    question: 'Delete chat history?',
    confirm: 'Delete chat history',
  ),
  DataReset.assistant: (
    title: 'Notes & personal memory',
    summary: 'Delete assistant notes and saved memories while keeping your own notes. Turns off personal memory sharing.',
    question: 'Delete notes and personal memory?',
    confirm: 'Delete notes and memories',
  ),
  DataReset.integrations: (
    title: 'Connections',
    summary: 'Disconnect accounts, forget their tokens and permissions, and remove installed extensions.',
    question: 'Clear connections?',
    confirm: 'Clear connections',
  ),
  DataReset.settings: (
    title: 'Settings',
    summary: 'Restore defaults, remove saved provider connections and keys, and forget remembered permissions.',
    question: 'Reset settings?',
    confirm: 'Reset settings',
  ),
  DataReset.everything: (
    title: 'Erase everything',
    summary: 'Delete all local data, settings and downloaded models.',
    question: 'Erase everything?',
    confirm: 'Erase everything',
  ),
};

typedef _StoredItem = ({int count, String label, int? bytes});
typedef _ResetPreview = ({
  WorkspaceStorage storage,
  Map<DataReset, List<_StoredItem>> items,
});

class _ResetPage extends StatefulWidget {
  const _ResetPage({required this.controller, required this.resetWorkspace});
  final DesktopController controller;
  final Future<void> Function(DataReset) resetWorkspace;

  @override
  State<_ResetPage> createState() => _ResetPageState();
}

class _ResetPageState extends State<_ResetPage> {
  late final _store = DesktopDataReset(widget.controller.directory);
  late Future<_ResetPreview> _preview = _load();
  bool _working = false;

  Future<_ResetPreview> _load() async {
    final c = widget.controller;
    final storage = await _store.storage();
    bool blocked(DataReset action) => storage.blocked.containsKey(action);
    final ids = {
      if (!blocked(DataReset.meetings))
        ...c.meetings.map((meeting) => meeting.id),
      if (!blocked(DataReset.meetings))
        ...readWorkspaceStore(
          c.directory,
          'meeting-notes.sqlite',
          const <String>{},
          (db) => {
            if (hasWorkspaceTable(db, 'captures'))
              for (final row in db.select('SELECT id FROM captures'))
                row['id'] as String,
            if (hasWorkspaceTable(db, 'notes'))
              for (final row in db.select(
                'SELECT DISTINCT meeting_id FROM notes'
                "${hasWorkspaceTable(db, 'deleted_meetings') ? ' WHERE meeting_id NOT IN (SELECT id FROM deleted_meetings)' : ''}",
              ))
                row['meeting_id'] as String,
          },
        ),
    };
    int count(String file, String table, {String? where}) =>
        countWorkspaceRows(c.directory, file, table, where: where);
    final organized = blocked(DataReset.meetings)
        ? 0
        : count('meeting-records-v1.sqlite', 'meetings');

    _StoredItem item(int count, String label, [int? bytes]) =>
        (count: count, label: label, bytes: bytes);

    final items = <DataReset, List<_StoredItem>>{
      DataReset.audio: [
        item(storage.recordings.count, 'recording', storage.recordings.bytes),
      ],
      DataReset.meetings: [
        item(ids.length + organized, 'meeting'),
        item(
          blocked(DataReset.meetings) ? 0 : c.transcriptPassageCount,
          'transcript passage',
        ),
      ],
      DataReset.chat: [
        item(
          blocked(DataReset.chat)
              ? 0
              : c.turns.length +
                    c.turns.where((turn) => turn.answer != null).length,
          'chat message',
        ),
      ],
      DataReset.assistant: [
        if (!blocked(DataReset.assistant)) ...[
          item(
            count('meeting-notes.sqlite', 'notes', where: 'user_written=0'),
            'assistant note',
          ),
          item(
            count(
              'personal-memory.sqlite',
              'memories',
              where: "status='current'",
            ),
            'saved memory',
          ),
        ] else
          item(0, 'assistant note'),
      ],
      DataReset.integrations: [
        item(
          blocked(DataReset.integrations) ? 0 : c.integrations.connectedCount,
          'connected account',
        ),
        item(
          blocked(DataReset.integrations)
              ? 0
              : count('integrations-v1.sqlite3', 'integration_extension'),
          'installed extension',
        ),
      ],
      DataReset.settings: [
        item(storage.reset[DataReset.settings]!.removed.files, 'settings file'),
        item(
          blocked(DataReset.settings) ? 0 : c.providerProfiles.length,
          'saved provider connection',
        ),
      ],
    };
    items[DataReset.everything] = [
      ...items.values.expand((items) => items),
      if (storage.bytes[StorageCategory.models]! > 0)
        item(
          1,
          'set of downloaded models',
          storage.bytes[StorageCategory.models],
        ),
    ];
    return (storage: storage, items: items);
  }

  Future<void> _confirm(DataReset action) async {
    setState(() => _working = true);
    try {
      final preview = await _load();
      if (preview.storage.blocked[action] case final error?) throw error;
      final copy = _resetCopy[action]!;
      final items = preview.items[action]!;
      if (!mounted) return;
      final accepted = await showDataConfirmation(
        context,
        title: copy.question,
        description: copy.summary,
        action: copy.confirm,
        items: [
          for (final item in items)
            if (item.count > 0)
              '${_count(item.count, item.label)}${item.bytes == null ? '' : ' (${formatDataSize(item.bytes!)})'}',
        ],
        requireErase: action == DataReset.everything,
      );
      if (!accepted || !mounted) return;
      final current = await _load();
      if (current.storage.blocked[action] case final error?) throw error;
      if (!listEquals(items, current.items[action]) ||
          preview.storage.reset[action] != current.storage.reset[action]) {
        if (mounted) {
          showDataError(
            context,
            'Workspace data changed. Review the updated counts.',
          );
        }
        return;
      }
      if (mounted) await widget.resetWorkspace(action);
    } catch (error) {
      if (mounted) {
        showDataError(
          context,
          error is UnsafeWorkspacePath ? error.message : 'Finish any active recording or workspace changes and try again.',
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _working = false;
          _preview = _load();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return FutureBuilder<_ResetPreview>(
      future: _preview,
      builder: (context, snapshot) {
        final data = snapshot.data;
        final enabled = !_working && data != null;
        final erase = _resetCopy[DataReset.everything]!;
        final eraseBlocked = data?.storage.blocked[DataReset.everything];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Reset', style: theme.textTheme.titleLarge),
            SizedBox(height: tokens.spaceMd),
            _DataCard(
              child: Column(
                children: [
                  for (final action in DataReset.values)
                    if (action != DataReset.everything) ...[
                      if (action != DataReset.audio) const Divider(),
                      _actionRow(
                        context,
                        action,
                        data,
                        enabled,
                        snapshot.hasError,
                      ),
                    ],
                ],
              ),
            ),
            SizedBox(height: tokens.spaceMd),
            _DataCard(
              key: const ValueKey('reset-danger-zone'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Danger zone',
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                  SizedBox(height: tokens.spaceSm),
                  Text(
                    eraseBlocked?.message ?? erase.summary,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.textSecondary,
                    ),
                  ),
                  SizedBox(height: tokens.spaceMd),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: theme.colorScheme.error,
                    ),
                    onPressed: enabled && eraseBlocked == null
                        ? () => _confirm(DataReset.everything)
                        : null,
                    child: const Text('Erase everything…'),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _actionRow(
    BuildContext context,
    DataReset action,
    _ResetPreview? data,
    bool enabled,
    bool failed,
  ) {
    final tokens = AgpThemeTokens.of(context);
    final copy = _resetCopy[action]!;
    final blocked = data?.storage.blocked[action];
    final stats = action == DataReset.settings || blocked != null
        ? null
        : data == null
        ? (failed ? 'Unavailable' : 'Measuring…')
        : _resetSummary(action, data);
    return InkWell(
      onTap: enabled && blocked == null ? () => _confirm(action) : null,
      borderRadius: BorderRadius.circular(tokens.radiusSm),
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: tokens.spaceSm),
        child: Row(
          children: [
            Expanded(
              child: _RowCopy(
                title: copy.title,
                description: blocked?.message ?? copy.summary,
              ),
            ),
            if (stats != null) ...[
              SizedBox(width: tokens.spaceSm),
              Text(
                stats,
                style: TextStyle(color: tokens.textMuted),
                textAlign: TextAlign.end,
              ),
            ],
            SizedBox(width: tokens.spaceXs),
            Icon(Icons.chevron_right, color: tokens.textMuted),
          ],
        ),
      ),
    );
  }
}

String _resetSummary(DataReset action, _ResetPreview data) {
  final items = data.items[action]!;
  final count = items.first.count;
  final description = switch (action) {
    DataReset.audio => count == 0 ? '' : _count(count, 'recording'),
    DataReset.meetings =>
      count > 0
          ? _count(count, 'meeting')
          : _positiveCounts([(items[1].count, 'transcript passage')]),
    DataReset.chat => count == 0 ? '' : _count(count, 'message'),
    DataReset.assistant => _positiveCounts([
      (count, 'note'),
      (items[1].count, 'saved memory'),
    ]),
    DataReset.integrations => _positiveCounts([
      (count, 'account'),
      (items[1].count, 'extension'),
    ]),
    DataReset.settings || DataReset.everything => '',
  };
  if (description.isEmpty) return 'Empty';
  if (action == DataReset.integrations) return description;
  return '$description · ${formatDataSize(data.storage.reset[action]!.affected.bytes)}';
}

String _positiveCounts(List<(int, String)> counts) => [
  for (final (count, noun) in counts)
    if (count > 0) _count(count, noun),
].join(' · ');

class _RowCopy extends StatelessWidget {
  const _RowCopy({required this.title, required this.description});
  final String title, description;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: theme.textTheme.titleSmall?.copyWith(
            color: tokens.textPrimary,
          ),
        ),
        SizedBox(height: tokens.spaceXs),
        Text(
          description,
          style: theme.textTheme.bodySmall?.copyWith(
            color: tokens.textSecondary,
          ),
        ),
      ],
    );
  }
}

class _DataCard extends StatelessWidget {
  const _DataCard({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    return Material(
      color: tokens.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.radiusLg),
        side: BorderSide(color: tokens.borderSubtle),
      ),
      child: Padding(padding: tokens.cardPadding, child: child),
    );
  }
}

String formatDataSize(int bytes) {
  if (bytes < 1000) return '$bytes B';
  if (bytes < 1000000) return '${(bytes / 1000).toStringAsFixed(1)} KB';
  if (bytes < 1000000000) return '${(bytes / 1000000).toStringAsFixed(1)} MB';
  return '${(bytes / 1000000000).toStringAsFixed(1)} GB';
}

String _count(int count, String item) =>
    '$count ${count == 1
        ? item
        : item == 'saved memory'
        ? 'saved memories'
        : '${item}s'}';

void showDataError(BuildContext context, String message) =>
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));

Future<bool> showDataConfirmation(
  BuildContext context, {
  required String title,
  required String description,
  required String action,
  List<String>? items,
  bool requireErase = false,
}) async {
  var input = '';
  return await showDialog<bool>(
        context: context,
        builder: (context) => StatefulBuilder(
          builder: (context, setState) => AlertDialog(
            title: Text(title),
            scrollable: true,
            content: SizedBox(
              width: 440,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(description),
                  if (items != null) ...[
                    const SizedBox(height: 12),
                    if (items.isEmpty)
                      const Text('Nothing is stored yet.')
                    else
                      for (final label in items)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 3),
                          child: Text('• $label'),
                        ),
                    const SizedBox(height: 12),
                    const Text("This can't be undone."),
                    if (requireErase) ...[
                      const SizedBox(height: 8),
                      const Text(
                        "You'll be signed out of connected accounts, and Duo will restart with an empty workspace.",
                      ),
                    ],
                  ],
                  if (requireErase) ...[
                    const SizedBox(height: 16),
                    TextField(
                      decoration: const InputDecoration(
                        labelText: 'Type erase to confirm',
                      ),
                      onChanged: (value) => setState(() => input = value),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.error,
                  foregroundColor: Theme.of(context).colorScheme.onError,
                ),
                onPressed: !requireErase || input == 'erase'
                    ? () => Navigator.pop(context, true)
                    : null,
                child: Text(action),
              ),
            ],
          ),
        ),
      ) ??
      false;
}
