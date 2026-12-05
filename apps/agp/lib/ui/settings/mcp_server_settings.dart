import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../desktop_mcp_server.dart';
import '../duo/duo_mark.dart';
import '../theme/agp_theme_tokens.dart';
import 'settings_kit.dart';

/// Settings → Integrations: "Let other apps use Duo". A switch, its status,
/// the token, copy-paste configs for common apps, and the last requests.
class McpServerSettings extends StatefulWidget {
  const McpServerSettings({super.key, required this.server});
  final DesktopMcpServer server;

  static const switchKey = ValueKey<String>('mcp-server-enabled');
  static const portFieldKey = ValueKey<String>('mcp-server-port');
  static const copyTokenKey = ValueKey<String>('mcp-server-copy-token');
  static const regenerateKey = ValueKey<String>('mcp-server-regenerate');
  static const copyConfigKey = ValueKey<String>('mcp-server-copy-config');

  @override
  State<McpServerSettings> createState() => _McpServerSettingsState();
}

class _McpServerSettingsState extends State<McpServerSettings> {
  late final _port = TextEditingController(text: '${widget.server.port}');
  McpClientApp _app = McpClientApp.claudeDesktop;
  String? _copied;

  DesktopMcpServer get s => widget.server;

  @override
  void dispose() {
    _port.dispose();
    super.dispose();
  }

  Future<void> _copy(String what, Future<String> Function() text) async {
    await Clipboard.setData(ClipboardData(text: await text()));
    if (mounted) setState(() => _copied = what);
  }

  void _applyPort() {
    final value = int.tryParse(_port.text.trim());
    if (value == null || value < 1024 || value > 65535) {
      _port.text = '${s.port}';
      return;
    }
    if (value != s.port) s.setPort(value);
  }

  Future<void> _regenerate() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Make a new token?'),
        content: const Text(
          'Apps using the old token lose access until you paste the new '
          'config into them.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Make new token'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await s.regenerateToken();
      if (mounted) setState(() => _copied = null);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: s,
    builder: (context, _) {
      final tokens = AgpThemeTokens.of(context);
      final theme = Theme.of(context);
      final (helper, color) = switch (s.status) {
        McpServerStatus.running => (
          'Running on port ${s.boundPort} · this computer only',
          tokens.success,
        ),
        McpServerStatus.starting => ('Starting…', tokens.textSecondary),
        McpServerStatus.error => (s.error ?? 'Could not start.', tokens.danger),
        McpServerStatus.off => (
          'Off · no app can read your meetings',
          tokens.textSecondary,
        ),
      };
      final mono = theme.textTheme.bodySmall?.copyWith(
        fontFamily: 'monospace',
        color: tokens.textPrimary,
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SettingsGroupTitle('Let other apps use Duo'),
          SettingsGroup(
            children: [
              MergeSemantics(
                child: SettingsRow(
                  label: 'Let other apps use Duo (MCP server)',
                  helper: helper,
                  helperColor: color,
                  info:
                      'Claude, Cursor, Codex and other MCP apps on this '
                      'computer can list, search and read your meetings, '
                      'and ask Duo questions. They need the token below. '
                      'Nothing can change your data. Deleted meetings '
                      'never appear.',
                  stackBelow: 0,
                  onTap: () => s.setEnabled(!s.enabled),
                  control: Switch(
                    key: McpServerSettings.switchKey,
                    value: s.enabled,
                    onChanged: s.setEnabled,
                  ),
                ),
              ),
              if (s.notice case final notice?)
                SettingsNotice(notice, color: tokens.warning),
              if (s.enabled) ...[
                SettingsRow(
                  label: 'Port',
                  helper: '${s.url}',
                  info: 'Change it if another app already uses this port.',
                  control: SizedBox(
                    width: 92,
                    child: TextField(
                      key: McpServerSettings.portFieldKey,
                      controller: _port,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      style: mono,
                      decoration: const InputDecoration(
                        isDense: true,
                        border: OutlineInputBorder(),
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                      ),
                      onSubmitted: (_) => _applyPort(),
                      onTapOutside: (_) => _applyPort(),
                    ),
                  ),
                ),
                SettingsRow(
                  label: 'Access token',
                  helper: _copied == 'token'
                      ? 'Copied. Keep it private.'
                      : 'Apps send this with every request.',
                  control: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      OutlinedButton.icon(
                        key: McpServerSettings.copyTokenKey,
                        onPressed: () => _copy('token', s.token),
                        icon: const Icon(Icons.copy_rounded, size: 15),
                        label: const Text('Copy'),
                      ),
                      const SizedBox(width: 8),
                      TextButton(
                        key: McpServerSettings.regenerateKey,
                        onPressed: _regenerate,
                        child: const Text('Regenerate'),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: settingsGroupPadding,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Connect an app',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: tokens.textPrimary,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                          SettingsSegments<McpClientApp>(
                            value: _app,
                            options: {
                              for (final app in McpClientApp.values)
                                app: app.label,
                            },
                            onChanged: (app) => setState(() {
                              _app = app;
                              _copied = null;
                            }),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        switch (_app) {
                          McpClientApp.claudeDesktop =>
                            'Paste into claude_desktop_config.json '
                                '(Settings → Developer → Edit Config).',
                          McpClientApp.claudeCode =>
                            'Paste into .mcp.json in your project, or '
                                '~/.claude.json.',
                          McpClientApp.cursor =>
                            'Paste into ~/.cursor/mcp.json.',
                        },
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: tokens.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: tokens.surfaceSubtle,
                          borderRadius: BorderRadius.circular(tokens.radiusSm),
                          border: Border.all(color: tokens.borderSubtle),
                        ),
                        child: SelectableText(_preview(s, _app), style: mono),
                      ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerRight,
                        child: FilledButton.tonalIcon(
                          key: McpServerSettings.copyConfigKey,
                          onPressed: () =>
                              _copy('config', () => s.configSnippet(_app)),
                          icon: Icon(
                            _copied == 'config'
                                ? Icons.check_rounded
                                : Icons.copy_rounded,
                            size: 15,
                          ),
                          label: Text(
                            _copied == 'config'
                                ? 'Copied with token'
                                : 'Copy config',
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
          SettingsGroupTitle(
            'Recent requests',
            trailing: Text(
              'Last ${DesktopMcpServer.logSize}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: tokens.textSecondary,
              ),
            ),
          ),
          SettingsGroup(
            children: [
              if (s.log.isEmpty)
                Padding(
                  padding: settingsGroupPadding,
                  child: Row(
                    children: [
                      const DuoMark(size: 32, pose: DuoPose.idle),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'No app has read your meetings yet.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: tokens.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              else
                for (final access in s.log) _AccessRow(access: access),
            ],
          ),
        ],
      );
    },
  );

  /// The config as shown on screen; the token is hidden until copied.
  static String _preview(DesktopMcpServer s, McpClientApp app) => [
    '{',
    '  "mcpServers": {',
    '    "duo": {',
    if (app == McpClientApp.claudeCode) '      "type": "http",',
    '      "url": "${s.url}",',
    '      "headers": { "Authorization": "Bearer ••••••••" }',
    '    }',
    '  }',
    '}',
  ].join('\n');
}

class _AccessRow extends StatelessWidget {
  const _AccessRow({required this.access});
  final McpAccess access;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final local = access.at.toLocal();
    final time = MaterialLocalizations.of(context)
        .formatTimeOfDay(TimeOfDay.fromDateTime(local));
    final date = MaterialLocalizations.of(context).formatShortMonthDay(local);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      child: Row(
        children: [
          Icon(
            access.ok ? Icons.check_circle_outline : Icons.block_rounded,
            size: 15,
            color: access.ok ? tokens.textMuted : tokens.danger,
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 140,
            child: Text(
              access.tool,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                fontFamily: 'monospace',
                color: access.ok ? tokens.textPrimary : tokens.danger,
              ),
            ),
          ),
          Expanded(
            child: Text(
              access.client,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: tokens.textSecondary,
              ),
            ),
          ),
          Text(
            '$date · $time',
            style: theme.textTheme.bodySmall?.copyWith(color: tokens.textMuted),
          ),
        ],
      ),
    );
  }
}
