import 'package:flutter/material.dart';

import 'desktop_background_synthesis_dialog.dart';
import 'desktop_capture_host.dart';
import 'desktop_capture_panel.dart';
import 'desktop_controller.dart';
import 'desktop_integration_settings.dart';
import 'desktop_note_suggestion_dialog.dart';
import 'desktop_personal_memory_dialog.dart';
import 'desktop_provider_dialog.dart';
import 'desktop_provider_profiles.dart';
import 'desktop_settings_form.dart';
import 'desktop_speech_dialog.dart';
import 'desktop_speech_profiles.dart';

enum _Section {
  chat('Chat provider', Icons.chat_bubble_outline),
  connections('Connections', Icons.hub_outlined),
  speech('Transcription', Icons.subtitles_outlined),
  memory('Memory & notes', Icons.notes_outlined),
  integrations('Integrations', Icons.extension_outlined),
  advanced('Advanced', Icons.tune);

  const _Section(this.label, this.icon);
  final String label;
  final IconData icon;
}

class DesktopSettingsPage extends StatefulWidget {
  const DesktopSettingsPage({
    super.key,
    required this.controller,
    required this.profiles,
    required this.capture,
    this.headsUpSetting,
    required this.leave,
  });
  final DesktopController controller;
  final DesktopSpeechProfiles? profiles;
  final DesktopCaptureHost? capture;
  final Widget? headsUpSetting;
  final VoidCallback leave;
  @override
  State<DesktopSettingsPage> createState() => DesktopSettingsPageState();
}

class DesktopSettingsPageState extends State<DesktopSettingsPage> {
  _Section _selected = _Section.chat;
  final _visited = {_Section.chat};

  void openConnections() => _select(_Section.connections);

  void _select(_Section section) => setState(() {
    _selected = section;
    _visited.add(section);
  });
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
            subtitle: Text(c.backgroundSynthesisEnabled ? 'On' : 'Off'),
            children: [SynthesisSettingsPanel(c)],
          ),
          if (widget.capture case final host?)
            ExpansionTile(
              title: const Text('Recording controls'),
              children: [
                DesktopCapturePanel(
                  controller: host.controls,
                  host: host,
                  headsUpSetting: widget.headsUpSetting,
                ),
              ],
            ),
          if (c.embeddings.supported &&
              c.embeddings.optedIn &&
              c.embeddings.message != null) ...[
            const SizedBox(height: 16),
            Text(c.embeddings.status),
            Text(c.embeddings.message!),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: c.embeddings.opening || c.embeddings.building
                    ? null
                    : c.embeddings.resume,
                icon: const Icon(Icons.refresh),
                label: const Text('Retry local indexing'),
              ),
            ),
          ],
          ExpansionTile(
            title: const Text('Workspace details'),
            children: [
              Padding(
                padding: const EdgeInsets.all(12),
                child: SelectableText(c.directory.path),
              ),
            ],
          ),
        ],
      ),
    };
  }

  Widget _sectionButton(BuildContext context, _Section section, bool docked) {
    final colors = Theme.of(context).colorScheme;
    final selected = _selected == section;
    return Semantics(
      selected: selected,
      child: TextButton.icon(
        style: TextButton.styleFrom(
          alignment: Alignment.centerLeft,
          minimumSize: const Size(0, 46),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          side: BorderSide(
            color: selected
                ? colors.primary.withValues(alpha: .35)
                : Colors.transparent,
          ),
          backgroundColor: selected ? colors.secondaryContainer : null,
          foregroundColor: selected
              ? colors.onSecondaryContainer
              : colors.onSurfaceVariant,
        ),
        onPressed: () => _select(section),
        icon: Icon(section.icon, size: 18),
        label: Text(section.label),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => SettingsSurface(
    child: LayoutBuilder(
      builder: (context, size) {
        final docked = size.maxWidth >= 900;
        final theme = Theme.of(context);
        final sections = [
          for (final section in _Section.values)
            _sectionButton(context, section, docked),
        ];
        final detail = IndexedStack(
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
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 16, 22, 14),
              child: Text(
                'Workspace settings',
                style: theme.textTheme.headlineSmall,
              ),
            ),
            if (!docked)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 7),
                child: Wrap(spacing: 8, runSpacing: 8, children: sections),
              ),
            const Divider(height: 1),
            Expanded(
              child: docked
                  ? Row(
                      children: [
                        SizedBox(
                          width: 218,
                          child: ColoredBox(
                            color: theme.colorScheme.surfaceContainerLow,
                            child: ListView(
                              padding: const EdgeInsets.all(12),
                              children: sections,
                            ),
                          ),
                        ),
                        const VerticalDivider(width: 1),
                        Expanded(child: detail),
                      ],
                    )
                  : detail,
            ),
          ],
        );
      },
    ),
  );
}
