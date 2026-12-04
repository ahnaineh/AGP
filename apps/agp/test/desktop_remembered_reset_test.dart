import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_data_reset.dart';
import 'package:agp/desktop_integrations.dart';
import 'package:agp/desktop_provider_profiles.dart';
import 'package:agp/integrations/journal.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'desktop_provider_profiles_test.dart' show ControlledKeyring;

/// Data reset clears the consents, grants and tokens that are now remembered
/// across restarts, each in the category that covers it.
void main() {
  late Directory workspace;
  late ControlledKeyring keyring;
  late DesktopController desktop;
  const integrationSlot = '0123456789abcdef0123456789abcdef';
  const dispatchFile = 'transcription-dispatch-v1.json';

  File file(String name) => File(p.join(workspace.path, name));

  setUp(() async {
    workspace = await Directory.systemTemp.createTemp('agp-remembered-reset-');
    keyring = ControlledKeyring();
    desktop = await DesktopController.open(workspace, providerKeyring: keyring);
    await desktop.saveProviderProfile(
      name: 'Synthetic chat',
      provider: LiveProvider.openai,
      model: 'offline-model',
      keyChange: ProfileKeyChange.remember,
      key: 'synthetic-reset-key',
      authorizeForSession: true,
    );
    final id = desktop.providerProfiles.single.id;
    await desktop.assignProviderRole(ProviderRole.chat, (
      connectionId: id,
      model: 'offline-model',
      upstream: null,
    ));
    desktop.setPersonalMemoryEnabled(true);
    desktop.noteSuggestions.consent(true);
    await file(dispatchFile).writeAsString('{"version":1}');
    final journal = IntegrationJournal(workspace);
    journal.saveAccount(IntegrationProvider.calendar, (
      slot: integrationSlot,
      principal: 'synthetic-user',
    ));
    journal.addGrant(
      (operation: IntegrationOperation.calendarRead, target: 'primary'),
      null,
      'synthetic-user',
    );
    journal.close();
    keyring.items[integrationSlot] = 'synthetic-integration-secret';
    await desktop.close();
  });

  tearDown(() async {
    await desktop.close();
    await workspace.delete(recursive: true);
  });

  Future<void> reset(DataReset action) async {
    await DesktopDataReset(workspace).stage(action);
    desktop = await DesktopController.open(workspace, providerKeyring: keyring);
  }

  test(
    'settings reset forgets provider keys and remembered consents',
    () async {
      expect(keyring.items, hasLength(2));
      await reset(DataReset.settings);
      expect(
        file(DesktopController.personalMemoryConsentFile).existsSync(),
        isFalse,
      );
      expect(
        file(DesktopController.noteSuggestionConsentFile).existsSync(),
        isFalse,
      );
      expect(file(dispatchFile).existsSync(), isFalse);
      expect(desktop.providerProfiles, isEmpty);
      expect(keyring.items.keys, [integrationSlot]);
      expect(desktop.personalMemoryEnabled, isFalse);
    },
  );

  test('assistant reset turns off personal memory sharing only', () async {
    await reset(DataReset.assistant);
    expect(
      file(DesktopController.personalMemoryConsentFile).existsSync(),
      isFalse,
    );
    expect(
      file(DesktopController.noteSuggestionConsentFile).existsSync(),
      isTrue,
    );
    expect(desktop.personalMemoryEnabled, isFalse);
    expect(desktop.noteSuggestions.enabled, isTrue);
    expect(desktop.configuration, isNotNull);
  });

  test('connections reset forgets integration tokens and grants', () async {
    await reset(DataReset.integrations);
    expect(keyring.items.containsKey(integrationSlot), isFalse);
    expect(keyring.items, hasLength(1));
    expect(file('integrations-v1.sqlite3').existsSync(), isFalse);
    expect(desktop.personalMemoryEnabled, isTrue);
  });

  test('erase everything removes every remembered token', () async {
    await reset(DataReset.everything);
    expect(keyring.items, isEmpty);
    expect(
      file(DesktopController.personalMemoryConsentFile).existsSync(),
      isFalse,
    );
  });
}
