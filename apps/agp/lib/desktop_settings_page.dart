import 'package:flutter/material.dart';

import 'desktop_background_synthesis_dialog.dart';
import 'desktop_capture_host.dart';
import 'desktop_capture_panel.dart';
import 'desktop_controller.dart';
import 'desktop_embedding_dialog.dart';
import 'desktop_integration_settings.dart';
import 'desktop_note_suggestion_dialog.dart';
import 'desktop_personal_memory_dialog.dart';
import 'desktop_provider_dialog.dart';
import 'desktop_provider_profiles.dart';
import 'desktop_settings_form.dart';
import 'desktop_speech_dialog.dart';
import 'desktop_speech_profiles.dart';

enum _Section {
  chat('Chat provider'),
  connections('Connections'),
  speech('Transcription'),
  memory('Memory & notes'),
  integrations('Integrations'),
  advanced('Advanced');

  const _Section(this.label);
  final String label;
}

class DesktopSettingsPage extends StatefulWidget {
  const DesktopSettingsPage({
    super.key,
    required this.controller,
    required this.profiles,
    required this.capture,
    required this.leave,
  });
  final DesktopController controller;
  final DesktopSpeechProfiles? profiles;
  final DesktopCaptureHost? capture;
  final VoidCallback leave;
  @override
  State<DesktopSettingsPage> createState() => DesktopSettingsPageState();
}

class DesktopSettingsPageState extends State<DesktopSettingsPage> {
  _Section _selected = _Section.chat;
  final _visited = {_Section.chat};
  final _stacks = {
    for (final section in _Section.values) section: GlobalKey<NavigatorState>(),
  };

  Future<void> back() async {
    final stack = _stacks[_selected]!.currentState;
    if (stack != null && stack.canPop()) {
      await stack.maybePop();
    } else {
      widget.leave();
    }
  }

  Widget _panel(_Section section) {
    final c = widget.controller;
    return switch (section) {
      _Section.chat => ProviderRolePanel(c, ProviderRole.chat),
      _Section.connections => ConnectionsPanel(c),
      _Section.speech => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.profiles == null)
            const Text('Transcription requires a Linux recording workspace.')
          else ...[
            ProviderRolePanel(c, ProviderRole.transcription),
            const Divider(height: 32),
            if (c.providerRoute(ProviderRole.transcription) == null)
              ListenableBuilder(
                listenable: widget.profiles!,
                builder: (context, _) => SpeechSettingsPanel(widget.profiles!),
              ),
          ],
        ],
      ),
      _Section.memory => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ProviderRolePanel(c, ProviderRole.memory),
          const Divider(height: 32),
          AutomaticNoteSuggestionConsent(service: c.noteSuggestions),
          const Divider(height: 32),
          Text(
            'Personal memory',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          PersonalMemorySettingsPanel(c),
        ],
      ),
      _Section.integrations => DesktopIntegrationSettings(c.integrations),
      _Section.advanced => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ExpansionTile(
            title: const Text('Model overrides'),
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            children: [
              ProviderRolePanel(c, ProviderRole.compaction),
              const Divider(height: 24),
              ProviderRolePanel(c, ProviderRole.headsUp),
            ],
          ),
          ExpansionTile(
            title: const Text('Background synthesis'),
            subtitle: Text(
              c.backgroundSynthesisEnabled ? 'Enabled for this session' : 'Off',
            ),
            children: [SynthesisSettingsPanel(c)],
          ),
          if (widget.capture case final host?)
            ExpansionTile(
              title: const Text('Recording controls'),
              children: [
                DesktopCapturePanel(controller: host.controls, host: host),
              ],
            ),
          ExpansionTile(
            title: const Text('Workspace details'),
            children: [
              Padding(
                padding: const EdgeInsets.all(12),
                child: SelectableText(c.directory.path),
              ),
            ],
          ),
          const SizedBox(height: 24),
          Text(
            'Local embeddings',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          EmbeddingSettingsPanel(controller: c),
        ],
      ),
    };
  }

  @override
  Widget build(BuildContext context) => SettingsSurface(
    child: Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 890),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 18, 12, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Workspace settings',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 6,
                runSpacing: 3,
                children: [
                  for (final section in _Section.values)
                    Semantics(
                      selected: _selected == section,
                      child: TextButton(
                        style: TextButton.styleFrom(
                          foregroundColor: _selected == section
                              ? Theme.of(context).colorScheme.primary
                              : Theme.of(context).colorScheme.onSurfaceVariant,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(5),
                          ),
                        ),
                        onPressed: () => setState(() {
                          _selected = section;
                          _visited.add(section);
                        }),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            border: Border(
                              bottom: BorderSide(
                                width: 2,
                                color: _selected == section
                                    ? Theme.of(context).colorScheme.primary
                                    : Colors.transparent,
                              ),
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 3),
                            child: Text(section.label),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(width: 680, child: Divider(height: 18)),
              Expanded(
                child: IndexedStack(
                  index: _selected.index,
                  sizing: StackFit.expand,
                  children: [
                    for (final section in _Section.values)
                      if (!_visited.contains(section))
                        const SizedBox.shrink()
                      else
                        TickerMode(
                          enabled: _selected == section,
                          child: Navigator(
                            key: _stacks[section],
                            onGenerateRoute: (_) => MaterialPageRoute<void>(
                              builder: (_) => SettingsScroll(
                                child: ListenableBuilder(
                                  listenable: widget.controller,
                                  builder: (_, _) => _panel(section),
                                ),
                              ),
                            ),
                          ),
                        ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
