import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';

/// The library selection stays independent of exact-word transcript search.
class MeetingPicker extends StatelessWidget {
  const MeetingPicker({
    super.key,
    required this.meetings,
    required this.selected,
    required this.onSelected,
    this.inline = false,
    this.status,
  });

  final List<Meeting> meetings;
  final Meeting? selected;
  final ValueChanged<Meeting> onSelected;
  final bool inline;
  final String? Function(String)? status;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final count =
        '${meetings.length} ${meetings.length == 1 ? "meeting" : "meetings"} in library';
    if (inline) {
      return Material(
        color: colors.surfaceContainerLow,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 14, 12, 0),
          child: _MeetingList(
            meetings: meetings,
            selected: selected,
            onSelected: onSelected,
            status: status,
            count: count,
          ),
        ),
      );
    }
    return Material(
      color: colors.surfaceContainerLow,
      borderRadius: BorderRadius.circular(7),
      child: ListTile(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
        leading: const Icon(Icons.calendar_today_outlined, size: 18),
        title: Text(
          (selected == null ? null : meetingDisplayTitle(context, selected!)) ??
              'Choose a meeting',
        ),
        subtitle: Text(count),
        trailing: const Icon(Icons.expand_more, size: 20),
        onTap: () async {
          final meeting = await showDialog<Meeting>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('Choose a meeting'),
              content: SizedBox(
                width: 440,
                height: 360,
                child: _MeetingList(
                  meetings: meetings,
                  selected: selected,
                  status: status,
                  onSelected: (meeting) => Navigator.pop(context, meeting),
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
          if (context.mounted && meeting != null) onSelected(meeting);
        },
      ),
    );
  }
}

class _MeetingList extends StatefulWidget {
  const _MeetingList({
    required this.meetings,
    required this.selected,
    required this.onSelected,
    this.count,
    this.status,
  });
  final List<Meeting> meetings;
  final Meeting? selected;
  final ValueChanged<Meeting> onSelected;
  final String? count;
  final String? Function(String)? status;
  @override
  State<_MeetingList> createState() => _MeetingListState();
}

class _MeetingListState extends State<_MeetingList> {
  String query = '';
  @override
  Widget build(BuildContext context) {
    final rows =
        widget.meetings
            .where(
              (m) =>
                  meetingDisplayTitle(context, m).toLowerCase().contains(query),
            )
            .toList()
          ..sort((a, b) {
            final date = b.startedAt.compareTo(a.startedAt);
            return date == 0 ? a.id.compareTo(b.id) : date;
          });
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          autofocus: widget.count == null,
          decoration: const InputDecoration(
            labelText: 'Search meeting titles',
            prefixIcon: Icon(Icons.search, size: 18),
          ),
          onChanged: (value) =>
              setState(() => query = value.trim().toLowerCase()),
        ),
        if (widget.count case final count?)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 10, 0, 5),
            child: Text(count, style: theme.textTheme.bodySmall),
          )
        else
          const SizedBox(height: 8),
        Expanded(
          child: rows.isEmpty
              ? const Center(child: Text('No matching meeting titles.'))
              : ListView.builder(
                  itemCount: rows.length,
                  itemBuilder: (context, i) {
                    final meeting = rows[i];
                    final active = meeting.id == widget.selected?.id;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 3),
                      child: ListTile(
                        selected: active,
                        selectedTileColor: colors.secondaryContainer,
                        selectedColor: colors.onSecondaryContainer,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(7),
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 11,
                        ),
                        title: Text(
                          meetingDisplayTitle(context, meeting),
                          style: theme.textTheme.titleSmall,
                        ),
                        subtitle: Text(
                          widget.status?.call(meeting.id) ??
                              MaterialLocalizations.of(
                                context,
                              ).formatMediumDate(meeting.startedAt.toLocal()),
                        ),
                        trailing: active
                            ? const Icon(Icons.chevron_right, size: 18)
                            : null,
                        onTap: () => widget.onSelected(meeting),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

String meetingDisplayTitle(BuildContext context, Meeting meeting) {
  // Only the generated title is reformatted. A user's own title stays.
  if (!meeting.id.startsWith('capture-') ||
      meeting.title !=
          'Recording • ${meeting.startedAt.toUtc().toIso8601String()}') {
    return meeting.title;
  }
  final local = meeting.startedAt.toLocal();
  final labels = MaterialLocalizations.of(context);
  return 'Recording · ${labels.formatShortMonthDay(local)}, '
      '${labels.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
}
