import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';

import 'desktop_controller.dart';
import 'desktop_note_evidence.dart';
import 'desktop_notes.dart';
import 'desktop_meeting_picker.dart';
import 'desktop_speech_run.dart';

/// Resolves a saved span from the pinned original under the archive read fence.
Future<({EvidenceExcerpt excerpt, bool newerRevision})> readSavedExcerpt(
  MemoryStore memory,
  SourceRef ref,
) async {
  final observation = await memory.observeRun(() async {
    final head = await memory.readSource(ref.sourceId);
    final exact = head?.input.revision == ref.revision
        ? head
        : await memory.readSource(ref.sourceId, revision: ref.revision);
    final excerpt = exact == null
        ? null
        : EvidenceExcerpt.fromSource(ref, exact);
    if (head?.state != SourceState.active || excerpt == null) {
      throw StateError('Citation passage is unavailable.');
    }
    return (
      excerpt: excerpt,
      newerRevision: head!.input.revision > ref.revision,
    );
  });
  await memory.observeRun(
    () async => null,
    expectedSequence: observation.sequence,
    expectedPolicy: observation.policyVersion,
  );
  return observation.value;
}

/// A verified transcript citation, ready for the dialog or desktop inspector.
typedef EvidencePreview = ({
  String label,
  String text,
  bool newerRevision,
  Future<void> Function()? save,
});

class EvidenceExcerptView extends StatelessWidget {
  const EvidenceExcerptView(this.preview, {super.key});
  final EvidencePreview preview;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          preview.label,
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const Divider(height: 22),
        if (preview.newerRevision)
          const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: Text(_historicalNotice),
          ),
        DecoratedBox(
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(color: theme.colorScheme.primary, width: 2),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.only(left: 12),
            child: SelectableText(preview.text),
          ),
        ),
      ],
    );
  }
}

const saveAssistantNoteLabel = 'Save as assistant note';
const assistantNoteExplanation =
    'Saves this answer as an assistant-authored note in the cited meeting, '
    'linked to this transcript passage.';

Future<void> showEvidenceDialog(
  BuildContext context,
  EvidencePreview preview,
) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    title: const Text('Transcript evidence'),
    content: SizedBox(
      width: 560,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            EvidenceExcerptView(preview),
            if (preview.save != null) ...[
              const SizedBox(height: 16),
              const Text(assistantNoteExplanation),
            ],
          ],
        ),
      ),
    ),
    actions: [
      if (preview.save != null)
        TextButton(
          onPressed: () =>
              saveEvidenceNote(context, preview, () => Navigator.pop(context)),
          child: const Text(saveAssistantNoteLabel),
        ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Close'),
      ),
    ],
  ),
);

Future<void> saveEvidenceNote(
  BuildContext context,
  EvidencePreview preview,
  VoidCallback saved,
) async {
  try {
    await preview.save!();
    if (!context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    saved();
    messenger.showSnackBar(
      const SnackBar(
        content: Text('Assistant answer saved to the cited meeting.'),
      ),
    );
  } catch (_) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Could not save the note. Check the citation and note length.',
        ),
      ),
    );
  }
}

bool isGeneratedTranscript(SourceInput input) =>
    input.sourceId.startsWith('asr/');

String transcriptLabel(
  BuildContext context,
  DesktopController controller,
  SourceInput source,
) {
  final meeting = controller.meetings
      .where((item) => item.id == source.meetingId)
      .firstOrNull;
  final title = meeting == null
      ? 'Transcript'
      : meetingDisplayTitle(context, meeting);
  final speech = speechSource(source);
  if (speech != null) return '$title · ${speech.speaker} · ${speech.time}';
  if (source.startMs != null) {
    return '$title · ${source.startMs! / 1000}–${source.endMs! / 1000} s';
  }
  return title;
}

class SavedEvidence extends StatelessWidget {
  const SavedEvidence({
    super.key,
    required this.controller,
    required this.evidence,
    required this.act,
    this.interruptedRunId,
    this.onSaveNote,
    this.present,
  });

  final DesktopController controller;
  final List<SourceRef> evidence;
  final String? interruptedRunId;
  final Future<void> Function(SourceRef)? onSaveNote;
  final Future<void> Function(Future<void> Function()) act;
  final ValueChanged<EvidencePreview>? present;

  Future<void> open(BuildContext context, SourceRef ref) async {
    final input = (await controller.memory.readSource(
      ref.sourceId,
      revision: ref.revision,
    ))?.input;
    if (!context.mounted) return;
    final interrupted = interruptedRunId;
    final String text;
    final bool newerRevision;
    if (interrupted != null) {
      text = (await controller.openPartialEvidence(interrupted, ref)).text;
      newerRevision = false;
    } else if (ref.startUtf16 == null) {
      await controller.inspectCitation(ref);
      text = controller.selectedSource!.input.content;
      final head = await controller.memory.readSource(ref.sourceId);
      newerRevision = head != null && head.input.revision > ref.revision;
    } else {
      final citation = await readSavedExcerpt(controller.memory, ref);
      text = citation.excerpt.text;
      newerRevision = citation.newerRevision;
    }
    if (!context.mounted) return;
    final save = onSaveNote;
    final preview = (
      label: input == null
          ? 'Transcript passage'
          : transcriptLabel(context, controller, input),
      text: text,
      newerRevision: newerRevision,
      save: save != null && ref.startUtf16 != null && !ref.historical
          ? () => save(ref)
          : null,
    );
    if (present case final show?) {
      show(preview);
    } else {
      await showEvidenceDialog(context, preview);
    }
  }

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 4,
    runSpacing: 2,
    children: [
      for (final (index, ref) in evidence.indexed)
        TextButton.icon(
          icon: const Icon(Icons.source_outlined, size: 15),
          label: Text('Transcript passage ${index + 1}'),
          onPressed: () => act(() => open(context, ref)),
        ),
    ],
  );
}

const _historicalNotice =
    'Historical citation. A newer source revision exists. Ask again for current evidence.';

Future<Object?> showReplySources(
  BuildContext context, {
  required DesktopController controller,
  required List<SourceRef> evidence,
  required List<NoteCitation> notes,
}) {
  // Only resolve display metadata here. Opening a row rechecks its saved
  // identity and revision through the appropriate evidence viewer.
  final sources = Future.wait([
    for (final ref in evidence)
      controller.memory.readSource(ref.sourceId, revision: ref.revision),
  ]);
  final meetings = {
    for (final meeting in controller.meetings) meeting.id: meeting,
  };
  return showModalBottomSheet<Object>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    constraints: const BoxConstraints(maxWidth: 560),
    builder: (context) => SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .65,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Sources',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close sources',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: FutureBuilder(
                future: sources,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  final originals = snapshot.data;
                  return ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.only(bottom: 12),
                    children: [
                      if (evidence.isNotEmpty)
                        const _SourceSection('Transcript evidence'),
                      for (final (index, ref) in evidence.indexed)
                        ListTile(
                          leading: const Icon(Icons.source_outlined),
                          title: Text(switch (originals?[index]?.input) {
                            final input? => transcriptLabel(
                              context,
                              controller,
                              input,
                            ),
                            null => 'Transcript passage unavailable',
                          }),
                          subtitle: Text(
                            ref.startUtf16 == null
                                ? 'Full transcript ${index + 1}'
                                : 'Excerpt ${index + 1}',
                          ),
                          onTap: () => Navigator.pop(context, ref),
                        ),
                      if (notes.isNotEmpty) const _SourceSection('User notes'),
                      for (final (index, citation) in notes.indexed)
                        ListTile(
                          leading: const Icon(Icons.notes_outlined),
                          title: Text(
                            notes.length == 1
                                ? 'User note'
                                : 'User note ${index + 1}',
                          ),
                          subtitle: switch (meetings[citation.meetingId]) {
                            final meeting? => Text(
                              meetingDisplayTitle(context, meeting),
                            ),
                            null => null,
                          },
                          onTap: () => Navigator.pop(context, citation),
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _SourceSection extends StatelessWidget {
  const _SourceSection(this.label);

  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
    child: Text(label, style: Theme.of(context).textTheme.labelLarge),
  );
}

Future<void> showSavedNoteEvidence(
  BuildContext context,
  DesktopNotes notes,
  NoteCitation citation,
) {
  final result = readSavedNote(notes, citation);
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('User note citation'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: SelectableText(result.text ?? result.unavailable!),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    ),
  );
}
