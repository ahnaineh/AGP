import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';

import 'desktop_controller.dart';
import 'desktop_note_evidence.dart';
import 'desktop_notes.dart';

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

Future<void> showEvidenceDialog(
  BuildContext context,
  EvidencePreview preview,
) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    title: const Text('Transcript evidence'),
    content: SizedBox(
      width: 560,
      child: SingleChildScrollView(child: EvidenceExcerptView(preview)),
    ),
    actions: [
      if (preview.save != null)
        TextButton(
          onPressed: () =>
              saveEvidenceNote(context, preview, () => Navigator.pop(context)),
          child: const Text('Save answer at this passage'),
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
      label: '${ref.sourceId} / revision ${ref.revision}',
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
    spacing: 3,
    runSpacing: 2,
    children: [for (final ref in evidence) _link(context, ref)],
  );

  Widget _link(BuildContext context, SourceRef ref) => TextButton.icon(
    icon: const Icon(Icons.source_outlined, size: 15),
    label: Text(
      '${ref.sourceId} / r${ref.revision}'
      '${ref.startUtf16 == null ? '' : ' / ${ref.startUtf16}–${ref.endUtf16}'}',
    ),
    onPressed: () => act(() => open(context, ref)),
  );
}

const _historicalNotice =
    'Historical citation. A newer source revision exists. Ask again for current evidence.';

class SavedNoteEvidence extends StatelessWidget {
  const SavedNoteEvidence({
    super.key,
    required this.notes,
    required this.citations,
  });

  final DesktopNotes notes;
  final List<NoteCitation> citations;

  Future<void> _open(BuildContext context, NoteCitation citation) {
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

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 6,
    children: [
      for (final (index, citation) in citations.indexed)
        TextButton.icon(
          icon: const Icon(Icons.notes_outlined, size: 15),
          label: Text(
            citations.length == 1 ? 'User note' : 'User note ${index + 1}',
          ),
          onPressed: () => _open(context, citation),
        ),
    ],
  );
}
