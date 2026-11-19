/// What the supplied evidence establishes about a meeting, as of observation.
enum MeetingStatus { unknown, presence, joined }

sealed class MeetingEvidence {
  const MeetingEvidence({required this.observedAt});

  final DateTime observedAt;

  MeetingStatus get status;
}

/// A matching application, window, or audio stream was observed.
enum PresenceSignal { application, window, audioStream, browserTab }

enum MeetingSurface { native, browser }

final class MeetingPresence extends MeetingEvidence {
  const MeetingPresence({
    required super.observedAt,
    required this.signal,
    required this.application,
    this.surface = MeetingSurface.native,
  });

  final PresenceSignal signal;
  final String application;
  final MeetingSurface surface;

  @override
  MeetingStatus get status => MeetingStatus.presence;
}

enum JoinSignal { userConfirmation, providerSessionState }

/// A host assertion scoped to a meeting. This package has no provider adapter.
final class MeetingJoined extends MeetingEvidence {
  const MeetingJoined({
    required super.observedAt,
    required this.signal,
    required this.meetingId,
  });

  final JoinSignal signal;
  final String meetingId;

  @override
  MeetingStatus get status => MeetingStatus.joined;
}

enum UnknownMeetingReason { noSignal, probeUnavailable, joinStateUnverifiable }

final class MeetingUnknown extends MeetingEvidence {
  const MeetingUnknown({required super.observedAt, required this.reason});

  final UnknownMeetingReason reason;

  @override
  MeetingStatus get status => MeetingStatus.unknown;
}

/// Reduces current host and PipeWire observations to privacy-preserving hints.
/// A browser process or generic browser stream cannot identify a meeting tab.
List<MeetingEvidence> classifyMeetingSignals({
  required DateTime observedAt,
  Iterable<String> applications = const [],
  Iterable<String> windowApplications = const [],
  Iterable<String> audioApplications = const [],
  Iterable<Uri> browserTabs = const [],
  bool audioProbeAvailable = true,
}) {
  final matches = <(PresenceSignal, String, MeetingSurface)>{};
  var browserObserved = false;

  void addApplications(Iterable<String> ids, PresenceSignal signal) {
    for (final id in ids) {
      final normalized = id.trim().toLowerCase();
      final service = switch (normalized) {
        'zoom' || 'zoom.us' || 'us.zoom.zoom' => 'Zoom',
        'teams' ||
        'teams-for-linux' ||
        'com.github.ismaelmartinez.teams_for_linux' => 'Microsoft Teams',
        'webex' || 'ciscowebexstart' || 'cisco webex' => 'Webex',
        _ => null,
      };
      if (service != null) {
        matches.add((signal, service, MeetingSurface.native));
      }
      browserObserved |= {
        'chrome',
        'chromium',
        'google chrome',
        'google-chrome',
        'com.google.chrome',
        'org.chromium.chromium',
        'firefox',
        'org.mozilla.firefox',
        'msedge',
        'microsoft edge',
        'microsoft-edge',
        'brave',
        'brave-browser',
      }.contains(normalized);
    }
  }

  addApplications(applications, PresenceSignal.application);
  addApplications(windowApplications, PresenceSignal.window);
  addApplications(audioApplications, PresenceSignal.audioStream);
  for (final url in browserTabs) {
    final service = _browserMeeting(url);
    if (service == null) continue;
    matches.add((PresenceSignal.browserTab, service, MeetingSurface.browser));
  }

  return List.unmodifiable([
    for (final (signal, service, surface) in matches)
      MeetingPresence(
        observedAt: observedAt,
        signal: signal,
        application: service,
        surface: surface,
      ),
    if (matches.isEmpty)
      MeetingUnknown(
        observedAt: observedAt,
        reason: !audioProbeAvailable
            ? UnknownMeetingReason.probeUnavailable
            : browserObserved
            ? UnknownMeetingReason.joinStateUnverifiable
            : UnknownMeetingReason.noSignal,
      ),
  ]);
}

String? _browserMeeting(Uri url) {
  if (url.scheme != 'https' || url.userInfo.isNotEmpty || url.port != 443) {
    return null;
  }
  final host = url.host;
  final path = url.path;
  if (host == 'meet.google.com' &&
      RegExp(r'^/[a-z]{3}-[a-z]{4}-[a-z]{3}/?$').hasMatch(path)) {
    return 'Google Meet';
  }
  if ((host == 'zoom.us' || host.endsWith('.zoom.us')) &&
      RegExp(
        r'^/(j/[0-9]+|wc/(join/)?[0-9]+(/join)?|my/[^/]+)/?$',
      ).hasMatch(path)) {
    return 'Zoom';
  }
  if ((host == 'teams.microsoft.com' ||
          host == 'teams.live.com' ||
          host == 'teams.cloud.microsoft') &&
      RegExp(r'^/(l/meetup-join|meet)/[^/]+').hasMatch(path)) {
    return 'Microsoft Teams';
  }
  if (host.endsWith('.webex.com') &&
      RegExp(r'^/(meet|join)/[^/]+').hasMatch(path)) {
    return 'Webex';
  }
  return null;
}
