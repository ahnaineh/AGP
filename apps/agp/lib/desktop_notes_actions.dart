import 'package:agp_memory/agp_memory.dart';

import 'desktop_capture_host.dart';
import 'desktop_notes.dart';

/// File an existing, explicitly selected assistant answer. The answer run and
/// anchor form the operation identity. Changing the visible meeting selection
/// cannot redirect a write.
Future<void> saveCitedAssistantNote({
  required DesktopNotes notes,
  required MemoryStore memory,
  required String runId,
  required String answer,
  required SourceRef ref,
}) async {
  final observed = await memory.observeRun(() async {
    final passage = await memory.readCitedPassage(ref);
    final source = await memory.readSource(
      ref.sourceId,
      revision: ref.revision,
    );
    if (passage?.meetingId == null ||
        source?.state != SourceState.active ||
        source?.input.kind != SourceKind.transcript) {
      throw StateError(
        'Choose a current cited transcript passage in a meeting.',
      );
    }
    return (meetingId: passage!.meetingId!, offset: source!.input.startMs);
  });
  await memory.withRunPublicationFence(
    () async {
      notes.addAssistant(
        observed.value.meetingId,
        runId,
        answer,
        passage: ref,
        passageMs: observed.value.offset,
      );
    },
    expectedSequence: observed.sequence,
    expectedPolicy: observed.policyVersion,
  );
}

void markAssistantNoteNow({
  required DesktopNotes notes,
  required DesktopCaptureHost capture,
  required String meetingId,
  required String runId,
  required String answer,
}) {
  final existing = notes.findAssistant(meetingId, runId);
  if (existing != null) return;
  final mark = capture.markNow(meetingId);
  if (mark == null) {
    throw StateError('Wait for recorded audio before marking now.');
  }
  notes.addAssistant(meetingId, runId, answer, anchor: mark);
}
