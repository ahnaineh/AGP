import 'dart:io';

import 'desktop_heads_up.dart';
import 'desktop_integrations.dart';

/// Heads Up's calendar view of the connected Google Calendar. Reads only
/// when Calendar read access is granted; otherwise [connected] is false and
/// clashes and "Before your meeting" are skipped.
class IntegrationsHeadsUpCalendar implements HeadsUpCalendar {
  IntegrationsHeadsUpCalendar(this.integrations);

  final DesktopIntegrations integrations;

  static const _read = (
    operation: IntegrationOperation.calendarRead,
    target: 'primary',
  );

  @override
  bool get connected {
    try {
      return integrations.allows(_read);
    } catch (_) {
      return false;
    }
  }

  @override
  Future<List<HeadsUpCalendarEvent>> events(
    DateTime from,
    DateTime until,
  ) async {
    final sources = await integrations.readCalendar(
      from: from,
      until: until,
      limit: 25,
    );
    return [
      for (final source in sources)
        // All-day events carry a date only and never clash with a time.
        if ((source.time, source.end)
            case (final String start?, final String end?)
            when start.length > 10 && end.length > 10)
          if ((DateTime.tryParse(start), DateTime.tryParse(end)) case (
            final DateTime from?,
            final DateTime to?,
          ))
            (
              id: source.id,
              title: source.text,
              start: from,
              end: to,
              attendees: source.attendees,
              link: source.url,
            ),
    ];
  }
}

/// Shows a desktop notification with the operating system's own tools, so
/// no extra plug-in is needed. Text goes in environment variables, never in
/// the command line or the script.
///
/// Windows uses a PowerShell toast, Linux `notify-send` and macOS
/// `osascript`. Failures are ignored; the in-app pop-up still shows.
Future<void> showDesktopNotification(String title, String body) async {
  final env = {'DUO_TITLE': title, 'DUO_BODY': body};
  try {
    if (Platform.isWindows) {
      await Process.run('powershell.exe', [
        '-NoProfile',
        '-NonInteractive',
        '-WindowStyle',
        'Hidden',
        '-Command',
        _windowsToast,
      ], environment: env);
    } else if (Platform.isMacOS) {
      await Process.run('osascript', [
        '-e',
        'display notification (system attribute "DUO_BODY") '
            'with title (system attribute "DUO_TITLE")',
      ], environment: env);
    } else if (Platform.isLinux) {
      await Process.run('notify-send', ['--app-name=Duo', title, body]);
    }
  } on Object {
    // No notifier on this system.
  }
}

const _windowsToast = r'''
$ErrorActionPreference = 'Stop'
[Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime] > $null
[Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime] > $null
$xml = [Windows.UI.Notifications.ToastNotificationManager]::GetTemplateContent([Windows.UI.Notifications.ToastTemplateType]::ToastText02)
$text = $xml.GetElementsByTagName('text')
$text.Item(0).AppendChild($xml.CreateTextNode($env:DUO_TITLE)) > $null
$text.Item(1).AppendChild($xml.CreateTextNode($env:DUO_BODY)) > $null
$app = '{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe'
[Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($app).Show([Windows.UI.Notifications.ToastNotification]::new($xml))
''';
