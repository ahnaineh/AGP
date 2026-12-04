import 'package:flutter/material.dart';

import '../../desktop_controller.dart';
import '../../desktop_provider_dialog.dart';
import '../../desktop_provider_profiles.dart';
import '../theme/agp_theme_tokens.dart';
import 'agent_tools_settings.dart';

/// Unified `Models & keys` wrapper for the `Chat provider` settings section.
///
/// Frames [ProviderRolePanel] in a token-styled surface and provides a direct
/// quick-switch action to `Connections` so users can add keys/models and assign
/// them to Chat without feeling lost across tabs.
class ChatProviderSettingsSection extends StatelessWidget {
  const ChatProviderSettingsSection({
    super.key,
    required this.controller,
    required this.onOpenConnections,
  });

  final DesktopController controller;
  final VoidCallback onOpenConnections;

  static const ValueKey<String> openConnectionsButtonKey = ValueKey<String>(
    'models-keys-open-connections',
  );

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final active = controller.configuration;
    final profileCount = controller.providerProfiles.length;
    final unlockedCount = controller.providerProfiles
        .where((profile) => controller.connectionAuthorized(profile.id))
        .length;

    final statusTone = active != null ? tokens.success : tokens.textMuted;
    final statusText = active != null
        ? 'Connected for chat'
        : profileCount == 0
        ? 'No saved connections yet'
        : '$profileCount saved · $unlockedCount unlocked';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ModelsAndKeysBanner(
          eyebrow: 'Models & keys',
          title: 'Active chat model',
          description: 'Choose which saved model answers questions in Chat. Keys and model catalogs live in your saved connections.',
          statusColor: statusTone,
          statusText: statusText,
          actionKey: openConnectionsButtonKey,
          actionLabel: 'Manage keys & models',
          actionIcon: Icons.hub_outlined,
          onAction: onOpenConnections,
        ),
        SizedBox(height: tokens.spaceMd),
        Material(
          color: tokens.surfaceElevated,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(tokens.radiusLg),
            side: BorderSide(color: tokens.borderSubtle),
          ),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: tokens.cardPadding,
            child: ProviderRolePanel(controller, ProviderRole.chat),
          ),
        ),
        SizedBox(height: tokens.spaceMd),
        AgentActionsSetting(actions: controller.agentActions),
      ],
    );
  }
}

/// Unified `Models & keys` wrapper for the `Connections` settings section.
///
/// Pairs [ConnectionsPanel] with a compact live summary and quick-switch link
/// back to the `Chat provider` assignment screen.
class ConnectionsSettingsSection extends StatelessWidget {
  const ConnectionsSettingsSection({
    super.key,
    required this.controller,
    required this.onOpenChatProvider,
  });

  final DesktopController controller;
  final VoidCallback onOpenChatProvider;

  static const ValueKey<String> openChatProviderButtonKey = ValueKey<String>(
    'models-keys-open-chat-provider',
  );

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final active = controller.configuration;
    final profiles = controller.providerProfiles;
    final unlockedCount = profiles
        .where((profile) => controller.connectionAuthorized(profile.id))
        .length;
    final countLabel = profiles.length == 1
        ? '1 connection'
        : '${profiles.length} connections';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ModelsAndKeysBanner(
          eyebrow: 'Models & keys',
          title: 'Keys & saved models',
          description: 'Keys stay in your system keyring and connections reconnect at startup until you disconnect them. Curate models reusable across roles.',
          statusColor: active != null ? tokens.success : tokens.textMuted,
          statusText: '$countLabel · $unlockedCount connected',
          actionKey: openChatProviderButtonKey,
          actionLabel: 'Assign chat model',
          actionIcon: Icons.chat_bubble_outline,
          onAction: onOpenChatProvider,
        ),
        SizedBox(height: tokens.spaceMd),
        ConnectionsPanel(controller),
      ],
    );
  }
}

class _ModelsAndKeysBanner extends StatelessWidget {
  const _ModelsAndKeysBanner({
    required this.eyebrow,
    required this.title,
    required this.description,
    required this.statusColor,
    required this.statusText,
    required this.actionKey,
    required this.actionLabel,
    required this.actionIcon,
    required this.onAction,
  });

  final String eyebrow;
  final String title;
  final String description;
  final Color statusColor;
  final String statusText;
  final Key actionKey;
  final String actionLabel;
  final IconData actionIcon;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(right: 40),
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
              SizedBox(height: tokens.spaceXs),
              Text(
                description,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: tokens.textSecondary,
                ),
              ),
            ],
          ),
        ),
        SizedBox(height: tokens.spaceMd),
        Container(
          padding: EdgeInsets.symmetric(
            horizontal: tokens.spaceMd,
            vertical: tokens.spaceSm + 2,
          ),
          decoration: BoxDecoration(
            color: tokens.surfaceSubtle,
            borderRadius: BorderRadius.circular(tokens.radiusMd),
            border: Border.all(color: tokens.borderSubtle),
          ),
          child: Wrap(
            spacing: 12,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: statusColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      statusText,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              OutlinedButton.icon(
                key: actionKey,
                onPressed: onAction,
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                ),
                icon: Icon(actionIcon, size: 15),
                label: Text(actionLabel),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
