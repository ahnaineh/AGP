import 'package:agp_memory/agp_memory.dart';

import 'desktop_notes.dart';

enum NoteChatKind { reviseNote, correctMeeting, showCorrections }

final class NoteChatRequest {
  const NoteChatRequest(this.kind, {this.selector, this.text});

  final NoteChatKind kind;
  final String? selector, text;

  static final _revision = RegExp(
    r'^(?:fix|correct|revise|update|change)\s+(?:(?:my|the)\s+)?note\s+("[^"]+"|“[^”]+”|.+?)(?:\s+to\s+|:\s+)([\s\S]+)$',
    caseSensitive: false,
  );
  static final _relativeRevision = RegExp(
    r'^(?:fix|correct|revise|update|change)\s+((?:this|that) note)(?:\s+to\s+|:\s+)([\s\S]+)$',
    caseSensitive: false,
  );
  static final _revisionPrefix = RegExp(
    r'^(?:fix|correct|revise|update|change)\s+(?:(?:my|the)\s+)?note(?:\s|$)',
    caseSensitive: false,
  );
  static final _correction = RegExp(
    r'^(?:meeting\s+)?correction(?:\s+for\s+("[^"]+"|“[^”]+”|[^:]+))?\s*:\s*([\s\S]+)$',
    caseSensitive: false,
  );
  static final _actual = RegExp(
    r'^actually(?:,|:|—)?\s+([\s\S]+)$',
    caseSensitive: false,
  );
  static final _factual = RegExp(
    r'\b(?:not|instead|rather than|was|were|did|happened|moved|approved|rejected|agreed|decided|shipped|delivered|attended)\b',
    caseSensitive: false,
  );
  static final _requestLanguage = RegExp(
    r'^(?:please|can you|could you|would you|i was wondering)\b',
    caseSensitive: false,
  );
  static final _show = RegExp(
    r'^show (?:my )?corrections(?: for (.+?))?[?.]?$',
    caseSensitive: false,
  );

  static NoteChatRequest? parse(String input) {
    final message = input.trim();
    if ((_relativeRevision.firstMatch(message) ?? _revision.firstMatch(message))
        case final match?) {
      return NoteChatRequest(
        NoteChatKind.reviseNote,
        selector: _unquote(match[1]!),
        text: match[2]!.trim(),
      );
    }
    if (_revisionPrefix.firstMatch(message) case final prefix?) {
      final selector = _unquote(message.substring(prefix.end));
      return NoteChatRequest(
        NoteChatKind.reviseNote,
        selector: selector.isEmpty ? null : selector,
      );
    }
    if (_correction.firstMatch(message) case final match?) {
      return NoteChatRequest(
        NoteChatKind.correctMeeting,
        selector: match[1] == null ? null : _unquote(match[1]!),
        text: match[2]!.trim(),
      );
    }
    if (_actual.firstMatch(message) case final match?
        when !message.endsWith('?') &&
            _factual.hasMatch(match[1]!) &&
            !_requestLanguage.hasMatch(match[1]!)) {
      return NoteChatRequest(
        NoteChatKind.correctMeeting,
        text: match[1]!.trim(),
      );
    }
    if (_show.firstMatch(message) case final match?) {
      return NoteChatRequest(
        NoteChatKind.showCorrections,
        selector: match[1] == null ? null : _unquote(match[1]!),
      );
    }
    return null;
  }

  static String _unquote(String value) {
    final text = value.trim();
    if (text.length >= 2 &&
        ((text.startsWith('"') && text.endsWith('"')) ||
            (text.startsWith('“') && text.endsWith('”')))) {
      return text.substring(1, text.length - 1).trim();
    }
    return text;
  }
}

typedef NoteChatResponse = ({String text, List<NoteLink> links});

Map<String, String> encodeNoteLink(NoteLink link) => {
  'meetingId': link.meetingId,
  'noteId': link.noteId,
};

List<NoteLink> decodeNoteLinks(Object? values) => [
  if (values is List)
    for (final value in values)
      if (value case {
        'meetingId': final String meetingId,
        'noteId': final String noteId,
      })
        (meetingId: meetingId, noteId: noteId),
];

/// Corrections are scoped locally. They are never evidence that a transcript
/// changed, and a recorded position is assigned only from an exact citation.
final class DesktopNoteCorrections {
  const DesktopNoteCorrections(this.notes, this.memory, this.meetings);

  final DesktopNotes notes;
  final MemoryStore memory;
  final List<Meeting> meetings;

  Future<NoteChatResponse> respond(
    NoteChatRequest request, {
    required String runId,
    required String? selectedMeetingId,
    required String? activeRecordingId,
    required NoteLink? previousNote,
    required NoteLink? retryNote,
    required List<SourceRef> previousEvidence,
    required bool Function() isCancelled,
  }) async {
    if (isCancelled()) throw StateError('Cancelled.');
    final selected = request.selector?.trim();
    final selector = selected?.toLowerCase();
    final text = request.text;
    if (request.kind == NoteChatKind.reviseNote) {
      final matches = selected == null
          ? const <NoteLink>[]
          : notes.matchNote(selected);
      final candidates = switch (selector) {
        'this note' || 'that note' => <NoteLink>[?previousNote],
        _ => <NoteLink>{...matches, ?retryNote}.toList(),
      };
      if (candidates.length != 1) {
        return (
          text: 'Which note should I update? Use “Fix note” followed by the exact note text or ID, then “to” and the replacement.',
          links: candidates,
        );
      }
      final target = candidates.single;
      if (text == null || text.isEmpty) {
        return (text: 'What should I replace this note with?', links: [target]);
      }
      final link = notes.applyCorrection(
        runId: runId,
        meetingId: target.meetingId,
        noteId: target.noteId,
        text: text,
      );
      return (text: 'Updated the note.', links: [link]);
    }

    final targetsPassage =
        selector == 'this passage' || selector == 'that passage';
    final known = _knownMeetings();
    final observed = await memory.observeRun(() async {
      final passages = <({SourceRef ref, String meeting, int? offset})>[];
      final evidenceMeetings = <String>{};
      for (final ref in previousEvidence) {
        final source = await memory.readSource(ref.sourceId);
        final meeting = source?.input.meetingId;
        if (source?.state != SourceState.active ||
            source?.input.revision != ref.revision ||
            ref.historical ||
            meeting == null) {
          continue;
        }
        evidenceMeetings.add(meeting);
        if (source!.input.kind == SourceKind.transcript &&
            await memory.readCitedPassage(ref) != null) {
          passages.add((
            ref: ref,
            meeting: meeting,
            offset: source.input.startMs,
          ));
        }
      }
      return (passages: passages, meetings: evidenceMeetings);
    });
    final passage = targetsPassage && observed.value.passages.length == 1
        ? observed.value.passages.single
        : null;
    final contextual = <String>{
      ...observed.value.meetings,
      ?activeRecordingId,
      ?selectedMeetingId,
      if (previousNote != null && observed.value.meetings.isEmpty)
        previousNote.meetingId,
    };
    final candidates = switch (selector) {
      'this passage' || 'that passage' => [?passage?.meeting],
      'this recording' || 'current recording' => [?activeRecordingId],
      'selected meeting' => [?selectedMeetingId],
      null || 'this meeting' || 'that meeting' => contextual.toList(),
      _ => [
        for (final entry in known.entries)
          if (entry.key.toLowerCase() == selector ||
              entry.value.toLowerCase() == selector)
            entry.key,
      ],
    };
    if (candidates.length != 1) {
      final titleOptions = known.entries
          .take(4)
          .map((entry) => '“${entry.value}”')
          .join(', ');
      final followUp = request.kind == NoteChatKind.showCorrections
          ? 'Send “Show my corrections for” followed by the exact title or recording ID.'
          : 'Send “Correction for [title]: [correction]” with the exact title or recording ID.';
      return (
        text: targetsPassage
            ? 'Which passage should I link? Refer to a single cited passage, or send a meeting-level correction with the exact title.'
            : 'Which meeting or recording do you mean? $followUp${titleOptions.isEmpty ? '' : ' Available here: $titleOptions.'}',
        links: const <NoteLink>[],
      );
    }

    final meeting = candidates.single;
    if (request.kind == NoteChatKind.showCorrections) {
      final links = notes.correctionsFor([meeting]);
      return (
        text: links.isEmpty
            ? 'You have no saved corrections for this meeting.'
            : 'Here are your saved corrections for this meeting.',
        links: links,
      );
    }
    if (text == null || text.isEmpty) {
      return (
        text: 'What should I record as your correction?',
        links: const <NoteLink>[],
      );
    }
    return memory.withRunPublicationFence(
      () async {
        if (isCancelled()) throw StateError('Cancelled.');
        final link = notes.applyCorrection(
          runId: runId,
          meetingId: meeting,
          text: text,
          passage: passage?.ref,
          passageMs: passage?.offset,
        );
        return (
          text: 'Saved your correction as a separate meeting note.',
          links: [link],
        );
      },
      expectedSequence: observed.sequence,
      expectedPolicy: observed.policyVersion,
    );
  }

  Future<List<NoteLink>> matchingAnswer(
    String question,
    Iterable<SourceRef> citations,
  ) async {
    if (!notes.hasCorrections) return const [];
    final normalized = question.toLowerCase();
    bool namesMeeting(String name) =>
        name.length >= 4 &&
        RegExp(
          '(?<![a-z0-9_-])${RegExp.escape(name.toLowerCase())}(?![a-z0-9_-])',
        ).hasMatch(normalized);
    final related = <String>{
      for (final entry in _knownMeetings().entries)
        if (namesMeeting(entry.key) || namesMeeting(entry.value)) entry.key,
    };
    for (final ref in citations) {
      final source = await memory.readSource(ref.sourceId);
      if (source?.state == SourceState.active &&
          source?.input.meetingId != null) {
        related.add(source!.input.meetingId!);
      }
    }
    return notes.correctionsFor(related);
  }

  Map<String, String> _knownMeetings() => {
    for (final capture in notes.captures) capture.id: capture.id,
    for (final meeting in meetings) meeting.id: meeting.title,
  };
}
