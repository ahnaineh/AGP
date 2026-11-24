import 'package:agp_agent/agp_agent.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';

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

/// Resolves notes against the exact original exposed in this Send.
final class DesktopNoteEvidence {
  DesktopNoteEvidence(this.notes, this.memory);

  final DesktopNotes notes;
  final MemoryStore memory;
  final _delivered = <NoteLink, String>{};

  bool get wasDelivered => _delivered.isNotEmpty;

  void recordDelivery(MeetingNoteEvidence note) {
    final link = (meetingId: note.meetingId, noteId: note.noteId);
    _delivered.putIfAbsent(link, () => note.revision);
  }

  void checkCurrent() {
    for (final entry in _delivered.entries) {
      if (notes.readNote(entry.key)?.revision != entry.value) {
        throw const ChatContextException(ContextFailure.staleEvidence);
      }
    }
  }

  Future<List<MeetingNoteEvidence>> read(SourcePassage passage) async {
    final meetingId = passage.meetingId;
    if (meetingId == null || passage.source.historical) return [];
    final candidates = notes.anchoredNotes(meetingId);
    final complete = !passage.hasMoreBefore && !passage.hasMoreAfter;
    // Transcript times describe a whole segment. A clipped text window
    // cannot establish where in that interval the excerpt was spoken.
    final segment = complete && candidates.any((note) => note.citation == null)
        ? await memory.readSource(passage.source.sourceId)
        : null;
    final input = segment?.input;
    final interval = switch (input) {
      SourceInput(
        kind: SourceKind.transcript,
        finalized: true,
        startMs: final int start,
        endMs: final int end,
      )
          when segment?.generation == passage.generation &&
              input.revision == passage.source.revision &&
              input.meetingId == meetingId &&
              start < end =>
        (start: start, end: end),
      _ => null,
    };
    final opened = SourceRef(
      sourceId: passage.source.sourceId,
      revision: passage.source.revision,
      startUtf16: passage.start,
      endUtf16: passage.end,
    );
    final eligible = <MeetingNoteEvidence>[];
    for (final note in candidates) {
      final citation = note.citation;
      ({int offsetMs, int startMs, int endMs, String track, String epoch})?
      mark;
      if (citation != null) {
        final start = citation.startUtf16;
        final end = citation.endUtf16;
        if (citation.historical ||
            citation.sourceId != opened.sourceId ||
            citation.revision != opened.revision ||
            start == null ||
            end == null ||
            start < passage.start ||
            end > passage.end ||
            !_isScalarBoundary(passage.text, start - passage.start) ||
            !_isScalarBoundary(passage.text, end - passage.start)) {
          continue;
        }
      } else {
        final offset = note.milliseconds;
        final track = note.track;
        final epoch = note.epoch;
        if (interval == null ||
            offset == null ||
            offset < interval.start ||
            offset >= interval.end ||
            track == null ||
            track.isEmpty ||
            epoch == null ||
            epoch.isEmpty ||
            !_belongsToRecordingTrack(
              opened.sourceId,
              meetingId,
              track,
              epoch,
            )) {
          continue;
        }
        mark = (
          offsetMs: offset,
          startMs: interval.start,
          endMs: interval.end,
          track: track,
          epoch: epoch,
        );
      }
      eligible.add(
        MeetingNoteEvidence(
          noteId: note.id,
          meetingId: note.meetingId,
          revision: note.revision,
          author: note.author,
          text: note.text,
          openedSource: opened,
          passageAnchor: citation,
          recordingAnchor: mark,
        ),
      );
    }
    return eligible;
  }

  bool _isScalarBoundary(String text, int offset) =>
      offset == 0 ||
      offset == text.length ||
      (text.codeUnitAt(offset - 1) & 0xfc00) != 0xd800 ||
      (text.codeUnitAt(offset) & 0xfc00) != 0xdc00;

  bool _belongsToRecordingTrack(
    String sourceId,
    String meetingId,
    String track,
    String epoch,
  ) {
    // Desktop ASR IDs embed the recorded media identity. Other transcript
    // sources with explicit offsets use the meeting's clock.
    if (!sourceId.startsWith('asr/')) return true;
    return sourceId.startsWith('asr/$meetingId/$track/$epoch/');
  }
}
