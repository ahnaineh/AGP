import 'package:agp/desktop_workspace.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final width in [720.0, 800.0, 960.0]) {
    testWidgets('capture Stop stays visible and usable at $width px', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var stopped = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: workspaceTheme(Brightness.light),
          home: Scaffold(
            body: WorkspaceFrame(
              library: false,
              settingsSelected: false,
              navigate: (_) {},
              settings: () {},
              importText: () {},
              record: FilledButton.icon(
                onPressed: () => stopped = true,
                icon: const Icon(Icons.stop),
                label: const Text('Stop recording'),
              ),
              child: const SizedBox.expand(),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      final stop = find.widgetWithText(FilledButton, 'Stop recording');
      final bounds = tester.getRect(stop);
      expect(bounds.left, greaterThanOrEqualTo(0));
      expect(bounds.right, lessThanOrEqualTo(width));
      await tester.tap(stop);
      expect(stopped, isTrue);
    });
  }
}
