import 'package:flutter/material.dart';

import '../../desktop_controller.dart';
import '../../desktop_provider_dialog.dart';
import '../../desktop_provider_profiles.dart';
import 'agent_tools_settings.dart';
import 'settings_kit.dart';
import 'web_search_settings.dart';

/// Settings → AI models: saved connections, then which model does each job.
class AiModelsSettingsSection extends StatelessWidget {
  const AiModelsSettingsSection({super.key, required this.controller});

  final DesktopController controller;

  static const ValueKey<String> useForGroupKey = ValueKey<String>(
    'ai-models-use-for',
  );

  static const ValueKey<String> agentActionsGroupKey = ValueKey<String>(
    'ai-models-agent-actions',
  );

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SettingsPageHeader(
        title: 'AI models',
        subtitle: 'Your provider connections and the model each job uses.',
      ),
      const SettingsGroupTitle('Connections'),
      ConnectionsPanel(controller),
      const SettingsGroupTitle('Use for'),
      SettingsGroup(
        key: useForGroupKey,
        children: [
          ProviderRoleRow(
            controller,
            ProviderRole.chat,
            info: 'Answers questions in Chat. Sending may share recent chat and relevant meeting evidence with this model.',
          ),
          ProviderRoleRow(
            controller,
            ProviderRole.memory,
            info: 'Turns meeting transcripts into memory and notes.',
          ),
          ProviderRoleRow(
            controller,
            ProviderRole.noteSuggestions,
            info: 'Suggests clearer wording for notes you save.',
          ),
          ProviderRoleRow(
            controller,
            ProviderRole.compaction,
            info: 'Summarizes older messages when a chat gets long.',
          ),
          ProviderRoleRow(
            controller,
            ProviderRole.headsUp,
            info: 'Checks speaker turns for Heads Up while you record.',
          ),
        ],
      ),
      const SettingsGroupTitle('Actions in Chat'),
      SettingsGroup(
        key: agentActionsGroupKey,
        children: [AgentActionsSetting(actions: controller.agentActions)],
      ),
      const SettingsGroupTitle('Web search'),
      WebSearchSettings(search: controller.webSearch),
    ],
  );
}
