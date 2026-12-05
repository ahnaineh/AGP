import 'package:agp_agent/agp_agent.dart' show NoteCitation;
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';

import 'desktop_controller.dart';
import 'desktop_note_evidence.dart';
import 'desktop_notes.dart';
import 'desktop_meeting_picker.dart';
import 'desktop_speech_run.dart';
import 'ui/theme/agp_theme_tokens.dart';
import 'ui/duo/duo_loader.dart';

/// The exact text a saved citation points to.
typedef SavedExcerpt = ({String text});

/// Opens a saved citation on its pinned revision; reports whether a newer
/// revision of the source exists.
Future<({SavedExcerpt excerpt, bool newerRevision})> readSavedExcerpt(
  MemoryStore memory,
  SourceRef ref,
) async {
  final head = await memory.readSource(ref.sourceId);
  final exact = head?.input.revision == ref.revision
      ? head
      : await memory.readSource(ref.sourceId, revision: ref.revision);
  if (head?.state != SourceState.active || exact == null) {
    throw StateError('Citation passage is unavailable.');
  }
  final content = exact.input.content;
  final start = ref.startUtf16, end = ref.endUtf16;
  final text = start != null && end != null && end <= content.length
      ? content.substring(start, end)
      : content;
  return (
    excerpt: (text: text),
    newerRevision: head!.input.revision > ref.revision,
  );
}

Future<String> readNotePassage(MemoryStore memory, SourceRef ref) async {
  try {
    final result = await readSavedExcerpt(memory, ref);
    return result.newerRevision
        ? 'A newer transcript revision is available.\n\n${result.excerpt.text}'
        : result.excerpt.text;
  } on StateError {
    return await memory.sourceDeletedByRetention(ref.sourceId)
        ? deletedByRetention
        : 'The cited transcript passage is unavailable.';
  }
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
    final tokens = AgpThemeTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(Icons.source_outlined, size: 15, color: tokens.citationText),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                preview.label,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: tokens.textSecondary,
                ),
              ),
            ),
          ],
        ),
        SizedBox(height: tokens.spaceMd),
        Divider(height: 1, color: tokens.borderSubtle),
        SizedBox(height: tokens.spaceMd),
        if (preview.newerRevision)
          Padding(
            padding: EdgeInsets.only(bottom: tokens.spaceMd),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: tokens.historicalNoticeBg,
                borderRadius: BorderRadius.circular(tokens.radiusMd),
                border: Border.all(
                  color: tokens.warning.withValues(alpha: 0.35),
                ),
              ),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: tokens.spaceMd,
                  vertical: tokens.spaceSm,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: Icon(
                        Icons.history_outlined,
                        size: 16,
                        color: tokens.historicalNoticeText,
                      ),
                    ),
                    SizedBox(width: tokens.spaceSm),
                    Expanded(
                      child: Text(
                        _historicalNotice,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: tokens.historicalNoticeText,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        DecoratedBox(
          decoration: BoxDecoration(
            color: tokens.surfaceSubtle,
            borderRadius: BorderRadius.circular(tokens.radiusMd),
            border: Border.all(color: tokens.borderSubtle),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(tokens.radiusMd - 1),
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border(
                  left: BorderSide(color: tokens.accent, width: 3),
                ),
              ),
              child: Padding(
                padding: EdgeInsets.all(tokens.spaceMd),
                child: SelectableText(
                  preview.text,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: tokens.textPrimary,
                    height: 1.55,
                  ),
                ),
              ),
            ),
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
  builder: (context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Transcript evidence'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              EvidenceExcerptView(preview),
              if (preview.save != null) ...[
                SizedBox(height: tokens.spaceLg),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: tokens.infoSoft,
                    borderRadius: BorderRadius.circular(tokens.radiusMd),
                    border: Border.all(
                      color: tokens.info.withValues(alpha: 0.25),
                    ),
                  ),
                  child: Padding(
                    padding: EdgeInsets.all(tokens.spaceMd),
                    child: Text(
                      assistantNoteExplanation,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.textSecondary,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (preview.save != null)
          TextButton(
            onPressed: () => saveEvidenceNote(
              context,
              preview,
              () => Navigator.pop(context),
            ),
            child: const Text(saveAssistantNoteLabel),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  },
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
  SourceInput source, {
  SpeakerNames names = const SpeakerNames.empty(),
}) {
  final meeting = controller.meetings
      .where((item) => item.id == source.meetingId)
      .firstOrNull;
  final title = meeting == null
      ? 'Transcript'
      : meetingDisplayTitle(context, meeting);
  final speech = speechSource(source);
  final original = speech?.speaker ?? source.speakerLabel;
  final time =
      speech?.time ??
      (source.startMs == null
          ? null
          : '${source.startMs! / 1000}–${source.endMs! / 1000} s');
  if (time != null) {
    return [
      title,
      if (original != null && original.trim().isNotEmpty)
        names.forSource(source).label(original),
      time,
    ].join(' · ');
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
    if (input == null &&
        await controller.memory.sourceDeletedByRetention(ref.sourceId)) {
      if (!context.mounted) return;
      final preview = (
        label: 'Transcript passage',
        text: deletedByRetention,
        newerRevision: false,
        save: null,
      );
      if (present case final show?) {
        show(preview);
      } else {
        await showEvidenceDialog(context, preview);
      }
      return;
    }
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
    final names = input?.kind == SourceKind.transcript
        ? await controller.memory.speakerNames(input?.meetingId)
        : const SpeakerNames.empty();
    if (!context.mounted) return;
    final save = onSaveNote;
    final preview = (
      label: input == null
          ? 'Transcript passage'
          : transcriptLabel(context, controller, input, names: names),
      text: names.transcript(input, text),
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
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final (index, ref) in evidence.indexed)
          TextButton.icon(
            style: TextButton.styleFrom(
              backgroundColor: tokens.citationBg,
              foregroundColor: tokens.citationText,
              side: BorderSide(color: tokens.citationBorder),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(tokens.radiusSm),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              minimumSize: const Size(0, 32),
            ),
            icon: Icon(
              Icons.source_outlined,
              size: 14,
              color: tokens.citationText,
            ),
            label: Text('Transcript passage ${index + 1}'),
            onPressed: () => act(() => open(context, ref)),
          ),
      ],
    );
  }
}

const _historicalNotice =
    'Historical citation. A newer source revision exists. Ask again for current evidence.';

Future<Object?> showReplySources(
  BuildContext context, {
  required DesktopController controller,
  required List<SourceRef> evidence,
  required List<NoteCitation> notes,
  int? Function(Object)? citationNumber,
}) {
  // Only resolve display metadata here. Opening a row rechecks its saved
  // identity and revision through the appropriate evidence viewer.
  final sources = controller.memory
      .observeRun(() async {
        final originals = <SourceSnapshot?>[
          for (final ref in evidence)
            await controller.memory.readSource(
              ref.sourceId,
              revision: ref.revision,
            ),
        ];
        final names = await controller.memory.speakerNamesFor(
          originals.map((original) => original?.input.meetingId),
        );
        return (originals: originals, names: names);
      })
      .then((snapshot) => snapshot.value);
  final meetings = {
    for (final meeting in controller.meetings) meeting.id: meeting,
  };
  return showModalBottomSheet<Object>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    backgroundColor: AgpThemeTokens.of(context).surfaceElevated,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(AgpThemeTokens.of(context).radiusXl),
      ),
      side: BorderSide(color: AgpThemeTokens.of(context).borderSubtle),
    ),
    constraints: const BoxConstraints(maxWidth: 560),
    builder: (context) {
      final tokens = AgpThemeTokens.of(context);
      final theme = Theme.of(context);
      return SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .65,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 10, bottom: 2),
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: tokens.borderStrong,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 6, 8, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Sources',
                        style: theme.textTheme.titleLarge?.copyWith(
                          color: tokens.textPrimary,
                        ),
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
              Divider(height: 1, color: tokens.borderSubtle),
              Flexible(
                child: FutureBuilder(
                  future: sources,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState != ConnectionState.done) {
                      return Padding(
                        padding: EdgeInsets.all(tokens.spaceXl),
                        child: const Center(
                          child: DuoLoader(
                            size: 56,
                            semanticLabel: 'Loading sources',
                          ),
                        ),
                      );
                    }
                    final originals = snapshot.data?.originals;
                    final noteLabels = [
                      for (final citation in notes)
                        noteEvidenceLabel(
                          readSavedNote(controller.notes, citation).note,
                        ),
                    ];
                    return ListView(
                      shrinkWrap: true,
                      padding: const EdgeInsets.only(bottom: 16),
                      children: [
                        if (evidence.isNotEmpty)
                          const _SourceSection('Transcript evidence'),
                        for (final (index, ref) in evidence.indexed)
                          ListTile(
                            hoverColor: tokens.surfaceHover,
                            leading: DecoratedBox(
                              decoration: BoxDecoration(
                                color: tokens.citationBg,
                                borderRadius: BorderRadius.circular(
                                  tokens.radiusSm,
                                ),
                                border: Border.all(
                                  color: tokens.citationBorder,
                                ),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(6),
                                child: Icon(
                                  Icons.source_outlined,
                                  size: 16,
                                  color: tokens.citationText,
                                ),
                              ),
                            ),
                            title: Text(
                              switch (originals?[index]?.input) {
                                final input? => transcriptLabel(
                                  context,
                                  controller,
                                  input,
                                  names:
                                      snapshot.data?.names[input.meetingId] ??
                                      const SpeakerNames.empty(),
                                ),
                                null => 'Transcript passage unavailable',
                              },
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: tokens.textPrimary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            subtitle: Text(
                              ref.startUtf16 == null
                                  ? 'Full transcript ${citationNumber?.call(ref) ?? index + 1}'
                                  : 'Excerpt ${citationNumber?.call(ref) ?? index + 1}',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: tokens.textSecondary,
                              ),
                            ),
                            onTap: () => Navigator.pop(context, ref),
                          ),
                        if (notes.isNotEmpty)
                          _SourceSection(
                            noteLabels.every((label) => label == 'User note')
                                ? 'User notes'
                                : 'Meeting notes',
                          ),
                        for (final (index, citation) in notes.indexed)
                          ListTile(
                            hoverColor: tokens.surfaceHover,
                            leading: DecoratedBox(
                              decoration: BoxDecoration(
                                color: tokens.accentSoft,
                                borderRadius: BorderRadius.circular(
                                  tokens.radiusSm,
                                ),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(6),
                                child: Icon(
                                  Icons.notes_outlined,
                                  size: 16,
                                  color: tokens.accent,
                                ),
                              ),
                            ),
                            title: Text(
                              notes.length == 1 && citationNumber == null
                                  ? noteLabels[index]
                                  : '${noteLabels[index]} ${citationNumber?.call(citation) ?? index + 1}',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: tokens.textPrimary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            subtitle: switch (meetings[citation.meetingId]) {
                              final meeting? => Text(
                                meetingDisplayTitle(context, meeting),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: tokens.textSecondary,
                                ),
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
      );
    },
  );
}

class _SourceSection extends StatelessWidget {
  const _SourceSection(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelMedium
            ?.copyWith(color: tokens.textMuted, letterSpacing: 0.4),
      ),
    );
  }
}

const deletedByRetention = 'This source was deleted by retention.';

Future<void> showSavedNoteEvidence(
  BuildContext context,
  DesktopNotes notes,
  NoteCitation citation, {
  MemoryStore? memory,
}) async {
  final saved = readSavedNote(notes, citation);
  final deleted =
      saved.note == null &&
      (await memory?.meetingDeletedByRetention(citation.meetingId) ?? false);
  if (!context.mounted) return;
  return showDialog<void>(
    context: context,
    builder: (context) {
      final tokens = AgpThemeTokens.of(context);
      final theme = Theme.of(context);
      final unavailable = saved.note == null;
      return AlertDialog(
        title: Text('${noteEvidenceLabel(saved.note)} citation'),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: unavailable ? tokens.warningSoft : tokens.surfaceSubtle,
                borderRadius: BorderRadius.circular(tokens.radiusMd),
                border: Border.all(
                  color: unavailable
                      ? tokens.warning.withValues(alpha: 0.35)
                      : tokens.borderSubtle,
                ),
              ),
              child: Padding(
                padding: EdgeInsets.all(tokens.spaceMd),
                child: SelectableText(
                  saved.note?.text ??
                      (deleted ? deletedByRetention : saved.unavailable!),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: unavailable ? tokens.warning : tokens.textPrimary,
                    height: 1.5,
                  ),
                ),
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      );
    },
  );
}
