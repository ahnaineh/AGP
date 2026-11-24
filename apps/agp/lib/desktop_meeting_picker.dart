import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/material.dart';

/// The library selection stays independent of exact-word transcript search.
class MeetingPicker extends StatelessWidget {
  const MeetingPicker({
    super.key,
    required this.meetings,
    required this.selected,
    required this.onSelected,
  });

  final List<Meeting> meetings;
  final Meeting? selected;
  final ValueChanged<Meeting> onSelected;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.secondaryContainer,
      borderRadius: BorderRadius.circular(16),
      child: ListTile(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        textColor: colors.onSecondaryContainer,
        iconColor: colors.onSecondaryContainer,
        leading: const Icon(Icons.book_outlined),
        title: Text(selected?.title ?? 'Choose a meeting'),
        subtitle: Text(
          '${meetings.length} ${meetings.length == 1 ? "meeting" : "meetings"} in library',
        ),
        trailing: const Icon(Icons.unfold_more),
        onTap: () async {
          final meeting = await showDialog<Meeting>(
            context: context,
            builder: (_) =>
                _MeetingList(meetings: meetings, selected: selected),
          );
          if (context.mounted && meeting != null) onSelected(meeting);
        },
      ),
    );
  }
}

class _MeetingList extends StatefulWidget {
  const _MeetingList({required this.meetings, required this.selected});
  final List<Meeting> meetings;
  final Meeting? selected;
  @override
  State<_MeetingList> createState() => _MeetingListState();
}

class _MeetingListState extends State<_MeetingList> {
  String query = '';
  @override
  Widget build(BuildContext context) {
    final rows = widget.meetings
        .where((m) => m.title.toLowerCase().contains(query))
        .toList();
    return AlertDialog(
      title: const Text('Choose a meeting'),
      content: SizedBox(
        width: 440,
        height: 360,
        child: Column(
          children: [
            TextField(
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Search meeting titles',
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (value) =>
                  setState(() => query = value.trim().toLowerCase()),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: rows.isEmpty
                  ? const Center(child: Text('No matching meeting titles.'))
                  : ListView.builder(
                      itemCount: rows.length,
                      itemBuilder: (context, i) {
                        final m = rows[i];
                        return ListTile(
                          title: Text(m.title),
                          subtitle: Text(
                            MaterialLocalizations.of(context)
                                .formatMediumDate(m.startedAt.toLocal()),
                          ),
                          trailing: m.id == widget.selected?.id
                              ? const Icon(Icons.check)
                              : null,
                          onTap: () => Navigator.of(context).pop(m),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
