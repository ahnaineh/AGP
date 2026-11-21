import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';

import 'desktop_evidence.dart';
import 'desktop_notes.dart';

Future<void> showMeetingNotes(
  BuildContext context,
  DesktopNotes notes, {
  required MemoryStore memory,
  String? meetingId,
  String? noteId,
  String? title,
}) => showDialog<void>(
  context: context,
  builder: (_) => _MeetingNotesDialog(notes, memory, meetingId, title, noteId),
);

class _MeetingNotesDialog extends StatefulWidget {
  const _MeetingNotesDialog(
    this.notes,
    this.memory,
    this.meetingId,
    this.title,
    this.noteId,
  );
  final DesktopNotes notes;
  final MemoryStore memory;
  final String? meetingId, title, noteId;

  @override
  State<_MeetingNotesDialog> createState() => _MeetingNotesDialogState();
}

class _MeetingNotesDialogState extends State<_MeetingNotesDialog> {
  final editor = TextEditingController();
  String? selected;
  String? editing;
  String? error;

  @override
  void initState() {
    super.initState();
    selected = widget.meetingId ?? widget.notes.captures.firstOrNull?.id;
  }

  @override
  void dispose() {
    editor.dispose();
    super.dispose();
  }

  void save() {
    final meeting = selected;
    if (meeting == null) return;
    setState(() {
      try {
        if (editing case final id?) {
          widget.notes.edit(meeting, id, editor.text);
        } else {
          widget.notes.addUser(meeting, DesktopNotes.newUserId(), editor.text);
        }
        editor.clear();
        editing = null;
        error = null;
      } on ArgumentError {
        error = 'Enter a note of 1–$maxMeetingNoteLength characters.';
      } catch (_) {
        error = 'Could not save the note. Check local storage and retry.';
      }
    });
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
                          error = null;
                        }),
                      ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: editor,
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
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 8,
                      children: [
                        if (editing != null)
                          TextButton(
                            onPressed: () => setState(() {
                              editing = null;
                              editor.clear();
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
                      key: ValueKey(selected),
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
                              ],
                            ),
                            trailing: IconButton(
                              tooltip: 'Edit note',
                              icon: const Icon(Icons.edit_outlined),
                              onPressed: () => setState(() {
                                editing = note.id;
                                editor.text = note.text;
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
