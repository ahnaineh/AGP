import 'dart:async';

import 'package:flutter/material.dart';

import '../duo/duo_mark.dart';
import '../meetings/meeting_facts.dart';
import '../theme/agp_theme_tokens.dart';

/// One meeting in the sidebar list.
@immutable
class SidebarMeetingItem {
  const SidebarMeetingItem({
    required this.meetingId,
    required this.title,
    required this.startedAt,
    this.status,
  });

  final String meetingId;
  final String title;
  final DateTime startedAt;

  /// Recording state, as the Meetings list shows it. Null means a recording
  /// whose transcript is ready.
  final MeetingRowStatus? status;
}

/// The library actions offered by the sidebar's Meetings menus.
///
/// A null callback hides its menu item.
@immutable
class SidebarMeetingActions {
  const SidebarMeetingActions({
    this.importMeeting,
    this.transcribeRecording,
    this.tryExample,
    this.findMeeting,
    this.searchTranscripts,
    this.manageRecordings,
    this.busy = false,
    this.canTranscribe = true,
  });

  final VoidCallback? importMeeting;
  final VoidCallback? transcribeRecording;
  final VoidCallback? tryExample;
  final VoidCallback? findMeeting;
  final VoidCallback? searchTranscripts;
  final VoidCallback? manageRecordings;

  /// Disables actions that change the library while another one runs.
  final bool busy;
  final bool canTranscribe;
}

/// The Meetings section of the expanded sidebar: a header with the show
/// (`≡`) and add (`+`) menus, then every meeting grouped by date.
///
/// The header row is the Meetings destination itself, so Ctrl+2 and a click
/// on "Meetings" still open it. The list is built lazily, so a large library
/// stays cheap.
class SidebarMeetingList extends StatefulWidget {
  const SidebarMeetingList({
    super.key,
    required this.meetings,
    required this.header,
    this.selectedMeetingId,
    this.onOpenMeeting,
    this.actions = const SidebarMeetingActions(),
    this.now,
  });

  static const ValueKey<String> showMenuKey = ValueKey('sidebar-meetings-show');
  static const ValueKey<String> addMenuKey = ValueKey('sidebar-meetings-add');
  static const ValueKey<String> listKey = ValueKey('sidebar-meeting-list');

  final List<SidebarMeetingItem> meetings;

  /// The Meetings destination row. The menus sit to its right.
  final Widget header;
  final String? selectedMeetingId;
  final ValueChanged<String>? onOpenMeeting;
  final SidebarMeetingActions actions;

  /// Clock override for tests.
  final DateTime? now;

  @override
  State<SidebarMeetingList> createState() => _SidebarMeetingListState();
}

class _SidebarMeetingListState extends State<SidebarMeetingList> {
  MeetingFilter _filter = MeetingFilter.all;

  static const _filterHelp = {
    MeetingFilter.all: 'Every meeting',
    MeetingFilter.thisWeek: 'Meetings since the start of this week',
    MeetingFilter.recorded: 'Meetings you recorded in Duo',
    MeetingFilter.imported: 'Transcripts and files you imported',
    MeetingFilter.needsAttention:
        'Recordings whose transcription needs a retry',
  };

  bool _matches(SidebarMeetingItem item, DateTime weekStart) =>
      switch (_filter) {
        MeetingFilter.all => true,
        MeetingFilter.thisWeek => !item.startedAt.toLocal().isBefore(weekStart),
        MeetingFilter.recorded => item.status != MeetingRowStatus.imported,
        MeetingFilter.imported => item.status == MeetingRowStatus.imported,
        MeetingFilter.needsAttention =>
          item.status == MeetingRowStatus.needsRetry,
      };

  void _setFilter(MeetingFilter filter) => setState(() => _filter = filter);

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final localizations = MaterialLocalizations.of(context);
    final now = widget.now ?? DateTime.now();
    final weekStart = startOfWeek(now, localizations);

    final rows = widget.meetings.where((m) => _matches(m, weekStart)).toList()
      ..sort((a, b) {
        final date = b.startedAt.compareTo(a.startedAt);
        return date == 0 ? a.meetingId.compareTo(b.meetingId) : date;
      });

    // Flatten into date headings and rows for a lazy list.
    final entries = <Object>[];
    String? group;
    for (final row in rows) {
      final heading = meetingDateGroup(row.startedAt, now, localizations);
      if (heading != group) {
        group = heading;
        entries.add(heading);
      }
      entries.add(row);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: widget.header),
            const SizedBox(width: 2),
            FocusTraversalOrder(
              order: const NumericFocusOrder(2.1),
              child: _ShowMenu(
                filter: _filter,
                help: _filterHelp,
                actions: widget.actions,
                onFilter: _setFilter,
              ),
            ),
            FocusTraversalOrder(
              order: const NumericFocusOrder(2.2),
              child: _AddMenu(actions: widget.actions),
            ),
          ],
        ),
        if (_filter != MeetingFilter.all)
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 6, 6, 0),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: FocusTraversalOrder(
                order: const NumericFocusOrder(2.3),
                child: InputChip(
                  label: Text(_filter.label),
                  labelStyle: theme.textTheme.labelMedium?.copyWith(
                    color: tokens.textPrimary,
                  ),
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  backgroundColor: tokens.surfaceSelected,
                  side: BorderSide(color: tokens.borderSubtle),
                  deleteIcon: const Icon(Icons.close_rounded, size: 14),
                  deleteButtonTooltipMessage: 'Show all meetings',
                  onDeleted: () => _setFilter(MeetingFilter.all),
                ),
              ),
            ),
          ),
        const SizedBox(height: 4),
        Expanded(
          child: widget.meetings.isEmpty
              ? _EmptyLibrary(tokens: tokens)
              : rows.isEmpty
              ? _EmptyFilter(
                  tokens: tokens,
                  onShowAll: () => _setFilter(MeetingFilter.all),
                )
              : ListView.builder(
                  key: SidebarMeetingList.listKey,
                  padding: const EdgeInsets.only(bottom: 8),
                  itemCount: entries.length,
                  itemBuilder: (context, index) {
                    final entry = entries[index];
                    if (entry is String) {
                      return _GroupHeading(
                        label: entry,
                        first: index == 0,
                        tokens: tokens,
                      );
                    }
                    final item = entry as SidebarMeetingItem;
                    return FocusTraversalOrder(
                      order: NumericFocusOrder(30.0 + index / 10000),
                      child: _MeetingRow(
                        item: item,
                        heading: meetingDateGroup(
                          item.startedAt,
                          now,
                          localizations,
                        ),
                        selected: item.meetingId == widget.selectedMeetingId,
                        tokens: tokens,
                        onTap: widget.onOpenMeeting == null
                            ? null
                            : () => widget.onOpenMeeting!(item.meetingId),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _GroupHeading extends StatelessWidget {
  const _GroupHeading({
    required this.label,
    required this.first,
    required this.tokens,
  });

  final String label;
  final bool first;
  final AgpThemeTokens tokens;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(10, first ? 6 : 14, 8, 4),
    child: Semantics(
      header: true,
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: tokens.textMuted,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.2,
        ),
      ),
    ),
  );
}

class _MeetingRow extends StatelessWidget {
  const _MeetingRow({
    required this.item,
    required this.heading,
    required this.selected,
    required this.tokens,
    this.onTap,
  });

  final SidebarMeetingItem item;
  final String heading;
  final bool selected;
  final AgpThemeTokens tokens;
  final VoidCallback? onTap;

  String _when(BuildContext context) {
    final localizations = MaterialLocalizations.of(context);
    final local = item.startedAt.toLocal();
    if (heading == 'Today' || heading == 'Yesterday') {
      return localizations.formatTimeOfDay(
        TimeOfDay.fromDateTime(local),
        alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
      );
    }
    if (heading == 'This week') {
      const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
      return days[local.weekday - 1];
    }
    return localizations.formatShortMonthDay(local);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = item.status;
    final dot = switch (status) {
      MeetingRowStatus.recording ||
      MeetingRowStatus.starting ||
      MeetingRowStatus.resuming ||
      MeetingRowStatus.stopping => tokens.recording,
      MeetingRowStatus.paused || MeetingRowStatus.pausing => tokens.warning,
      MeetingRowStatus.transcribing => tokens.info,
      _ => null,
    };
    final needsRetry = status == MeetingRowStatus.needsRetry;
    final when = _when(context);
    final statusLabel = dot != null || needsRetry ? status!.label : null;

    return Semantics(
      button: true,
      selected: selected,
      label: [item.title, when, ?statusLabel].join(', '),
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: selected ? tokens.surfaceSelected : Colors.transparent,
        borderRadius: BorderRadius.circular(tokens.radiusSm),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          hoverColor: tokens.surfaceHover,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 7, 8, 7),
            child: Row(
              children: [
                if (dot != null) ...[
                  Tooltip(
                    message: status!.label,
                    child: Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: dot,
                      ),
                    ),
                  ),
                  const SizedBox(width: 7),
                ],
                Expanded(
                  child: Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: selected
                          ? tokens.textPrimary
                          : tokens.textSecondary,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ),
                if (needsRetry) ...[
                  const SizedBox(width: 6),
                  Tooltip(
                    message: status!.label,
                    child: Icon(
                      Icons.error_outline_rounded,
                      size: 14,
                      color: tokens.warning,
                    ),
                  ),
                ],
                const SizedBox(width: 8),
                Text(
                  when,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: tokens.textMuted,
                    fontWeight: FontWeight.w400,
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

class _EmptyLibrary extends StatelessWidget {
  const _EmptyLibrary({required this.tokens});

  final AgpThemeTokens tokens;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(10, 6, 8, 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const DuoMark(
          key: ValueKey('duo-sidebar-empty'),
          size: 28,
          pose: DuoPose.waving,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Text(
              'Your meetings will appear here. Record or import one to '
              'start.',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: tokens.textMuted),
            ),
          ),
        ),
      ],
    ),
  );
}

class _EmptyFilter extends StatelessWidget {
  const _EmptyFilter({required this.tokens, required this.onShowAll});

  final AgpThemeTokens tokens;
  final VoidCallback onShowAll;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(10, 6, 8, 6),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'No meetings match this filter.',
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: tokens.textMuted),
        ),
        TextButton(
          style: TextButton.styleFrom(
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
          ),
          onPressed: onShowAll,
          child: const Text('Show all meetings'),
        ),
      ],
    ),
  );
}

/// A small icon button that opens a menu below it.
class _MenuButton extends StatelessWidget {
  const _MenuButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.children,
  });

  final String tooltip;
  final IconData icon;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    return MenuAnchor(
      alignmentOffset: const Offset(0, 4),
      menuChildren: children,
      builder: (context, controller, _) => IconButton(
        tooltip: tooltip,
        visualDensity: VisualDensity.compact,
        iconSize: 18,
        color: tokens.textSecondary,
        style: IconButton.styleFrom(
          minimumSize: const Size(30, 30),
          fixedSize: const Size(30, 30),
          padding: EdgeInsets.zero,
        ),
        onPressed: () =>
            controller.isOpen ? controller.close() : controller.open(),
        icon: Icon(icon),
      ),
    );
  }
}

Widget _menuItem(
  BuildContext context, {
  required String label,
  required IconData icon,
  VoidCallback? onPressed,
  String? help,
  bool checked = false,
}) {
  final tokens = AgpThemeTokens.of(context);
  final theme = Theme.of(context);
  return MenuItemButton(
    leadingIcon: Icon(
      icon,
      size: 17,
      color: checked ? tokens.accent : tokens.textSecondary,
    ),
    onPressed: onPressed == null ? null : () => scheduleMicrotask(onPressed),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 260),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: onPressed == null
                    ? tokens.textMuted
                    : tokens.textPrimary,
                fontWeight: checked ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
            if (help != null)
              Text(
                help,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: tokens.textMuted,
                  fontWeight: FontWeight.w400,
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

class _ShowMenu extends StatelessWidget {
  const _ShowMenu({
    required this.filter,
    required this.help,
    required this.actions,
    required this.onFilter,
  });

  final MeetingFilter filter;
  final Map<MeetingFilter, String> help;
  final SidebarMeetingActions actions;
  final ValueChanged<MeetingFilter> onFilter;

  @override
  Widget build(BuildContext context) {
    final tools = [
      if (actions.findMeeting case final find?)
        _menuItem(
          context,
          label: 'Find a meeting…',
          icon: Icons.search_rounded,
          onPressed: find,
        ),
      if (actions.searchTranscripts case final search?)
        _menuItem(
          context,
          label: 'Search transcripts…',
          icon: Icons.manage_search_rounded,
          onPressed: search,
        ),
      if (actions.manageRecordings case final manage?)
        _menuItem(
          context,
          label: 'Manage recordings…',
          icon: Icons.video_library_outlined,
          onPressed: manage,
        ),
    ];
    return _MenuButton(
      key: SidebarMeetingList.showMenuKey,
      tooltip: 'Show and manage meetings',
      icon: Icons.filter_list_rounded,
      children: [
        for (final option in MeetingFilter.values)
          _menuItem(
            context,
            label: option.label,
            help: help[option],
            icon: option == filter
                ? Icons.check_rounded
                : Icons.circle_outlined,
            checked: option == filter,
            onPressed: () => onFilter(option),
          ),
        if (tools.isNotEmpty) ...[const Divider(height: 9), ...tools],
      ],
    );
  }
}

class _AddMenu extends StatelessWidget {
  const _AddMenu({required this.actions});

  final SidebarMeetingActions actions;

  @override
  Widget build(BuildContext context) {
    final busy = actions.busy;
    if (actions.importMeeting == null &&
        actions.transcribeRecording == null &&
        actions.tryExample == null) {
      return const SizedBox.shrink();
    }
    return _MenuButton(
      key: SidebarMeetingList.addMenuKey,
      tooltip: 'Add a meeting',
      icon: Icons.add_rounded,
      children: [
        if (actions.importMeeting case final import?)
          _menuItem(
            context,
            label: 'Import a meeting…',
            help: 'Text, subtitles, audio or video',
            icon: Icons.upload_file_outlined,
            onPressed: busy ? null : import,
          ),
        if (actions.transcribeRecording case final transcribe?)
          _menuItem(
            context,
            label: 'Transcribe a saved recording…',
            icon: Icons.subtitles_outlined,
            onPressed: busy || !actions.canTranscribe ? null : transcribe,
          ),
        if (actions.tryExample case final example?)
          _menuItem(
            context,
            label: 'Try an example meeting',
            icon: Icons.auto_stories_outlined,
            onPressed: busy ? null : example,
          ),
      ],
    );
  }
}
