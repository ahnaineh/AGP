import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';

import '../desktop_controller.dart';
import '../desktop_heads_up.dart';
import '../desktop_note_evidence.dart';
import '../desktop_personal_memory.dart';
import 'desktop_report.dart';
import 'export_content.dart';
import 'export_document.dart';

Future<ExportDocument> loadGeneratedReport(
  DesktopController controller,
  StoredReport report,
) async {
  final meetings = {
    for (final meeting in controller.meetings) meeting.id: meeting,
  };
  final memory = controller.memory;
  final evidence = await memory.observeRun(() async {
    final sources = <ExportFootnote>[];
    for (final (index, ref) in report.evidence.indexed) {
      final label = '[${index + 1}]';
      if (ref.source case final source?) {
        sources.add(await _transcriptCitation(memory, meetings, source, label));
      } else if (ref.note case final note?) {
        sources.add(await _noteCitation(controller, meetings, note, label));
      } else {
        sources.add(
          _personalCitation(controller, (
            id: ref.personalId!,
            fingerprint: ref.fingerprint,
          ), label),
        );
      }
    }
    return sources;
  });
  return generatedReport(report.draft, evidence.value);
}

Future<ExportDocument> loadMeetingNotes(
  DesktopController controller,
  Meeting meeting, {
  DesktopHeadsUp? headsUp,
}) async {
  final memory = controller.memory;
  final snapshot = await memory.observeRun(() async {
    if (await memory.isMeetingDeleted(meeting.id)) {
      throw StateError('The meeting was deleted.');
    }
    return (
      meeting: meeting,
      account: await memory.readPage(SynthesisWorker.accountId(meeting.id)),
      headsUp: headsUp?.items(meeting.id) ?? const <HeadsUpItem>[],
    );
  });
  return meetingNotesReport(snapshot.value);
}

Future<ExportDocument> loadTranscript(
  DesktopController controller,
  Meeting meeting,
) async {
  final memory = controller.memory;
  final snapshot = await memory.observeRun(() async {
    if (await memory.isMeetingDeleted(meeting.id)) {
      throw StateError('The meeting was deleted.');
    }
    final transcript = <SourceInput>[];
    for (var offset = 0; ; offset += 100) {
      final page = await memory.listSources(
        meetingId: meeting.id,
        offset: offset,
      );
      transcript.addAll(
        page
            .map((source) => source.input)
            .where(
              (source) =>
                  source.kind == SourceKind.transcript && source.finalized,
            ),
      );
      if (page.length < 100) break;
    }
    return transcript;
  });
  return transcriptReport(meeting, snapshot.value);
}

Future<ExportDocument> loadChatReport(
  DesktopController controller,
  List<SavedTurn> turns, {
  bool answerOnly = false,
}) async {
  final memory = controller.memory;
  final meetings = {
    for (final meeting in controller.meetings) meeting.id: meeting,
  };
  final snapshot = await memory.observeRun(() async {
    final result = <ExportChatTurn>[];
    for (final turn in turns) {
      final sources = <ExportFootnote>[];
      for (final (i, ref) in turn.citationView.sources.indexed) {
        final label = '[${i + 1}]';
        sources.add(switch (ref) {
          SourceRef source => await _transcriptCitation(
            memory,
            meetings,
            source,
            label,
          ),
          NoteCitation note => await _noteCitation(
            controller,
            meetings,
            note,
            label,
          ),
          PersonalEvidence item => _personalCitation(controller, item, label),
          _ => throw StateError('Unknown citation type.'),
        });
      }
      result.add((turn: turn, sources: sources));
    }
    return result;
  });
  return chatReport(snapshot.value, answerOnly: answerOnly);
}

Future<ExportFootnote> _noteCitation(
  DesktopController controller,
  Map<String, Meeting> meetings,
  NoteCitation note,
  String label,
) async {
  final meeting = meetings[note.meetingId];
  final quote = readSavedNote(controller.notes, note).text;
  if (quote == null ||
      await controller.memory.isMeetingDeleted(note.meetingId)) {
    return ExportFootnote(label, 'Cited note unavailable.', null);
  }
  return ExportFootnote(
    label,
    '${meeting?.title ?? 'Meeting note'}'
    '${meeting == null ? '' : ' · ${exportLocalDate(meeting.startedAt)}'}'
    ' · User note',
    _passageQuote(quote, 0, note.endUtf16),
  );
}

Future<ExportFootnote> _transcriptCitation(
  MemoryStore memory,
  Map<String, Meeting> meetings,
  SourceRef ref,
  String label,
) async {
  final head = await memory.readSource(ref.sourceId);
  if (head == null || head.state != SourceState.active) {
    return ExportFootnote(label, 'Cited source unavailable.', null);
  }
  final exact = head.input.revision == ref.revision
      ? head
      : await memory.readSource(ref.sourceId, revision: ref.revision);
  final source = exact?.input;
  if (source == null || exact?.state != SourceState.active) {
    return ExportFootnote(label, 'Cited source unavailable.', null);
  }

  final meeting = meetings[source.meetingId];
  final speaker = source.speakerLabel?.trim();
  final historical = ref.historical || head.input.revision != ref.revision;
  return ExportFootnote(
    label,
    '${meeting?.title ?? 'Source'} · '
    '${exportLocalDate(meeting?.startedAt ?? source.recordedAt)} · '
    '${speaker == null || speaker.isEmpty ? 'Unknown speaker' : speaker}'
    '${historical ? ' · Historical revision ${ref.revision}' : ''}',
    _passageQuote(source.content, ref.startUtf16, ref.endUtf16),
  );
}

ExportFootnote _personalCitation(
  DesktopController controller,
  PersonalEvidence ref,
  String label,
) {
  final entry = controller.personalMemory.entry(ref.id)?.toItem();
  if (entry == null || personalFingerprint(entry) != ref.fingerprint) {
    return ExportFootnote(label, 'Cited personal memory unavailable.', null);
  }
  return ExportFootnote(
    label,
    'Personal memory · ${exportLocalDate(entry.recordedAt)} · User',
    _passageQuote(entry.statement, 0, entry.statement.length),
  );
}

String? _passageQuote(String content, int? start, int? end) {
  if (start == null ||
      end == null ||
      start >= end ||
      end > content.length ||
      !isScalarBoundary(content, start) ||
      !isScalarBoundary(content, end)) {
    return null;
  }
  final quote = content.substring(start, end);
  final prefix = String.fromCharCodes(quote.runes.take(500));
  if (prefix.length == quote.length) return quote;
  final boundary = prefix.lastIndexOf(RegExp(r'\s'));
  return '${(boundary > 0 ? prefix.substring(0, boundary) : prefix).trimRight()}…';
}
