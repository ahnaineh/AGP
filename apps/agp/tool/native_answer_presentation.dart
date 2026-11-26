// Runs the ordinary Desktop Send with synthetic transcript/provider fixtures.
import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/main.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'fixtures/answer_presentation.dart';

Future<void> main(List<String> args) async {
  final fixture = PresentationFixture();
  await http.runWithClient(() async {
    WidgetsFlutterBinding.ensureInitialized();
    final controller = await DesktopController.open(Directory(args.single));
    if (controller.meetings.isEmpty) await seedPresentation(controller);
    controller.configure(presentationProvider);
    final watch = Stopwatch();
    var requestsAtStart = 0;
    controller.addListener(() {
      if (controller.busy && !watch.isRunning) {
        requestsAtStart = fixture.requests;
        watch.reset();
        watch.start();
      } else if (!controller.busy && watch.isRunning) {
        watch.stop();
        final turn = controller.turns.last;
        final elapsed = watch.elapsedMicroseconds;
        final frame = Stopwatch()..start();
        final requests = fixture.requests - requestsAtStart;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          stdout.writeln(
            jsonEncode({
              'question': turn.question,
              'status': turn.status.name,
              'reason': turn.reason,
              'text': turn.answer?['text'],
              'evidence': turn.answer?['evidence'],
              'presentation': turn.presentation?.kind.name,
              'requests': requests,
              'send_to_complete_us': elapsed,
              'send_to_next_frame_us': elapsed + frame.elapsedMicroseconds,
              'fixture_error': fixture.failure?.toString(),
            }),
          );
        });
      }
    });
    runApp(AgpApp(controller: controller));
  }, () => fixture.client);
}
