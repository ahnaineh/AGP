import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';

import '../desktop_controller.dart';
import '../desktop_evidence.dart' show deletedByRetention;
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
        sources.add(await _noteCitation(controller, note, label));
      } else {
        sources.add(
          _personalCitation(controller, (
            id: ref.personalId!,
            fingerprint: ref.fingerprint,
            endUtf16: ref.endUtf16,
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
    return (
      transcript: transcript,
      names: await memory.speakerNames(meeting.id),
    );
  });
  return transcriptReport(
    meeting,
    snapshot.value.transcript,
    names: snapshot.value.names,
  );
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
          NoteCitation note => await _noteCitation(controller, note, label),
          PersonalEvidence item => _personalCitation(controller, item, label),
          WebSource web => _webCitation(web, label),
          _ => throw StateError('Unknown citation type.'),
        });
      }
      result.add((turn: turn, sources: sources));
    }
    return result;
  });
  return chatReport(snapshot.value, answerOnly: answerOnly);
}

/// A web page the answer cited: its title and full link, marked as coming
/// from the web rather than the user's meetings.
ExportFootnote _webCitation(WebSource web, String label) {
  final title = exportText(web.title).trim();
  return ExportFootnote(
    label,
    'Web page, not meeting evidence · '
    '${title.isEmpty ? web.domain : title} · ${web.url}',
    null,
  );
}

/// A cited note under its visible meeting's title, including recordings that
/// have no transcript. Retention can keep a note after deleting its meeting.
Future<ExportFootnote> _noteCitation(
  DesktopController controller,
  NoteCitation note,
  String label,
) async {
  final meeting = await controller.visibleMeeting(
    note.meetingId,
    allowPendingRecording: true,
  );
  final visible =
      meeting != null ||
      await controller.memory.meetingDeletedByRetention(note.meetingId);
  final saved = visible ? readSavedNote(controller.notes, note).note : null;
  if (saved == null) {
    return ExportFootnote(label, 'Cited note unavailable.', null);
  }
  return ExportFootnote(
    label,
    '${meeting?.title ?? 'Meeting note'}'
    '${meeting == null ? '' : ' · ${exportLocalDate(meeting.startedAt)}'}'
    ' · ${noteEvidenceLabel(saved)}',
    _passageQuote(saved.text, 0, note.endUtf16),
  );
}

Future<ExportFootnote> _transcriptCitation(
  MemoryStore memory,
  Map<String, Meeting> meetings,
  SourceRef ref,
  String label,
) async {
  final head = await memory.readSource(ref.sourceId);
  final exact = head?.state != SourceState.active
      ? null
      : head!.input.revision == ref.revision
      ? head
      : await memory.readSource(ref.sourceId, revision: ref.revision);
  if (head == null || exact == null || exact.state != SourceState.active) {
    return ExportFootnote(
      label,
      await memory.sourceDeletedByRetention(ref.sourceId)
          ? deletedByRetention
          : 'Cited source unavailable.',
      null,
    );
  }

  final source = exact.input;
  final meeting = meetings[source.meetingId];
  final names = source.kind == SourceKind.transcript
      ? await memory.speakerNames(source.meetingId)
      : const SpeakerNames.empty();
  final original = source.speakerLabel?.trim();
  final speaker = original == null
      ? null
      : names.forSource(source).label(original);
  final quote = _passageQuote(source.content, ref.startUtf16, ref.endUtf16);
  final historical = ref.historical || head.input.revision != ref.revision;
  return ExportFootnote(
    label,
    '${meeting?.title ?? 'Source'} · '
    '${exportLocalDate(meeting?.startedAt ?? source.recordedAt)} · '
    '${speaker == null || speaker.isEmpty ? 'Unknown speaker' : speaker}'
    '${historical ? ' · Historical revision ${ref.revision}' : ''}',
    quote == null ? null : names.transcript(source, quote),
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
    _passageQuote(entry.statement, 0, ref.endUtf16 ?? entry.statement.length),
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
