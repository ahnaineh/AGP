import 'dart:async';

import 'package:agp_agent/agp_agent.dart' show NoteCitation;
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../desktop_controller.dart';
import '../../desktop_evidence.dart';
import '../../desktop_meeting_picker.dart';
import '../../desktop_speech_run.dart';
import '../theme/agp_theme_tokens.dart';

/// Viewport width threshold above which the Evidence Inspector renders as a
/// right-hand desktop side panel rather than a modal BottomSheet + AlertDialog.
///
/// Must stay at `1100` to preserve the `< 1100px` bottom-sheet contract.
const double kEvidenceInspectorDesktopWidth = 1100.0;

const _historicalRevisionNotice =
    'Historical citation. A newer source revision exists. Ask again for current evidence.';

/// Verified transcript evidence payload ready for the desktop side panel or
/// narrow modal dialog.
@immutable
class VerifiedEvidenceEntry {
  const VerifiedEvidenceEntry({
    required this.label,
    required this.text,
    required this.newerRevision,
    this.meetingId,
    this.meetingTitle,
    this.speaker,
    this.timeRange,
    this.citationNumber,
    this.isFullTranscript = false,
    this.sourceRef,
    this.save,
  });

  /// Creates an entry from an existing [EvidencePreview] record.
  factory VerifiedEvidenceEntry.fromPreview(
    EvidencePreview preview, {
    String? meetingId,
    String? meetingTitle,
    String? speaker,
    String? timeRange,
    int? citationNumber,
    bool isFullTranscript = false,
    SourceRef? sourceRef,
  }) => VerifiedEvidenceEntry(
    label: preview.label,
    text: preview.text,
    newerRevision: preview.newerRevision,
    meetingId: meetingId,
    meetingTitle: meetingTitle,
    speaker: speaker,
    timeRange: timeRange,
    citationNumber: citationNumber,
    isFullTranscript: isFullTranscript,
    sourceRef: sourceRef,
    save: preview.save,
  );

  final String label;
  final String text;
  final bool newerRevision;
  final String? meetingId;
  final String? meetingTitle;
  final String? speaker;
  final String? timeRange;
  final int? citationNumber;
  final bool isFullTranscript;
  final SourceRef? sourceRef;
  final Future<void> Function()? save;

  EvidencePreview toEvidencePreview() =>
      (label: label, text: text, newerRevision: newerRevision, save: save);
}

/// Re-verifies a pinned [SourceRef] against [DesktopController.memory] before
/// displaying its text.
///
/// Always fails closed (throws [StateError]) if the underlying source was
/// deleted, excluded, or otherwise became unavailable.
Future<VerifiedEvidenceEntry> verifyTranscriptEvidence(
  BuildContext context, {
  required DesktopController controller,
  required SourceRef ref,
  int? citationNumber,
  String? interruptedRunId,
  Future<void> Function(SourceRef)? onSaveNote,
}) async {
  final snapshot = await controller.memory.readSource(
    ref.sourceId,
    revision: ref.revision,
  );
  if (!context.mounted) {
    throw StateError('Evidence view was closed before verification finished.');
  }
  final input = snapshot?.input;
  if (input == null &&
      await controller.memory.sourceDeletedByRetention(ref.sourceId)) {
    return VerifiedEvidenceEntry(
      label: 'Transcript passage',
      text: deletedByRetention,
      newerRevision: false,
      citationNumber: citationNumber,
      sourceRef: ref,
    );
  }
  if (!context.mounted) {
    throw StateError('Evidence view was closed before verification finished.');
  }
  final String text;
  final bool newerRevision;
  if (interruptedRunId != null) {
    text = (await controller.openPartialEvidence(interruptedRunId, ref)).text;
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
  if (!context.mounted) {
    throw StateError('Evidence view was closed before verification finished.');
  }

  final names = input?.kind == SourceKind.transcript
      ? await controller.memory.speakerNames(input?.meetingId)
      : const SpeakerNames.empty();
  if (!context.mounted) {
    throw StateError('Evidence view was closed before verification finished.');
  }

  String? meetingTitle;
  String? speaker;
  String? timeRange;
  if (input != null) {
    final meeting = controller.meetings
        .where((item) => item.id == input.meetingId)
        .firstOrNull;
    meetingTitle = meeting == null
        ? 'Transcript'
        : meetingDisplayTitle(context, meeting);
    final speech = speechSource(input);
    final original = input.speakerLabel;
    if (original != null) speaker = names.forSource(input).label(original);
    if (speech != null) {
      speaker = names.forSource(input).label(speech.speaker);
      timeRange = speech.time;
    } else if (input.startMs != null && input.endMs != null) {
      timeRange = '${input.startMs! / 1000}–${input.endMs! / 1000} s';
    }
  }

  return VerifiedEvidenceEntry(
    label: input == null
        ? 'Transcript passage'
        : transcriptLabel(context, controller, input, names: names),
    text: names.transcript(input, text),
    newerRevision: newerRevision,
    meetingId: input?.meetingId,
    meetingTitle: meetingTitle,
    speaker: speaker,
    timeRange: timeRange,
    citationNumber: citationNumber,
    isFullTranscript: ref.startUtf16 == null,
    sourceRef: ref,
    save: onSaveNote != null && ref.startUtf16 != null && !ref.historical
        ? () => onSaveNote(ref)
        : null,
  );
}

/// Callback invoked when the user jumps from a verified citation to its
/// source meeting in the Meetings library.
typedef OpenEvidenceMeetingCallback = Future<void> Function(
  String meetingId,
  SourceRef? ref,
);

/// Sleek right-hand desktop Evidence Inspector panel (340–380px wide).
///
/// Displays verified citation cards with speaker/timestamp metadata, warm
/// historical revision notices, quote copy, optional note saving, and an
/// "Open in meeting" jump action. Never renders raw `sourceId` strings.
class EvidenceInspectorPanel extends StatefulWidget {
  const EvidenceInspectorPanel({
    super.key,
    required this.entry,
    required this.onClose,
    this.sources = const [],
    this.noteCitations = const [],
    this.activeSourceIndex,
    this.citationNumber,
    this.onSelectSource,
    this.onSelectNoteCitation,
    this.onOpenInMeeting,
    this.width = 360,
  });

  final VerifiedEvidenceEntry entry;
  final VoidCallback onClose;
  final List<SourceRef> sources;
  final List<NoteCitation> noteCitations;
  final int? activeSourceIndex;
  final int? Function(Object)? citationNumber;
  final ValueChanged<int>? onSelectSource;
  final ValueChanged<NoteCitation>? onSelectNoteCitation;
  final OpenEvidenceMeetingCallback? onOpenInMeeting;
  final double width;

  @override
  State<EvidenceInspectorPanel> createState() => _EvidenceInspectorPanelState();
}

class _EvidenceInspectorPanelState extends State<EvidenceInspectorPanel> {
  bool _copied = false;
  Timer? _resetTimer;

  @override
  void didUpdateWidget(covariant EvidenceInspectorPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entry.text != widget.entry.text) {
      _resetTimer?.cancel();
      _copied = false;
    }
  }

  @override
  void dispose() {
    _resetTimer?.cancel();
    super.dispose();
  }

  Future<void> _copyQuote() async {
    await Clipboard.setData(ClipboardData(text: widget.entry.text));
    if (!mounted) return;
    setState(() => _copied = true);
    _resetTimer?.cancel();
    _resetTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final entry = widget.entry;
    final totalCount = widget.sources.length + widget.noteCitations.length;

    return SizedBox(
      width: widget.width,
      child: Material(
        color: tokens.sidebarSurface,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(left: BorderSide(color: tokens.borderSubtle)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Panel header
              Padding(
                padding: EdgeInsets.fromLTRB(
                  tokens.spaceLg,
                  tokens.spaceMd,
                  tokens.spaceSm,
                  tokens.spaceMd,
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: tokens.citationBg,
                        borderRadius: BorderRadius.circular(tokens.radiusSm),
                        border: Border.all(color: tokens.citationBorder),
                      ),
                      child: Icon(
                        Icons.source_outlined,
                        size: 16,
                        color: tokens.citationText,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Transcript evidence',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: tokens.textPrimary,
                            ),
                          ),
                          if (totalCount > 1)
                            Text(
                              '$totalCount verified sources',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: tokens.textMuted,
                              ),
                            ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close evidence',
                      onPressed: widget.onClose,
                      icon: Icon(
                        Icons.close_rounded,
                        size: 18,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: tokens.borderSubtle),

              // Citation switcher when multiple sources belong to the turn
              if (widget.sources.length > 1 ||
                  widget.noteCitations.isNotEmpty) ...[
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    tokens.spaceLg,
                    tokens.spaceSm + 2,
                    tokens.spaceLg,
                    tokens.spaceSm + 2,
                  ),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (var i = 0; i < widget.sources.length; i++)
                        _SourceIndexChip(
                          label:
                              '${widget.citationNumber?.call(widget.sources[i]) ?? i + 1}',
                          tooltip: widget.sources[i].startUtf16 == null
                              ? 'Full transcript ${widget.citationNumber?.call(widget.sources[i]) ?? i + 1}'
                              : 'Excerpt ${widget.citationNumber?.call(widget.sources[i]) ?? i + 1}',
                          selected: widget.activeSourceIndex == i,
                          onTap: widget.onSelectSource == null
                              ? null
                              : () => widget.onSelectSource!(i),
                        ),
                      for (var i = 0; i < widget.noteCitations.length; i++)
                        _SourceIndexChip(
                          label:
                              widget.noteCitations.length == 1 &&
                                  widget.citationNumber == null
                              ? 'Note'
                              : 'Note ${widget.citationNumber?.call(widget.noteCitations[i]) ?? i + 1}',
                          tooltip: 'Open cited user note',
                          selected: false,
                          icon: Icons.notes_outlined,
                          onTap: widget.onSelectNoteCitation == null
                              ? null
                              : () => widget.onSelectNoteCitation!(
                                  widget.noteCitations[i],
                                ),
                        ),
                    ],
                  ),
                ),
                Divider(height: 1, color: tokens.borderSubtle),
              ],

              // Main verified citation content
              Expanded(
                child: ListView(
                  padding: EdgeInsets.all(tokens.spaceLg),
                  children: [
                    _VerifiedCitationCard(
                      entry: entry,
                      copied: _copied,
                      onCopyQuote: _copyQuote,
                      onOpenInMeeting:
                          widget.onOpenInMeeting != null &&
                              entry.meetingId != null
                          ? () => widget.onOpenInMeeting!(
                              entry.meetingId!,
                              entry.sourceRef,
                            )
                          : null,
                    ),
                    if (entry.save != null) ...[
                      SizedBox(height: tokens.spaceMd),
                      Container(
                        padding: EdgeInsets.all(tokens.spaceMd + 2),
                        decoration: BoxDecoration(
                          color: tokens.surface,
                          borderRadius: BorderRadius.circular(tokens.radiusLg),
                          border: Border.all(color: tokens.borderSubtle),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              assistantNoteExplanation,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: tokens.textSecondary,
                              ),
                            ),
                            SizedBox(height: tokens.spaceSm),
                            OutlinedButton.icon(
                              onPressed: () => saveEvidenceNote(
                                context,
                                entry.toEvidencePreview(),
                                () {},
                              ),
                              icon: const Icon(
                                Icons.note_add_outlined,
                                size: 16,
                              ),
                              label: const Text(saveAssistantNoteLabel),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SourceIndexChip extends StatelessWidget {
  const _SourceIndexChip({
    required this.label,
    required this.tooltip,
    required this.selected,
    this.icon,
    this.onTap,
  });

  final String label;
  final String tooltip;
  final bool selected;
  final IconData? icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return Tooltip(
      message: tooltip,
      child: Material(
        color: selected ? tokens.accent : tokens.citationBg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.radiusSm),
          side: BorderSide(
            color: selected ? tokens.accent : tokens.citationBorder,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(
                    icon,
                    size: 13,
                    color: selected
                        ? tokens.accentForeground
                        : tokens.citationText,
                  ),
                  const SizedBox(width: 4),
                ],
                Text(
                  label,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: selected
                        ? tokens.accentForeground
                        : tokens.citationText,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _VerifiedCitationCard extends StatelessWidget {
  const _VerifiedCitationCard({
    required this.entry,
    required this.copied,
    required this.onCopyQuote,
    this.onOpenInMeeting,
  });

  final VerifiedEvidenceEntry entry;
  final bool copied;
  final VoidCallback onCopyQuote;
  final VoidCallback? onOpenInMeeting;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);

    final badgeText = switch ((entry.citationNumber, entry.isFullTranscript)) {
      (final n?, true) => 'Full transcript $n',
      (final n?, false) => 'Excerpt $n',
      (null, true) => 'Full transcript',
      (null, false) => 'Verified excerpt',
    };

    return Container(
      padding: EdgeInsets.all(tokens.spaceLg),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(tokens.radiusLg),
        border: Border.all(color: tokens.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Citation kind & meeting title
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: tokens.citationBg,
                  borderRadius: BorderRadius.circular(tokens.radiusSm),
                  border: Border.all(color: tokens.citationBorder),
                ),
                child: Text(
                  badgeText,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: tokens.citationText,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Icon(Icons.verified_outlined, size: 14, color: tokens.success),
            ],
          ),
          SizedBox(height: tokens.spaceSm),
          Text(
            entry.meetingTitle ?? entry.label,
            style: theme.textTheme.titleSmall?.copyWith(
              color: tokens.textPrimary,
            ),
          ),

          // Speaker & timestamp metadata chips
          if (entry.speaker != null || entry.timeRange != null) ...[
            SizedBox(height: tokens.spaceSm),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                if (entry.speaker case final speaker?)
                  _MetadataPill(
                    icon: Icons.person_outline_rounded,
                    label: speaker,
                  ),
                if (entry.timeRange case final time?)
                  _MetadataPill(icon: Icons.schedule_rounded, label: time),
              ],
            ),
          ] else if (entry.meetingTitle != null &&
              entry.label != entry.meetingTitle) ...[
            const SizedBox(height: 4),
            Text(
              entry.label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: tokens.textMuted,
              ),
            ),
          ],

          // Historical revision warning banner
          if (entry.newerRevision) ...[
            SizedBox(height: tokens.spaceMd),
            Container(
              padding: EdgeInsets.symmetric(
                horizontal: tokens.spaceMd,
                vertical: tokens.spaceSm + 2,
              ),
              decoration: BoxDecoration(
                color: tokens.historicalNoticeBg,
                borderRadius: BorderRadius.circular(tokens.radiusMd),
                border: Border.all(
                  color: tokens.warning.withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Icon(
                      Icons.history_rounded,
                      size: 16,
                      color: tokens.historicalNoticeText,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _historicalRevisionNotice,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.historicalNoticeText,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],

          SizedBox(height: tokens.spaceMd),
          Divider(height: 1, color: tokens.borderSubtle),
          SizedBox(height: tokens.spaceMd),

          // Verified excerpt quote
          DecoratedBox(
            decoration: BoxDecoration(
              border: Border(left: BorderSide(color: tokens.accent, width: 3)),
            ),
            child: Padding(
              padding: const EdgeInsets.only(left: 12),
              child: SelectableText(
                entry.text,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: tokens.textPrimary,
                  height: 1.56,
                ),
              ),
            ),
          ),

          SizedBox(height: tokens.spaceMd),

          // Quote copy & Open in meeting actions
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              TextButton.icon(
                onPressed: onCopyQuote,
                style: TextButton.styleFrom(
                  foregroundColor: copied
                      ? tokens.success
                      : tokens.textSecondary,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                ),
                icon: Icon(
                  copied ? Icons.check_rounded : Icons.content_copy_rounded,
                  size: 15,
                ),
                label: Text(copied ? 'Copied quote' : 'Copy quote'),
              ),
              if (onOpenInMeeting != null)
                TextButton.icon(
                  onPressed: onOpenInMeeting,
                  style: TextButton.styleFrom(
                    foregroundColor: tokens.accent,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                  ),
                  icon: const Icon(Icons.open_in_new_rounded, size: 15),
                  label: const Text('Open in meeting'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MetadataPill extends StatelessWidget {
  const _MetadataPill({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: tokens.surfaceSubtle,
        borderRadius: BorderRadius.circular(tokens.radiusSm),
        border: Border.all(color: tokens.borderSubtle),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: tokens.textMuted),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: tokens.textSecondary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
