import 'package:agp_memory/agp_memory.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../../desktop_controller.dart';
import '../../desktop_meeting_picker.dart' show meetingDisplayTitle;
import '../../transcript_limits.dart';
import '../theme/agp_theme_tokens.dart';

/// Opens the streamlined transcript import dialog.
///
/// Keeps primary inputs clean (`Meeting title`, optional date, `Transcript text`,
/// and `.txt` file picker) while tucking explicit UUIDs, ISO timestamps, and
/// revision fields behind a collapsed disclosure.
Future<bool?> showMeetingImportDialog(
  BuildContext context,
  DesktopController controller,
) => showDialog<bool>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _MeetingImportDialog(controller: controller),
);

/// Opens the themed transcript revision editor dialog.
Future<({String text, String reason})?> showMeetingEditDialog(
  BuildContext context,
  SourceInput source,
) => showDialog<({String text, String reason})>(
  context: context,
  builder: (_) => _MeetingEditDialog(source: source),
);

/// Confirms deletion of a single transcript segment/source.
Future<bool?> showDeleteTranscriptDialog(BuildContext context) {
  final tokens = AgpThemeTokens.of(context);
  return showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Delete transcript text?'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Text(
          'This removes this text and its earlier revisions from the archive. '
          'Citations to it will no longer open. Saved audio and notes stay available. '
          'The meeting account will need repair if it used this text.',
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
          child: const Text('Delete text'),
        ),
      ],
    ),
  );
}

/// Confirms permanent deletion of an entire meeting and its associated data.
Future<bool?> showDeleteMeetingDialog(
  BuildContext context, {
  required String meetingTitle,
}) {
  final tokens = AgpThemeTokens.of(context);
  return showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Permanently delete meeting?'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Text(
          'Delete “$meetingTitle” and its saved audio, transcript revisions, '
          'notes, and derived meeting summaries. Citations to these records '
          'will stop opening. Your chat and other meetings are kept. Audio '
          'assigned to another meeting in the recording organizer stays there.',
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
          child: const Text('Delete meeting'),
        ),
      ],
    ),
  );
}

class _MeetingImportDialog extends StatefulWidget {
  const _MeetingImportDialog({required this.controller});

  final DesktopController controller;

  @override
  State<_MeetingImportDialog> createState() => _MeetingImportDialogState();
}

class _MeetingImportDialogState extends State<_MeetingImportDialog> {
  DesktopController get controller => widget.controller;

  late final TextEditingController _meetingId;
  late final TextEditingController _title;
  Meeting? _attachedMeeting;
  late final TextEditingController _startedAt;
  late final TextEditingController _timezone;
  late final TextEditingController _sourceId;
  late final TextEditingController _revision;
  late final TextEditingController _reason;
  late final TextEditingController _transcript;

  bool _attachToCurrent = false;
  bool _readingFile = false;
  bool _saving = false;
  String? _loadedFileName;
  String? _error;
  late DateTime _selectedDateUtc;

  @override
  void initState() {
    super.initState();
    _selectedDateUtc = DateTime.now().toUtc();
    _meetingId = TextEditingController(text: newId());
    _title = TextEditingController();
    _startedAt = TextEditingController(
      text: _selectedDateUtc.toIso8601String(),
    );
    _timezone = TextEditingController(text: 'UTC');
    _sourceId = TextEditingController(text: newId());
    _revision = TextEditingController(text: '1');
    _reason = TextEditingController();
    _transcript = TextEditingController();
  }

  @override
  void dispose() {
    _meetingId.dispose();
    _title.dispose();
    _startedAt.dispose();
    _timezone.dispose();
    _sourceId.dispose();
    _revision.dispose();
    _reason.dispose();
    _transcript.dispose();
    super.dispose();
  }

  void _toggleAttachToCurrent(bool value) {
    final current = controller.selectedMeeting;
    if (value && current == null) return;
    setState(() {
      _attachToCurrent = value;
      _error = null;
      if (value && current != null) {
        _meetingId.text = current.id;
        // Show the display title, but keep the stored one for the import.
        _attachedMeeting = current;
        _title.text = meetingDisplayTitle(context, current);
        _selectedDateUtc = current.startedAt.toUtc();
        _startedAt.text = _selectedDateUtc.toIso8601String();
        _timezone.text = current.timezone;
      } else {
        _meetingId.text = newId();
        _attachedMeeting = null;
        _title.clear();
        _selectedDateUtc = DateTime.now().toUtc();
        _startedAt.text = _selectedDateUtc.toIso8601String();
        _timezone.text = 'UTC';
      }
    });
  }

  Future<void> _pickDate() async {
    final initial = _selectedDateUtc.toLocal();
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked == null || !mounted) return;
    final combined = DateTime(
      picked.year,
      picked.month,
      picked.day,
      initial.hour,
      initial.minute,
    ).toUtc();
    setState(() {
      _selectedDateUtc = combined;
      _startedAt.text = combined.toIso8601String();
    });
  }

  Future<void> _readFile() async {
    setState(() {
      _readingFile = true;
      _error = null;
    });
    try {
      final file = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(label: 'UTF-8 transcript', extensions: ['txt']),
        ],
      );
      if (file == null || !mounted) return;
      final text = await readTranscript(file.openRead());
      if (!mounted) return;
      setState(() {
        _transcript.text = text;
        _loadedFileName = file.name;
        if (_title.text.trim().isEmpty && file.name.isNotEmpty) {
          final base = file.name.replaceFirst(
            RegExp(r'\.txt$', caseSensitive: false),
            '',
          );
          if (base.trim().isNotEmpty) _title.text = base.trim();
        }
      });
    } on FormatException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not read the transcript file.');
      }
    } finally {
      if (mounted) setState(() => _readingFile = false);
    }
  }

  Future<void> _submit() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final timestamp = _startedAt.text.trim();
      if (!timestamp.endsWith('Z') &&
          (timestamp.length < 6 ||
              !isUtcOffset(timestamp.substring(timestamp.length - 6)))) {
        throw ArgumentError('Include Z or a UTC offset.');
      }
      final parsedRevision = int.tryParse(_revision.text.trim());
      if (parsedRevision == null || parsedRevision < 1) {
        throw ArgumentError('Enter a revision number of 1 or higher.');
      }
      await controller.importTranscript(
        meeting:
            _attachedMeeting ??
            Meeting(
              id: _meetingId.text.trim(),
              title: _title.text.trim(),
              startedAt: DateTime.parse(timestamp).toUtc(),
              timezone: _timezone.text.trim(),
            ),
        sourceId: _sourceId.text.trim(),
        revision: parsedRevision,
        text: _transcript.text,
        reason: _reason.text.trim(),
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e is ArgumentError
            ? e.message.toString()
            : e is MemoryException
            ? 'Import rejected: ${e.code}. Check identities, revision and metadata.'
            : 'Import failed. Check fields and local disk.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);
    final localizations = MaterialLocalizations.of(context);
    final selectedMeeting = controller.selectedMeeting;
    final dateLabel = localizations.formatMediumDate(
      _selectedDateUtc.toLocal(),
    );

    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        title: const Text('Import transcript text'),
        content: SizedBox(
          width: 600,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Paste transcript text or load a UTF-8 .txt file up to '
                  '$transcriptSizeLabel. Everything stays on this device.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.textSecondary,
                  ),
                ),
                SizedBox(height: tokens.spaceMd),
                if (selectedMeeting != null) ...[
                  Material(
                    color: tokens.surfaceSubtle,
                    clipBehavior: Clip.antiAlias,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(tokens.radiusMd),
                      side: BorderSide(color: tokens.borderSubtle),
                    ),
                    child: SwitchListTile(
                      dense: true,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: tokens.spaceMd,
                      ),
                      title: Text(
                        'Add to current meeting',
                        style: theme.textTheme.titleSmall,
                      ),
                      subtitle: Text(
                        meetingDisplayTitle(context, selectedMeeting),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      value: _attachToCurrent,
                      onChanged: _saving || _readingFile
                          ? null
                          : _toggleAttachToCurrent,
                    ),
                  ),
                  SizedBox(height: tokens.spaceMd),
                ],
                TextField(
                  controller: _title,
                  enabled: !_saving && !_readingFile && !_attachToCurrent,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: 'Meeting title',
                    hintText: 'e.g. Q3 Product Planning',
                  ),
                ),
                SizedBox(height: tokens.spaceMd),
                Wrap(
                  spacing: tokens.spaceSm,
                  runSpacing: tokens.spaceSm,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _saving || _readingFile || _attachToCurrent
                          ? null
                          : _pickDate,
                      icon: const Icon(Icons.calendar_today_outlined, size: 16),
                      label: Text('Date: $dateLabel'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _saving || _readingFile ? null : _readFile,
                      icon: const Icon(Icons.upload_file_outlined, size: 16),
                      label: Text(_readingFile ? 'Reading…' : 'Read .txt file'),
                    ),
                    if (_loadedFileName != null)
                      Chip(
                        avatar: Icon(
                          Icons.description_outlined,
                          size: 16,
                          color: tokens.accent,
                        ),
                        label: Text(
                          _loadedFileName!,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                ),
                SizedBox(height: tokens.spaceMd),
                TextField(
                  controller: _transcript,
                  enabled: !_saving && !_readingFile,
                  minLines: 6,
                  maxLines: 12,
                  decoration: const InputDecoration(
                    labelText: 'Transcript text',
                    hintText: 'Paste speaker notes or transcript text here…',
                    alignLabelWithHint: true,
                  ),
                ),
                SizedBox(height: tokens.spaceSm),
                Material(
                  color: tokens.surfaceSubtle.withValues(alpha: 0.6),
                  clipBehavior: Clip.antiAlias,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(tokens.radiusMd),
                    side: BorderSide(color: tokens.borderSubtle),
                  ),
                  child: Theme(
                    data: theme.copyWith(dividerColor: Colors.transparent),
                    child: ExpansionTile(
                      tilePadding: EdgeInsets.symmetric(
                        horizontal: tokens.spaceMd,
                      ),
                      childrenPadding: EdgeInsets.fromLTRB(
                        tokens.spaceMd,
                        0,
                        tokens.spaceMd,
                        tokens.spaceMd,
                      ),
                      title: Text(
                        'Advanced identities & revision',
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: tokens.textSecondary,
                        ),
                      ),
                      children: [
                        Text(
                          'Corrections reuse the source ID and increment its '
                          'revision; meeting metadata is immutable.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: tokens.textMuted,
                          ),
                        ),
                        SizedBox(height: tokens.spaceMd),
                        TextField(
                          controller: _meetingId,
                          enabled: !_saving && !_readingFile,
                          decoration: const InputDecoration(
                            labelText: 'Meeting ID',
                          ),
                        ),
                        SizedBox(height: tokens.spaceSm),
                        TextField(
                          controller: _startedAt,
                          enabled: !_saving && !_readingFile,
                          decoration: const InputDecoration(
                            labelText:
                                'Started at (ISO 8601, with Z or offset)',
                          ),
                        ),
                        SizedBox(height: tokens.spaceSm),
                        TextField(
                          controller: _timezone,
                          enabled: !_saving && !_readingFile,
                          decoration: const InputDecoration(
                            labelText: 'Timezone label',
                          ),
                        ),
                        SizedBox(height: tokens.spaceSm),
                        TextField(
                          controller: _sourceId,
                          enabled: !_saving && !_readingFile,
                          decoration: const InputDecoration(
                            labelText: 'Source ID',
                          ),
                        ),
                        SizedBox(height: tokens.spaceSm),
                        TextField(
                          controller: _revision,
                          enabled: !_saving && !_readingFile,
                          decoration: const InputDecoration(
                            labelText: 'Revision',
                          ),
                        ),
                        SizedBox(height: tokens.spaceSm),
                        TextField(
                          controller: _reason,
                          enabled: !_saving && !_readingFile,
                          decoration: const InputDecoration(
                            labelText:
                                'Correction reason (required for revision > 1)',
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (_error case final message?) ...[
                  SizedBox(height: tokens.spaceMd),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: tokens.dangerSoft,
                      borderRadius: BorderRadius.circular(tokens.radiusSm),
                      border: Border.all(
                        color: tokens.danger.withValues(alpha: 0.4),
                      ),
                    ),
                    child: Padding(
                      padding: EdgeInsets.all(tokens.spaceSm),
                      child: Text(
                        message,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: tokens.danger,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: _saving || _readingFile ? null : _submit,
            child: Text(_saving ? 'Saving…' : 'Import'),
          ),
        ],
      ),
    );
  }
}

class _MeetingEditDialog extends StatefulWidget {
  const _MeetingEditDialog({required this.source});

  final SourceInput source;

  @override
  State<_MeetingEditDialog> createState() => _MeetingEditDialogState();
}

class _MeetingEditDialogState extends State<_MeetingEditDialog> {
  late final TextEditingController _text = TextEditingController(
    text: widget.source.content,
  );
  final TextEditingController _reason = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    return AlertDialog(
      title: const Text('Edit transcript text'),
      scrollable: true,
      content: SizedBox(
        width: 600,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Saves a new transcript revision while preserving prior revision history.',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: tokens.textSecondary),
            ),
            SizedBox(height: tokens.spaceMd),
            TextField(
              autofocus: true,
              controller: _text,
              minLines: 5,
              maxLines: 12,
              decoration: const InputDecoration(
                labelText: 'Transcript text',
                alignLabelWithHint: true,
              ),
            ),
            SizedBox(height: tokens.spaceMd),
            TextField(
              controller: _reason,
              maxLength: 500,
              decoration: const InputDecoration(
                labelText: 'Correction reason',
                hintText: 'Why was this transcript corrected?',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        ListenableBuilder(
          listenable: Listenable.merge([_text, _reason]),
          builder: (context, _) {
            final valid =
                _text.text.trim().isNotEmpty &&
                _reason.text.trim().isNotEmpty &&
                _text.text != widget.source.content &&
                transcriptFits(_text.text);
            return FilledButton(
              onPressed: valid
                  ? () => Navigator.pop(context, (
                      text: _text.text,
                      reason: _reason.text,
                    ))
                  : null,
              child: const Text('Save revision'),
            );
          },
        ),
      ],
    );
  }
}
