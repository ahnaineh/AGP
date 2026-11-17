// Native smoke target: actual app/services with a temporary synthetic workspace.
// Never contacts a provider or reads credentials. Not the release entrypoint.
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/main.dart';
import 'package:flutter/material.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final directory = await Directory.systemTemp.createTemp('agp-native-smoke-');
  final controller = await DesktopController.open(directory);
  await controller.seedSynthetic();
  runApp(AgpApp(controller: controller));
  WidgetsBinding.instance.addPostFrameCallback((_) {
    // Only a synthetic temp path, never a key, prompt or provider response.
    debugPrint('AGP_NATIVE_SMOKE_READY ${directory.path}');
  });
}
