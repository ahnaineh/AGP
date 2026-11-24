import 'package:agp_agent/agp_agent.dart';
import 'package:flutter/material.dart';

import 'desktop_settings_form.dart';

import 'desktop_background_synthesis_dialog.dart';
import 'desktop_controller.dart';
import 'desktop_provider_profiles.dart';

Future<void> providerDialog(
  BuildContext context,
  DesktopController controller,
) => showDialog<void>(
  context: context,
  builder: (_) => ChatSettingsPanel(controller: controller),
);

class ChatSettingsPanel extends StatefulWidget {
  const ChatSettingsPanel({super.key, required this.controller});
  final DesktopController controller;

  @override
  State<ChatSettingsPanel> createState() => _ChatSettingsPanelState();
}

class _ChatSettingsPanelState extends State<ChatSettingsPanel> {
  DesktopController get controller => widget.controller;
  String? error;
  bool sessionForm = false;

  Future<void> _run(Future<void> Function() operation) async {
    setState(() => error = null);
    final message = await _providerAction(operation);
    if (mounted && message != null) setState(() => error = message);
  }

  Future<void> _edit({
    ProviderProfile? profile,
    bool sessionOnly = false,
  }) async {
    setState(() => error = null);
    await openSettingsDetail<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ProviderEditor(
        controller: controller,
        profile: profile,
        sessionOnly: sessionOnly,
      ),
    );
  }

  Future<void> _delete(ProviderProfile profile) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete provider profile?'),
        content: Text(
          profile.remembersKey
              ? '“${profile.name}” will be removed from AGP and its key will be removed from the system keyring. If the keyring is locked or unavailable, you can retry cleanup here.'
              : '“${profile.name}” will be removed from AGP.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete profile'),
          ),
        ],
      ),
    );
    if (mounted && confirmed == true) {
      await _run(() => controller.deleteProviderProfile(profile.id));
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final working = controller.changingProvider;
      final canChange = !working && !controller.busy;
      final canSave = canChange && controller.providerProfilesError == null;
      final connection = controller.configuration;
      final firstProfile =
          SettingsSurface.contains(context) &&
          connection == null &&
          controller.providerProfiles.isEmpty &&
          controller.providerProfilesError == null &&
          !controller.providerKeyringCleanupPending;
      return PopScope(
        canPop: !working,
        child: SettingsForm(
          scrollable: true,
          title: const Text('Chat provider'),
          content: SizedBox(
            width: 540,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  connection == null
                      ? 'Disconnected'
                      : 'Connected · ${providerName(connection.provider)} / ${connection.modelId}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 6),
                const Text(
                  'Sending a question may share recent chat and relevant meeting evidence with the connected provider and incur charges.',
                ),
                if (connection != null && !SettingsSurface.contains(context))
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: canChange
                          ? () => showBackgroundSynthesisSettings(
                              context,
                              controller,
                            )
                          : null,
                      child: const Text('Review background synthesis'),
                    ),
                  ),
                const SizedBox(height: 12),
                if (working) const LinearProgressIndicator(),
                if (error case final message?) _ProviderNotice(message),
                if (controller.providerProfilesError case final message?)
                  _ProviderNotice(message),
                if (controller.providerKeyringCleanupPending) ...[
                  _ProviderNotice(
                    'Keyring cleanup pending. Retired keys are disconnected. '
                    '${controller.providerKeyringCleanupError ?? 'Retry to remove them from your system keyring.'}',
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: canChange
                          ? () => _run(controller.retryProviderKeyringCleanup)
                          : null,
                      child: const Text('Retry keyring cleanup'),
                    ),
                  ),
                ],
                if (firstProfile) ...[
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final session in [false, true])
                        ChoiceChip(
                          label: Text(
                            session ? 'Session only' : 'Save a profile',
                          ),
                          selected: sessionForm == session,
                          showCheckmark: false,
                          onSelected: canChange
                              ? (_) => setState(() => sessionForm = session)
                              : null,
                        ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  _ProviderEditor(
                    key: ValueKey(sessionForm),
                    controller: controller,
                    profile: null,
                    sessionOnly: sessionForm,
                    embedded: true,
                  ),
                ],
                if (!firstProfile &&
                    controller.providerProfiles.isEmpty &&
                    controller.providerProfilesError == null)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Text('No saved profiles.'),
                  ),
                for (final profile in controller.providerProfiles)
                  Card(
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            profile.id == controller.connectedProfileId
                                ? '${profile.name} · Connected'
                                : profile.name,
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          Text(
                            '${providerName(profile.provider)} / ${profile.modelId}',
                          ),
                          Text(
                            profile.remembersKey
                                ? 'Key in system keyring'
                                : 'Session key required',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          Wrap(
                            spacing: 4,
                            children: [
                              if (profile.remembersKey)
                                TextButton(
                                  onPressed: canChange
                                      ? () => _run(
                                          () =>
                                              controller.connectProviderProfile(
                                                profile.id,
                                              ),
                                        )
                                      : null,
                                  child: const Text('Connect'),
                                ),
                              TextButton(
                                onPressed: canChange
                                    ? () => _edit(
                                        profile: profile,
                                        sessionOnly: true,
                                      )
                                    : null,
                                child: Text(
                                  profile.remembersKey
                                      ? 'Use session key'
                                      : 'Connect with session key',
                                ),
                              ),
                              TextButton(
                                onPressed: canSave
                                    ? () => _edit(profile: profile)
                                    : null,
                                child: const Text('Edit'),
                              ),
                              TextButton(
                                onPressed: canSave
                                    ? () => _delete(profile)
                                    : null,
                                child: const Text('Delete'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            if (connection != null)
              TextButton(
                onPressed: canChange
                    ? () {
                        setState(() => error = null);
                        controller.configure(null);
                      }
                    : null,
                child: const Text('Disconnect'),
              ),
            if (!firstProfile)
              TextButton(
                onPressed: canChange ? () => _edit(sessionOnly: true) : null,
                child: const Text('Session only'),
              ),
            if (!firstProfile)
              FilledButton.tonal(
                onPressed: canSave ? () => _edit() : null,
                child: const Text('Add profile'),
              ),
            if (!SettingsSurface.contains(context))
              FilledButton(
                onPressed: working ? null : () => Navigator.pop(context),
                child: const Text('Done'),
              ),
          ],
        ),
      );
    },
  );
}

class _ProviderEditor extends StatefulWidget {
  const _ProviderEditor({
    super.key,
    this.embedded = false,
    required this.controller,
    required this.profile,
    required this.sessionOnly,
  });

  final DesktopController controller;
  final ProviderProfile? profile;
  final bool sessionOnly;
  final bool embedded;

  @override
  State<_ProviderEditor> createState() => _ProviderEditorState();
}

class _ProviderEditorState extends State<_ProviderEditor> {
  ProviderProfile? get profile => widget.profile;
  bool get sessionOnly => widget.sessionOnly;
  bool get hasSavedKey => profile?.remembersKey ?? false;
  late final name = TextEditingController(text: profile?.name);
  late final model = TextEditingController(text: profile?.modelId);
  final keyField = TextEditingController();
  late LiveProvider provider = profile?.provider ?? LiveProvider.openai;
  ProfileKeyChange? keyChange = ProfileKeyChange.keep;
  bool _saving = false;
  bool get working =>
      _saving || widget.controller.changingProvider || widget.controller.busy;
  String? error;

  @override
  void dispose() {
    keyField.clear();
    keyField.dispose();
    name.dispose();
    model.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _saving = true;
      error = null;
    });
    final message = await _providerAction(() async {
      final controller = widget.controller;
      final key = keyField.text;
      if (sessionOnly) {
        if (profile case final saved?) {
          await controller.connectProviderProfile(saved.id, sessionKey: key);
        } else {
          controller.configure(
            SessionProvider(provider, model.text.trim(), key),
          );
        }
      } else {
        await controller.saveProviderProfile(
          id: profile?.id,
          name: name.text.trim(),
          provider: provider,
          model: model.text.trim(),
          keyChange: keyChange!,
          key: key,
        );
      }
    });
    if (!mounted) return;
    if (message == null) {
      keyField.clear();
      if (!widget.embedded) Navigator.pop(context);
      if (widget.embedded) setState(() => _saving = false);
    } else {
      setState(() {
        _saving = false;
        error = message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final canKeep = provider == profile?.provider;
    return PopScope(
      canPop: !working,
      child: SettingsForm(
        showPageTitle: !widget.embedded,
        scrollable: true,
        title: Text(
          sessionOnly
              ? 'Connect for this session'
              : profile == null
              ? 'Add provider profile'
              : 'Edit provider profile',
        ),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!sessionOnly) ...[
                TextField(
                  controller: name,
                  enabled: !working,
                  decoration: const InputDecoration(labelText: 'Profile name'),
                ),
                const SizedBox(height: 12),
              ],
              if (sessionOnly && profile != null)
                Text(
                  '${profile!.name} · ${providerName(provider)} / ${model.text}',
                )
              else ...[
                DropdownButtonFormField<LiveProvider>(
                  decoration: const InputDecoration(labelText: 'Provider'),
                  initialValue: provider,
                  items: [
                    for (final value in LiveProvider.values)
                      DropdownMenuItem(
                        value: value,
                        child: Text(providerName(value)),
                      ),
                  ],
                  onChanged: working
                      ? null
                      : (value) => setState(() {
                          provider = value!;
                          if (hasSavedKey &&
                              provider != profile?.provider &&
                              keyChange == ProfileKeyChange.keep) {
                            keyChange = null;
                          } else if (value == profile?.provider &&
                              keyChange == null) {
                            keyChange = ProfileKeyChange.keep;
                          }
                        }),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: model,
                  enabled: !working,
                  decoration: const InputDecoration(
                    labelText: 'Model ID',
                    helperText: 'Use a model that supports tool calling.',
                  ),
                ),
              ],
              if (!sessionOnly && hasSavedKey) ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<ProfileKeyChange>(
                  key: ValueKey(canKeep),
                  decoration: const InputDecoration(
                    labelText: 'Keyring key',
                    hintText: 'Replace or forget the previous key',
                  ),
                  initialValue: keyChange,
                  items: [
                    if (canKeep)
                      const DropdownMenuItem(
                        value: ProfileKeyChange.keep,
                        child: Text('Keep remembered key'),
                      ),
                    const DropdownMenuItem(
                      value: ProfileKeyChange.remember,
                      child: Text('Replace remembered key'),
                    ),
                    const DropdownMenuItem(
                      value: ProfileKeyChange.forget,
                      child: Text('Forget remembered key'),
                    ),
                  ],
                  onChanged: working
                      ? null
                      : (value) => setState(() {
                          keyChange = value!;
                          if (keyChange != ProfileKeyChange.remember) {
                            keyField.clear();
                          }
                        }),
                ),
              ] else if (!sessionOnly)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text('Remember API key in system keyring'),
                  value: keyChange == ProfileKeyChange.remember,
                  onChanged: working
                      ? null
                      : (value) => setState(() {
                          keyChange = value == true
                              ? ProfileKeyChange.remember
                              : ProfileKeyChange.keep;
                          if (value != true) keyField.clear();
                        }),
                ),
              if (sessionOnly || keyChange == ProfileKeyChange.remember) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: keyField,
                  enabled: !working,
                  obscureText: true,
                  enableSuggestions: false,
                  autocorrect: false,
                  enableIMEPersonalizedLearning: false,
                  smartDashesType: SmartDashesType.disabled,
                  smartQuotesType: SmartQuotesType.disabled,
                  decoration: InputDecoration(
                    labelText: sessionOnly
                        ? 'API key (session only)'
                        : 'API key',
                  ),
                ),
              ],
              if (!sessionOnly &&
                  profile?.id == widget.controller.connectedProfileId &&
                  profile != null) ...[
                const SizedBox(height: 8),
                const Text(
                  'Saving changes disconnects this profile and pauses background synthesis.',
                ),
              ],
              if (working)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: LinearProgressIndicator(),
                ),
              if (error case final message?) _ProviderNotice(message),
            ],
          ),
        ),
        actions: [
          if (!widget.embedded)
            TextButton(
              onPressed: working ? null : () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
          FilledButton(
            onPressed: working || keyChange == null ? null : _submit,
            child: Text(sessionOnly ? 'Connect' : 'Save profile'),
          ),
        ],
      ),
    );
  }
}

Future<String?> _providerAction(Future<void> Function() operation) async {
  try {
    await operation();
    return null;
  } on ProviderProfileException catch (error) {
    return error.message;
  } on ArgumentError {
    return 'Enter a valid model ID.';
  } on AgentFailure {
    return 'Enter a valid API key.';
  }
}

class _ProviderNotice extends StatelessWidget {
  const _ProviderNotice(this.message);
  final String message;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Semantics(
      liveRegion: true,
      child: Text(
        message,
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      ),
    ),
  );
}
