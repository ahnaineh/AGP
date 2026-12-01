import 'package:agp_capture_linux/agp_capture_linux.dart';
import 'package:test/test.dart';

void main() {
  test('meeting URLs preserve each provider path grammar', () {
    String? provider(String host, String path) => classifyMeetingSignals(
      observedAt: DateTime.utc(2026),
      browserTabs: [Uri.parse('https://$host$path')],
    ).whereType<MeetingPresence>().firstOrNull?.application;

    for (final (host, label, allowed, denied) in [
      (
        'meet.google.com',
        'Google Meet',
        ['/abc-defg-hij', '/abc-defg-hij/?authuser=2'],
        [
          '/ABC-defg-hij',
          '/abc-defg-hi',
          '/abc-defg-hij//',
          '/abc-defg-hij/more',
        ],
      ),
      (
        'app.zoom.us',
        'Zoom',
        [
          '/j/0',
          '/j/001/',
          '/wc/123',
          '/wc/join/123',
          '/wc/123/join',
          '/wc/join/123/join/',
          '/my/%2F',
        ],
        [
          '/j/',
          '/j/١',
          '/j/123/join',
          '/wc/join',
          '/wc/123/join//',
          '/wc/join/123/extra',
          '/my/',
          '/my/name/extra',
        ],
      ),
      (
        'teams.live.com',
        'Microsoft Teams',
        ['/meet/id/extra', '/l/meetup-join/19%3Aexample/0'],
        ['/meet//id', '/meet/', '/l/meetup-join/', '/l/meetup-join//id'],
      ),
      (
        'example.webex.com',
        'Webex',
        ['/meet/name', '/join/name/extra'],
        ['/meet//name', '/join/', '/join//name', '/meeting/name'],
      ),
    ]) {
      for (final path in allowed) {
        expect(provider(host, path), label, reason: '$host$path');
      }
      for (final path in denied) {
        expect(provider(host, path), isNull, reason: '$host$path');
      }
    }
  });
}
