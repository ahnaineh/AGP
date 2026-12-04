import 'package:agp_agent/agp_agent.dart' show LiveProvider;
import 'package:flutter/material.dart';

import 'desktop_background_synthesis_dialog.dart';
import 'desktop_capture_host.dart';
import 'desktop_data_reset.dart';
import 'desktop_retention.dart';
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
import 'ui/preferences/ui_preferences_store.dart';
import 'ui/settings/appearance_settings_section.dart';
import 'ui/settings/embedding_model_panel.dart';
import 'ui/settings/models_and_keys_section.dart';
import 'ui/settings/privacy_data_section.dart';
import 'ui/settings/usage_page.dart';
import 'ui/theme/agp_theme_tokens.dart';
import 'ui/settings/agent_tools_settings.dart';

enum _Section {
  appearance('Appearance', Icons.palette_outlined),
  chat('Chat provider', Icons.chat_bubble_outline),
  connections('Connections', Icons.hub_outlined),
  usage('Usage', Icons.insights_outlined),
  speech('Transcription', Icons.subtitles_outlined),
  memory('Memory & notes', Icons.notes_outlined),
  integrations('Integrations', Icons.extension_outlined),
  privacy('Privacy & data', Icons.privacy_tip_outlined),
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
    this.uiPreferences,
    this.retention,
    this.resetWorkspace,
    required this.leave,
  });

  final DesktopController controller;
  final DesktopSpeechProfiles? profiles;
  final DesktopCaptureHost? capture;
  final Widget? headsUpSetting;
  final UiPreferencesStore? uiPreferences;
  final DesktopRetention? retention;
  final Future<void> Function(DataReset)? resetWorkspace;
  final VoidCallback leave;

  static const ValueKey<String> breadcrumbKey = ValueKey<String>(
    'settings-breadcrumb-header',
  );

  @override
  State<DesktopSettingsPage> createState() => DesktopSettingsPageState();
}

class DesktopSettingsPageState extends State<DesktopSettingsPage> {
  static const double _dockedSidebarBreakpoint = 720.0;

  _Section _selected = _Section.appearance;
  final Set<_Section> _visited = {_Section.appearance};
  final Map<_Section, GlobalKey<NavigatorState>> _stacks = {
    for (final section in _Section.values) section: GlobalKey<NavigatorState>(),
  };
  final Map<_Section, bool> _sectionCanPop = {
    for (final section in _Section.values) section: false,
  };
  late final Map<_Section, _SectionStackObserver> _observers = {
    for (final section in _Section.values)
      section: _SectionStackObserver(
        onCanPopChanged: (canPop) => _updateCanPop(section, canPop),
      ),
  };

  UiPreferencesStore? _fallbackPreferences;

  UiPreferencesStore get _preferencesStore {
    final external = widget.uiPreferences ?? widget.controller.uiPreferences;
    if (external != null) return external;
    return _fallbackPreferences ??= UiPreferencesStore.inMemory();
  }

  @override
  void dispose() {
    _fallbackPreferences?.dispose();
    super.dispose();
  }

  void openConnections() => _select(_Section.connections);

  void _select(_Section section) => setState(() {
    _selected = section;
    _visited.add(section);
  });

  void _updateCanPop(_Section section, bool canPop) {
    if (_sectionCanPop[section] == canPop) return;
    _sectionCanPop[section] = canPop;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  Future<void> back() async {
    final stack = _stacks[_selected]!.currentState;
    if (stack != null && stack.canPop()) {
      await stack.maybePop();
    } else {
      widget.leave();
    }
  }

  Widget _sectionHeader(
    BuildContext context, {
    required String eyebrow,
    required String title,
    String? subtitle,
  }) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(right: 40, bottom: tokens.spaceMd),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            eyebrow.toUpperCase(),
            style: theme.textTheme.labelSmall?.copyWith(
              color: tokens.accent,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.7,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            title,
            style: theme.textTheme.titleLarge?.copyWith(
              color: tokens.textPrimary,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (subtitle != null) ...[
            SizedBox(height: tokens.spaceXs),
            Text(
              subtitle,
              style: theme.textTheme.bodySmall?.copyWith(
                color: tokens.textSecondary,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _surfaceCard(BuildContext context, {required Widget child}) {
    final tokens = AgpThemeTokens.of(context);
    return Material(
      color: tokens.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.radiusLg),
        side: BorderSide(color: tokens.borderSubtle),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(padding: tokens.cardPadding, child: child),
    );
  }

  Widget _expansionCard(
    BuildContext context, {
    required Widget title,
    Widget? subtitle,
    required List<Widget> children,
    EdgeInsetsGeometry? childrenPadding,
  }) {
    final tokens = AgpThemeTokens.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: tokens.spaceSm + 2),
      child: Material(
        color: tokens.surfaceElevated,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.radiusLg),
          side: BorderSide(color: tokens.borderSubtle),
        ),
        clipBehavior: Clip.antiAlias,
        child: ExpansionTile(
          shape: const Border(),
          collapsedShape: const Border(),
          title: title,
          subtitle: subtitle,
          childrenPadding: childrenPadding,
          children: children,
        ),
      ),
    );
  }

  Widget _panel(BuildContext context, _Section section) {
    final c = widget.controller;
    final tokens = AgpThemeTokens.of(context);
    return switch (section) {
      _Section.appearance => AppearanceSettingsSection(
        store: _preferencesStore,
      ),
      _Section.chat => ChatProviderSettingsSection(
        controller: c,
        onOpenConnections: openConnections,
      ),
      _Section.connections => ConnectionsSettingsSection(
        controller: c,
        onOpenChatProvider: () => _select(_Section.chat),
      ),
      _Section.usage => UsagePage(
        ledger: c.usage,
        routerKeys: [
          for (final profile in c.providerProfiles)
            if (c.connectionCredential(profile.id) case final credential?
                when profile.provider == LiveProvider.openrouter)
              (label: profile.name, credential: credential),
        ],
      ),
      _Section.speech => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _sectionHeader(
            context,
            eyebrow: 'Audio & speech',
            title: 'Speech & transcription',
            subtitle: 'Configure local or cloud transcription engines for recorded meetings.',
          ),
          _surfaceCard(
            context,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.profiles == null)
                  const Text('Transcription requires a recording workspace.')
                else ...[
                  ProviderRolePanel(c, ProviderRole.transcription),
                  const Divider(height: 32),
                  const Text(
                    'Choose a separate model for the microphone in Chat. '
                    'Cloud models receive the clip when you stop to transcribe '
                    'or send. Local dictation uses the installed engine below.',
                  ),
                  const SizedBox(height: 8),
                  ProviderRolePanel(c, ProviderRole.dictation),
                  const Divider(height: 32),
                  ListenableBuilder(
                    listenable: widget.profiles!,
                    builder: (context, _) =>
                        SpeechSettingsPanel(widget.profiles!),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
      _Section.memory => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _sectionHeader(
            context,
            eyebrow: 'Workspace memory',
            title: 'Memory, notes & personal recall',
            subtitle: 'Control which model assists note refinement and what AGP remembers across sessions.',
          ),
          _surfaceCard(
            context,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ProviderRolePanel(c, ProviderRole.memory),
                const Divider(height: 32),
                ProviderRolePanel(c, ProviderRole.noteSuggestions),
                const SizedBox(height: 8),
                AutomaticNoteSuggestionConsent(service: c.noteSuggestions),
                const Divider(height: 32),
                Text(
                  'Personal memory',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                PersonalMemorySettingsPanel(c),
              ],
            ),
          ),
        ],
      ),
      _Section.integrations => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _sectionHeader(
            context,
            eyebrow: 'External tools',
            title: 'Connected integrations',
            subtitle: 'Review read/write session permissions for calendars and messaging tools.',
          ),
          DesktopIntegrationSettings(c.integrations),
          SizedBox(height: tokens.spaceMd),
          McpServersSection(mcp: c.mcp),
        ],
      ),
      _Section.privacy => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _sectionHeader(
            context,
            eyebrow: 'Workspace controls',
            title: 'Privacy & data',
          ),
          if (widget.retention case final retention?)
            PrivacyDataSection(
              retention: retention,
              resetWorkspace: widget.resetWorkspace!,
            ),
        ],
      ),
      _Section.advanced => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _sectionHeader(
            context,
            eyebrow: 'Workspace controls',
            title: 'Overrides, synthesis & workspace',
            subtitle: 'Configure per-role model overrides, background synthesis consent, and workspace paths.',
          ),
          _expansionCard(
            context,
            title: const Text('Model overrides'),
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: [
              ProviderRolePanel(c, ProviderRole.compaction),
              const Divider(height: 24),
              ProviderRolePanel(c, ProviderRole.headsUp),
            ],
          ),
          _expansionCard(
            context,
            title: const Text('Background synthesis'),
            subtitle: Text(c.backgroundSynthesisEnabled ? 'On' : 'Off'),
            children: [SynthesisSettingsPanel(c)],
          ),
          if (widget.capture case final host?)
            _expansionCard(
              context,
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
            SizedBox(height: tokens.spaceSm),
            _surfaceCard(
              context,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(c.embeddings.status),
                  Text(c.embeddings.message!),
                  const SizedBox(height: 8),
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
              ),
            ),
            SizedBox(height: tokens.spaceSm),
          ],
          if (c.embeddings.supported)
            _expansionCard(
              context,
              title: const Text('Embedding model'),
              subtitle: Text(c.embeddings.model.displayName),
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              children: [EmbeddingModelPanel(c.embeddings)],
            ),
          _expansionCard(
            context,
            title: const Text('Workspace details'),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: SelectableText(c.directory.path),
                ),
              ),
            ],
          ),
        ],
      ),
    };
  }

  Widget _sidebarItem(BuildContext context, _Section section) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final selected = _selected == section;
    final c = widget.controller;

    Widget? trailing;
    if (section == _Section.chat) {
      trailing = Container(
        width: 7,
        height: 7,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: c.configuration != null ? tokens.success : tokens.borderStrong,
        ),
      );
    } else if (section == _Section.connections &&
        c.providerProfiles.isNotEmpty) {
      trailing = Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(
          color: selected ? tokens.accentSoft : tokens.surfaceSubtle,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          '${c.providerProfiles.length}',
          style: theme.textTheme.labelSmall?.copyWith(
            color: selected ? tokens.accent : tokens.textMuted,
            fontWeight: FontWeight.w700,
            fontSize: 10.5,
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Semantics(
        selected: selected,
        button: true,
        child: Material(
          color: selected ? tokens.surfaceSelected : Colors.transparent,
          borderRadius: BorderRadius.circular(tokens.radiusMd),
          child: InkWell(
            borderRadius: BorderRadius.circular(tokens.radiusMd),
            hoverColor: tokens.surfaceHover,
            onTap: () => _select(section),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
              child: Row(
                children: [
                  Icon(
                    section.icon,
                    size: 17,
                    color: selected ? tokens.accent : tokens.textSecondary,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      section.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: selected
                            ? tokens.textPrimary
                            : tokens.textSecondary,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
                    ),
                  ),
                  ?trailing,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _sidebarGroupHeader(BuildContext context, String label) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 12, 10, 5),
      child: Text(
        label,
        style: theme.textTheme.labelSmall?.copyWith(
          color: tokens.textMuted,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.7,
          fontSize: 10.5,
        ),
      ),
    );
  }

  Widget _narrowChip(BuildContext context, _Section section) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final selected = _selected == section;
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected ? tokens.accentSoft : tokens.surface,
        borderRadius: BorderRadius.circular(999),
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          hoverColor: tokens.surfaceHover,
          onTap: () => _select(section),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: selected ? tokens.accent : tokens.borderSubtle,
              ),
            ),
            child: Text(
              section.label,
              style: theme.textTheme.labelMedium?.copyWith(
                color: selected ? tokens.accent : tokens.textSecondary,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSidebar(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return ColoredBox(
      color: tokens.sidebarSurface,
      child: ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 18, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Workspace settings',
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: tokens.textPrimary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Preferences & local workspace',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.textMuted,
                    ),
                  ),
                ],
              ),
            ),
            Divider(height: 1, thickness: 1, color: tokens.borderSubtle),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(10, 6, 10, 16),
                children: [
                  _sidebarGroupHeader(context, 'PERSONALIZE'),
                  _sidebarItem(context, _Section.appearance),
                  _sidebarGroupHeader(context, 'MODELS & KEYS'),
                  _sidebarItem(context, _Section.chat),
                  _sidebarItem(context, _Section.connections),
                  _sidebarGroupHeader(context, 'WORKSPACE'),
                  _sidebarItem(context, _Section.usage),
                  _sidebarItem(context, _Section.speech),
                  _sidebarItem(context, _Section.memory),
                  _sidebarItem(context, _Section.integrations),
                  if (widget.retention != null)
                    _sidebarItem(context, _Section.privacy),
                  _sidebarItem(context, _Section.advanced),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNarrowHeader(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return ColoredBox(
      color: tokens.sidebarSurface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 52, 8),
            child: Text(
              'Workspace settings',
              style: theme.textTheme.titleMedium?.copyWith(
                color: tokens.textPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final section in _Section.values)
                  if (section != _Section.privacy || widget.retention != null)
                    _narrowChip(context, section),
              ],
            ),
          ),
          Divider(height: 1, thickness: 1, color: tokens.borderSubtle),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final canPop = _sectionCanPop[_selected] ?? false;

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
              child: section == _Section.usage
                  ? SettingsScroll(
                      alignment: Alignment.topCenter,
                      maxWidth: UsagePage.maxWidth,
                      child: _panel(context, section),
                    )
                  : Navigator(
                      key: _stacks[section],
                      observers: [_observers[section]!],
                      onGenerateRoute: (_) => MaterialPageRoute<void>(
                        builder: (_) => SettingsScroll(
                          maxWidth: section == _Section.appearance ? 820 : 670,
                          child: ListenableBuilder(
                            listenable: widget.controller,
                            builder: (context, _) => _panel(context, section),
                          ),
                        ),
                      ),
                    ),
            ),
      ],
    );

    final theme = Theme.of(context);
    final detailPane = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          key: DesktopSettingsPage.breadcrumbKey,
          constraints: const BoxConstraints(minHeight: 46),
          padding: EdgeInsets.fromLTRB(canPop ? 12 : 24, 8, 56, 8),
          decoration: BoxDecoration(
            color: tokens.canvas,
            border: Border(bottom: BorderSide(color: tokens.borderSubtle)),
          ),
          child: Row(
            children: [
              if (canPop) ...[
                TextButton.icon(
                  key: const ValueKey<String>('settings-drill-back'),
                  onPressed: back,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  icon: const Icon(Icons.arrow_back_rounded, size: 15),
                  label: const Text('Back'),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: SizedBox(
                    height: 14,
                    child: VerticalDivider(
                      width: 1,
                      thickness: 1,
                      color: tokens.borderSubtle,
                    ),
                  ),
                ),
              ],
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: 'Settings',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: tokens.textMuted,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      TextSpan(
                        text: '  /  ',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: tokens.textMuted.withValues(alpha: 0.55),
                        ),
                      ),
                      TextSpan(
                        text: _selected.label,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: tokens.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
        Expanded(child: detail),
      ],
    );

    return SettingsSurface(
      child: Material(
        color: tokens.surface,
        child: LayoutBuilder(
          builder: (context, size) {
            final docked = size.maxWidth >= _dockedSidebarBreakpoint;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!docked) _buildNarrowHeader(context),
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (docked) ...[
                        SizedBox(width: 232, child: _buildSidebar(context)),
                        VerticalDivider(
                          width: 1,
                          thickness: 1,
                          color: tokens.borderSubtle,
                        ),
                      ],
                      Expanded(
                        key: const ValueKey<String>('settings-detail-pane'),
                        child: detailPane,
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _SectionStackObserver extends NavigatorObserver {
  _SectionStackObserver({required this.onCanPopChanged});

  final ValueChanged<bool> onCanPopChanged;

  void _sync() {
    onCanPopChanged(navigator?.canPop() ?? false);
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => _sync();

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _sync();

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _sync();

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) =>
      _sync();
}
