import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';

import 'desktop_evidence.dart';
import 'desktop_note_suggestion_dialog.dart';
import 'desktop_note_suggestions.dart';
import 'desktop_notes.dart';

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

  @override
  void initState() {
    super.initState();
    selected = widget.meetingId ?? widget.notes.captures.firstOrNull?.id;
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
      builder: (context) => AlertDialog(
        title: const Text('Cited transcript passage'),
        content: SingleChildScrollView(child: SelectableText(text)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final captures = widget.notes.captures;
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
            ? const Text('No recordings yet.')
            : SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (widget.meetingId == null)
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
                    const SizedBox(height: 12),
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
                      const Text('Recording time attached.'),
                    if (editing == null &&
                        draftAnchor == null &&
                        widget.selectedPassage != null)
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Attach selected transcript segment'),
                        value: attachPassage,
                        onChanged: (value) =>
                            setState(() => attachPassage = value ?? false),
                      ),
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 8,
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
                    ExpansionTile(
                      key: ValueKey((selected, notes.isNotEmpty)),
                      title: Text('Prior notes (${notes.length})'),
                      initiallyExpanded: notes.isNotEmpty,
                      children: [
                        for (final note in notes)
                          ListTile(
                            selected: note.id == widget.noteId,
                            title: SelectableText(note.text),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(note.label),
                                if (widget.suggestions?.status(note.link)
                                    case final status?)
                                  Text(status),
                                if (note.id == widget.noteId)
                                  SelectableText('Note ID ${note.id}'),
                                if (note.correctedAt case final correctedAt?)
                                  Text(
                                    'Corrected by you in chat · ${formatRecordingTime(context, correctedAt)}',
                                  ),
                                if (note.citation case final ref?)
                                  TextButton(
                                    onPressed: () => openPassage(ref),
                                    child: const Text('Open cited passage'),
                                  ),
                                for (final ref
                                    in widget.notes.suggestionContext(note))
                                  TextButton(
                                    onPressed: () => openPassage(ref),
                                    child: const Text(
                                      'Open accepted transcript context',
                                    ),
                                  ),
                                if (widget.suggestions case final suggestions?
                                    when note.author == 'user')
                                  TextButton(
                                    onPressed: () async {
                                      await showNoteSuggestion(
                                        context,
                                        suggestions,
                                        note.link,
                                      );
                                      if (mounted) setState(() {});
                                    },
                                    child: Text(
                                      suggestions.ready(note.link) != null
                                          ? 'Review suggestion…'
                                          : 'Review wording…',
                                    ),
                                  ),
                              ],
                            ),
                            trailing: IconButton(
                              tooltip: 'Edit note',
                              icon: const Icon(Icons.edit_outlined),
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
                      ],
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

String formatRecordingTime(BuildContext context, DateTime time) {
  final local = time.toLocal();
  final settings = MaterialLocalizations.of(context);
  return '${settings.formatMediumDate(local)}, ${settings.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
}
