import 'package:agp/yari_creature_cursor.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'creature cursor leaves button hover and clicks intact and can be disabled',
    (tester) async {
      var clicks = 0;
      var hovered = false;
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => YariCreatureCursor(child: child!),
          home: Scaffold(
            body: Column(
              children: [
                const YariCursorToggle(),
                MouseRegion(
                  onEnter: (_) => hovered = true,
                  child: FilledButton(
                    onPressed: () => clicks++,
                    child: const Text('Press me'),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(find.text('Press me')));
      await tester.pump();
      expect(hovered, isTrue);
      expect(
        find.byKey(const ValueKey('yari-creature-pointer')),
        findsOneWidget,
      );
      expect(
        tester.binding.mouseTracker.debugDeviceActiveCursor(1),
        SystemMouseCursors.none,
      );
      await mouse.down(tester.getCenter(find.text('Press me')));
      await mouse.up();
      await tester.pumpAndSettle();
      expect(clicks, 1);
      await mouse.down(tester.getCenter(find.text('Press me')));
      await mouse.moveTo(const Offset(-20, -20));
      await tester.pump();
      expect(find.byKey(const ValueKey('yari-creature-pointer')), findsNothing);
      await mouse.up();
      await tester.pumpAndSettle();
      expect(clicks, 1);
      await tester.tap(find.text('Creature pointer: on'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('yari-creature-pointer')), findsNothing);
      expect(find.text('Creature pointer: off'), findsOneWidget);
      await mouse.moveTo(tester.getCenter(find.text('Press me')));
      await tester.pump();
      expect(
        tester.binding.mouseTracker.debugDeviceActiveCursor(1),
        isNot(SystemMouseCursors.none),
      );
      await mouse.removePointer();
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'mouse focus and wheel scrolling pass through the creature layer',
    (tester) async {
      final field = TextEditingController();
      final scroll = ScrollController();
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => YariCreatureCursor(child: child!),
          home: Scaffold(
            body: ListView(
              controller: scroll,
              children: [
                TextField(controller: field),
                const SizedBox(height: 1600),
                const Text('End of content'),
              ],
            ),
          ),
        ),
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(40, 24));
      await mouse.down(const Offset(40, 24));
      await mouse.up();
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<EditableText>(find.byType(EditableText))
            .focusNode
            .hasFocus,
        isTrue,
      );
      await tester.enterText(find.byType(TextField), 'A clear click target');
      await tester.pumpAndSettle();
      expect(field.text, 'A clear click target');
      await tester.sendEventToBinding(
        const PointerScrollEvent(
          position: Offset(60, 200),
          scrollDelta: Offset(0, 300),
        ),
      );
      await tester.pumpAndSettle();
      expect(scroll.offset, greaterThan(0));
      expect(tester.takeException(), isNull);
      await mouse.removePointer();
      await tester.pumpWidget(const SizedBox());
      field.dispose();
      scroll.dispose();
    },
  );
}
