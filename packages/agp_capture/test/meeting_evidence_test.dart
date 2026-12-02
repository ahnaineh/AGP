import 'package:agp_capture/agp_capture.dart';
import 'package:test/test.dart';

void main() {
  final at = DateTime.utc(2026, 11, 19);

  test('native observations remain distinct presence hints', () {
    final hints = classifyMeetingSignals(
      observedAt: at,
      applications: ['zoom', 'Zoom', 'zoom-helper'],
      windowApplications: ['teams-for-linux'],
      audioApplications: ['Cisco Webex'],
    ).cast<MeetingPresence>();
    expect(hints.map((hint) => hint.application), [
      'Zoom',
      'Microsoft Teams',
      'Webex',
    ]);
    expect(hints.map((hint) => hint.signal), [
      PresenceSignal.application,
      PresenceSignal.window,
      PresenceSignal.audioStream,
    ]);
    expect(
      hints.every((hint) => hint.surface == MeetingSurface.native),
      isTrue,
    );
    expect(hints.every((hint) => hint.observedAt == at), isTrue);
    expect(
      hints.every((hint) => hint.status == MeetingStatus.presence),
      isTrue,
    );
  });

  test('Windows audio session process names map to the same services', () {
    final hints = classifyMeetingSignals(
      observedAt: at,
      audioApplications: ['ms-teams', 'Zoom', 'msedge'],
    ).cast<MeetingPresence>();
    expect(hints.map((hint) => hint.application), ['Microsoft Teams', 'Zoom']);
    expect(
      hints.every((hint) => hint.signal == PresenceSignal.audioStream),
      isTrue,
    );
  });

  test('recognized browser URLs expose only canonical provider presence', () {
    final hints = classifyMeetingSignals(
      observedAt: at,
      browserTabs: [
        Uri.parse('https://meet.google.com/abc-defg-hij?authuser=2'),
        Uri.parse('https://meet.google.com/klm-nopq-rst'),
        Uri.parse('https://app.zoom.us/wc/123456789/join?pwd=secret'),
        Uri.parse('https://teams.microsoft.com/l/meetup-join/19%3Aexample/0'),
        Uri.parse('https://example.webex.com/meet/person'),
      ],
      audioProbeAvailable: false,
    ).cast<MeetingPresence>();
    expect(hints.map((hint) => hint.application), [
      'Google Meet',
      'Zoom',
      'Microsoft Teams',
      'Webex',
    ]);
    expect(
      hints.every((hint) => hint.signal == PresenceSignal.browserTab),
      isTrue,
    );
    expect(
      hints.every((hint) => hint.surface == MeetingSurface.browser),
      isTrue,
    );
    expect(
      hints.every((hint) => hint.status == MeetingStatus.presence),
      isTrue,
    );
  });

  test(
    'browser audio has unknown tab and deceptive or generic URLs are ignored',
    () {
      final hint =
          classifyMeetingSignals(
                observedAt: at,
                audioApplications: ['Chromium'],
                browserTabs: [
                  Uri.parse('https://zoom.us.evil.test/j/123'),
                  Uri.parse('https://zoom.us@evil.test/j/123'),
                  Uri.parse('https://evil@zoom.us/j/123'),
                  Uri.parse('https://zoom.us:444/j/123'),
                  Uri.parse('http://zoom.us/j/123'),
                  Uri.parse('https://zoom.us/download'),
                  Uri.parse('https://meet.google.com/'),
                ],
              ).single
              as MeetingUnknown;
      expect(hint.reason, UnknownMeetingReason.joinStateUnverifiable);
    },
  );

  test('unavailable PipeWire and no signal are distinct', () {
    MeetingUnknown probe(bool available) =>
        classifyMeetingSignals(
              observedAt: at,
              audioProbeAvailable: available,
            ).single
            as MeetingUnknown;
    expect(probe(true).reason, UnknownMeetingReason.noSignal);
    expect(probe(false).reason, UnknownMeetingReason.probeUnavailable);
  });
}
