import 'dart:async';
import 'dart:io';

import 'package:agp_memory/agp_memory.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../../desktop_capture.dart' show DesktopCaptureFailure;
import '../../desktop_controller.dart';
import '../../desktop_media_import.dart';
import '../../desktop_meeting_picker.dart' show meetingDisplayTitle;
import '../../header_transcript_import.dart';
import '../../subtitle_import.dart';
import '../../transcript_limits.dart';
import '../duo/duo_mark.dart';
import '../theme/agp_theme_tokens.dart';

part 'meeting_import_batch.dart';

const _maxImportFiles = 50;

class _ImportHeadsUpConsent extends StatelessWidget {
  const _ImportHeadsUpConsent({
    required this.route,
    required this.transcript,
    required this.value,
    required this.onChanged,
  });

  final String route;
  final String transcript;
  final bool value;
  final ValueChanged<bool?>? onChanged;

  @override
  Widget build(BuildContext context) => CheckboxListTile(
    key: const ValueKey('import-heads-up-consent'),
    dense: true,
    contentPadding: EdgeInsets.zero,
    controlAffinity: ListTileControlAffinity.leading,
    value: value,
    onChanged: onChanged,
    title: Text(
      'Check for Heads Up',
      style: Theme.of(context).textTheme.titleSmall,
    ),
    subtitle: Text('Sends $transcript and speaker names to $route.'),
  );
}

/// Opens the meeting import dialog.
///
/// Accepts pasted text, a batch of transcripts or subtitles, or one audio or
/// video file when [media] is available.
Future<bool?> showMeetingImportDialog(
  BuildContext context,
  DesktopController controller, {
  MeetingMediaImport? media,
  Future<void> Function(String)? onImported,
  String? Function()? headsUpRoute,
  Future<List<XFile>> Function(List<XTypeGroup> groups)? pickFiles,
}) => showDialog<bool>(
  context: context,
  barrierDismissible: false,
  builder: (_) => MeetingImportDialog(
    controller: controller,
    media: media,
    onImported: onImported,
    headsUpRoute: headsUpRoute,
    pickFiles: pickFiles,
  ),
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

/// The import dialog. Public for widget tests; open it with
/// [showMeetingImportDialog].
class MeetingImportDialog extends StatefulWidget {
  const MeetingImportDialog({
    super.key,
    required this.controller,
    this.media,
    this.onImported,
    this.headsUpRoute,
    this.pickFiles,
  });

  final DesktopController controller;

  /// Turns audio and video into meetings; null hides those formats.
  final MeetingMediaImport? media;

  /// Reviews a saved timed transcript with Heads Up. Only called when the
  /// person ticks "Check for Heads Up", which names the model connection.
  final Future<void> Function(String)? onImported;

  /// Where Heads Up would send the transcript (a model route), or null when
  /// Heads Up is off or has no connection. Read when the dialog builds.
  final String? Function()? headsUpRoute;

  /// Replaces the system file picker in tests.
  final Future<List<XFile>> Function(List<XTypeGroup> groups)? pickFiles;

  @override
  State<MeetingImportDialog> createState() => _MeetingImportDialogState();
}

class _MeetingImportDialogState extends State<MeetingImportDialog> {
  DesktopController get controller => widget.controller;
  MeetingMediaImport? get media => widget.media;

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
  String? _headerError;
  List<_BatchImportEntry>? _batch;

  /// Subtitle turns read from the chosen file.
  List<SubtitleTurn>? _subtitles;
  HeaderTranscript? _header;
  bool _headerFromPaste = false;
  ({String title, DateTime date, String startedAt, String timezone})?
  _beforeHeader;

  /// The chosen audio or video file.
  File? _media;
  int? _mediaBytes;

  /// Where an audio import is, while it runs.
  String? _progress;
  MediaImportStage? _stage;

  List<SubtitleTurn>? get _timedTurns => _header?.turns ?? _subtitles;
  bool get _timedOrMedia => _timedTurns != null || _media != null;

  /// Whether the person approved sending this import to Heads Up's model.
  bool _reviewHeadsUp = false;

  String? get _headsUpRoute =>
      widget.onImported == null ? null : widget.headsUpRoute?.call();

  void _reviewIfApproved(String id) {
    if (_reviewHeadsUp && _headsUpRoute != null) {
      unawaited(widget.onImported?.call(id));
    }
  }

  /// Once the audio is saved, transcription runs on without this dialog.
  bool get _backgroundable =>
      _saving && _stage == MediaImportStage.transcribing;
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
        _resetAttachment();
      }
    });
  }

  /// Leaves "Add to current meeting": a new meeting with fresh identities.
  /// Call inside setState.
  void _resetAttachment() {
    _attachToCurrent = false;
    _meetingId.text = newId();
    _attachedMeeting = null;
    _title.clear();
    _selectedDateUtc = DateTime.now().toUtc();
    _startedAt.text = _selectedDateUtc.toIso8601String();
    _timezone.text = 'UTC';
  }

  Future<void> _pickDate() async {
    final combined = await _pickImportDate(
      context,
      _selectedDateUtc,
      useUtc: _header != null,
    );
    if (combined == null || !mounted) return;
    setState(() {
      _selectedDateUtc = combined;
      _startedAt.text = combined.toIso8601String();
    });
  }

  List<XTypeGroup> get _typeGroups => [
    XTypeGroup(
      label: media == null
          ? 'Transcripts and subtitles'
          : 'Transcripts, subtitles, audio and video',
      extensions: [
        ...textImportExtensions,
        ...subtitleImportExtensions,
        if (media != null) ...mediaImportExtensions,
      ],
    ),
  ];

  Future<void> _readFiles() async {
    setState(() {
      _readingFile = true;
      _error = null;
    });
    try {
      final files = await (widget.pickFiles ?? _openFiles)(_typeGroups);
      if (files.isEmpty || !mounted) return;
      if (files.length > _maxImportFiles) {
        throw const FormatException(
          'Choose up to $_maxImportFiles files at a time.',
        );
      }
      if (files.length > 1) {
        final date = DateTime.now().toUtc();
        final entries = [
          for (final file in files) await _BatchImportEntry.read(file, date),
        ];
        if (mounted) setState(() => _batch = entries);
        return;
      }
      final file = files.single;
      final kind = meetingImportKind(file.name);
      String? headerError;
      switch (kind) {
        case MeetingImportKind.text:
          final text = await readTranscript(file.openRead());
          HeaderTranscript? header;
          try {
            header = parseHeaderTranscript(text);
          } on FormatException catch (e) {
            headerError = e.message;
          }
          if (!mounted) return;
          setState(() {
            _resetHeader();
            _subtitles = null;
            _media = null;
            if (header case final parsed?) {
              _applyHeader(parsed, fromPaste: false);
            } else {
              _transcript.text = text;
            }
          });
        case MeetingImportKind.subtitles:
          final turns = await _readSubtitleFile(file);
          if (!mounted) return;
          setState(() {
            _resetHeader();
            _media = null;
            _subtitles = turns;
            if (_attachToCurrent) _resetAttachment();
          });
        case MeetingImportKind.media when media != null:
          final size = await file.length();
          if (!mounted) return;
          setState(() {
            _resetHeader();
            _subtitles = null;
            _media = File(file.path);
            _mediaBytes = size;
            if (_attachToCurrent) _resetAttachment();
          });
        case _:
          throw const FormatException('Duo cannot import this kind of file.');
      }
      setState(() {
        _batch = null;
        _headerError = headerError;
        _loadedFileName = file.name;
        if (_header == null &&
            (_title.text.trim().isEmpty || kind != MeetingImportKind.text)) {
          if (!_attachToCurrent) _title.text = importTitle(file.name);
        }
      });
    } on FormatException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not read the file.');
      }
    } finally {
      if (mounted) setState(() => _readingFile = false);
    }
  }

  static Future<List<XFile>> _openFiles(List<XTypeGroup> groups) =>
      openFiles(acceptedTypeGroups: groups);

  void _clearFile() => setState(() {
    _resetHeader();
    _subtitles = null;
    _media = null;
    _mediaBytes = null;
    _loadedFileName = null;
    _error = null;
    _readPastedHeader();
  });

  void _applyHeader(HeaderTranscript header, {required bool fromPaste}) {
    if (_attachToCurrent) _resetAttachment();
    final previous = _header;
    _beforeHeader ??= (
      title: _title.text,
      date: _selectedDateUtc,
      startedAt: _startedAt.text,
      timezone: _timezone.text,
    );
    if (previous?.title != header.title) _title.text = header.title;
    if (previous?.startedAt != header.startedAt) {
      _selectedDateUtc = header.startedAt;
      _startedAt.text = header.startedAt.toIso8601String();
    }
    if (previous?.timezone != header.timezone) _timezone.text = header.timezone;
    _header = header;
    _headerFromPaste = fromPaste;
  }

  void _resetHeader() {
    if (_beforeHeader case final before?) {
      _title.text = before.title;
      _selectedDateUtc = before.date;
      _startedAt.text = before.startedAt;
      _timezone.text = before.timezone;
    }
    _header = null;
    _headerFromPaste = false;
    _beforeHeader = null;
  }

  void _readPastedHeader() {
    _headerError = null;
    try {
      final header = parseHeaderTranscript(_transcript.text);
      if (header == null) {
        _resetHeader();
      } else {
        _applyHeader(header, fromPaste: true);
      }
    } on FormatException catch (e) {
      _resetHeader();
      _headerError = e.message;
    }
  }

  String get _fileTitle {
    final typed = _title.text.trim();
    return typed.isNotEmpty ? typed : importTitle(_loadedFileName ?? 'Import');
  }

  Future<void> _importSubtitles(List<SubtitleTurn> turns) async {
    final id = newId();
    await controller.importSubtitles(
      meeting: Meeting(
        id: id,
        title: _fileTitle,
        startedAt: _selectedDateUtc,
        timezone: _header?.timezone ?? 'UTC',
      ),
      turns: turns,
    );
    _reviewIfApproved(id);
  }

  Future<void> _importMedia(MeetingMediaImport media, File file) async {
    final id = await media.run(
      file,
      title: _fileTitle,
      onStage: (stage, detail) {
        if (mounted) {
          setState(() {
            _stage = stage;
            _progress = detail;
          });
        }
      },
    );
    await controller.refresh();
    final meeting = controller.meetings.where((m) => m.id == id).firstOrNull;
    if (meeting != null) await controller.selectMeeting(meeting);
    _reviewIfApproved(id);
  }

  Future<void> _submit() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (_timedTurns case final turns?) {
        await _importSubtitles(turns);
        if (mounted) Navigator.pop(context, true);
        return;
      }
      if ((_media, media) case (final file?, final media?)) {
        await _importMedia(media, file);
        if (mounted) Navigator.pop(context, true);
        return;
      }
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
    } on MediaTranscriptionFailure catch (e) {
      if (!mounted) return;
      await controller.refresh();
      setState(() {
        _saving = false;
        _stage = null;
        _progress = null;
        _media = null;
        _loadedFileName = null;
        _error =
            'The audio was saved, but transcription did not finish: '
            '${e.message} Try again from ⋯ → Transcribe a saved recording.';
      });
    } on MediaImportFailure catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _stage = null;
        _progress = null;
        _error = e.message;
      });
    } on DesktopCaptureFailure catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _stage = null;
        _progress = null;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _stage = null;
        _progress = null;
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
    if (_batch case final entries?) {
      return _BatchImportDialog(
        key: ObjectKey(entries),
        entries: entries,
        controller: controller,
        choosing: _readingFile,
        pickerError: _error,
        chooseFiles: _readFiles,
        headsUpRoute: () => _headsUpRoute,
        onImported: widget.onImported,
      );
    }
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);
    final selectedMeeting = controller.selectedMeeting;
    final dateLabel = _importDateLabel(
      context,
      _selectedDateUtc,
      timed: _header != null,
    );

    return PopScope(
      canPop: !_saving || _backgroundable,
      child: AlertDialog(
        title: const Text('Import a meeting'),
        content: SizedBox(
          width: 600,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  media == null
                      ? 'Paste transcript text or choose up to $_maxImportFiles '
                            'transcript or subtitle files (.txt, .srt, .vtt).'
                      : 'Choose up to $_maxImportFiles transcript or subtitle '
                            'files (.txt, .srt, .vtt), or paste transcript text. '
                            'Import audio and video one at a time.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.textSecondary,
                  ),
                ),
                SizedBox(height: tokens.spaceMd),
                if (selectedMeeting != null && !_timedOrMedia) ...[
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
                  onChanged: (_) => setState(() {}),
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
                    if (_media == null)
                      OutlinedButton.icon(
                        onPressed: _saving || _readingFile || _attachToCurrent
                            ? null
                            : _pickDate,
                        icon: const Icon(
                          Icons.calendar_today_outlined,
                          size: 16,
                        ),
                        label: Text('Date: $dateLabel'),
                      ),
                    OutlinedButton.icon(
                      onPressed: _saving || _readingFile ? null : _readFiles,
                      icon: const Icon(Icons.upload_file_outlined, size: 16),
                      label: Text(_readingFile ? 'Reading…' : 'Choose file…'),
                    ),
                    if (_loadedFileName != null)
                      Chip(
                        avatar: Icon(
                          _media != null
                              ? Icons.graphic_eq
                              : _timedTurns != null
                              ? Icons.subtitles_outlined
                              : Icons.description_outlined,
                          size: 16,
                          color: tokens.accent,
                        ),
                        label: Text(
                          _loadedFileName!,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onDeleted:
                            _saving ||
                                _readingFile ||
                                !_timedOrMedia ||
                                _headerFromPaste
                            ? null
                            : _clearFile,
                        deleteButtonTooltipMessage: 'Remove file',
                      ),
                  ],
                ),
                SizedBox(height: tokens.spaceMd),
                if (_timedTurns case final turns?)
                  _SubtitleSummary(
                    turns: turns,
                    timezone: _header?.timezone,
                    local: !(_reviewHeadsUp && _headsUpRoute != null),
                  )
                else if ((_media, media) case (final file?, final media?))
                  _MediaSummary(
                    file: file,
                    bytes: _mediaBytes,
                    media: media,
                    stage: _saving ? _stage : null,
                    progress: _saving ? _progress : null,
                  ),
                if (!_timedOrMedia || _headerFromPaste) ...[
                  if (_headerFromPaste) SizedBox(height: tokens.spaceMd),
                  TextField(
                    key: const ValueKey('import-transcript-text'),
                    controller: _transcript,
                    enabled: !_saving && !_readingFile,
                    onChanged: (_) => setState(_readPastedHeader),
                    minLines: _headerFromPaste ? 3 : 6,
                    maxLines: 12,
                    decoration: const InputDecoration(
                      labelText: 'Transcript text',
                      hintText: 'Paste speaker notes or transcript text here…',
                      alignLabelWithHint: true,
                    ),
                  ),
                ],
                if (!_timedOrMedia) ...[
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
                              labelText: 'Correction reason (required for revision > 1)',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                if (_timedOrMedia && _headsUpRoute != null) ...[
                  SizedBox(height: tokens.spaceSm),
                  _ImportHeadsUpConsent(
                    value: _reviewHeadsUp,
                    onChanged: _saving
                        ? null
                        : (value) =>
                              setState(() => _reviewHeadsUp = value ?? false),
                    transcript: 'the transcript',
                    route: _headsUpRoute!,
                  ),
                ],
                if ((_error ?? _headerError) case final message?) ...[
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
          if (_backgroundable)
            // The saved audio keeps transcribing; the meeting opens when done.
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Continue in background'),
            )
          else
            TextButton(
              onPressed: _saving ? null : () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
          FilledButton(
            onPressed:
                _saving ||
                    _readingFile ||
                    _headerError != null ||
                    (_media != null && media?.engine == null)
                ? null
                : _submit,
            child: Text(
              _saving
                  ? (_media != null ? 'Importing…' : 'Saving…')
                  : _media != null
                  ? 'Import and transcribe'
                  : 'Import',
            ),
          ),
        ],
      ),
    );
  }
}

Future<List<SubtitleTurn>> _readSubtitleFile(XFile file) async {
  if (await file.length() > maxSubtitleBytes) {
    throw const FormatException('The subtitle file is larger than 8 MiB.');
  }
  final turns = subtitleTurns(
    parseSubtitles(decodeSubtitleBytes(await file.readAsBytes())),
  );
  if (turns.isEmpty) {
    throw const FormatException('The subtitle file has no text.');
  }
  return turns;
}

String _importDateLabel(
  BuildContext context,
  DateTime date, {
  bool timed = false,
  bool withYear = false,
}) {
  final l10n = MaterialLocalizations.of(context);
  if (!timed) {
    final local = date.toLocal();
    return withYear
        ? l10n.formatShortDate(local)
        : l10n.formatMediumDate(local);
  }
  final day = l10n.formatShortDate(date);
  final time = l10n.formatTimeOfDay(
    TimeOfDay.fromDateTime(date),
    alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
  );
  return '$day · $time UTC';
}

Future<DateTime?> _pickImportDate(
  BuildContext context,
  DateTime date, {
  required bool useUtc,
}) async {
  final initial = useUtc ? date : date.toLocal();
  final picked = await showDatePicker(
    context: context,
    initialDate: initial,
    firstDate: DateTime(useUtc && initial.year < 2000 ? initial.year : 2000),
    lastDate: useUtc
        ? DateTime(initial.year > 2100 ? initial.year : 2100, 12, 31)
        : DateTime(2100),
  );
  if (picked == null) return null;
  if (useUtc) {
    return DateTime.utc(
      picked.year,
      picked.month,
      picked.day,
      initial.hour,
      initial.minute,
      initial.second,
      initial.millisecond,
      initial.microsecond,
    );
  }
  return DateTime(
    picked.year,
    picked.month,
    picked.day,
    initial.hour,
    initial.minute,
  ).toUtc();
}

String _clock(int ms) {
  final total = ms ~/ 1000;
  final h = total ~/ 3600, m = total % 3600 ~/ 60, sec = total % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(sec)}' : '$m:${two(sec)}';
}

/// A small bordered panel in the dense Settings style.
class _Panel extends StatelessWidget {
  const _Panel({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.surfaceSubtle,
        borderRadius: BorderRadius.circular(tokens.radiusMd),
        border: Border.all(color: tokens.borderSubtle),
      ),
      child: Padding(padding: EdgeInsets.all(tokens.spaceMd), child: child),
    );
  }
}

/// What a subtitle file will become: passages, speakers, length and the
/// first few lines.
class _SubtitleSummary extends StatelessWidget {
  const _SubtitleSummary({
    required this.turns,
    required this.local,
    this.timezone,
  });

  final List<SubtitleTurn> turns;
  final String? timezone;

  /// Whether the import stays on this device (no Heads Up review approved).
  final bool local;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);
    final speakers = subtitleSpeakers(turns);
    final length = turns.fold(
      0,
      (end, turn) => end > turn.endMs ? end : turn.endMs,
    );
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: tokens.textSecondary,
    );
    final unit = timezone == null ? 'passage' : 'turn';
    return _Panel(
      child: Column(
        key: const ValueKey('subtitle-import-summary'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${turns.length} $unit${turns.length == 1 ? '' : 's'}'
            ' · ${_clock(length)} long'
            '${speakers.isEmpty ? '' : ' · ${speakers.length} ${speakers.length == 1 ? 'speaker' : 'speakers'}'}',
            style: theme.textTheme.titleSmall,
          ),
          if (speakers.isNotEmpty) ...[
            SizedBox(height: tokens.spaceXs),
            Text(
              speakers.take(6).join(', ') +
                  (speakers.length > 6
                      ? ' and ${speakers.length - 6} more'
                      : ''),
              style: muted,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
          SizedBox(height: tokens.spaceSm),
          for (final turn in turns.take(3))
            Padding(
              padding: EdgeInsets.only(top: tokens.spaceXs),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 52,
                    child: Text(
                      _clock(turn.startMs),
                      style: muted?.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          if (turn.speaker case final speaker?)
                            TextSpan(
                              text: '$speaker  ',
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          TextSpan(text: turn.text),
                        ],
                      ),
                      style: theme.textTheme.bodySmall,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          SizedBox(height: tokens.spaceSm),
          if (timezone case final zone?) Text('Timezone: $zone', style: muted),
          Text(
            local
                ? 'Times and speakers come from the file. Stays on this device.'
                : 'Times and speakers come from the file.',
            style: muted,
          ),
        ],
      ),
    );
  }
}

/// The chosen audio or video file, the engine that will transcribe it, and
/// progress while it runs.
class _MediaSummary extends StatelessWidget {
  const _MediaSummary({
    required this.file,
    required this.bytes,
    required this.media,
    required this.stage,
    required this.progress,
  });

  final File file;
  final int? bytes;
  final MeetingMediaImport media;
  final MediaImportStage? stage;
  final String? progress;

  static String _size(int bytes) => bytes >= 1 << 30
      ? '${(bytes / (1 << 30)).toStringAsFixed(1)} GB'
      : bytes >= 1 << 20
      ? '${(bytes / (1 << 20)).toStringAsFixed(1)} MB'
      : '${(bytes / 1024).ceil()} KB';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: tokens.textSecondary,
    );
    final engine = media.engine;
    final running = stage != null;
    return _Panel(
      child: Row(
        key: const ValueKey('media-import-summary'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DuoMark(
            size: 40,
            pose: engine == null
                ? DuoPose.notFound
                : running
                ? (stage == MediaImportStage.transcribing
                      ? DuoPose.listening
                      : DuoPose.searching)
                : DuoPose.idle,
            animate: running,
            semanticLabel: running ? 'Importing' : null,
          ),
          SizedBox(width: tokens.spaceMd),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  running
                      ? (stage == MediaImportStage.transcribing
                            ? 'Transcribing'
                            : 'Reading audio')
                      : [
                          'Audio${bytes == null ? '' : ' · ${_size(bytes!)}'}',
                          if (engine != null)
                            'Transcribed by ${media.engineLabel}',
                        ].join(' · '),
                  style: theme.textTheme.titleSmall,
                ),
                SizedBox(height: tokens.spaceXs),
                if (running)
                  Text(
                    progress ?? '',
                    key: const ValueKey('media-import-progress'),
                    style: muted,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  )
                else if (engine == null) ...[
                  Text(
                    'Choose a transcription engine to import audio.',
                    style: muted,
                  ),
                  if (media.onSettings case final open?) ...[
                    SizedBox(height: tokens.spaceSm),
                    OutlinedButton(
                      onPressed: () {
                        Navigator.pop(context, false);
                        open();
                      },
                      child: const Text('Open Connections'),
                    ),
                  ],
                ] else
                  Text(
                    engine.provider.cloud
                        ? 'Duo saves a copy in this workspace, then sends the '
                              'audio to ${media.engineLabel}.'
                        : 'Duo saves a copy in this workspace and transcribes '
                              'it on this device.',
                    style: muted,
                  ),
              ],
            ),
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
