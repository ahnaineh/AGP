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

class SavedEvidence extends StatelessWidget {
  const SavedEvidence({
    super.key,
    required this.controller,
    required this.evidence,
    required this.act,
    this.interruptedRunId,
    this.onSaveNote,
  });

  final DesktopController controller;
  final List<SourceRef> evidence;
  final String? interruptedRunId;
  final Future<void> Function(SourceRef)? onSaveNote;
  final Future<void> Function(Future<void> Function()) act;

  Future<void> _open(BuildContext context, SourceRef ref) async {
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
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${ref.sourceId} / revision ${ref.revision}'),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (newerRevision)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 12),
                    child: Text(_historicalNotice),
                  ),
                SelectableText(text),
              ],
            ),
          ),
        ),
        actions: [
          if (onSaveNote case final save?
              when ref.startUtf16 != null && !ref.historical)
            TextButton(
              onPressed: () async {
                try {
                  await save(ref);
                  if (!context.mounted) return;
                  Navigator.pop(context);
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Assistant answer saved to the cited meeting.',
                      ),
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
              },
              child: const Text('Save answer at this passage'),
            ),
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
    children: [for (final ref in evidence) _chip(context, ref)],
  );

  Widget _chip(BuildContext context, SourceRef ref) => ActionChip(
    label: Text(
      '${ref.sourceId} / r${ref.revision}'
      '${ref.startUtf16 == null ? '' : ' / ${ref.startUtf16}–${ref.endUtf16}'}',
    ),
    onPressed: () => act(() => _open(context, ref)),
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
        ActionChip(
          label: Text(
            citations.length == 1 ? 'User note' : 'User note ${index + 1}',
          ),
          onPressed: () => _open(context, citation),
        ),
    ],
  );
}
