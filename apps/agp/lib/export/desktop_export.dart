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
        final entry = controller.personalMemory.entry(ref.personalId!);
        final current =
            entry != null &&
            personalFingerprint(entry.toItem()) == ref.fingerprint;
        sources.add(
          current
              ? ExportFootnote(
                  label,
                  'Personal memory · ${exportLocalDate(entry.toItem().recordedAt)} · User',
                  entry.toItem().statement,
                )
              : ExportFootnote(
                  label,
                  'Cited personal memory unavailable.',
                  null,
                ),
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
      final refs = turn.answer?['evidence'] as List<dynamic>? ?? const [];
      final sources = <ExportFootnote>[
        for (final (i, json) in refs.indexed)
          await _transcriptCitation(
            memory,
            meetings,
            SourceRef.fromJson(json as Map<String, dynamic>),
            '[${i + 1}]',
          ),
      ];
      for (final (i, note) in turn.noteCitations.indexed) {
        sources.add(
          await _noteCitation(controller, meetings, note, 'Note ${i + 1}'),
        );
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
    quote,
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

  final content = source.content;
  final start = ref.startUtf16 ?? 0;
  final end = ref.endUtf16 ?? content.length;
  if (end > content.length ||
      !isScalarBoundary(content, start) ||
      !isScalarBoundary(content, end)) {
    return ExportFootnote(label, 'Cited passage unavailable.', null);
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
    content.substring(start, end),
  );
}
