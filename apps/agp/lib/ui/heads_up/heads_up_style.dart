import 'package:flutter/material.dart';

import '../../desktop_heads_up.dart';
import '../../desktop_heads_up_actions.dart';
import '../../desktop_heads_up_calendar.dart';
import '../theme/agp_theme_tokens.dart';

/// How a Heads Up kind looks everywhere it appears: the list, the pop-ups and
/// the companion window.
@immutable
class HeadsUpKindStyle {
  const HeadsUpKindStyle({
    required this.label,
    required this.plural,
    required this.icon,
    required this.foreground,
    required this.background,
  });

  factory HeadsUpKindStyle.of(HeadsUpKind kind, AgpThemeTokens tokens) =>
      switch (kind) {
        HeadsUpKind.agreed => HeadsUpKindStyle(
          label: 'Decision',
          plural: 'Decisions',
          icon: Icons.handshake_outlined,
          foreground: tokens.success,
          background: tokens.successSoft,
        ),
        HeadsUpKind.action => HeadsUpKindStyle(
          label: 'Action',
          plural: 'Actions',
          icon: Icons.task_alt,
          foreground: tokens.accent,
          background: tokens.accentSoft,
        ),
        HeadsUpKind.conflict => HeadsUpKindStyle(
          label: 'Conflict',
          plural: 'Conflicts',
          icon: Icons.call_split,
          foreground: tokens.warning,
          background: tokens.warningSoft,
        ),
        HeadsUpKind.corrected => HeadsUpKindStyle(
          label: 'Correction',
          plural: 'Corrections',
          icon: Icons.edit_note,
          foreground: tokens.info,
          background: tokens.infoSoft,
        ),
        HeadsUpKind.proposal => HeadsUpKindStyle(
          label: 'Proposal',
          plural: 'Proposals',
          icon: Icons.lightbulb_outline,
          foreground: tokens.textSecondary,
          background: tokens.surfaceSubtle,
        ),
        HeadsUpKind.pastConflict => HeadsUpKindStyle(
          label: 'Past conflict',
          plural: 'Conflicts with earlier meetings',
          icon: Icons.history_toggle_off,
          foreground: tokens.danger,
          background: tokens.dangerSoft,
        ),
        HeadsUpKind.clash => HeadsUpKindStyle(
          label: 'Calendar clash',
          plural: 'Calendar clashes',
          icon: Icons.event_busy_outlined,
          foreground: tokens.warning,
          background: tokens.warningSoft,
        ),
        HeadsUpKind.deadline => HeadsUpKindStyle(
          label: 'Deadline',
          plural: 'Deadlines',
          icon: Icons.alarm,
          foreground: tokens.recording,
          background: tokens.recordingSoft,
        ),
        HeadsUpKind.question => HeadsUpKindStyle(
          label: 'Open question',
          plural: 'Open questions',
          icon: Icons.help_outline,
          foreground: tokens.info,
          background: tokens.infoSoft,
        ),
        HeadsUpKind.prep => HeadsUpKindStyle(
          label: 'Before your meeting',
          plural: 'Before your meetings',
          icon: Icons.event_note_outlined,
          foreground: tokens.accent,
          background: tokens.accentSoft,
        ),
      };

  final String label;
  final String plural;
  final IconData icon;
  final Color foreground;
  final Color background;
}

/// Kinds in the order the list groups them: what needs attention first.
const headsUpKindOrder = [
  HeadsUpKind.prep,
  HeadsUpKind.pastConflict,
  HeadsUpKind.clash,
  HeadsUpKind.deadline,
  HeadsUpKind.conflict,
  HeadsUpKind.corrected,
  HeadsUpKind.agreed,
  HeadsUpKind.action,
  HeadsUpKind.question,
  HeadsUpKind.proposal,
];

/// The plain kind label, e.g. "Decision". Used by the companion window.
String headsUpKindName(HeadsUpKind kind) => switch (kind) {
  HeadsUpKind.agreed => 'Decision',
  HeadsUpKind.action => 'Action',
  HeadsUpKind.conflict => 'Conflict',
  HeadsUpKind.corrected => 'Correction',
  HeadsUpKind.proposal => 'Proposal',
  HeadsUpKind.pastConflict => 'Past conflict',
  HeadsUpKind.clash => 'Calendar clash',
  HeadsUpKind.deadline => 'Deadline',
  HeadsUpKind.question => 'Open question',
  HeadsUpKind.prep => 'Before your meeting',
};

/// The plural kind label, e.g. "Decisions".
String headsUpKindPlural(HeadsUpKind kind) => switch (kind) {
  HeadsUpKind.agreed => 'Decisions',
  HeadsUpKind.action => 'Actions',
  HeadsUpKind.conflict => 'Conflicts',
  HeadsUpKind.corrected => 'Corrections',
  HeadsUpKind.proposal => 'Proposals',
  HeadsUpKind.pastConflict => 'Conflicts with earlier meetings',
  HeadsUpKind.clash => 'Calendar clashes',
  HeadsUpKind.deadline => 'Deadlines',
  HeadsUpKind.question => 'Open questions',
  HeadsUpKind.prep => 'Before your meetings',
};

/// The structured action line, e.g. "Calendar event · 2026-12-04 17:00 ·
/// 15 min · America/Los_Angeles", or null for a plain item. With [draft], a
/// date that does not resolve reads "Date and time need review".
String? headsUpActionLine(
  HeadsUpRevision revision, [
  HeadsUpCalendarFields? draft,
]) {
  final action = revision.action;
  if (action == null) return null;
  final type = headsUpAction(action.name);
  if (type == null) return null;
  return [
    type.label,
    if (action.args case final args?
        when draft == null || (draft.event?.date.isNotEmpty ?? false))
      type.describe(args)
    else
      'Date and time need review',
  ].join(' · ');
}

/// The one-line facts of a follow-up item, e.g. "Owner Sam · Due 2026-12-04
/// · Yours", or null for a detected kind.
String? headsUpFactLine(
  HeadsUpItem item, {
  String Function(String)? speakerLabel,
}) {
  final facts = headsUpFacts(item);
  if (facts == null) return null;
  String when(Object? value) => value is String
      ? (DateTime.tryParse(value)?.toLocal().toString().substring(0, 16) ??
            value.replaceFirst('T', ' '))
      : '';
  final line = switch (item.history.last.kind) {
    HeadsUpKind.deadline => [
      if (facts['owner'] case final String owner) 'Owner $owner',
      if (facts['due'] case final String due)
        'Due ${due.replaceFirst('T', ' ')}',
      if (facts['yours'] == true) 'Yours',
    ],
    HeadsUpKind.clash => [
      'Overlaps “${facts['event_title']}”',
      '${when(facts['event_start'])}–${when(facts['event_end']).split(' ').last}',
    ],
    HeadsUpKind.pastConflict => ['Earlier: ${facts['earlier_title']}'],
    HeadsUpKind.prep => [
      '“${facts['event_title']}” at ${when(facts['event_start']).split(' ').last}',
      if (facts['titles'] case final List<Object?> titles)
        titles.whereType<String>().take(6).join(' · '),
    ],
    HeadsUpKind.question => [
      if (facts['asked_by'] case final String who)
        'Asked by ${speakerLabel?.call(who) ?? who}',
      'No answer by the end of the meeting',
    ],
    _ => const <String>[],
  };
  return line.isEmpty ? null : line.join(' · ');
}

/// A revision's one-line kind description: the action line for structured
/// actions, else the kind label.
String headsUpRevisionLabel(
  HeadsUpRevision revision, [
  HeadsUpCalendarFields? draft,
]) => headsUpActionLine(revision, draft) ?? headsUpKindName(revision.kind);

/// What the list shows as an item's status.
enum HeadsUpStatus { fresh, updated, seen, dismissed }

HeadsUpStatus headsUpStatus(HeadsUpItem item, HeadsUpSeen seen) =>
    item.dismissed
    ? HeadsUpStatus.dismissed
    : switch (seen) {
        HeadsUpSeen.unseen => HeadsUpStatus.fresh,
        HeadsUpSeen.updated => HeadsUpStatus.updated,
        HeadsUpSeen.seen => HeadsUpStatus.seen,
      };

/// "m:ss" (or "h:mm:ss") from the start of the recording.
String headsUpOffset(int ms) {
  final total = ms ~/ 1000;
  final hours = total ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  final seconds = (total % 60).toString().padLeft(2, '0');
  return hours > 0
      ? '$hours:${minutes.toString().padLeft(2, '0')}:$seconds'
      : '$minutes:$seconds';
}

/// Whether an item's kind can become a calendar draft.
bool headsUpCanCalendar(HeadsUpItem item) =>
    !item.dismissed &&
    const {
      HeadsUpKind.agreed,
      HeadsUpKind.corrected,
      HeadsUpKind.action,
    }.contains(item.history.last.kind);

/// A small rounded label with an optional icon.
class HeadsUpChip extends StatelessWidget {
  const HeadsUpChip({
    super.key,
    required this.label,
    required this.foreground,
    required this.background,
    this.icon,
    this.outlined = false,
  });

  final String label;
  final Color foreground;
  final Color background;
  final IconData? icon;
  final bool outlined;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: outlined ? Colors.transparent : background,
        borderRadius: BorderRadius.circular(999),
        border: outlined
            ? Border.all(color: foreground.withValues(alpha: 0.45))
            : null,
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(icon == null ? 8 : 6, 2, 8, 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon case final icon?) ...[
              Icon(icon, size: 13, color: foreground),
              const SizedBox(width: 4),
            ],
            Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: foreground,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.2,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The kind chip, e.g. a green "Decision" with a handshake.
class HeadsUpKindChip extends StatelessWidget {
  const HeadsUpKindChip(this.kind, {super.key});

  final HeadsUpKind kind;

  @override
  Widget build(BuildContext context) {
    final style = HeadsUpKindStyle.of(kind, AgpThemeTokens.of(context));
    return HeadsUpChip(
      label: style.label,
      icon: style.icon,
      foreground: style.foreground,
      background: style.background,
    );
  }
}

/// The status chip: New, Updated, Seen or Dismissed.
class HeadsUpStatusChip extends StatelessWidget {
  const HeadsUpStatusChip(this.status, {super.key});

  final HeadsUpStatus status;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    return switch (status) {
      HeadsUpStatus.fresh => HeadsUpChip(
        label: 'New',
        foreground: tokens.accentForeground,
        background: tokens.accent,
      ),
      HeadsUpStatus.updated => HeadsUpChip(
        label: 'Updated',
        icon: Icons.history,
        foreground: tokens.accent,
        background: tokens.accentSoft,
      ),
      HeadsUpStatus.seen => HeadsUpChip(
        label: 'Seen',
        icon: Icons.done,
        foreground: tokens.textMuted,
        background: tokens.surfaceSubtle,
        outlined: true,
      ),
      HeadsUpStatus.dismissed => HeadsUpChip(
        label: 'Dismissed',
        icon: Icons.visibility_off_outlined,
        foreground: tokens.textMuted,
        background: tokens.surfaceSubtle,
        outlined: true,
      ),
    };
  }
}
