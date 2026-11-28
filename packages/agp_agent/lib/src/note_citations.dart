part of 'runtime.dart';

/// Persistent identity of a cited user-authored note revision.
final class NoteCitation {
  NoteCitation._(this.meetingId, this.noteId, this.revision, this.author);

  factory NoteCitation.fromJson(Map<String, dynamic> json) {
    _keys(json, ['meeting_id', 'note_id', 'note_revision', 'author']);
    final meetingId = _string(json['meeting_id']);
    final noteId = _string(json['note_id']);
    final revision = _string(json['note_revision']);
    final author = _string(json['author']);
    if (author != 'user') {
      throw const FormatException('Expected a user note citation');
    }
    return NoteCitation._(meetingId, noteId, revision, author);
  }

  final String meetingId, noteId, revision, author;

  Map<String, Object?> toJson() => {
    'meeting_id': meetingId,
    'note_id': noteId,
    'note_revision': revision,
    'author': author,
  };
}

typedef _ArchiveClaimRelease = ({
  String text,
  List<SourceRef> refs,
  List<NoteCitation> notes,
});

_ArchiveClaimRelease _releaseArchiveClaims(
  Map<String, dynamic> value,
  String question,
  Map<String, _TemporalStatement> statements,
  Map<String, EvidenceExcerpt> originals,
  Map<String, MeetingNoteEvidence> offeredNotes,
  _QuestionClaimScope scope, {
  _OnPresentationEvidence? onPresentationEvidence,
  String? currentQuestion,
  bool currentStatus = false,
}) {
  _keys(value, ['claims', 'gaps']);
  final claims = (value['claims'] as List<Object?>).map(_object).toList();
  final reports = claims.where((claim) => claim['kind'] == 'note_report');
  if (reports.isEmpty) {
    final original = _releaseClaims(
      value,
      question,
      statements,
      originals,
      scope,
      onPresentationEvidence: onPresentationEvidence,
      currentQuestion: currentQuestion,
      currentStatus: currentStatus,
    );
    return (text: original.text, refs: original.refs, notes: []);
  }

  final notes = <(String, String, String), MeetingNoteEvidence>{};
  var withheldNote = false;
  var selections = 0;
  for (final claim in claims) {
    final ids = claim['evidence'] as List<Object?>;
    selections += ids.length;
    if (claim['kind'] != 'note_report') continue;
    _keys(claim, ['kind', 'evidence']);
    if (ids.length != 1) {
      throw const FormatException('Select one offered note per note report');
    }
    final note = offeredNotes[ids.single];
    if (note == null || note.author != 'user') {
      throw const AgentFailure('unread_evidence');
    }
    if (scope.supportsNote(note, originals)) {
      notes[(note.meetingId, note.noteId, note.revision)] = note;
    } else {
      withheldNote = true;
    }
  }
  if (claims.length > _maxSelectedStatements ||
      selections > _maxSelectedStatements) {
    throw const FormatException('Invalid archive claim evidence');
  }

  final requestedGaps = value['gaps'] as List<Object?>;
  final gaps = withheldNote && requestedGaps.isEmpty
      ? <Object?>['answer']
      : requestedGaps;
  final sourceClaims = [
    for (final claim in claims)
      if (claim['kind'] != 'note_report') claim,
  ];
  final recordQuestion = currentQuestion ?? question;
  final typedRecord =
      scope.recordSubject != null &&
      _requestedRecordFacets(recordQuestion, current: true).isNotEmpty;
  // An attributed note can be shown alongside an answer. It cannot fill a
  // transcript field on its own or conceal that the original is missing.
  final original = sourceClaims.isEmpty && gaps.isEmpty && !typedRecord
      ? null
      : _releaseClaims(
          {
            'claims': sourceClaims,
            'gaps': sourceClaims.isEmpty && gaps.isEmpty ? ['answer'] : gaps,
          },
          question,
          statements,
          originals,
          scope,
          onPresentationEvidence: onPresentationEvidence,
          currentQuestion: currentQuestion,
          currentStatus: currentStatus,
        );
  return (
    text: [
      if (original != null) original.text,
      for (final note in notes.values) _renderNoteReport(note),
    ].join('\n\n'),
    refs: original?.refs ?? [],
    notes: [
      for (final note in notes.values)
        NoteCitation._(note.meetingId, note.noteId, note.revision, note.author),
    ],
  );
}

String _renderNoteReport(MeetingNoteEvidence note) {
  final wire = note.toJson();
  final excerpt = wire['truncated'] == true ? ' excerpt' : '';
  return 'User note$excerpt: “${wire['text']}”';
}
