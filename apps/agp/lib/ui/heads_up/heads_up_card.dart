import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';

import '../../desktop_heads_up.dart';
import '../../desktop_heads_up_calendar.dart';
import '../../desktop_integrations.dart' show IntegrationReceipt;
import '../../desktop_speech_run.dart' show speechEpochName, speechRouteName;
import '../duo/duo_mark.dart';
import '../theme/agp_theme_tokens.dart';
import 'heads_up_style.dart';

/// One Heads Up item: kind, status, title, who said it and when, the quoted
/// evidence and the item's actions. Earlier versions, full turns and the
/// recording details sit under "Details".
class HeadsUpItemCard extends StatefulWidget {
  const HeadsUpItemCard({
    super.key,
    required this.item,
    required this.status,
    required this.draft,
    this.calendarReceipt,
    this.focused = false,
    this.initiallyExpanded = false,
    this.onEditTitle,
    this.onToggleDismiss,
    this.onCalendarDraft,
    this.onJumpToTurn,
    this.onOpenReceiptUrl,
    this.onSeen,
    this.state,
    this.onToggleDone,
    this.onSnooze,
    this.onRemind,
    this.onSlackDraft,
    this.onOpenMeeting,
    this.speakerNames,
    this.meetingNames,
  });

  final HeadsUpItem item;
  final Future<Map<String, SpeakerNames>> Function(HeadsUpItem)? speakerNames;
  final SpeakerNames? meetingNames;
  final HeadsUpStatus status;
  final HeadsUpCalendarFields draft;
  final IntegrationReceipt? calendarReceipt;

  /// Highlights the card, e.g. when opened from a pop-up.
  final bool focused;
  final bool initiallyExpanded;
  final VoidCallback? onEditTitle;
  final VoidCallback? onToggleDismiss;

  /// Null hides the calendar button.
  final VoidCallback? onCalendarDraft;

  /// Null shows the timestamp without a jump.
  final ValueChanged<FinalizedSpeechTurn>? onJumpToTurn;
  final ValueChanged<Uri>? onOpenReceiptUrl;

  /// Called when the user opens the item, so it stops showing as new.
  final VoidCallback? onSeen;

  /// Done, snoozed and reminder state. Null hides the state chips.
  final HeadsUpItemState? state;

  /// Each null hides its button.
  final VoidCallback? onToggleDone;
  final ValueChanged<DateTime>? onSnooze;
  final ValueChanged<DateTime>? onRemind;
  final VoidCallback? onSlackDraft;

  /// Opens the meeting a quote came from, e.g. an earlier meeting.
  final void Function(String meetingId, FinalizedSpeechTurn turn)?
  onOpenMeeting;

  @override
  State<HeadsUpItemCard> createState() => _HeadsUpItemCardState();
}

class _HeadsUpItemCardState extends State<HeadsUpItemCard> {
  late bool _expanded = widget.initiallyExpanded;
  late Future<Map<String, SpeakerNames>>? _names = widget.speakerNames?.call(
    widget.item,
  );

  @override
  void didUpdateWidget(covariant HeadsUpItemCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.item.id != oldWidget.item.id ||
        widget.item.history.length != oldWidget.item.history.length ||
        widget.speakerNames != oldWidget.speakerNames) {
      _names = widget.speakerNames?.call(widget.item);
    }
  }

  void _toggle() {
    setState(() => _expanded = !_expanded);
    if (_expanded) widget.onSeen?.call();
  }

  @override
  Widget build(BuildContext context) =>
      FutureBuilder<Map<String, SpeakerNames>>(
        future: _names,
        builder: (context, snapshot) =>
            _buildCard(context, snapshot.data ?? const {}),
      );

  Widget _buildCard(BuildContext context, Map<String, SpeakerNames> names) {
    String speakerLabel(FinalizedSpeechTurn turn) {
      final current = turn.meetingId == widget.item.meetingId
          ? widget.meetingNames
          : null;
      return (current ?? names[turn.meetingId])
              ?.forTrack(turn.track)
              .label(turn.speaker) ??
          turn.speaker;
    }

    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);
    final item = widget.item;
    final latest = item.history.last;
    final style = HeadsUpKindStyle.of(latest.kind, tokens);
    final dismissed = item.dismissed;
    final actionLine = headsUpActionLine(latest, widget.draft);
    final factLine = headsUpFactLine(
      item,
      speakerLabel: (speaker) => headsUpAskedBy(item, speaker, {
        ...names,
        item.meetingId: ?widget.meetingNames,
      }),
    );
    final state = widget.state;
    final done = state?.done ?? false;
    final snoozed = state?.snoozedUntil?.isAfter(DateTime.now()) ?? false;
    final crossMeeting = const {
      HeadsUpKind.pastConflict,
      HeadsUpKind.prep,
    }.contains(latest.kind);
    final firstTurn = latest.evidence.firstOrNull?.turn;
    final highlight = widget.focused
        ? tokens.accent
        : widget.status == HeadsUpStatus.fresh
        ? style.foreground.withValues(alpha: 0.55)
        : tokens.borderSubtle;

    return Opacity(
      opacity: dismissed ? 0.72 : 1,
      child: Material(
        color: widget.focused ? tokens.surfaceSelected : tokens.surface,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.radiusMd),
          side: BorderSide(color: highlight, width: widget.focused ? 1.5 : 1),
        ),
        child: Stack(
          children: [
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: 4,
              child: ColoredBox(
                color: dismissed ? tokens.borderStrong : style.foreground,
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  tokens.spaceMd,
                  tokens.spaceSm + 2,
                  tokens.spaceSm,
                  tokens.spaceXs,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Wrap(
                            spacing: tokens.spaceXs,
                            runSpacing: tokens.spaceXs,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              HeadsUpKindChip(latest.kind),
                              HeadsUpStatusChip(widget.status),
                              if (item.editedTitle != null)
                                HeadsUpChip(
                                  label: 'Edited',
                                  foreground: tokens.textMuted,
                                  background: tokens.surfaceSubtle,
                                  outlined: true,
                                ),
                              if (headsUpFacts(item)?['yours'] == true)
                                HeadsUpChip(
                                  label: 'Yours',
                                  icon: Icons.person_outline,
                                  foreground: tokens.accent,
                                  background: tokens.accentSoft,
                                ),
                              if (done)
                                HeadsUpChip(
                                  label: 'Done',
                                  icon: Icons.check_circle_outline,
                                  foreground: tokens.success,
                                  background: tokens.successSoft,
                                ),
                              if (snoozed)
                                HeadsUpChip(
                                  label:
                                      'Snoozed until '
                                      '${headsUpWhen(state!.snoozedUntil!)}',
                                  icon: Icons.snooze,
                                  foreground: tokens.textMuted,
                                  background: tokens.surfaceSubtle,
                                  outlined: true,
                                ),
                              if (state?.remindAt case final at?)
                                HeadsUpChip(
                                  label: 'Reminder ${headsUpWhen(at)}',
                                  icon: Icons.notifications_none,
                                  foreground: tokens.textMuted,
                                  background: tokens.surfaceSubtle,
                                  outlined: true,
                                ),
                            ],
                          ),
                        ),
                        if (firstTurn != null)
                          Text(
                            headsUpOffset(firstTurn.startMs),
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: tokens.textMuted,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        if (!dismissed &&
                            widget.status == HeadsUpStatus.fresh) ...[
                          SizedBox(width: tokens.spaceXs),
                          const DuoMark(
                            size: 22,
                            pose: DuoPose.headsUp,
                            animate: false,
                          ),
                        ],
                      ],
                    ),
                    SizedBox(height: tokens.spaceXs + 2),
                    InkWell(
                      onTap: _toggle,
                      borderRadius: BorderRadius.circular(tokens.radiusSm),
                      child: Text(
                        headsUpTitle(item),
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: dismissed || done
                              ? tokens.textMuted
                              : tokens.textPrimary,
                          fontWeight: FontWeight.w700,
                          decoration: dismissed || done
                              ? TextDecoration.lineThrough
                              : null,
                          decorationColor: tokens.textMuted,
                        ),
                      ),
                    ),
                    if (actionLine != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Row(
                          children: [
                            Icon(
                              Icons.event_outlined,
                              size: 14,
                              color: style.foreground,
                            ),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                actionLine,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: style.foreground,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (factLine != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          factLine,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: style.foreground,
                          ),
                        ),
                      ),
                    for (final source in latest.evidence)
                      Padding(
                        padding: EdgeInsets.only(top: tokens.spaceSm),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            HeadsUpQuote(
                              source: source,
                              speaker: speakerLabel(source.turn),
                              accent: dismissed
                                  ? tokens.borderStrong
                                  : style.foreground,
                              // A quote from another meeting cannot jump
                              // in this transcript.
                              onJump:
                                  source.turn.meetingId == item.meetingId &&
                                      !crossMeeting
                                  ? widget.onJumpToTurn
                                  : null,
                            ),
                            if (widget.onOpenMeeting case final open?
                                when crossMeeting ||
                                    source.turn.meetingId != item.meetingId)
                              TextButton.icon(
                                style: TextButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  foregroundColor: tokens.textSecondary,
                                ),
                                onPressed: () =>
                                    open(source.turn.meetingId, source.turn),
                                icon: const Icon(Icons.open_in_new, size: 14),
                                label: const Text('Open in meeting'),
                              ),
                          ],
                        ),
                      ),
                    if (widget.calendarReceipt case final receipt?)
                      Padding(
                        padding: EdgeInsets.only(top: tokens.spaceSm),
                        child: _ReceiptBanner(
                          receipt: receipt,
                          onOpen: widget.onOpenReceiptUrl,
                        ),
                      ),
                    SizedBox(height: tokens.spaceXs),
                    Wrap(
                      spacing: tokens.spaceXs,
                      runSpacing: 0,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (widget.onCalendarDraft case final calendar?
                            when headsUpCanCalendar(item))
                          TextButton.icon(
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              backgroundColor: tokens.accentSoft,
                              foregroundColor: tokens.accent,
                            ),
                            onPressed: calendar,
                            icon: const Icon(Icons.event_outlined, size: 15),
                            label: Text(
                              widget.draft.start.isNotEmpty &&
                                      widget.draft.event != null
                                  ? 'Approve event'
                                  : 'Calendar draft',
                            ),
                          ),
                        if (widget.onToggleDone case final toggle?
                            when !dismissed)
                          TextButton.icon(
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              foregroundColor: done
                                  ? tokens.textSecondary
                                  : tokens.success,
                            ),
                            onPressed: toggle,
                            icon: Icon(
                              done ? Icons.undo : Icons.check,
                              size: 15,
                            ),
                            label: Text(done ? 'Reopen' : 'Mark done'),
                          ),
                        if (widget.onSlackDraft case final slack?
                            when !dismissed && !done)
                          TextButton.icon(
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                            ),
                            onPressed: slack,
                            icon: const Icon(Icons.forum_outlined, size: 15),
                            label: const Text('Slack follow-up'),
                          ),
                        if (widget.onRemind case final remind?
                            when !dismissed && !done)
                          HeadsUpTimeMenu(
                            label: 'Remind me',
                            icon: Icons.notifications_none,
                            onPicked: remind,
                          ),
                        if (widget.onSnooze case final snooze?
                            when !dismissed && !done)
                          HeadsUpTimeMenu(
                            label: 'Snooze',
                            icon: Icons.snooze,
                            onPicked: snooze,
                          ),
                        if (!dismissed && widget.onEditTitle != null)
                          TextButton(
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                            ),
                            onPressed: widget.onEditTitle,
                            child: const Text('Edit title'),
                          ),
                        if (widget.onToggleDismiss != null)
                          TextButton(
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              foregroundColor: tokens.textSecondary,
                            ),
                            onPressed: widget.onToggleDismiss,
                            child: Text(dismissed ? 'Restore' : 'Dismiss'),
                          ),
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            foregroundColor: tokens.textSecondary,
                          ),
                          onPressed: _toggle,
                          icon: Icon(
                            _expanded ? Icons.expand_less : Icons.expand_more,
                            size: 16,
                          ),
                          label: Text(
                            item.history.length > 1
                                ? 'Details · ${item.history.length - 1} earlier'
                                : 'Details',
                          ),
                        ),
                      ],
                    ),
                    if (_expanded)
                      _details(context, tokens, theme, speakerLabel),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _details(
    BuildContext context,
    AgpThemeTokens tokens,
    ThemeData theme,
    String Function(FinalizedSpeechTurn) speakerLabel,
  ) {
    final item = widget.item;
    final latest = item.history.last;
    final muted = theme.textTheme.labelSmall?.copyWith(color: tokens.textMuted);
    return Padding(
      padding: EdgeInsets.only(bottom: tokens.spaceSm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Divider(height: tokens.spaceMd, color: tokens.borderSubtle),
          if (item.editedTitle != null)
            Padding(
              padding: EdgeInsets.only(bottom: tokens.spaceXs),
              child: Text('Detected as: ${latest.title}', style: muted),
            ),
          for (final source in latest.evidence) ...[
            Text(
              '${speakerLabel(source.turn)} · ${speechRouteName(source.turn.track)} · '
              '${_seconds(source.turn.startMs)}–${_seconds(source.turn.endMs)} s · '
              '${speechEpochName(source.turn.epoch)} · '
              'Connection ${source.turn.connection}',
              style: muted,
            ),
            if (source.quote != source.turn.text)
              Padding(
                padding: const EdgeInsets.only(top: 2, bottom: 4),
                child: SelectableText(
                  'Full turn: “${source.turn.text}”',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.textSecondary,
                  ),
                ),
              )
            else
              const SizedBox(height: 4),
          ],
          if (item.history.length > 1) ...[
            SizedBox(height: tokens.spaceXs),
            Text(
              'Earlier versions',
              style: theme.textTheme.labelMedium?.copyWith(
                color: tokens.textSecondary,
                fontWeight: FontWeight.w700,
              ),
            ),
            for (final revision in item.history.reversed.skip(1))
              Padding(
                padding: EdgeInsets.only(top: tokens.spaceXs),
                child: _EarlierVersion(revision, speakerLabel),
              ),
          ],
        ],
      ),
    );
  }
}

String _seconds(int ms) => (ms / 1000).toStringAsFixed(1);

/// One quoted source: the quote, who said it and a jump to when.
class HeadsUpQuote extends StatelessWidget {
  const HeadsUpQuote({
    super.key,
    required this.source,
    required this.accent,
    this.onJump,
    this.maxLines,
    this.speaker,
  });

  final HeadsUpEvidence source;
  final Color accent;
  final ValueChanged<FinalizedSpeechTurn>? onJump;
  final int? maxLines;
  final String? speaker;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);
    final turn = source.turn;
    final time = headsUpOffset(turn.startMs);
    final quoteStyle = theme.textTheme.bodyMedium?.copyWith(
      color: tokens.textPrimary,
      fontStyle: FontStyle.italic,
      height: 1.35,
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.surfaceSubtle,
        borderRadius: BorderRadius.circular(tokens.radiusSm),
        border: Border(left: BorderSide(color: accent, width: 2.5)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 6, 6, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            maxLines == null
                ? SelectableText('“${source.quote}”', style: quoteStyle)
                : Text(
                    '“${source.quote}”',
                    style: quoteStyle,
                    maxLines: maxLines,
                    overflow: TextOverflow.ellipsis,
                  ),
            const SizedBox(height: 2),
            Row(
              children: [
                Icon(
                  Icons.person_outline,
                  size: 13,
                  color: tokens.textSecondary,
                ),
                const SizedBox(width: 3),
                Flexible(
                  child: Text(
                    speaker ?? turn.speaker,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: tokens.textSecondary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                if (onJump case final jump?)
                  Tooltip(
                    message: 'Jump to $time in the transcript',
                    child: InkWell(
                      borderRadius: BorderRadius.circular(999),
                      onTap: () => jump(turn),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.play_arrow_rounded,
                              size: 14,
                              color: tokens.accent,
                            ),
                            Text(
                              time,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: tokens.accent,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  )
                else
                  Text(
                    time,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: tokens.textMuted,
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _EarlierVersion extends StatelessWidget {
  const _EarlierVersion(this.revision, this.speakerLabel);

  final HeadsUpRevision revision;
  final String Function(FinalizedSpeechTurn) speakerLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: tokens.spaceXs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            HeadsUpChip(
              label: 'Superseded',
              foreground: tokens.textMuted,
              background: tokens.surfaceSubtle,
              outlined: true,
            ),
            Text(
              '${headsUpRevisionLabel(revision)} · ${revision.title}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: tokens.textSecondary,
              ),
            ),
          ],
        ),
        for (final source in revision.evidence)
          Padding(
            padding: const EdgeInsets.only(left: 8, top: 2),
            child: Text(
              '${speakerLabel(source.turn)} · ${headsUpOffset(source.turn.startMs)} · '
              '“${source.quote}”',
              style: theme.textTheme.bodySmall?.copyWith(
                color: tokens.textMuted,
              ),
            ),
          ),
      ],
    );
  }
}

class _ReceiptBanner extends StatelessWidget {
  const _ReceiptBanner({required this.receipt, this.onOpen});

  final IntegrationReceipt receipt;
  final ValueChanged<Uri>? onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.successSoft,
        borderRadius: BorderRadius.circular(tokens.radiusSm),
        border: Border.all(color: tokens.success.withValues(alpha: 0.3)),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: tokens.spaceSm, vertical: 2),
        child: Wrap(
          spacing: tokens.spaceXs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Icon(Icons.check_circle_outline, size: 15, color: tokens.success),
            Text(
              'Calendar event confirmed',
              style: theme.textTheme.labelMedium?.copyWith(
                color: tokens.success,
              ),
            ),
            if (receipt.sourceUrl case final url? when onOpen != null)
              TextButton(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: () => onOpen!(url),
                child: const Text('Open event'),
              ),
          ],
        ),
      ),
    );
  }
}

/// How the list orders items.
enum HeadsUpGrouping { kind, time }

/// The list body: sections by kind (what needs attention first) or one
/// newest-first timeline. [card] builds each item.
List<Widget> headsUpListChildren({
  required BuildContext context,
  required List<HeadsUpItem> items,
  required HeadsUpGrouping grouping,
  required Widget Function(HeadsUpItem item) card,
  bool Function(HeadsUpItem item)? resting,
}) {
  final tokens = AgpThemeTokens.of(context);
  final theme = Theme.of(context);
  Widget spaced(Widget child) => Padding(
    padding: EdgeInsets.only(bottom: tokens.spaceSm),
    child: child,
  );
  if (resting != null) {
    // Done and snoozed items wait at the end, out of the way.
    final later = items.where(resting).toList();
    if (later.isNotEmpty) {
      return [
        ...headsUpListChildren(
          context: context,
          items: [
            for (final item in items)
              if (!later.contains(item)) item,
          ],
          grouping: grouping,
          card: card,
        ),
        Padding(
          padding: EdgeInsets.only(
            top: tokens.spaceXs,
            bottom: tokens.spaceXs + 2,
          ),
          child: Row(
            children: [
              Icon(Icons.done_all, size: 16, color: tokens.textMuted),
              const SizedBox(width: 6),
              Text(
                'DONE AND SNOOZED',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: tokens.textMuted,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.8,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '${later.length}',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: tokens.textMuted,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(child: Divider(color: tokens.borderSubtle)),
            ],
          ),
        ),
        for (final item in later) spaced(card(item)),
      ];
    }
  }
  if (grouping == HeadsUpGrouping.time) {
    int said(HeadsUpItem item) => item.history.last.evidence.fold(
      0,
      (latest, source) =>
          source.turn.startMs > latest ? source.turn.startMs : latest,
    );
    final sorted = [...items]..sort((a, b) => said(b).compareTo(said(a)));
    return [for (final item in sorted) spaced(card(item))];
  }
  return [
    for (final kind in headsUpKindOrder)
      if (items.where((item) => item.history.last.kind == kind).toList()
          case final group when group.isNotEmpty) ...[
        Padding(
          padding: EdgeInsets.only(
            top: tokens.spaceXs,
            bottom: tokens.spaceXs + 2,
          ),
          child: Builder(
            builder: (context) {
              final style = HeadsUpKindStyle.of(kind, tokens);
              return Row(
                children: [
                  Icon(style.icon, size: 16, color: style.foreground),
                  const SizedBox(width: 6),
                  Text(
                    style.plural.toUpperCase(),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: style.foreground,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.8,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '${group.length}',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: tokens.textMuted,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: Divider(color: tokens.borderSubtle)),
                ],
              );
            },
          ),
        ),
        for (final item in group) spaced(card(item)),
      ],
  ];
}

/// Grouping toggle, new count and "Mark all seen".
class HeadsUpToolbar extends StatelessWidget {
  const HeadsUpToolbar({
    super.key,
    required this.grouping,
    required this.onGrouping,
    required this.newCount,
    this.onMarkAllSeen,
  });

  final HeadsUpGrouping grouping;
  final ValueChanged<HeadsUpGrouping> onGrouping;
  final int newCount;
  final VoidCallback? onMarkAllSeen;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return Wrap(
      spacing: tokens.spaceSm,
      runSpacing: tokens.spaceXs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SegmentedButton<HeadsUpGrouping>(
          showSelectedIcon: false,
          style: SegmentedButton.styleFrom(
            visualDensity: VisualDensity.compact,
            textStyle: theme.textTheme.labelMedium,
          ),
          segments: const [
            ButtonSegment(
              value: HeadsUpGrouping.kind,
              label: Text('By kind'),
              icon: Icon(Icons.category_outlined, size: 15),
            ),
            ButtonSegment(
              value: HeadsUpGrouping.time,
              label: Text('By time'),
              icon: Icon(Icons.schedule, size: 15),
            ),
          ],
          selected: {grouping},
          onSelectionChanged: (value) => onGrouping(value.single),
        ),
        if (newCount > 0) ...[
          HeadsUpChip(
            label: '$newCount new',
            foreground: tokens.accentForeground,
            background: tokens.accent,
          ),
          if (onMarkAllSeen != null)
            TextButton(
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
              onPressed: onMarkAllSeen,
              child: const Text('Mark all seen'),
            ),
        ],
      ],
    );
  }
}

/// Shown when a meeting has no Heads Up items: Duo waving.
class HeadsUpEmptyState extends StatelessWidget {
  const HeadsUpEmptyState({super.key, this.live = false});

  /// Whether a recording is running, so new items may still arrive.
  final bool live;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.surfaceSubtle,
        borderRadius: BorderRadius.circular(tokens.radiusMd),
        border: Border.all(color: tokens.borderSubtle),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: tokens.spaceLg,
          vertical: tokens.spaceLg + 4,
        ),
        child: Column(
          children: [
            const DuoMark(
              size: 56,
              pose: DuoPose.waving,
              semanticLabel: 'Duo waving',
            ),
            SizedBox(height: tokens.spaceSm),
            Text(
              'No follow-ups to review yet.',
              style: theme.textTheme.titleSmall?.copyWith(
                color: tokens.textPrimary,
              ),
              textAlign: TextAlign.center,
            ),
            SizedBox(height: tokens.spaceXs),
            Text(
              live
                  ? 'Duo is listening. It will pop up when someone proposes, '
                        'decides, corrects or commits to something.'
                  : 'Duo pops up when someone proposes, decides, corrects or '
                        'commits to something during a recording.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: tokens.textMuted,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

/// A short local time: "15:30" today, else "Dec 4 09:00".
String headsUpWhen(DateTime at) {
  final local = at.toLocal();
  final now = DateTime.now();
  final hm =
      '${local.hour.toString().padLeft(2, '0')}:'
      '${local.minute.toString().padLeft(2, '0')}';
  if (local.year == now.year &&
      local.month == now.month &&
      local.day == now.day) {
    return hm;
  }
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${months[local.month - 1]} ${local.day} $hm';
}

/// The preset times offered by Snooze and Remind me, from [now].
List<(String, DateTime)> headsUpTimeChoices(DateTime now) {
  final tomorrow = DateTime(now.year, now.month, now.day + 1, 9);
  final untilMonday = (8 - now.weekday) % 7;
  final monday = DateTime(
    now.year,
    now.month,
    now.day + (untilMonday == 0 ? 7 : untilMonday),
    9,
  );
  return [
    ('In 1 hour', now.add(const Duration(hours: 1))),
    ('In 3 hours', now.add(const Duration(hours: 3))),
    ('Tomorrow 09:00', tomorrow),
    ('Next Monday 09:00', monday),
  ];
}

/// A compact button with preset times and "Pick a time…".
class HeadsUpTimeMenu extends StatelessWidget {
  const HeadsUpTimeMenu({
    super.key,
    required this.label,
    required this.icon,
    required this.onPicked,
  });

  final String label;
  final IconData icon;
  final ValueChanged<DateTime> onPicked;

  Future<void> _pick(BuildContext context) async {
    final now = DateTime.now();
    final day = await showDatePicker(
      context: context,
      initialDate: now,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 365)),
    );
    if (day == null || !context.mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(now.add(const Duration(hours: 1))),
    );
    if (time == null) return;
    final at = DateTime(day.year, day.month, day.day, time.hour, time.minute);
    if (at.isAfter(DateTime.now())) onPicked(at);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    return MenuAnchor(
      menuChildren: [
        for (final (name, at) in headsUpTimeChoices(DateTime.now()))
          MenuItemButton(onPressed: () => onPicked(at), child: Text(name)),
        MenuItemButton(
          onPressed: () => _pick(context),
          child: const Text('Pick a time…'),
        ),
      ],
      builder: (context, controller, _) => TextButton.icon(
        style: TextButton.styleFrom(
          visualDensity: VisualDensity.compact,
          foregroundColor: tokens.textSecondary,
        ),
        onPressed: () =>
            controller.isOpen ? controller.close() : controller.open(),
        icon: Icon(icon, size: 15),
        label: Text(label),
      ),
    );
  }
}
