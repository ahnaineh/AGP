import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';

import 'desktop_controller.dart';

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
  });

  final DesktopController controller;
  final List<SourceRef> evidence;
  final String? interruptedRunId;
  final Future<void> Function(Future<void> Function()) act;

  Future<void> _open(BuildContext context, SourceRef ref) async {
    final interrupted = interruptedRunId;
    if (interrupted == null && ref.startUtf16 == null) {
      await controller.inspectCitation(ref);
      final head = await controller.memory.readSource(ref.sourceId);
      if (context.mounted &&
          head != null &&
          head.input.revision > ref.revision) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text(_historicalNotice)));
      }
      return;
    }
    final (text, newerRevision) = interrupted == null
        ? await readSavedExcerpt(
            controller.memory,
            ref,
          ).then((citation) => (citation.excerpt.text, citation.newerRevision))
        : (
            (await controller.openPartialEvidence(interrupted, ref)).text,
            false,
          );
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
