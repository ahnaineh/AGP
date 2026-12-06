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

/// The meeting service a native application id or name belongs to, such as
/// "Microsoft Teams" for `teams-for-linux`, or null for anything else.
String? meetingServiceForApplication(String id) =>
    switch (id.trim().toLowerCase()) {
      'zoom' || 'zoom.us' || 'us.zoom.zoom' => 'Zoom',
      'teams' ||
      'ms-teams' ||
      'teams-for-linux' ||
      'com.github.ismaelmartinez.teams_for_linux' => 'Microsoft Teams',
      'webex' || 'ciscowebexstart' || 'cisco webex' => 'Webex',
      _ => null,
    };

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
      final service = meetingServiceForApplication(id);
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
  if (host == 'meet.google.com' && _googleMeetPath(path)) {
    return 'Google Meet';
  }
  if ((host == 'zoom.us' || host.endsWith('.zoom.us')) &&
      _zoomMeetingPath(path)) {
    return 'Zoom';
  }
  if ((host == 'teams.microsoft.com' ||
          host == 'teams.live.com' ||
          host == 'teams.cloud.microsoft') &&
      (_hasMeetingId(path, '/l/meetup-join/') ||
          _hasMeetingId(path, '/meet/'))) {
    return 'Microsoft Teams';
  }
  if (host.endsWith('.webex.com') &&
      (_hasMeetingId(path, '/meet/') || _hasMeetingId(path, '/join/'))) {
    return 'Webex';
  }
  return null;
}

bool _googleMeetPath(String path) {
  if (!(path.length == 13 || (path.length == 14 && path.endsWith('/'))) ||
      !path.startsWith('/') ||
      path[4] != '-' ||
      path[9] != '-') {
    return false;
  }
  for (var i = 1; i < 13; i++) {
    if (i == 4 || i == 9) continue;
    final code = path.codeUnitAt(i);
    if (code < 0x61 || code > 0x7a) return false;
  }
  return true;
}

bool _zoomMeetingPath(String path) {
  if (!path.startsWith('/')) return false;
  final end = path.endsWith('/') ? path.length - 1 : path.length;
  if (end <= 1) return false;
  return switch (path.substring(1, end).split('/')) {
    ['j', final id] ||
    ['wc', final id] ||
    ['wc', 'join', final id] ||
    ['wc', final id, 'join'] ||
    ['wc', 'join', final id, 'join'] => _isMeetingNumber(id),
    ['my', final name] => name.isNotEmpty,
    _ => false,
  };
}

bool _isMeetingNumber(String value) =>
    value.isNotEmpty &&
    value.codeUnits.every((code) => code >= 0x30 && code <= 0x39);

bool _hasMeetingId(String path, String prefix) =>
    path.startsWith(prefix) &&
    path.length > prefix.length &&
    path[prefix.length] != '/';
