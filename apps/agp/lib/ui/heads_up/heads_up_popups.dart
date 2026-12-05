import 'dart:async';

import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';

import '../../desktop_heads_up.dart';
import '../duo/duo_mark.dart';
import '../theme/agp_theme_tokens.dart';
import 'heads_up_style.dart';

/// A Heads Up item that just appeared ([updated] false) or changed.
typedef HeadsUpChange = ({HeadsUpItem item, bool updated});

/// Finds items that are new or have a new revision since the last check.
///
/// The first check for a meeting only records what is already there, so
/// opening the app mid-meeting does not replay every earlier item.
class HeadsUpChangeTracker {
  String? _meeting;
  final _revisions = <String, int>{};

  List<HeadsUpChange> update(String? meeting, List<HeadsUpItem> items) {
    if (meeting != _meeting) {
      _meeting = meeting;
      _revisions
        ..clear()
        ..addAll({for (final item in items) item.id: item.history.length});
      return const [];
    }
    final changes = <HeadsUpChange>[];
    for (final item in items.reversed) {
      final known = _revisions[item.id];
      _revisions[item.id] = item.history.length;
      if (item.dismissed) continue;
      if (known == null || item.history.length > known) {
        changes.add((item: item, updated: known != null));
      }
    }
    return changes;
  }
}

/// Live Heads Up pop-ups: a small stack of cards with Duo, the kind, the
/// title and the quote that triggered it.
///
/// Newest on top, at most [maxVisible] at once ("+N more" beyond that). Each
/// card hides itself after [autoHide] unless the pointer is over it. Place it
/// away from the recording controls (the shell puts it top-right; the
/// recording pill sits bottom-centre).
class HeadsUpPopupStack extends StatefulWidget {
  const HeadsUpPopupStack({
    super.key,
    required this.listenable,
    required this.meeting,
    required this.items,
    this.speakerNames,
    required this.onOpen,
    this.onDismiss,
    this.onCalendarDraft,
    this.onHide,
    this.onReviewAll,
    this.onChange,
    this.reminders,
    this.onDone,
    this.onSnooze,
    this.autoHide = const Duration(seconds: 8),
    this.maxVisible = 3,
  });

  /// Items that came back (deadline, reminder, snooze, upcoming meeting).
  /// They pop up whether or not a meeting is recording. Pass
  /// `DesktopHeadsUp.takeReminders` so each shows once, including ones that
  /// fired before the stack was built.
  final List<HeadsUpReminder> Function()? reminders;

  /// Marks a resurfaced item done. Null hides the button.
  final ValueChanged<HeadsUpItem>? onDone;

  /// Snoozes a resurfaced item for an hour. Null hides the button.
  final ValueChanged<HeadsUpItem>? onSnooze;

  /// Notifies when items or the live meeting change.
  final Listenable listenable;

  /// The meeting being recorded, or null when nothing is recording.
  final String? Function() meeting;
  final List<HeadsUpItem> Function(String meeting) items;
  final Future<Map<String, SpeakerNames>> Function(HeadsUpItem)? speakerNames;
  final ValueChanged<HeadsUpItem> onOpen;
  final ValueChanged<HeadsUpItem>? onDismiss;

  /// Shown for kinds that can become a calendar event.
  final ValueChanged<HeadsUpItem>? onCalendarDraft;

  /// The user closed a card (it counts as seen).
  final ValueChanged<HeadsUpItem>? onHide;
  final VoidCallback? onReviewAll;

  /// Every new or changed item, e.g. to mirror it in the companion window.
  final ValueChanged<HeadsUpChange>? onChange;
  final Duration autoHide;
  final int maxVisible;

  @override
  State<HeadsUpPopupStack> createState() => _HeadsUpPopupStackState();
}

class _HeadsUpPopupStackState extends State<HeadsUpPopupStack> {
  final _tracker = HeadsUpChangeTracker();
  final _queue = <HeadsUpChange>[];

  /// Why each resurfaced card is showing, by item ID.
  final _reasons = <String, HeadsUpResurface>{};
  int _reminderSeq = 0;

  @override
  void initState() {
    super.initState();
    widget.listenable.addListener(_sync);
    _sync(notify: false);
  }

  @override
  void didUpdateWidget(HeadsUpPopupStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.listenable != widget.listenable) {
      oldWidget.listenable.removeListener(_sync);
      widget.listenable.addListener(_sync);
    }
  }

  @override
  void dispose() {
    widget.listenable.removeListener(_sync);
    super.dispose();
  }

  void _sync({bool notify = true}) {
    final meeting = widget.meeting();
    List<HeadsUpItem> items;
    try {
      items = meeting == null ? const [] : widget.items(meeting);
    } catch (_) {
      items = const [];
    }
    final changes = _tracker.update(meeting, items);
    final current = {for (final item in items) item.id: item};
    final returned = <HeadsUpChange>[];
    try {
      // Reminders that fired before this stack was built still show.
      for (final reminder
          in widget.reminders?.call() ?? const <HeadsUpReminder>[]) {
        if (reminder.seq <= _reminderSeq) continue;
        _reminderSeq = reminder.seq;
        _reasons[reminder.item.id] = reminder.reason;
        returned.removeWhere((r) => r.item.id == reminder.item.id);
        returned.add((item: reminder.item, updated: false));
      }
    } catch (_) {
      // Reminders are best effort.
    }
    bool replaced(String id) =>
        changes.any((change) => change.item.id == id) ||
        returned.any((change) => change.item.id == id);
    final next = [
      for (final popup in _queue)
        if (_reasons.containsKey(popup.item.id) && !replaced(popup.item.id))
          popup
        else if (meeting != null &&
            popup.item.meetingId == meeting &&
            !(current[popup.item.id]?.dismissed ?? true) &&
            !replaced(popup.item.id))
          (item: current[popup.item.id]!, updated: popup.updated),
      for (final change in changes)
        if (!returned.any((r) => r.item.id == change.item.id)) change,
      ...returned,
    ];
    _reasons.removeWhere((id, _) => !next.any((popup) => popup.item.id == id));
    for (final change in changes) {
      widget.onChange?.call(change);
    }
    if (!notify) {
      _queue
        ..clear()
        ..addAll(next);
      return;
    }
    if (mounted) {
      setState(() {
        _queue
          ..clear()
          ..addAll(next);
      });
    }
  }

  void _remove(HeadsUpItem item) {
    if (!mounted) return;
    setState(() {
      _queue.removeWhere((popup) => popup.item.id == item.id);
      _reasons.remove(item.id);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_queue.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, constraints) {
        // Fewer cards in a short window, so the stack never reaches the
        // recording controls below it.
        final fit = constraints.maxHeight.isFinite
            ? ((constraints.maxHeight - 40) / HeadsUpPopupCard.estimatedHeight)
                  .floor()
                  .clamp(1, widget.maxVisible)
            : widget.maxVisible;
        return _buildCards(context, fit);
      },
    );
  }

  Widget _buildCards(BuildContext context, int limit) {
    final tokens = AgpThemeTokens.of(context);
    final visible = _queue.reversed.take(limit).toList();
    final hidden = _queue.length - visible.length;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 380),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final popup in visible)
              // Keyed on the outer wrapper so a card keeps its state (and
              // its auto-hide timer) when cards above it come and go.
              Padding(
                key: ValueKey(
                  'heads-up-popup-${popup.item.id}-'
                  '${popup.item.history.length}',
                ),
                padding: EdgeInsets.only(bottom: tokens.spaceSm),
                child: HeadsUpPopupCard(
                  speakerNames: widget.speakerNames,
                  change: popup,
                  reason: _reasons[popup.item.id]?.label,
                  onDone:
                      widget.onDone == null ||
                          !_reasons.containsKey(popup.item.id)
                      ? null
                      : () {
                          _remove(popup.item);
                          widget.onDone!(popup.item);
                        },
                  onSnooze:
                      widget.onSnooze == null ||
                          !_reasons.containsKey(popup.item.id)
                      ? null
                      : () {
                          _remove(popup.item);
                          widget.onSnooze!(popup.item);
                        },
                  autoHide: widget.autoHide,
                  onTimeout: () => _remove(popup.item),
                  onOpen: () {
                    _remove(popup.item);
                    widget.onOpen(popup.item);
                  },
                  onHide: () {
                    _remove(popup.item);
                    widget.onHide?.call(popup.item);
                  },
                  onDismiss: widget.onDismiss == null
                      ? null
                      : () {
                          _remove(popup.item);
                          widget.onDismiss!(popup.item);
                        },
                  onCalendarDraft:
                      widget.onCalendarDraft == null ||
                          !headsUpCanCalendar(popup.item)
                      ? null
                      : () {
                          _remove(popup.item);
                          widget.onCalendarDraft!(popup.item);
                        },
                ),
              ),
            if (hidden > 0)
              Align(
                alignment: Alignment.centerRight,
                child: Material(
                  color: tokens.surfaceElevated,
                  elevation: 2,
                  shape: StadiumBorder(
                    side: BorderSide(color: tokens.borderSubtle),
                  ),
                  child: InkWell(
                    customBorder: const StadiumBorder(),
                    onTap: () {
                      setState(_queue.clear);
                      widget.onReviewAll?.call();
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      child: Text(
                        '+$hidden more · Review all',
                        style: Theme.of(context).textTheme.labelMedium
                            ?.copyWith(
                              color: tokens.accent,
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// One pop-up card. Hides after [autoHide] unless hovered.
class HeadsUpPopupCard extends StatefulWidget {
  const HeadsUpPopupCard({
    super.key,
    required this.change,
    required this.onOpen,
    required this.onHide,
    required this.onTimeout,
    this.speakerNames,
    this.onDismiss,
    this.onCalendarDraft,
    this.reason,
    this.onDone,
    this.onSnooze,
    this.autoHide = const Duration(seconds: 8),
  });

  /// Why a resurfaced item is back, e.g. "Overdue". Null for a new item.
  final String? reason;
  final VoidCallback? onDone;
  final VoidCallback? onSnooze;
  final HeadsUpChange change;
  final Future<Map<String, SpeakerNames>> Function(HeadsUpItem)? speakerNames;
  final VoidCallback onOpen;
  final VoidCallback onHide;
  final VoidCallback onTimeout;
  final VoidCallback? onDismiss;
  final VoidCallback? onCalendarDraft;
  final Duration autoHide;

  static const Duration entrance = Duration(milliseconds: 260);

  /// Rough height of one card with its gap, used to fit the stack.
  static const double estimatedHeight = 168;

  @override
  State<HeadsUpPopupCard> createState() => _HeadsUpPopupCardState();
}

class _HeadsUpPopupCardState extends State<HeadsUpPopupCard> {
  Timer? _timer;
  late final _names = widget.speakerNames?.call(widget.change.item);

  @override
  void initState() {
    super.initState();
    _start();
  }

  void _start() {
    _timer?.cancel();
    _timer = Timer(widget.autoHide, widget.onTimeout);
  }

  void _pause() {
    _timer?.cancel();
    _timer = null;
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      FutureBuilder<Map<String, SpeakerNames>>(
        future: _names,
        builder: (context, snapshot) =>
            _buildCard(context, snapshot.data ?? const {}),
      );

  Widget _buildCard(BuildContext context, Map<String, SpeakerNames> names) {
    final theme = Theme.of(context);
    final tokens = AgpThemeTokens.of(context);
    final item = widget.change.item;
    final latest = item.history.last;
    final style = HeadsUpKindStyle.of(latest.kind, tokens);
    final quote = latest.evidence.firstOrNull;
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final title = headsUpTitle(item);
    final heading = widget.reason != null
        ? '${widget.reason} · ${style.label}'
        : widget.change.updated
        ? 'Updated · ${style.label}'
        : style.label;
    final facts = headsUpFactLine(
      item,
      speakerLabel: (speaker) => headsUpAskedBy(item, speaker, names),
    );

    final card = Semantics(
      liveRegion: true,
      container: true,
      label: 'Heads up: $heading. $title',
      child: MouseRegion(
        onEnter: (_) => _pause(),
        onExit: (_) => _start(),
        child: Material(
          color: tokens.surfaceElevated,
          elevation: 8,
          shadowColor: Colors.black.withValues(alpha: 0.28),
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(tokens.radiusLg),
            side: BorderSide(color: tokens.companion.withValues(alpha: 0.65)),
          ),
          child: Stack(
            children: [
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: 4,
                child: ColoredBox(color: style.foreground),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 6, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        DuoMark(
                          size: 40,
                          pose: DuoPose.headsUp,
                          animate: !still,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    style.icon,
                                    size: 14,
                                    color: style.foreground,
                                  ),
                                  const SizedBox(width: 4),
                                  Flexible(
                                    child: Text(
                                      'HEADS UP · ${heading.toUpperCase()}',
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(
                                            color: style.foreground,
                                            fontWeight: FontWeight.w800,
                                            letterSpacing: 0.6,
                                          ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 2),
                              Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  color: tokens.textPrimary,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Hide',
                          visualDensity: VisualDensity.compact,
                          iconSize: 16,
                          color: tokens.textMuted,
                          onPressed: widget.onHide,
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                    if (facts != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 4, right: 8),
                        child: Text(
                          facts,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: style.foreground,
                          ),
                        ),
                      ),
                    if (quote != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 6, right: 8),
                        child: Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text: '“${quote.quote}”',
                                style: TextStyle(
                                  fontStyle: FontStyle.italic,
                                  color: tokens.textPrimary,
                                ),
                              ),
                              TextSpan(
                                text:
                                    '  ${names[quote.turn.meetingId]?.forTrack(quote.turn.track).label(quote.turn.speaker) ?? quote.turn.speaker} · '
                                    '${headsUpOffset(quote.turn.startMs)}',
                                style: TextStyle(color: tokens.textMuted),
                              ),
                            ],
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        FilledButton.tonalIcon(
                          style: FilledButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            backgroundColor: tokens.accentSoft,
                            foregroundColor: tokens.accent,
                          ),
                          onPressed: widget.onOpen,
                          icon: const Icon(Icons.open_in_new, size: 15),
                          label: const Text('Open'),
                        ),
                        if (widget.onCalendarDraft case final calendar?)
                          TextButton.icon(
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                            ),
                            onPressed: calendar,
                            icon: const Icon(Icons.event_outlined, size: 15),
                            label: const Text('Calendar draft'),
                          ),
                        if (widget.onDone case final done?)
                          TextButton.icon(
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                            ),
                            onPressed: done,
                            icon: const Icon(Icons.check, size: 15),
                            label: const Text('Done'),
                          ),
                        if (widget.onSnooze case final snooze?)
                          TextButton(
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              foregroundColor: tokens.textSecondary,
                            ),
                            onPressed: snooze,
                            child: const Text('Snooze 1 h'),
                          ),
                        if (widget.onDismiss case final dismiss?)
                          TextButton(
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              foregroundColor: tokens.textSecondary,
                            ),
                            onPressed: dismiss,
                            child: const Text('Dismiss'),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (still) return card;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: HeadsUpPopupCard.entrance,
      curve: Curves.easeOutCubic,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(24 * (1 - t), 0),
          child: child,
        ),
      ),
      child: card,
    );
  }
}
