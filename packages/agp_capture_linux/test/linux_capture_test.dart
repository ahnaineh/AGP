import 'package:agp_capture_linux/agp_capture_linux.dart';
import 'package:test/test.dart';

void main() {
  test('an unreachable PipeWire server is an unavailable probe', () async {
    final CaptureBackend backend = LinuxCapture(
      remote: 'agp-test-missing-remote',
      runtimeDirectory: '/nonexistent-agp-runtime',
    );
    final discovery = await backend.discover();
    expect(discovery.audioProbeAvailable, isFalse);
    expect(discovery.targets, isEmpty);
    expect(
      discovery.meetings.single,
      isA<MeetingUnknown>().having(
        (unknown) => unknown.reason,
        'reason',
        UnknownMeetingReason.probeUnavailable,
      ),
    );
  });
}
