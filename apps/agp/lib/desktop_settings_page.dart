import 'dart:async';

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
import 'desktop_provider_dialog.dart';
import 'desktop_provider_profiles.dart';
import 'desktop_screen_privacy.dart';
import 'desktop_settings_form.dart';
import 'desktop_speech_dialog.dart';
import 'desktop_speech_profiles.dart';
import 'desktop_transcription_vocabulary.dart';
import 'ui/preferences/ui_preferences_store.dart';
import 'ui/memory/memory_view.dart';
import 'ui/settings/appearance_settings_section.dart';
import 'ui/settings/mcp_server_settings.dart';
import 'ui/settings/embedding_model_panel.dart';
import 'ui/settings/models_and_keys_section.dart';
import 'ui/settings/privacy_data_section.dart';
import 'ui/settings/screen_share_settings.dart';
import 'ui/settings/settings_kit.dart';
import 'ui/settings/usage_page.dart';
import 'ui/settings/vocabulary_settings.dart';
import 'ui/theme/agp_theme_tokens.dart';
import 'ui/settings/agent_tools_settings.dart';
import 'updater/desktop_updater.dart';
import 'updater/update_widgets.dart';
import 'ui/settings/summary_templates_settings.dart';

/// Settings pages, in the order a new user needs them: a model first, then
/// recording, then the features built on both.
enum _Section {
  aiModels('AI models', Icons.hub_outlined),
  recording('Recording', Icons.mic_none_outlined),
  headsUp('Heads Up', Icons.flag_outlined),
  memory('Memory', Icons.psychology_outlined),
  appearance('Appearance', Icons.palette_outlined),
  privacy('Privacy & data', Icons.privacy_tip_outlined),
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
    this.callDetectionSetting,
    this.headsUpReminders,
    this.uiPreferences,
    this.screenPrivacy,
    this.retention,
    this.resetWorkspace,
    this.onOpenHeadsUpReview,
    this.updater,
    required this.leave,
  });

  final DesktopController controller;
  final DesktopSpeechProfiles? profiles;
  final DesktopCaptureHost? capture;

  /// The Live Heads Up switch, shown on the Heads Up page.
  final Widget? headsUpSetting;

  /// The Call detection group, shown under Recording controls.
  final Widget? callDetectionSetting;

  /// Deadline nudges, "Before your meeting" and desktop notifications.
  final Widget? headsUpReminders;
  final UiPreferencesStore? uiPreferences;

  /// Hides Duo from screen sharing. Without one, the page makes its own.
  final ScreenSharePrivacy? screenPrivacy;
  final DesktopRetention? retention;
  final Future<void> Function(DataReset)? resetWorkspace;

  /// Opens the review of open Heads Up items across meetings.
  final VoidCallback? onOpenHeadsUpReview;

  /// Checks GitHub Releases for a newer Duo. Null hides the Updates group.
  final DesktopUpdater? updater;
  final VoidCallback leave;

  static const ValueKey<String> breadcrumbKey = ValueKey<String>(
    'settings-breadcrumb-header',
  );

  static const ValueKey<String> personalMemoryLinkKey = ValueKey<String>(
    'settings-personal-memory-link',
  );

  static const ValueKey<String> headsUpReviewKey = ValueKey<String>(
    'settings-heads-up-review',
  );

  @override
  State<DesktopSettingsPage> createState() => DesktopSettingsPageState();
}

class DesktopSettingsPageState extends State<DesktopSettingsPage> {
  static const double _dockedSidebarBreakpoint = 720.0;

  _Section _selected = _Section.aiModels;
  final Set<_Section> _visited = {_Section.aiModels};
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

  ScreenSharePrivacy? _fallbackPrivacy;

  ScreenSharePrivacy get _screenPrivacy {
    if (widget.screenPrivacy case final privacy?) return privacy;
    final privacy = _fallbackPrivacy ??= ScreenSharePrivacy();
    unawaited(privacy.follow(_preferencesStore));
    return privacy;
  }

  @override
  void dispose() {
    _fallbackPrivacy?.dispose();
    _fallbackPreferences?.dispose();
    super.dispose();
  }

  void openConnections() => _select(_Section.aiModels);

  /// Shows Settings › Memory, where personal memory is managed.
  void openMemory() => _select(_Section.memory);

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

  Widget _panel(BuildContext context, _Section section) {
    final c = widget.controller;
    return switch (section) {
      _Section.appearance => AppearanceSettingsSection(
        store: _preferencesStore,
      ),
      _Section.aiModels => AiModelsSettingsSection(controller: c),
      _Section.recording => _recording(context),
      _Section.headsUp => _headsUp(context),
      _Section.memory => MemoryView(
        controller: c,
        embedded: true,
        onOpenConnections: openConnections,
      ),
      _Section.privacy => _PrivacyPage(
        controller: c,
        screenShare: ScreenShareSettings(
          privacy: _screenPrivacy,
          store: _preferencesStore,
        ),
        retention: widget.retention,
        resetWorkspace: widget.resetWorkspace,
        onOpenMemory: openMemory,
      ),
      _Section.integrations => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SettingsPageHeader(
            title: 'Integrations',
            subtitle: 'Calendars, messaging apps and MCP plugins Duo can use.',
          ),
          const SizedBox(height: 16),
          DesktopIntegrationSettings(c.integrations),
          const SizedBox(height: 16),
          McpServersSection(mcp: c.mcp),
          McpServerSettings(server: c.mcpServer),
        ],
      ),
      _Section.advanced => _advanced(context),
    };
  }

  Widget _recording(BuildContext context) {
    final c = widget.controller;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SettingsPageHeader(
          title: 'Recording',
          subtitle: 'How Duo records, transcribes and summarizes meetings.',
        ),
        if (widget.capture case final host?) ...[
          const SettingsGroupTitle('Recording controls'),
          DesktopCapturePanel(controller: host.controls, host: host),
        ],
        ?widget.callDetectionSetting,
        const SettingsGroupTitle('Transcription'),
        if (widget.profiles case final profiles?) ...[
          SettingsGroup(
            children: [
              ProviderRoleRow(
                c,
                ProviderRole.transcription,
                label: 'Transcription model',
                info: 'Uses the local speech engine unless you pick a cloud model.',
              ),
              ProviderRoleRow(
                c,
                ProviderRole.dictation,
                label: 'Dictation model',
                info:
                    'For the microphone in Chat. Cloud models get the clip '
                    'when you stop or send.',
              ),
            ],
          ),
          const SizedBox(height: 10),
          ListenableBuilder(
            listenable: profiles,
            builder: (context, _) => SpeechSettingsPanel(profiles),
          ),
          VocabularySettings(
            vocabulary: profiles.vocabulary,
            suggest: () => _vocabularySuggestions(profiles.vocabulary),
          ),
        ] else
          const SettingsGroup(
            children: [
              SettingsRow(
                label: 'Speech engine',
                helper: 'Transcription requires a recording workspace.',
              ),
            ],
          ),
        SummaryTemplatesSettings(templates: c.summaryTemplates),
      ],
    );
  }

  /// Live Heads Up, its model and reminders, all on one page.
  Widget _headsUp(BuildContext context) {
    final c = widget.controller;
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SettingsPageHeader(
          title: 'Heads Up',
          subtitle: 'Actions, questions and conflicts Duo flags in meetings.',
        ),
        const SettingsGroupTitle('While you record'),
        SettingsGroup(
          children: [
            if (widget.headsUpSetting case final setting?)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                // Match the dense rows used across Settings.
                child: ListTileTheme.merge(
                  dense: true,
                  titleTextStyle: theme.textTheme.bodyMedium?.copyWith(
                    color: tokens.textPrimary,
                    fontWeight: FontWeight.w500,
                  ),
                  subtitleTextStyle: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.textSecondary,
                  ),
                  child: setting,
                ),
              ),
            ProviderRoleRow(
              c,
              ProviderRole.headsUp,
              label: 'Heads Up model',
              info: 'Checks speaker turns for Heads Up while you record.',
            ),
          ],
        ),
        if (widget.headsUpReminders case final reminders?) ...[
          const SettingsGroupTitle('Reminders'),
          reminders,
        ],
        if (widget.onOpenHeadsUpReview case final review?) ...[
          const SettingsGroupTitle('Review'),
          SettingsGroup(
            children: [
              SettingsRow(
                key: DesktopSettingsPage.headsUpReviewKey,
                label: 'Open items across meetings',
                helper: 'Everything Heads Up found that is still open.',
                onTap: review,
                control: Icon(
                  Icons.arrow_forward_rounded,
                  size: 17,
                  color: tokens.textSecondary,
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  /// Names and terms from personal memory and meeting titles. Everything
  /// is read on this computer; nothing is sent anywhere.
  Future<List<String>> _vocabularySuggestions(
    TranscriptionVocabulary vocabulary,
  ) async {
    final c = widget.controller;
    final texts = <String>[
      for (final entry in c.personalMemory.entries())
        if (entry.current) ...[entry.statement, ?entry.topic],
    ];
    for (var offset = 0; offset < 500; offset += 100) {
      final meetings = await c.memory.listMeetings(offset: offset);
      texts.addAll(meetings.map((meeting) => meeting.title));
      if (meetings.length < 100) break;
    }
    return suggestVocabulary(
      texts,
      existing: vocabulary.terms.map((item) => item.term),
    );
  }

  Widget _advanced(BuildContext context) {
    final c = widget.controller;
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SettingsPageHeader(
          title: 'Advanced',
          subtitle: 'Updates, local search model and workspace location.',
        ),
        if (widget.updater case final updater?) UpdateSettingsGroup(updater),
        if (c.embeddings.supported) ...[
          const SettingsGroupTitle('Search'),
          SettingsGroup(
            children: [
              if (c.embeddings.optedIn && c.embeddings.message != null)
                SettingsRow(
                  label: c.embeddings.status,
                  helper: c.embeddings.message,
                  helperColor: tokens.warning,
                  control: TextButton.icon(
                    onPressed: c.embeddings.opening || c.embeddings.building
                        ? null
                        : c.embeddings.resume,
                    icon: const Icon(Icons.refresh, size: 16),
                    label: const Text('Retry local indexing'),
                  ),
                ),
              ExpansionTile(
                shape: const Border(),
                collapsedShape: const Border(),
                tilePadding: const EdgeInsets.symmetric(horizontal: 14),
                childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                title: Text(
                  'Embedding model',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: tokens.textPrimary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                subtitle: Text(
                  c.embeddings.model.displayName,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.textSecondary,
                  ),
                ),
                children: [EmbeddingModelPanel(c.embeddings)],
              ),
            ],
          ),
        ],
        const SettingsGroupTitle('Workspace details'),
        SettingsGroup(
          children: [
            Padding(
              padding: settingsGroupPadding,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Workspace folder',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: tokens.textPrimary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 2),
                  SelectableText(
                    c.directory.path,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _sidebarItem(BuildContext context, _Section section) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final selected = _selected == section;
    final c = widget.controller;

    Widget? trailing;
    if (section == _Section.aiModels && c.providerProfiles.isNotEmpty) {
      trailing = Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(
          color: selected ? tokens.accentSoft : tokens.surfaceSubtle,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          '${c.providerProfiles.length}',
          semanticsLabel: '${c.providerProfiles.length} connections',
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
                  for (final section in _Section.values)
                    _sidebarItem(context, section),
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
              child: Navigator(
                key: _stacks[section],
                observers: [_observers[section]!],
                onGenerateRoute: (_) => MaterialPageRoute<void>(
                  builder: (_) => SettingsScroll(
                    maxWidth: switch (section) {
                      _Section.appearance => 820,
                      // Usage charts lay out wider; the Data tab keeps to
                      // the normal content width.
                      _Section.privacy => UsagePage.maxWidth,
                      _ => settingsContentWidth,
                    },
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

enum _PrivacyTab { data, usage }

/// Privacy & data: what Duo keeps and sends (Data), and provider usage.
class _PrivacyPage extends StatefulWidget {
  const _PrivacyPage({
    required this.controller,
    required this.screenShare,
    required this.retention,
    required this.resetWorkspace,
    required this.onOpenMemory,
  });

  final DesktopController controller;
  final Widget screenShare;
  final DesktopRetention? retention;
  final Future<void> Function(DataReset)? resetWorkspace;
  final VoidCallback? onOpenMemory;

  @override
  State<_PrivacyPage> createState() => _PrivacyPageState();
}

class _PrivacyPageState extends State<_PrivacyPage> {
  _PrivacyTab _tab = _PrivacyTab.data;

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final tokens = AgpThemeTokens.of(context);
    final sharing = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SettingsGroupTitle('Sent to AI providers'),
        SettingsGroup(
          children: [
            AutomaticNoteSuggestionConsent(service: c.noteSuggestions),
            SynthesisSettingsPanel(c),
            SettingsRow(
              key: DesktopSettingsPage.personalMemoryLinkKey,
              label: 'Personal memory',
              helper:
                  '${c.personalMemoryEnabled ? 'On' : 'Off'} · Manage it in Memory',
              onTap: widget.onOpenMemory,
              control: widget.onOpenMemory == null
                  ? null
                  : Icon(
                      Icons.arrow_forward_rounded,
                      size: 17,
                      color: tokens.textSecondary,
                    ),
            ),
          ],
        ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SettingsPageHeader(
          title: 'Privacy & data',
          subtitle: 'What Duo keeps on this computer and what it sends.',
        ),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: settingsContentWidth),
            child: const OnThisDeviceNote(),
          ),
        ),
        const SizedBox(height: 14),
        Align(
          alignment: Alignment.centerLeft,
          child: SettingsSegments<_PrivacyTab>(
            value: _tab,
            options: const {
              _PrivacyTab.data: 'Data',
              _PrivacyTab.usage: 'Usage',
            },
            onChanged: (tab) => setState(() => _tab = tab),
          ),
        ),
        if (_tab == _PrivacyTab.data)
          Align(
            alignment: Alignment.topLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: settingsContentWidth),
              child: switch (widget.retention) {
                final retention? => PrivacyDataSection(
                  retention: retention,
                  resetWorkspace: widget.resetWorkspace!,
                  sharing: sharing,
                  screenShare: widget.screenShare,
                ),
                null => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [widget.screenShare, sharing],
                ),
              },
            ),
          )
        else ...[
          const SizedBox(height: 16),
          UsagePage(
            showTitle: false,
            ledger: c.usage,
            manageChatGptUsage:
                c.providerProfiles.any(
                  (p) => p.provider == LiveProvider.chatgpt,
                )
                ? c.manageChatGptUsage
                : null,
            routerKeys: [
              for (final profile in c.providerProfiles)
                if (c.connectionCredential(profile.id) case final credential?
                    when profile.provider == LiveProvider.openrouter)
                  (label: profile.name, credential: credential),
            ],
          ),
        ],
      ],
    );
  }
}
