import 'dart:io';

import 'package:flutter/material.dart';

import '../../desktop_controller.dart';
import '../../desktop_data_reset.dart';
import '../../desktop_meeting_records_controller.dart';
import '../../desktop_retention.dart';
import '../../desktop_settings_form.dart';
import '../theme/agp_theme_tokens.dart';

class PrivacyDataSection extends StatefulWidget {
  const PrivacyDataSection({
    super.key,
    required this.retention,
    required this.resetWorkspace,
  });

  final DesktopRetention retention;
  final Future<void> Function(DataReset) resetWorkspace;

  @override
  State<PrivacyDataSection> createState() => _PrivacyDataSectionState();
}

class _PrivacyDataSectionState extends State<PrivacyDataSection> {
  bool _working = false;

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
                'because transcription is incomplete or needs retry. '
                'This policy also applies to future data.',
            action: 'Apply retention',
          );
      if (accepted && mounted) await retention.apply(policy, plan);
    } catch (_) {
      if (mounted) {
        showDataError(
          context,
          retention.error ?? 'Retention could not be changed. Check the workspace and try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _working = false);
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
          _DataCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Retention',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                SizedBox(height: tokens.spaceSm),
                Text(
                  'AGP checks on startup and hourly. It keeps recordings whose '
                  'transcription is unfinished or needs retry.',
                  style: TextStyle(color: tokens.textSecondary),
                ),
                SizedBox(height: tokens.spaceLg),
                DropdownButtonFormField<AudioRetention>(
                  key: ValueKey((retention.policy.audio, _working)),
                  isExpanded: true,
                  initialValue: retention.policy.audio,
                  decoration: const InputDecoration(
                    labelText: 'Audio retention',
                  ),
                  items: [
                    for (final value in AudioRetention.values)
                      DropdownMenuItem(value: value, child: Text(value.label)),
                  ],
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
                SizedBox(height: tokens.spaceMd),
                DropdownButtonFormField<MeetingRetention>(
                  key: ValueKey((retention.policy.meetings, _working)),
                  isExpanded: true,
                  initialValue: retention.policy.meetings,
                  decoration: const InputDecoration(
                    labelText: 'Transcript and meeting data retention',
                  ),
                  items: [
                    for (final value in MeetingRetention.values)
                      DropdownMenuItem(value: value, child: Text(value.label)),
                  ],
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
                if (retention.error case final message?) ...[
                  SizedBox(height: tokens.spaceSm),
                  Text(message, style: TextStyle(color: tokens.danger)),
                ],
                if (retention.keptRecordings.isNotEmpty)
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: Text(
                      '${retention.keptRecordings.length} recordings kept',
                    ),
                    subtitle: const Text(
                      'Transcription is incomplete or needs retry.',
                    ),
                    children: [
                      for (final date in retention.keptRecordings.values)
                        ListTile(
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
          ),
          SizedBox(height: tokens.spaceMd),
          _DataCard(
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Reset'),
              subtitle: const Text(
                'Review local storage and delete selected data.',
              ),
              trailing: const Icon(Icons.chevron_right),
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
          ),
        ],
      );
    },
  );
}

class _ResetPage extends StatefulWidget {
  const _ResetPage({required this.controller, required this.resetWorkspace});
  final DesktopController controller;
  final Future<void> Function(DataReset) resetWorkspace;

  @override
  State<_ResetPage> createState() => _ResetPageState();
}

class _ResetPageState extends State<_ResetPage> {
  late final _store = DesktopDataReset(widget.controller.directory);
  late Future<Map<DataReset, ResetUsage>> _usage = _store.usage();
  bool _working = false;

  Future<String> _counts(DataReset action) async {
    final c = widget.controller;
    final labels = <String>[];
    if (action == DataReset.meetings || action == DataReset.everything) {
      final ids = {
        ...c.meetings.map((meeting) => meeting.id),
        ...c.notes.meetingIds,
      };
      final organizer = DesktopMeetingRecordsController(
        workspace: c.directory,
        inspectMedia: () async => null,
      );
      final organized = await File(organizer.databasePath).exists()
          ? (await organizer.meetingIds()).length
          : 0;
      final passages = await c.memory.liveMeetingSourceCount();
      labels.add(
        '${_count(ids.length, 'archive meeting')}, '
        '${_count(organized, 'organized meeting')}, '
        '${_count(passages, 'transcript and source record')}',
      );
    }
    if (action == DataReset.chat || action == DataReset.everything) {
      labels.add('${c.turns.length} chat turns');
    }
    if (action == DataReset.assistant || action == DataReset.everything) {
      labels.add(
        '${c.notes.assistantNoteCount} assistant notes, '
        '${c.personalMemory.entries().length} personal memory entries',
      );
    }
    if (action == DataReset.integrations || action == DataReset.everything) {
      labels.add(
        '${c.integrations.connectedCount} connected accounts, '
        '${_count(c.integrations.extensionCount, 'installed extension')}',
      );
    }
    if (action.clearsProviderKeys) {
      labels.add('${c.providerProfiles.length} provider profiles');
    }
    return labels.isEmpty ? '' : '${labels.join('\n')}\n\n';
  }

  Future<void> _confirm(DataReset action) async {
    setState(() => _working = true);
    try {
      final counts = await _counts(action);
      final stats = (await _store.usage())[action]!;
      final audio = action == DataReset.audio || action == DataReset.everything
          ? '${_count(stats.audio.files, 'WAV or partial file')} '
                '(${formatDataSize(stats.audio.bytes)})\n'
          : '';
      if (!mounted) return;
      final accepted = await showDataConfirmation(
        context,
        title: action.label,
        description:
            '${action.description}\n\n'
            '$audio$counts${_count(stats.removed.files, 'file')} will be removed '
            '(${formatDataSize(stats.removed.bytes)}). '
            'Affected stores use ${formatDataSize(stats.affected.bytes)} on disk. '
            'AGP will reopen the workspace and end session-only connections.',
        action: action == DataReset.settings ? 'Reset settings' : action.label,
        requireErase: action == DataReset.everything,
      );
      if (!accepted || !mounted) return;
      if (counts != await _counts(action) ||
          stats != (await _store.usage())[action]) {
        if (mounted) {
          showDataError(
            context,
            'Workspace data changed. Review the updated counts.',
          );
        }
        return;
      }
      if (mounted) await widget.resetWorkspace(action);
    } catch (_) {
      if (mounted) {
        showDataError(
          context,
          'Finish any active recording or workspace changes and try again.',
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _working = false;
          _usage = _store.usage();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Reset', style: Theme.of(context).textTheme.titleLarge),
        SizedBox(height: tokens.spaceSm),
        Text(
          'Usage shows the size of affected local stores. Shared databases may '
          'keep their allocated space after rows are removed.',
          style: TextStyle(color: tokens.textSecondary),
        ),
        SizedBox(height: tokens.spaceMd),
        FutureBuilder<Map<DataReset, ResetUsage>>(
          future: _usage,
          builder: (context, snapshot) => _DataCard(
            child: Column(
              children: [
                for (final action in DataReset.values) ...[
                  if (action != DataReset.values.first) const Divider(),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      action.label,
                      style: action == DataReset.everything
                          ? TextStyle(color: tokens.danger)
                          : null,
                    ),
                    subtitle: Text(
                      '${action.description}\n'
                      '${_usageLabel(snapshot, action)}',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    enabled: !_working && snapshot.hasData,
                    onTap: () => _confirm(action),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

String _usageLabel(
  AsyncSnapshot<Map<DataReset, ResetUsage>> snapshot,
  DataReset action,
) {
  final usage = snapshot.data?[action];
  if (usage == null) {
    return snapshot.hasError
        ? 'Storage size unavailable'
        : 'Measuring storage…';
  }
  return '${formatDataSize(usage.affected.bytes)} · ${usage.affected.files} local files';
}

class _DataCard extends StatelessWidget {
  const _DataCard({required this.child});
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
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KiB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MiB';
}

String _count(int count, String item) => '$count $item${count == 1 ? '' : 's'}';

void showDataError(BuildContext context, String message) =>
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));

Future<bool> showDataConfirmation(
  BuildContext context, {
  required String title,
  required String description,
  required String action,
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
