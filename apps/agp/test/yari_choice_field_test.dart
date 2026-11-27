import 'package:agp/desktop_workspace.dart';
import 'package:agp/yari_choice_field.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('search selects the intended value, not its filtered position', (
    tester,
  ) async {
    int? chosen;
    await tester.pumpWidget(
      MaterialApp(
        theme: workspaceTheme(Brightness.light),
        home: Scaffold(
          body: YariChoiceField<int>(
            label: 'Choose model',
            valueLabel: 'Choose',
            options: const [YariOption(3, 'Fast'), YariOption(9, 'Detailed')],
            onChanged: (value) => chosen = value,
          ),
        ),
      ),
    );
    await tester.tap(find.text('Choose'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'detailed');
    await tester.pumpAndSettle();
    expect(chosen, isNull);
    await tester.tap(find.text('Detailed'));
    await tester.pumpAndSettle();
    expect(chosen, 9);
  });

  testWidgets('closing a searched picker does not apply a choice', (
    tester,
  ) async {
    var changes = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: YariChoiceField<int>(
            label: 'Choose model',
            valueLabel: 'Choose',
            options: const [YariOption(3, 'Fast')],
            onChanged: (_) => changes++,
          ),
        ),
      ),
    );
    await tester.tap(find.text('Choose'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'fast');
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(changes, 0);
  });

  testWidgets('an explicit inherit choice is different from cancelling', (
    tester,
  ) async {
    var changes = 0;
    int? chosen = 9;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: YariChoiceField<int?>(
            label: 'Choose model',
            valueLabel: 'Detailed',
            selectedValue: 9,
            options: const [
              YariOption<int?>(null, 'Inherit chat'),
              YariOption<int?>(9, 'Detailed'),
            ],
            onChanged: (value) {
              chosen = value;
              changes++;
            },
          ),
        ),
      ),
    );
    await tester.tap(find.text('Detailed'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Inherit chat'));
    await tester.pumpAndSettle();
    expect(chosen, isNull);
    expect(changes, 1);
  });
}
