import 'package:flutter/material.dart';

import '../../desktop_heads_up.dart';
import '../settings/settings_kit.dart';

/// Settings → Recording & transcription → Heads Up reminders: deadline
/// nudges, "Before your meeting" and desktop notifications.
class HeadsUpReminderSettings extends StatelessWidget {
  const HeadsUpReminderSettings({
    super.key,
    required this.detector,
    this.calendarConnected,
  });

  final DesktopHeadsUp detector;

  /// Whether Google Calendar can be read now.
  final bool Function()? calendarConnected;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: detector,
    builder: (context, _) {
      final options = detector.reminderOptions;
      final calendar = calendarConnected?.call() ?? false;
      void save(VoidCallback change) {
        try {
          change();
        } catch (_) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            const SnackBar(content: Text('Could not save the setting.')),
          );
        }
      }

      return SettingsGroup(
        children: [
          SettingsSwitchRow(
            label: 'Deadline nudges',
            helper: 'The day before an action is due, and when it is overdue.',
            info:
                'Each deadline nudges at most once per stage. Actions you '
                'committed to ("I\'ll …") are marked Yours.',
            value: options.deadlines,
            onChanged: (value) =>
                save(() => detector.setReminderOptions(deadlines: value)),
          ),
          SettingsSwitchRow(
            label: 'Before your meeting',
            helper: calendar
                ? 'About 10 minutes before a calendar event.'
                : 'Needs Google Calendar in Integrations.',
            info:
                'Gathers open actions and questions from earlier meetings '
                'with the same people or topic.',
            value: options.beforeMeetings,
            onChanged: (value) =>
                save(() => detector.setReminderOptions(beforeMeetings: value)),
          ),
          SettingsSwitchRow(
            label: 'Desktop notifications',
            helper: 'Also show reminders outside Duo.',
            info:
                'Uses the system notifier: Windows toasts, notify-send on '
                'Linux, Notification Center on macOS. Reminders only fire '
                'while Duo is open; missed ones show when it next opens.',
            value: options.notifications,
            onChanged: (value) =>
                save(() => detector.setReminderOptions(notifications: value)),
          ),
        ],
      );
    },
  );
}
