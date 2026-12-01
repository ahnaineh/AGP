import 'package:agp_agent/agp_agent.dart';

import 'desktop_notes.dart';

/// Reads only the cited revision. Edits and deletion never redirect a citation.
({String? text, String? unavailable}) readSavedNote(
  DesktopNotes notes,
  NoteCitation citation,
) {
  final note = notes.readNote((
    meetingId: citation.meetingId,
    noteId: citation.noteId,
  ));
  if (note == null || note.author != citation.author) {
    return (text: null, unavailable: 'The cited note is unavailable.');
  }
  if (note.revision != citation.revision) {
    return (
      text: null,
      unavailable: 'The note was edited. The cited revision is unavailable.',
    );
  }
  return (text: note.text, unavailable: null);
}
