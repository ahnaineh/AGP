import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';

import 'desktop_evidence.dart';
import 'desktop_note_suggestion_dialog.dart';
import 'desktop_note_suggestions.dart';
import 'desktop_notes.dart';
import 'ui/theme/agp_theme_tokens.dart';

Future<void> showMeetingNotes(
  BuildContext context,
  DesktopNotes notes, {
  required MemoryStore memory,
  String? meetingId,
  String? noteId,
  String? title,
  DesktopNoteSuggestions? suggestions,
  RecordingNoteAnchor? Function(String)? markNow,
  SourceRef? selectedPassage,
}) => showDialog<void>(
  context: context,
  builder: (_) => _MeetingNotesDialog(
    notes,
    memory,
    meetingId,
    title,
    noteId,
    suggestions,
    markNow,
    selectedPassage,
  ),
);

class _MeetingNotesDialog extends StatefulWidget {
  const _MeetingNotesDialog(
    this.notes,
    this.memory,
    this.meetingId,
    this.title,
    this.noteId,
    this.suggestions,
    this.markNow,
    this.selectedPassage,
  );
  final DesktopNotes notes;
  final MemoryStore memory;
  final String? meetingId, title, noteId;
  final DesktopNoteSuggestions? suggestions;
  final RecordingNoteAnchor? Function(String)? markNow;
  final SourceRef? selectedPassage;

  @override
  State<_MeetingNotesDialog> createState() => _MeetingNotesDialogState();
}

class _MeetingNotesDialogState extends State<_MeetingNotesDialog> {
  final editor = TextEditingController();
  String? selected;
  String? editing;
  String? error;
  RecordingNoteAnchor? draftAnchor;
  bool draftStarted = false;
  bool attachPassage = false;
  late final bool _standalone;

  @override
  void initState() {
    super.initState();
    selected = widget.meetingId ?? widget.notes.captures.firstOrNull?.id;
    _standalone = widget.notes.standaloneNoteTitles.containsKey(selected);
    widget.suggestions?.addListener(_suggestionsChanged);
  }

  @override
  void dispose() {
    widget.suggestions?.removeListener(_suggestionsChanged);
    editor.dispose();
    super.dispose();
  }

  void _suggestionsChanged() {
    if (mounted) setState(() {});
  }

  void save() {
    final meeting = selected;
    if (meeting == null) return;
    NoteLink? submitted;
    setState(() {
      try {
        final id = editing ?? DesktopNotes.newUserId();
        if (editing != null) {
          widget.notes.edit(meeting, id, editor.text);
        } else {
          widget.notes.addUser(
            meeting,
            id,
            editor.text,
            anchor: draftAnchor,
            passage: draftAnchor == null && attachPassage
                ? widget.selectedPassage
                : null,
          );
        }
        submitted = (meetingId: meeting, noteId: id);
        editor.clear();
        editing = null;
        draftAnchor = null;
        draftStarted = false;
        attachPassage = false;
        error = null;
      } on ArgumentError {
        error = 'Enter a note of 1–$maxMeetingNoteLength characters.';
      } catch (_) {
        error = 'Could not save the note. Check local storage and retry.';
      }
    });
    if (submitted case final link?) widget.suggestions?.submitted(link);
  }

  Future<void> openPassage(SourceRef ref) async {
    String text;
    try {
      final result = await readSavedExcerpt(widget.memory, ref);
      text = result.excerpt.text;
      if (result.newerRevision) {
        text = 'A newer transcript revision is available.\n\n$text';
      }
    } catch (_) {
      text = 'The cited transcript passage is unavailable.';
    }
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) {
        final tokens = AgpThemeTokens.of(context);
        final theme = Theme.of(context);
        return AlertDialog(
          title: const Text('Cited transcript passage'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: tokens.surfaceSubtle,
                  borderRadius: BorderRadius.circular(tokens.radiusMd),
                  border: Border.all(color: tokens.borderSubtle),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(tokens.radiusMd - 1),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border(
                        left: BorderSide(color: tokens.accent, width: 3),
                      ),
                    ),
                    child: Padding(
                      padding: EdgeInsets.all(tokens.spaceMd),
                      child: SelectableText(
                        text,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: tokens.textPrimary,
                          height: 1.5,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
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

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final captures = widget.notes.captures;
    final showEditor = editing != null || !_standalone;
    final notes = selected == null
        ? <MeetingNote>[]
        : widget.notes.list(selected!);
    final focus = notes.where((note) => note.id == widget.noteId).firstOrNull;
    if (focus != null) {
      notes.remove(focus);
      notes.insert(0, focus);
    }
    return AlertDialog(
      title: Text(widget.title ?? 'Recording notes'),
      content: SizedBox(
        width: 520,
        child: selected == null
            ? DecoratedBox(
                decoration: BoxDecoration(
                  color: tokens.surfaceSubtle,
                  borderRadius: BorderRadius.circular(tokens.radiusMd),
                  border: Border.all(color: tokens.borderSubtle),
                ),
                child: Padding(
                  padding: EdgeInsets.all(tokens.spaceMd),
                  child: Text(
                    'No recordings yet.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: tokens.textMuted,
                    ),
                  ),
                ),
              )
            : SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (widget.meetingId == null) ...[
                      DropdownButtonFormField<String>(
                        key: ValueKey(selected),
                        initialValue: selected,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Recording',
                        ),
                        items: [
                          for (final capture in captures)
                            DropdownMenuItem(
                              value: capture.id,
                              child: Text(
                                formatRecordingTime(context, capture.startedAt),
                              ),
                            ),
                        ],
                        onChanged: (id) => setState(() {
                          selected = id;
                          editor.clear();
                          editing = null;
                          draftAnchor = null;
                          draftStarted = false;
                          attachPassage = false;
                          error = null;
                        }),
                      ),
                      SizedBox(height: tokens.spaceMd),
                    ],
                    if (showEditor) ...[
                      TextField(
                        controller: editor,
                        onChanged: (text) {
                          if (editing != null || draftStarted || text.isEmpty) {
                            return;
                          }
                          setState(() {
                            draftStarted = true;
                            draftAnchor = widget.markNow?.call(selected!);
                          });
                        },
                        decoration: InputDecoration(
                          labelText: editing == null
                              ? 'Add a meeting note'
                              : 'Edit meeting note',
                          errorText: error,
                        ),
                        minLines: 2,
                        maxLines: 5,
                        maxLength: maxMeetingNoteLength,
                      ),
                      if (editing == null && draftAnchor != null)
                        Padding(
                          padding: EdgeInsets.only(bottom: tokens.spaceSm),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: tokens.infoSoft,
                                borderRadius: BorderRadius.circular(
                                  tokens.radiusSm,
                                ),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.schedule,
                                      size: 13,
                                      color: tokens.info,
                                    ),
                                    const SizedBox(width: 5),
                                    Text(
                                      'Recording time attached.',
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(color: tokens.info),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      if (editing == null &&
                          draftAnchor == null &&
                          widget.selectedPassage != null)
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          title: Text(
                            'Attach selected transcript segment',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: tokens.textPrimary,
                            ),
                          ),
                          value: attachPassage,
                          onChanged: (value) =>
                              setState(() => attachPassage = value ?? false),
                        ),
                      Wrap(
                        alignment: WrapAlignment.end,
                        spacing: tokens.spaceSm,
                        runSpacing: tokens.spaceXs,
                        children: [
                          if (editing != null)
                            TextButton(
                              onPressed: () => setState(() {
                                editing = null;
                                editor.clear();
                                draftStarted = false;
                                draftAnchor = null;
                                attachPassage = false;
                                error = null;
                              }),
                              child: const Text('Cancel edit'),
                            ),
                          FilledButton(
                            onPressed: save,
                            child: Text(
                              editing == null ? 'Save note' : 'Save edit',
                            ),
                          ),
                        ],
                      ),
                    ],
                    SizedBox(height: tokens.spaceMd),
                    Material(
                      color: tokens.surfaceSubtle,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(tokens.radiusMd),
                        side: BorderSide(color: tokens.borderSubtle),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: ExpansionTile(
                        key: ValueKey((selected, notes.isNotEmpty)),
                        shape: const Border(),
                        collapsedShape: const Border(),
                        tilePadding: EdgeInsets.symmetric(
                          horizontal: tokens.spaceMd,
                        ),
                        childrenPadding: EdgeInsets.fromLTRB(
                          tokens.spaceSm + 2,
                          0,
                          tokens.spaceSm + 2,
                          tokens.spaceSm + 2,
                        ),
                        title: Text(
                          'Prior notes (${notes.length})',
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: tokens.textPrimary,
                          ),
                        ),
                        initiallyExpanded: notes.isNotEmpty,
                        children: [
                          for (final note in notes)
                            Padding(
                              padding: EdgeInsets.only(bottom: tokens.spaceSm),
                              child: Material(
                                color: note.id == widget.noteId
                                    ? tokens.surfaceSelected
                                    : tokens.surface,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(
                                    tokens.radiusMd,
                                  ),
                                  side: BorderSide(
                                    color: note.id == widget.noteId
                                        ? tokens.accent
                                        : tokens.borderSubtle,
                                  ),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: ListTile(
                                  selected: note.id == widget.noteId,
                                  contentPadding: EdgeInsets.fromLTRB(
                                    tokens.spaceMd,
                                    tokens.spaceXs,
                                    tokens.spaceXs,
                                    tokens.spaceXs,
                                  ),
                                  title: SelectableText(
                                    note.text,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: tokens.textPrimary,
                                    ),
                                  ),
                                  subtitle: Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          note.label,
                                          style: theme.textTheme.labelSmall
                                              ?.copyWith(
                                                color: tokens.textMuted,
                                              ),
                                        ),
                                        if (widget.suggestions?.status(
                                              note.link,
                                            )
                                            case final status?)
                                          Padding(
                                            padding: const EdgeInsets.only(
                                              top: 2,
                                            ),
                                            child: Text(
                                              status,
                                              style: theme.textTheme.labelSmall
                                                  ?.copyWith(
                                                    color: tokens.accent,
                                                  ),
                                            ),
                                          ),
                                        if (note.id == widget.noteId)
                                          SelectableText(
                                            'Note ID ${note.id}',
                                            style: theme.textTheme.labelSmall
                                                ?.copyWith(
                                                  color: tokens.textMuted,
                                                ),
                                          ),
                                        if (note.correctedAt
                                            case final correctedAt?)
                                          Text(
                                            'Corrected by you in chat · ${formatRecordingTime(context, correctedAt)}',
                                            style: theme.textTheme.labelSmall
                                                ?.copyWith(color: tokens.info),
                                          ),
                                        Wrap(
                                          spacing: 4,
                                          runSpacing: 2,
                                          children: [
                                            if (note.citation case final ref?)
                                              TextButton(
                                                onPressed: () =>
                                                    openPassage(ref),
                                                child: const Text(
                                                  'Open cited passage',
                                                ),
                                              ),
                                            for (final ref
                                                in widget.notes
                                                    .suggestionContext(note))
                                              TextButton(
                                                onPressed: () =>
                                                    openPassage(ref),
                                                child: const Text(
                                                  'Open accepted transcript context',
                                                ),
                                              ),
                                            if (widget.suggestions
                                                case final suggestions?
                                                when note.author == 'user')
                                              TextButton(
                                                style: TextButton.styleFrom(
                                                  foregroundColor:
                                                      tokens.accent,
                                                ),
                                                onPressed: () async {
                                                  await showNoteSuggestion(
                                                    context,
                                                    suggestions,
                                                    note.link,
                                                  );
                                                  if (mounted) setState(() {});
                                                },
                                                child: Text(
                                                  suggestions.ready(
                                                            note.link,
                                                          ) !=
                                                          null
                                                      ? 'Review suggestion…'
                                                      : 'Review wording…',
                                                ),
                                              ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                  trailing: IconButton(
                                    tooltip: 'Edit note',
                                    icon: const Icon(
                                      Icons.edit_outlined,
                                      size: 18,
                                    ),
                                    onPressed: () => setState(() {
                                      editing = note.id;
                                      editor.text = note.text;
                                      draftStarted = false;
                                      draftAnchor = null;
                                      attachPassage = false;
                                      error = null;
                                    }),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

/// Formats [time] in local time. [offset] adds the UTC offset, which tells
/// apart the repeated hour when clocks go back.
String formatRecordingTime(
  BuildContext context,
  DateTime time, {
  bool offset = false,
}) {
  final local = time.toLocal();
  final settings = MaterialLocalizations.of(context);
  final text =
      '${settings.formatMediumDate(local)}, ${settings.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
  if (!offset) return text;
  final minutes = local.timeZoneOffset.inMinutes;
  String two(int value) => value.toString().padLeft(2, '0');
  return '$text (UTC${minutes < 0 ? '-' : '+'}'
      '${two(minutes.abs() ~/ 60)}:${two(minutes.abs() % 60)})';
}
