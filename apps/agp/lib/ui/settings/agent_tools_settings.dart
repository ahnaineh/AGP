import 'package:flutter/material.dart';

import '../../desktop_agent_actions.dart';
import '../../desktop_mcp.dart';
import '../theme/agp_theme_tokens.dart';

Widget _card(BuildContext context, {required Widget child}) {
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

/// Settings row: "Agent actions" — Ask me or Auto-accept.
class AgentActionsSetting extends StatelessWidget {
  const AgentActionsSetting({super.key, required this.actions});
  final DesktopAgentActions actions;

  static const ValueKey<String> selectorKey = ValueKey<String>(
    'agent-actions-mode',
  );

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: actions,
      builder: (context, _) => _card(
        context,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Agent actions', style: theme.textTheme.titleMedium),
            SizedBox(height: tokens.spaceXs),
            Text(
              actions.mode == AgentActionMode.ask
                  ? 'Duo shows what it will do and waits for you before it '
                        'adds notes, saves memories, creates events, posts '
                        'messages or runs plugin tools that change things.'
                  : 'Duo adds notes, saves memories, creates events, posts '
                        'messages and runs plugin tools without asking, and '
                        'shows a receipt in the chat. Reading never asks.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: tokens.textMuted,
              ),
            ),
            SizedBox(height: tokens.spaceMd),
            Align(
              alignment: Alignment.centerLeft,
              child: SegmentedButton<AgentActionMode>(
                key: selectorKey,
                segments: [
                  for (final mode in AgentActionMode.values)
                    ButtonSegment(
                      value: mode,
                      label: Text(mode.label),
                      icon: Icon(
                        mode == AgentActionMode.ask
                            ? Icons.front_hand_outlined
                            : Icons.bolt_outlined,
                      ),
                    ),
                ],
                selected: {actions.mode},
                onSelectionChanged: (selected) =>
                    actions.setMode(selected.single),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Settings → Integrations: MCP servers (plugins) from a pasted
/// `mcpServers` config, each with its status, tools and a switch.
class McpServersSection extends StatefulWidget {
  const McpServersSection({super.key, required this.mcp});
  final DesktopMcp mcp;

  static const ValueKey<String> addButtonKey = ValueKey<String>('mcp-add');
  static const ValueKey<String> configFieldKey = ValueKey<String>('mcp-config');
  static const ValueKey<String> saveButtonKey = ValueKey<String>('mcp-save');

  @override
  State<McpServersSection> createState() => _McpServersSectionState();
}

class _McpServersSectionState extends State<McpServersSection> {
  final _config = TextEditingController();
  bool _adding = false;
  String? _error;

  @override
  void dispose() {
    _config.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    try {
      await widget.mcp.addFromJson(_config.text);
      if (!mounted) return;
      setState(() {
        _adding = false;
        _error = null;
        _config.clear();
      });
    } on McpConfigException catch (e) {
      setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: widget.mcp,
      builder: (context, _) {
        final servers = widget.mcp.servers;
        return _card(
          context,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'MCP servers',
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  if (!_adding)
                    OutlinedButton.icon(
                      key: McpServersSection.addButtonKey,
                      onPressed: () => setState(() => _adding = true),
                      icon: const Icon(Icons.add, size: 16),
                      label: const Text('Add server'),
                    ),
                ],
              ),
              SizedBox(height: tokens.spaceXs),
              Text(
                'Plugins that give Duo more tools in chat. Paste the same '
                '"mcpServers" JSON you use in Claude Desktop or Cursor. A '
                'server runs only after you add it, and stops when Duo '
                'closes. Env values and headers are kept in your system '
                'keyring.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: tokens.textMuted,
                ),
              ),
              if (widget.mcp.notice case final notice?) ...[
                SizedBox(height: tokens.spaceSm),
                Text(
                  notice,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.warning,
                  ),
                ),
              ],
              if (_adding) ...[
                SizedBox(height: tokens.spaceMd),
                TextField(
                  key: McpServersSection.configFieldKey,
                  controller: _config,
                  minLines: 5,
                  maxLines: 12,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontFamily: 'monospace',
                  ),
                  decoration: InputDecoration(
                    border: const OutlineInputBorder(),
                    hintText:
                        '{\n  "mcpServers": {\n    "files": {\n'
                        '      "command": "npx",\n      "args": ["-y", '
                        '"@modelcontextprotocol/server-filesystem", "~/Notes"]\n'
                        '    }\n  }\n}',
                    errorText: _error,
                    errorMaxLines: 3,
                  ),
                ),
                SizedBox(height: tokens.spaceSm),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => setState(() {
                        _adding = false;
                        _error = null;
                      }),
                      child: const Text('Cancel'),
                    ),
                    SizedBox(width: tokens.spaceSm),
                    FilledButton(
                      key: McpServersSection.saveButtonKey,
                      onPressed: _save,
                      child: const Text('Add'),
                    ),
                  ],
                ),
              ],
              if (servers.isEmpty && !_adding) ...[
                SizedBox(height: tokens.spaceMd),
                Text(
                  'No MCP servers yet.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: tokens.textMuted,
                  ),
                ),
              ],
              for (final server in servers) ...[
                SizedBox(height: tokens.spaceMd),
                _ServerTile(mcp: widget.mcp, server: server),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _ServerTile extends StatelessWidget {
  const _ServerTile({required this.mcp, required this.server});
  final DesktopMcp mcp;
  final McpServerState server;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final name = server.config.name;
    final (color, status) = switch (server.status) {
      McpStatus.connected => (
        tokens.success,
        'Connected · ${server.tools.length} '
            '${server.tools.length == 1 ? 'tool' : 'tools'}',
      ),
      McpStatus.connecting => (tokens.info, 'Starting…'),
      McpStatus.error => (tokens.danger, 'Error'),
      McpStatus.off => (tokens.textMuted, 'Off'),
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.surfaceSubtle,
        borderRadius: BorderRadius.circular(tokens.radiusMd),
        border: Border.all(color: tokens.borderSubtle),
      ),
      child: Padding(
        padding: EdgeInsets.all(tokens.spaceMd),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.circle, size: 10, color: color),
                SizedBox(width: tokens.spaceSm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name, style: theme.textTheme.titleSmall),
                      Text(
                        '$status · ${server.config.isStdio ? 'stdio' : 'HTTP'}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: color,
                        ),
                      ),
                    ],
                  ),
                ),
                if (server.status == McpStatus.error)
                  IconButton(
                    tooltip: 'Retry',
                    onPressed: () => mcp.reconnect(name),
                    icon: const Icon(Icons.refresh, size: 18),
                  ),
                IconButton(
                  tooltip: 'Remove',
                  onPressed: () => mcp.remove(name),
                  icon: const Icon(Icons.delete_outline, size: 18),
                ),
                Switch(
                  key: ValueKey('mcp-enabled-$name'),
                  value: server.config.enabled,
                  onChanged: (on) => mcp.setEnabled(name, on),
                ),
              ],
            ),
            SizedBox(height: tokens.spaceXs),
            Text(
              server.config.summary,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: tokens.textMuted,
                fontFamily: 'monospace',
              ),
            ),
            if (server.error case final error?) ...[
              SizedBox(height: tokens.spaceXs),
              Text(
                error,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: tokens.danger,
                ),
              ),
            ],
            if (server.tools.isNotEmpty) ...[
              SizedBox(height: tokens.spaceSm),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final tool in server.tools)
                    Tooltip(
                      message: tool.description,
                      child: Chip(
                        visualDensity: VisualDensity.compact,
                        avatar: Icon(
                          tool.readOnly
                              ? Icons.visibility_outlined
                              : Icons.edit_outlined,
                          size: 14,
                        ),
                        label: Text(tool.name),
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
