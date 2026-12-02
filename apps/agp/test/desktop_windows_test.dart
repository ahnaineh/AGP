import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_provider_profiles.dart';
import 'package:agp/integrations/models.dart';
import 'package:agp/integrations/transport.dart';
import 'package:agp/main.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('desktop browser handoff keeps a validated URL in one argument', () {
    final uri = Uri.parse('https://example.org/oauth?a=1&state=a%20b');
    expect(integrationBrowserCommand(uri, 'windows').$1, 'rundll32.exe');
    expect(integrationBrowserCommand(uri, 'windows').$2, [
      'url.dll,FileProtocolHandler',
      uri.toString(),
    ]);
    expect(integrationBrowserCommand(uri, 'linux').$2, [uri.toString()]);
    for (final bad in [
      'file:///C:/test',
      'https://user@example.org/',
      'https:/path',
    ]) {
      expect(
        () => integrationBrowserCommand(Uri.parse(bad), 'windows'),
        throwsA(isA<IntegrationFailure>()),
      );
    }
  });

  testWidgets('desktop keyring maps native failures to fixed errors', (
    tester,
  ) async {
    const channel = MethodChannel('org.agp.notebook/provider_keyring');
    final messenger = tester.binding.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    for (final entry in {
      'missing': KeyringProblem.missing,
      'locked': KeyringProblem.locked,
      'write_unconfirmed': KeyringProblem.writeUnconfirmed,
      'unknown': KeyringProblem.unavailable,
    }.entries) {
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: entry.key);
      });
      await expectLater(
        const DesktopProviderKeyring().read('fixture'),
        throwsA(
          isA<ProviderKeyringException>().having(
            (e) => e.problem,
            'problem',
            entry.value,
          ),
        ),
      );
    }
  });

  testWidgets(
    'Windows library offers transcript import with capture unavailable',
    (tester) async {
      final controller = (await tester.runAsync(() async {
        final directory = await Directory.systemTemp.createTemp(
          'agp-win-library',
        );
        addTearDown(() => directory.delete(recursive: true));
        final controller = await DesktopController.open(directory);
        addTearDown(controller.close);
        return controller;
      }))!;
      await tester.pumpWidget(AgpApp(controller: controller));
      await tester.tap(find.text('Meetings'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Recording is not available on Windows yet.'),
        findsOneWidget,
      );
      expect(find.text('Record'), findsNothing);
      await tester.tap(find.text('Import text'));
      await tester.pumpAndSettle();
      expect(find.text('Import transcript text'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
