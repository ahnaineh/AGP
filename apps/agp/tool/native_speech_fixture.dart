import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agp/main.dart';

import '../test/support/desktop_speech_fixture.dart';

/// A separate test entrypoint. The release main has no loopback overrides.
Future<void> main() async {
  final fixture = await SpeechFixture.open();
  Timer.periodic(const Duration(seconds: 1), (_) {
    if (fixture.failures.isNotEmpty) {
      stdout.writeln('Fixture failure: ${fixture.failures}');
    }
  });
  stdout.writeln('Speech fixture ready');
  await launchDesktop(speechCloud: fixture.cloud);
  Timer.periodic(
    const Duration(seconds: 3),
    (_) => stdout.writeln(
      jsonEncode({
        'fixtureStreams': fixture.streams,
        'fixtureAudioBytes': fixture.audioBytes,
        'fixtureBatches': fixture.batches,
        'fixtureRequests': fixture.requests,
      }),
    ),
  );
}
