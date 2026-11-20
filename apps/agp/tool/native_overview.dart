// Runs the real Linux chat UI and provider adapter against an offline fixture.
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/main.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'fixtures/meeting_overview.dart';

Future<void> main(List<String> args) async {
  final fixture = OverviewFixture(
    LiveProvider.openai,
    beforeBatch: (numbers) async {
      stdout.writeln('BATCH ${numbers.join(',')}');
      await stdout.flush();
      await Future<void>.delayed(
        args.contains('--interrupt') && numbers.first == 7
            ? const Duration(seconds: 60)
            : const Duration(milliseconds: 500),
      );
    },
  );
  await http.runWithClient(() async {
    WidgetsFlutterBinding.ensureInitialized();
    final controller = await DesktopController.open(Directory(args.first));
    if (controller.meetings.isEmpty) await seedOverview(controller);
    controller.configure(
      SessionProvider(LiveProvider.openai, 'scripted', 'OFFLINE-ONLY'),
    );
    var reportedTurns = 0;
    controller.addListener(() {
      if (controller.busy || controller.turns.length == reportedTurns) return;
      reportedTurns = controller.turns.length;
      stdout.writeln(
        'RESULT calls=${fixture.requests} bytes=${fixture.peakRequestBytes} '
        '${controller.turns.last.status.name}',
      );
    });
    runApp(AgpApp(controller: controller));
  }, () => fixture.client);
}
