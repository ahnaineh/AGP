import 'dart:convert';
import 'dart:io';

import 'package:agp_agent/agp_agent.dart';
import 'package:flutter/material.dart';
import 'package:http/io_client.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'desktop_controller.dart';
import 'installed_agents.dart';
import 'desktop_openrouter.dart';
import 'desktop_provider_profiles.dart';
import 'desktop_speech_provider.dart';
import 'ui/settings/settings_kit.dart';
import 'ui/theme/agp_theme_tokens.dart';

String _providerError(Object error) => switch (error) {
  ProviderProfileException(:final message) => message,
  AgentFailure(code: 'chatgpt_authorization') =>
    'Sign in to ChatGPT again to use this connection.',
  AgentFailure(code: 'chatgpt_limit') =>
    'Check your plan limits in ChatGPT Settings → Usage.',
  AgentFailure(code: 'provider_http' || 'provider_protocol_or_transport') =>
    'Could not refresh the connection. Try again.',
  AgentFailure() => 'Check the API key and model settings.',
  _ =>
    'Could not update provider settings. Check your workspace and connection.',
};

Future<void> _signInToPlan(
  BuildContext context,
  DesktopController c, {
  String? id,
}) async {
  await c.connectChatGpt(profileId: id);
  if (!context.mounted || !await c.takeChatGptWelcome() || !context.mounted) {
    return;
  }
  await showDialog<void>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: const Text('You’re using your ChatGPT plan'),
      content: const Text(
        'Eligible requests in Duo use your ChatGPT plan or credits. You can manage usage in ChatGPT settings.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('Got it'),
        ),
      ],
    ),
  );
}

class ConnectionsPanel extends StatefulWidget {
  const ConnectionsPanel(this.controller, {super.key, this.catalogClient});
  final OpenRouterCatalog Function(ProviderCredential)? catalogClient;
  final DesktopController controller;

  @override
  State<ConnectionsPanel> createState() => _ConnectionsPanelState();
}

class _ConnectionsPanelState extends State<ConnectionsPanel> {
  String? _error;
  String? _editing;
  bool _adding = false;
  String? _newConnection;
  // Keyed by provider too, so changing a connection's service resets it.
  final Set<(String, LiveProvider)> _modelsOpen = {};

  DesktopController get c => widget.controller;

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _error = null);
    try {
      await action();
    } catch (error) {
      if (mounted) setState(() => _error = _providerError(error));
    }
  }

  Future<void> _chooseAgent() async {
    final installed = {
      for (final provider in InstalledAgents.commands.keys)
        provider: InstalledAgents.inspect(provider),
    };
    final choice = await showDialog<LiveProvider>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Use an installed agent'),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'The agent answers with its own account. Sending shares your question and the meeting evidence it requests.',
              ),
              const SizedBox(height: 12),
              for (final item in installed.entries)
                FutureBuilder(
                  future: item.value,
                  builder: (context, snapshot) {
                    final provider = item.key;
                    final agent = snapshot.data;
                    final command = InstalledAgents.commands[provider]!;
                    final details =
                        snapshot.connectionState != ConnectionState.done
                        ? 'Checking installation…'
                        : agent == null
                        ? 'Install $command to connect'
                        : [
                            agent.version ?? 'Installed',
                            switch (agent.signedIn) {
                              true => 'Signed in',
                              false => 'Sign in with $command',
                              null =>
                                provider == LiveProvider.pi
                                    ? 'Uses Pi’s OpenAI Codex login'
                                    : 'Uses your Google account',
                            },
                          ].join(' · ');
                    final available = agent != null && agent.signedIn != false;
                    return ListTile(
                      title: Text(providerName(provider)),
                      subtitle: Text(details),
                      enabled: available,
                      trailing: available
                          ? const Icon(Icons.chevron_right)
                          : null,
                      onTap: available
                          ? () => Navigator.pop(context, provider)
                          : null,
                    );
                  },
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
    if (choice != null) await c.useInstalledAgent(choice);
  }

  void _close() => setState(() {
    _editing = null;
    _adding = false;
  });

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final enabled = !c.busy && !c.changingProvider;
    final writable = enabled && c.providerProfilesError == null;
    final compactButton = TextButton.styleFrom(
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      minimumSize: const Size(0, 32),
    );
    return SettingsGroup(
      children: [
        if (c.providerProfilesError == null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: Colors.black,
                  ),
                  onPressed: writable
                      ? () => _run(() => _signInToPlan(context, c))
                      : null,
                  icon: Image.asset(
                    'assets/chatgpt-logo.png',
                    width: 20,
                    height: 20,
                    excludeFromSemantics: true,
                  ),
                  label: const Text('Continue with ChatGPT'),
                ),
                OutlinedButton.icon(
                  onPressed: writable ? () => _run(_chooseAgent) : null,
                  icon: const Icon(Icons.terminal),
                  label: const Text('Use installed agent'),
                ),
              ],
            ),
          ),
        if (c.signingInToChatGpt)
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(c.chatGptSignInStatus),
              TextButton(
                onPressed: c.cancelChatGptSignIn,
                child: const Text('Cancel sign-in'),
              ),
            ],
          ),
        if (_error case final message?) SettingsNotice(message),
        if (c.providerProfilesError case final message?)
          SettingsNotice(message),
        for (final profile in c.providerProfiles)
          Builder(
            key: ValueKey(profile.id),
            builder: (context) {
              final authorized = c.connectionAuthorized(profile.id);
              final restoreError = c.connectionRestoreError(profile.id);
              final statusText = authorized
                  ? (profile.provider.keyless ||
                            profile.keyOptional ||
                            profile.remembersKey && profile.autoConnect
                        ? 'Connected · reconnects at startup'
                        : 'Connected until Duo closes')
                  : restoreError != null
                  ? 'Reconnect needed'
                  : profile.remembersKey
                  ? 'Disconnected · key in system keyring'
                  : 'Disconnected';
              final statusColor = authorized
                  ? tokens.success
                  : restoreError != null
                  ? tokens.warning
                  : profile.remembersKey
                  ? tokens.info
                  : tokens.textMuted;
              final modelsKey = (profile.id, profile.provider);
              final modelsOpen = _modelsOpen.contains(modelsKey);
              final summary = Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: statusColor,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            Flexible(
                              child: Text(
                                profile.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: tokens.textPrimary,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              switch (profile.baseUrl) {
                                final url? =>
                                  '${providerName(profile.provider)} · ${Uri.parse(url).authority}',
                                null => providerName(profile.provider),
                              },
                              maxLines: 1,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: tokens.textMuted,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 1),
                        Text(
                          statusText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: tokens.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              );
              final actions = Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 2,
                runSpacing: 2,
                children: [
                  TextButton.icon(
                    style: compactButton.copyWith(
                      foregroundColor: WidgetStatePropertyAll(
                        tokens.textSecondary,
                      ),
                    ),
                    onPressed: () => setState(() {
                      if (!_modelsOpen.remove(modelsKey)) {
                        _modelsOpen.add(modelsKey);
                      }
                    }),
                    iconAlignment: IconAlignment.end,
                    icon: Icon(
                      modelsOpen ? Icons.expand_less : Icons.expand_more,
                      size: 16,
                    ),
                    label: Text('Models (${profile.models.length})'),
                  ),
                  if (_editing != profile.id) ...[
                    ConnectionAuth(c, profile),
                    if (!profile.provider.foregroundChat)
                      TextButton(
                        style: compactButton,
                        onPressed: !writable
                            ? null
                            : () => setState(() {
                                _adding = false;
                                _editing = profile.id;
                              }),
                        child: const Text('Edit'),
                      ),
                    TextButton(
                      style: compactButton.copyWith(
                        foregroundColor: WidgetStatePropertyAll(tokens.danger),
                      ),
                      onPressed: !writable
                          ? null
                          : () => _remove(context, profile),
                      child: const Text('Remove'),
                    ),
                  ],
                ],
              );
              return Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 7,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    LayoutBuilder(
                      builder: (context, constraints) =>
                          constraints.maxWidth < 560
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                summary,
                                Padding(
                                  padding: const EdgeInsets.only(left: 12),
                                  child: actions,
                                ),
                              ],
                            )
                          : Row(
                              children: [
                                Expanded(child: summary),
                                const SizedBox(width: 12),
                                ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxWidth: constraints.maxWidth * 0.62,
                                  ),
                                  child: actions,
                                ),
                              ],
                            ),
                    ),
                    if (restoreError != null && !authorized)
                      _Notice('Could not reconnect at startup. $restoreError'),
                    if (c.connectionNotice(profile.id) case final notice?
                        when authorized)
                      _Notice(notice),
                    if (_editing == profile.id)
                      _ConnectionEditor(c, profile: profile, close: _close),
                    if (profile.provider.foregroundChat) ...[
                      if (modelsOpen) _ChatConnectionModel(c, profile),
                    ] else
                      _ConnectionModels(
                        key: ValueKey((profile.id, profile.provider)),
                        c,
                        profile,
                        autofocus: _newConnection == profile.id,
                        open: modelsOpen,
                        catalogClient: widget.catalogClient,
                      ),
                  ],
                ),
              );
            },
          ),
        if (_adding)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            child: _ConnectionEditor(
              c,
              close: _close,
              onCreated: (id) => setState(() {
                _newConnection = id;
                for (final profile in c.providerProfiles) {
                  if (profile.id == id) {
                    _modelsOpen.add((id, profile.provider));
                  }
                }
              }),
              recovery: c.providerProfilesError != null,
            ),
          )
        else if (c.providerProfilesError != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: enabled
                    ? () => setState(() => _adding = true)
                    : null,
                child: const Text('Use a chat key until Duo closes'),
              ),
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: tokens.accent),
                onPressed: !writable
                    ? null
                    : () => setState(() {
                        _editing = null;
                        _adding = true;
                      }),
                icon: const Icon(Icons.add, size: 17),
                label: const Text('Add connection'),
              ),
            ),
          ),
        if (c.providerKeyringCleanupPending)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _Notice(
                  c.providerKeyringCleanupError ?? 'A retired key is pending removal from the system keyring.',
                ),
                TextButton(
                  onPressed: enabled
                      ? () => _run(c.retryProviderKeyringCleanup)
                      : null,
                  child: const Text('Retry keyring cleanup'),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Future<void> _remove(BuildContext context, ProviderProfile profile) async {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove connection?'),
        content: Text(
          profile.name,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: tokens.textSecondary,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: tokens.danger,
              foregroundColor: AgpThemeTokens.contrastingForeground(
                tokens.danger,
              ),
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (mounted && confirmed == true) {
      await _run(() => c.deleteProviderProfile(profile.id));
    }
  }
}

class _ChatConnectionModel extends StatelessWidget {
  const _ChatConnectionModel(this.c, this.profile);
  final DesktopController c;
  final ProviderProfile profile;
  Future<String?> _chooseModel(BuildContext context) {
    var id = '';
    return showDialog<String>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text('Choose a ${providerName(profile.provider)} model'),
          content: TextField(
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'Model ID',
              helperText: 'Use a model available to your CLI account.',
            ),
            onChanged: (value) => update(() => id = value.trim()),
            onSubmitted: (_) {
              if (validProviderModel(profile.provider, id)) {
                Navigator.pop(dialog, id);
              }
            },
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: validProviderModel(profile.provider, id)
                  ? () => Navigator.pop(dialog, id)
                  : null,
              child: const Text('Use model'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final plan = profile.provider == LiveProvider.chatgpt;
    final route = c.providerRoute(ProviderRole.chat);
    final selected = route?.connectionId == profile.id ? route?.model : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          plan
              ? 'Each Send uses this account’s ChatGPT plan.'
              : 'Each Send runs a meeting task through the installed agent.',
        ),
        if (profile.models.isNotEmpty)
          DropdownButtonFormField<String>(
            key: ValueKey((profile.id, selected)),
            isExpanded: true,
            initialValue: selected,
            decoration: const InputDecoration(labelText: 'Chat model'),
            hint: const Text('Use for chat'),
            items: [
              for (final model in profile.models)
                DropdownMenuItem(
                  value: model.id,
                  child: Text(
                    !plan && model.id == 'default'
                        ? 'Agent default'
                        : c.planModelLabel(profile.id, model.id),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              if (!plan)
                const DropdownMenuItem(
                  value: '',
                  child: Text('Choose another model…'),
                ),
            ],
            onChanged:
                !c.connectionAuthorized(profile.id) ||
                    c.busy ||
                    c.changingProvider
                ? null
                : (model) async {
                    if (model == '') model = await _chooseModel(context);
                    if (model == null) return;
                    try {
                      await c.assignProviderRole(ProviderRole.chat, (
                        connectionId: profile.id,
                        model: model,
                        upstream: null,
                      ));
                    } catch (e) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(_providerError(e))),
                        );
                      }
                    }
                  },
          ),
      ],
    );
  }
}

class _ConnectionEditor extends StatefulWidget {
  const _ConnectionEditor(
    this.c, {
    this.profile,
    required this.close,
    this.recovery = false,
    this.onCreated,
  });
  final DesktopController c;
  final ProviderProfile? profile;
  final VoidCallback close;
  final bool recovery;
  final ValueChanged<String>? onCreated;

  @override
  State<_ConnectionEditor> createState() => _ConnectionEditorState();
}

class _ConnectionEditorState extends State<_ConnectionEditor> {
  late final _name = TextEditingController(text: widget.profile?.name);
  final _key = TextEditingController();
  late final _server = TextEditingController(
    text: widget.profile?.baseUrl ?? compatibleServerPresets.first.url,
  );
  late LiveProvider _provider =
      widget.profile?.provider ??
      (widget.recovery ? LiveProvider.openai : LiveProvider.openrouter);
  bool _working = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _key.dispose();
    _server.dispose();
    super.dispose();
  }

  bool get _compatible => _provider == LiveProvider.openaiCompatible;

  Future<void> _save() async {
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      final c = widget.c;
      final prior = widget.profile;
      final key = _key.text.trim();
      if (widget.recovery) {
        c.configure(SessionProvider(_provider, _name.text.trim(), key));
        if (mounted) widget.close();
        return;
      }
      // A connection saved without a key is connected later from its card.
      final newName = _name.text.trim();
      await c.saveProviderProfile(
        id: prior?.id,
        name: newName,
        provider: _provider,
        model: prior?.modelId ?? '',
        // Keys always go to the system keyring. An empty field keeps the
        // saved key.
        keyChange: key.isEmpty
            ? ProfileKeyChange.keep
            : ProfileKeyChange.remember,
        key: key,
        authorizeForSession:
            key.isNotEmpty ||
            _provider == LiveProvider.local ||
            (_compatible && prior?.remembersKey != true),
        baseUrl: _compatible ? _server.text.trim() : null,
      );
      if (mounted) {
        if (prior == null) widget.onCreated?.call(c.providerProfiles.last.id);
        widget.close();
      }
    } catch (error) {
      if (mounted) setState(() => _error = _providerError(error));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.symmetric(vertical: tokens.spaceSm),
      child: Material(
        color: tokens.surfaceSubtle,
        borderRadius: BorderRadius.circular(tokens.radiusMd),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: EdgeInsets.all(tokens.spaceMd),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<LiveProvider>(
                initialValue: _provider,
                decoration: const InputDecoration(labelText: 'Service'),
                isExpanded: true,
                items: [
                  for (final value in LiveProvider.values.where(
                    (p) => !p.foregroundChat,
                  ))
                    // Web search keys live in Settings → AI models → Web search.
                    if (!value.searchOnly &&
                        (!widget.recovery ||
                            (value != LiveProvider.openrouter &&
                                value != LiveProvider.openaiCompatible &&
                                !value.speechOnly)))
                      DropdownMenuItem(
                        value: value,
                        child: Text(providerName(value)),
                      ),
                ],
                onChanged: _working || widget.profile != null
                    ? null
                    : (value) {
                        setState(() {
                          _provider = value!;
                          _key.clear();
                        });
                      },
              ),
              SizedBox(height: tokens.spaceSm + 2),
              TextField(
                controller: _name,
                enabled: !_working,
                decoration: InputDecoration(
                  labelText: widget.recovery ? 'Model ID' : 'Connection name',
                ),
              ),
              if (_compatible) ...[
                SizedBox(height: tokens.spaceSm + 2),
                CompatibleServerField(_server, enabled: !_working),
              ],
              if (_provider == LiveProvider.local)
                Padding(
                  padding: EdgeInsets.symmetric(vertical: tokens.spaceSm),
                  child: Text(
                    'Uses a tool-capable Ollama model at 127.0.0.1:11434.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.textSecondary,
                    ),
                  ),
                )
              else ...[
                SizedBox(height: tokens.spaceSm + 2),
                _KeyField(_key, enabled: !_working),
                if (!widget.recovery)
                  Padding(
                    padding: EdgeInsets.only(top: tokens.spaceXs),
                    child: Text(
                      widget.profile?.remembersKey == true
                          ? 'The key is in your system keyring. Leave this empty to keep it.'
                          : _compatible
                          ? 'Optional. Most servers on this computer need no key. A key is saved in your system keyring and sent only to this address.'
                          : 'The key is saved in your system keyring and reconnects at every startup until you disconnect.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: tokens.textSecondary,
                      ),
                    ),
                  ),
              ],
              if (_error case final error?) _Notice(error),
              SizedBox(height: tokens.spaceSm),
              Wrap(
                spacing: tokens.spaceSm,
                runSpacing: tokens.spaceXs,
                children: [
                  FilledButton(
                    onPressed: _working ? null : _save,
                    child: Text(
                      widget.recovery
                          ? 'Use until Duo closes'
                          : 'Save connection',
                    ),
                  ),
                  TextButton(
                    onPressed: _working ? null : widget.close,
                    child: const Text('Cancel'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ConnectionAuth extends StatefulWidget {
  const ConnectionAuth(this.c, this.profile, {super.key});
  final DesktopController c;
  final ProviderProfile profile;

  @override
  State<ConnectionAuth> createState() => _ConnectionAuthState();
}

class _ConnectionAuthState extends State<ConnectionAuth> {
  final _key = TextEditingController();
  String? _error;
  bool _open = false;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _error = null);
    try {
      await action();
      if (mounted) {
        setState(() {
          _open = false;
          _key.clear();
        });
      }
    } catch (error) {
      if (mounted) setState(() => _error = _providerError(error));
    }
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.profile.id;
    final c = widget.c;
    final ready = c.connectionAuthorized(id);
    final enabled = !c.changingProvider && !c.busy;
    final keyring = widget.profile.remembersKey;
    final local = widget.profile.provider == LiveProvider.local;
    if (widget.profile.provider.foregroundChat) {
      final plan = widget.profile.provider == LiveProvider.chatgpt;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextButton(
            onPressed: !enabled
                ? null
                : () => _run(
                    ready
                        ? () => c.disconnectConnection(id)
                        : plan
                        ? () => _signInToPlan(context, c, id: id)
                        : () => c.authorizeConnection(id),
                  ),
            child: Text(
              ready
                  ? (plan ? 'Sign out' : 'Disconnect')
                  : (plan ? 'Sign in' : 'Reconnect'),
            ),
          ),
          if (ready && plan)
            TextButton(
              onPressed: !enabled
                  ? null
                  : () => _run(() => c.connectChatGpt(profileId: id)),
              child: const Text('Refresh models'),
            ),
          if (plan && !ready && widget.profile.autoConnect)
            TextButton(
              onPressed: enabled
                  ? () => _run(() => c.disconnectConnection(id))
                  : null,
              child: const Text('Sign out'),
            ),
          if (_error case final message?) _Notice(message),
        ],
      );
    }
    final keyless = widget.profile.keyOptional;
    if (ready) {
      return TextButton(
        onPressed: enabled
            ? () => _run(() => c.disconnectConnection(id))
            : null,
        child: const Text('Disconnect'),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          children: [
            if (keyring || keyless)
              OutlinedButton(
                onPressed: enabled
                    ? () => _run(() => c.authorizeConnection(id))
                    : null,
                child: Text(
                  local
                      ? 'Connect Ollama'
                      : c.connectionRestoreError(id) != null
                      ? 'Reconnect'
                      : 'Connect',
                ),
              ),
            if (!local && !_open)
              TextButton(
                onPressed: enabled ? () => setState(() => _open = true) : null,
                child: Text(
                  keyring
                      ? 'Use a different key'
                      : keyless
                      ? 'Use a key'
                      : 'Enter key',
                ),
              ),
          ],
        ),
        if (_open) ...[
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 280),
            child: _KeyField(_key, enabled: enabled),
          ),
          const SizedBox(height: 6),
          TextButton(
            onPressed: enabled
                ? () => _run(
                    () => c.authorizeConnection(id, key: _key.text.trim()),
                  )
                : null,
            child: const Text('Connect'),
          ),
        ],
        if (_error case final message?) _Notice(message),
      ],
    );
  }
}

/// Common OpenAI-compatible servers and their default local addresses.
const compatibleServerPresets = [
  (name: 'LM Studio', url: 'http://127.0.0.1:1234/v1'),
  (name: 'llama.cpp', url: 'http://127.0.0.1:8080/v1'),
  (name: 'vLLM', url: 'http://127.0.0.1:8000/v1'),
];

/// The server address, with one-tap presets and the http/https rule.
class CompatibleServerField extends StatefulWidget {
  const CompatibleServerField(
    this.controller, {
    super.key,
    required this.enabled,
  });
  final TextEditingController controller;
  final bool enabled;

  @override
  State<CompatibleServerField> createState() => _CompatibleServerFieldState();
}

class _CompatibleServerFieldState extends State<CompatibleServerField> {
  String? get _problem {
    final text = widget.controller.text.trim();
    if (text.isEmpty) return null;
    try {
      parseCompatibleServerUrl(text);
      return null;
    } on AgentFailure catch (error) {
      return compatibleServerMessage(error.code);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final current = widget.controller.text.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: tokens.spaceXs + 2,
          runSpacing: tokens.spaceXs,
          children: [
            for (final preset in compatibleServerPresets)
              ChoiceChip(
                label: Text(preset.name),
                visualDensity: VisualDensity.compact,
                selected: current == preset.url,
                onSelected: widget.enabled
                    ? (_) => setState(() => widget.controller.text = preset.url)
                    : null,
              ),
          ],
        ),
        SizedBox(height: tokens.spaceSm),
        TextField(
          controller: widget.controller,
          enabled: widget.enabled,
          autocorrect: false,
          enableSuggestions: false,
          keyboardType: TextInputType.url,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            labelText: 'Server address',
            hintText: 'http://127.0.0.1:1234/v1',
            errorText: _problem,
            errorMaxLines: 3,
            helperText: 'Plain http works on this computer or a private network. Use https for anything else.',
            helperMaxLines: 2,
            helperStyle: theme.textTheme.bodySmall?.copyWith(
              color: tokens.textSecondary,
            ),
          ),
        ),
      ],
    );
  }
}

class _KeyField extends StatelessWidget {
  const _KeyField(this.controller, {required this.enabled});
  final TextEditingController controller;
  final bool enabled;

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    enabled: enabled,
    obscureText: true,
    autocorrect: false,
    enableSuggestions: false,
    decoration: const InputDecoration(labelText: 'API key'),
  );
}

/// One "Use for" row: the job on the left, the model it uses on the right.
class ProviderRoleRow extends StatelessWidget {
  const ProviderRoleRow(this.c, this.role, {super.key, this.label, this.info});
  final DesktopController c;
  final ProviderRole role;
  final String? label;
  final String? info;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final assigned = c.providerRoute(role);
    final effective = c.providerForRole(role);
    final choices = c.configuredRoutes(role);
    final inherited = role.inheritsChat && assigned == null;
    // Note suggestions fall back to the memory model, which itself falls
    // back to chat.
    final parent = role == ProviderRole.noteSuggestions ? 'memory' : 'chat';
    final fallback = switch (role) {
      ProviderRole.chat => 'No chat model',
      ProviderRole.transcription ||
      ProviderRole.dictation => 'Local speech engine',
      ProviderRole.noteSuggestions => 'Same as memory',
      _ => 'Same as chat',
    };
    final (String helper, Color helperColor) = choices.isEmpty
        ? ('Add a compatible model in Connections.', tokens.textMuted)
        : effective != null
        ? (
            '${inherited ? "Same as $parent · " : ""}${effective.routeLabel}',
            tokens.textSecondary,
          )
        : assigned != null
        ? ('${c.routeLabel(assigned)} · Connect it above', tokens.warning)
        : inherited
        ? ('Same as $parent · no $parent model connected', tokens.textMuted)
        : (fallback, tokens.textMuted);
    return SettingsRow(
      label: label ?? role.label,
      info: info,
      helper: helper,
      helperColor: helperColor,
      control: choices.isEmpty
          ? null
          : SettingsSelect<ProviderRoute?>(
              key: ValueKey(('role-select', role)),
              semanticLabel: '${label ?? role.label} model',
              value: assigned,
              items: [
                DropdownMenuItem(child: Text(fallback)),
                for (final route in [
                  ...choices,
                  if (assigned != null && !choices.contains(assigned)) assigned,
                ])
                  DropdownMenuItem(
                    value: route,
                    child: Text(
                      c.routeLabel(route),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: c.busy || c.changingProvider
                  ? null
                  : (route) async {
                      try {
                        await c.assignProviderRole(role, route);
                        if (route == null &&
                            role == ProviderRole.chat &&
                            c.configuration != null) {
                          c.configure(null);
                        }
                      } catch (error) {
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(_providerError(error))),
                        );
                      }
                    },
            ),
    );
  }
}

class _ConnectionModels extends StatefulWidget {
  const _ConnectionModels(
    this.c,
    this.profile, {
    super.key,
    required this.autofocus,
    required this.open,
    this.catalogClient,
  });
  final DesktopController c;
  final ProviderProfile profile;
  final bool autofocus;

  /// The connection row owns the "Models (n)" toggle.
  final bool open;
  final OpenRouterCatalog Function(ProviderCredential)? catalogClient;

  @override
  State<_ConnectionModels> createState() => _ConnectionModelsState();
}

class _ConnectionModelsState extends State<_ConnectionModels> {
  final _model = TextEditingController();
  final _search = TextEditingController();
  late ModelCapability _capability = widget.profile.provider.speechOnly
      ? ModelCapability.speech
      : ModelCapability.chat;
  String? _pin;
  String? _notice;
  bool _working = false;
  late final _cache = File(
    p.join(widget.c.directory.path, 'catalog-${widget.profile.id}.json'),
  );
  final _catalog = <String, List<({String id, String name})>>{};

  bool get _router => widget.profile.provider == LiveProvider.openrouter;
  bool get _ollama => widget.profile.provider == LiveProvider.local;
  bool get _compatible =>
      widget.profile.provider == LiveProvider.openaiCompatible;
  ProviderCredential? get _credential =>
      widget.c.connectionCredential(widget.profile.id);
  ProviderRole get _role => switch (_capability) {
    ModelCapability.chat => ProviderRole.chat,
    ModelCapability.text => ProviderRole.memory,
    ModelCapability.speech => ProviderRole.transcription,
  };
  String get _modelsKey => '${_role.name}/models';
  String get _upstreamsKey => '${_role.name}/${_model.text}';

  @override
  void initState() {
    super.initState();
    if (_router || _ollama || _compatible) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadCatalog());
    }
  }

  @override
  void dispose() {
    _model.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _loadCatalog() async {
    try {
      if (await _cache.exists() && await _cache.length() <= 2 * 1024 * 1024) {
        final decoded = jsonDecode(await _cache.readAsString()) as Map;
        if (!mounted) return;
        setState(() {
          for (final entry in decoded.entries) {
            _catalog[entry.key as String] = [
              for (final row in entry.value as List)
                if (row case {'id': String id, 'name': String name})
                  (id: id, name: name),
            ];
          }
          if (_catalog.isNotEmpty) _notice = 'Showing the last saved catalog.';
        });
      }
    } catch (_) {
      // Catalog data is disposable. Curated routes live in the profile store.
      _catalog.clear();
    }
    if (mounted && widget.autofocus && (_credential != null || _ollama)) {
      await _refresh();
    }
  }

  Future<void> _run(
    Future<void> Function() work, {
    bool discovery = false,
  }) async {
    if (_working) return;
    setState(() {
      _working = true;
      _notice = null;
    });
    try {
      await work();
    } catch (error) {
      _notice = discovery
          ? (_catalog.isEmpty
                ? 'Catalog unavailable. Check the connection and try Refresh.'
                : 'Refresh failed. Showing the last saved catalog.')
          : _providerError(error);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _persistCatalog() async {
    final temp = File('${_cache.path}.tmp');
    await temp.writeAsString(
      jsonEncode({
        for (final entry in _catalog.entries)
          entry.key: [
            for (final item in entry.value) {'id': item.id, 'name': item.name},
          ],
      }),
      flush: true,
    );
    await temp.rename(_cache.path);
  }

  Future<List<RouterModel>> _localModels() async {
    final client = IOClient(HttpClient()..findProxy = (_) => 'DIRECT');
    try {
      final response = await client
          .send(
            http.Request('GET', Uri.http('127.0.0.1:11434', '/api/tags'))
              ..followRedirects = false,
          )
          .timeout(const Duration(seconds: 5));
      if (response.statusCode != 200) throw const FormatException();
      final bytes = <int>[];
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 5),
      )) {
        bytes.addAll(chunk);
        if (bytes.length > 1024 * 1024) throw const FormatException();
      }
      final data = jsonDecode(utf8.decode(bytes)) as Map;
      return [
        for (final row in data['models'] as List)
          if (row case {'name': String id}
              when validProviderModel(LiveProvider.local, id))
            (id: id, name: id),
      ];
    } finally {
      client.close();
    }
  }

  OpenRouterCatalog _routerCatalog() {
    final key = _credential;
    if (key == null) {
      throw const ProviderProfileException('Unlock this connection first.');
    }
    return widget.catalogClient?.call(key) ?? OpenRouterCatalog(key);
  }

  Future<void> _refresh() => _run(() async {
    final role = _role;
    if (_ollama) {
      _catalog['ollama'] = await _localModels();
    } else if (_compatible) {
      final credential = _credential;
      if (credential == null) {
        throw const ProviderProfileException('Connect this server first.');
      }
      _catalog['server'] = [
        for (final id in await listCompatibleModels(credential))
          (id: id, name: id),
      ];
    } else {
      final catalog = _routerCatalog();
      final updated = <String, List<RouterModel>>{};
      final results = await Future.wait([
        for (final role in [
          ProviderRole.chat,
          ProviderRole.memory,
          ProviderRole.transcription,
        ])
          catalog.models(role),
      ]);
      updated['chat/models'] = results[0];
      updated['memory/models'] = results[1];
      updated['transcription/models'] = results[2];
      for (final model in widget.profile.models) {
        final modelRole = switch (model.capability) {
          ModelCapability.chat => ProviderRole.chat,
          ModelCapability.text => ProviderRole.memory,
          ModelCapability.speech => ProviderRole.transcription,
        };
        final options = await catalog.upstreams(modelRole, model.id);
        updated['${modelRole.name}/${model.id}'] = [
          for (final item in options) (id: item.slug, name: item.name),
        ];
      }
      if (_model.text.isNotEmpty) {
        final options = await catalog.upstreams(role, _model.text);
        updated[_upstreamsKey] = [
          for (final item in options) (id: item.slug, name: item.name),
        ];
      }
      _catalog.addAll(updated);
    }
    await _persistCatalog();
  }, discovery: true);

  /// Duo's chat agent finds meeting evidence by calling tools. A model that
  /// answers without them is saved for text work only.
  Future<(ConnectionModel, String?)> _checkTools(String model) async {
    final credential = _credential;
    if (credential == null) {
      throw const ProviderProfileException('Connect this server first.');
    }
    final result = await checkCompatibleToolCalling(
      credential,
      model,
      beginUsage: widget.c.usage.begin,
    );
    ConnectionModel saved(ModelCapability capability) =>
        (id: model, upstream: null, capability: capability);
    return switch (result) {
      CompatibleToolCheck.supported => (saved(ModelCapability.chat), null),
      CompatibleToolCheck.textOnly => (
        saved(ModelCapability.text),
        '$model did not call tools, so it cannot answer in Chat: Chat searches your meetings with tools. It is saved for memory, note suggestions, summaries and Heads Up. Load a tool-capable model on the server, or check its chat template, to use it in Chat.',
      ),
      CompatibleToolCheck.modelMissing => throw const ProviderProfileException(
        'The server does not know this model. Pick one from the server list, and check that the address ends in /v1.',
      ),
      CompatibleToolCheck.unauthorized => throw const ProviderProfileException(
        'The server refused the API key.',
      ),
      CompatibleToolCheck.unreachable => throw const ProviderProfileException(
        'The server did not answer. Check that it is running and the model is loaded.',
      ),
      CompatibleToolCheck.failed => throw const ProviderProfileException(
        'The server sent an unexpected answer to a test request.',
      ),
    };
  }

  Future<void> _choose(RouterModel model) async {
    setState(() {
      _model.text = model.id;
      _pin = null;
    });
    if (!_router || _credential == null) return;
    await _run(() async {
      final options = await _routerCatalog().upstreams(_role, model.id);
      _catalog[_upstreamsKey] = [
        for (final item in options) (id: item.slug, name: item.name),
      ];
      await _persistCatalog();
    }, discovery: true);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final profile = widget.profile;
    final discovery = _router || _ollama || _compatible;
    final enabled = !_working && !widget.c.busy && !widget.c.changingProvider;
    final models =
        _catalog[_ollama
            ? 'ollama'
            : _compatible
            ? 'server'
            : _modelsKey];
    final upstreams = _catalog[_upstreamsKey];
    final needle = _search.text.trim().toLowerCase();
    final catalogMatches = models
        ?.where(
          (item) => '${item.name} ${item.id}'.toLowerCase().contains(needle),
        )
        .take(8)
        .toList();
    final candidate = (
      id: _model.text.trim(),
      upstream: _pin,
      capability: _capability,
    );
    final speechModels = switch (profile.provider) {
      LiveProvider.speechmatics => SpeechProvider.speechmatics.models,
      LiveProvider.deepgram => SpeechProvider.deepgram.models,
      _ => const <String, String>{},
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.open) ...[
          SizedBox(height: tokens.spaceXs),
          for (final model in profile.models)
            Padding(
              padding: EdgeInsets.only(bottom: tokens.spaceXs + 2),
              child: Material(
                color: tokens.surfaceSubtle,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(tokens.radiusMd),
                  side: BorderSide(color: tokens.borderSubtle),
                ),
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: tokens.spaceMd,
                    vertical: 2,
                  ),
                  title: Text(
                    '${model.id}${model.upstream == null ? "" : " via ${model.upstream}"}',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: tokens.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  subtitle: Text(
                    _compatible && model.capability == ModelCapability.text
                        ? '${model.capability.label} · no tools, so not for Chat'
                        : model.capability.label,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.textSecondary,
                    ),
                  ),
                  trailing: IconButton(
                    tooltip: 'Remove ${model.id}',
                    onPressed: enabled
                        ? () => _run(
                            () => widget.c.setConnectionModels(
                              profile.id,
                              profile.models
                                  .where((item) => item != model)
                                  .toList(),
                            ),
                          )
                        : null,
                    icon: Icon(
                      Icons.remove_circle_outline,
                      size: 17,
                      color: tokens.danger,
                    ),
                  ),
                ),
              ),
            ),
          if (_router) ...[
            SizedBox(height: tokens.spaceXs),
            DropdownButtonFormField<ModelCapability>(
              initialValue: _capability,
              decoration: const InputDecoration(labelText: 'Model use'),
              isExpanded: true,
              items: [
                for (final capability in ModelCapability.values)
                  DropdownMenuItem(
                    value: capability,
                    child: Text(capability.label),
                  ),
              ],
              onChanged: enabled
                  ? (value) => setState(() {
                      _capability = value!;
                      _model.clear();
                      _pin = null;
                    })
                  : null,
            ),
          ],
          if (discovery) ...[
            SizedBox(height: tokens.spaceXs),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: enabled && (_ollama || _credential != null)
                    ? _refresh
                    : null,
                icon: const Icon(Icons.refresh, size: 17),
                label: Text(
                  _compatible ? 'List server models' : 'Refresh catalog',
                ),
              ),
            ),
            if ((_router || _compatible) && _credential == null)
              Padding(
                padding: EdgeInsets.only(bottom: tokens.spaceXs),
                child: Text(
                  _compatible
                      ? 'Connect the server to list its models, or type a model ID below.'
                      : 'Unlock the connection to refresh the catalog.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.textMuted,
                  ),
                ),
              ),
            if (models != null) ...[
              SizedBox(height: tokens.spaceXs),
              TextField(
                controller: _search,
                decoration: const InputDecoration(labelText: 'Search catalog'),
                onChanged: (_) => setState(() {}),
              ),
            ],
            for (final model in catalogMatches ?? <RouterModel>[])
              ListTile(
                dense: true,
                hoverColor: tokens.surfaceHover,
                enabled: enabled,
                title: Text(
                  model.name,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: tokens.textPrimary,
                  ),
                ),
                subtitle: model.name == model.id
                    ? null
                    : Text(
                        model.id,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: tokens.textMuted,
                        ),
                      ),
                onTap: enabled ? () => _choose(model) : null,
              ),
          ],
          SizedBox(height: tokens.spaceSm),
          if (speechModels.isNotEmpty)
            DropdownButtonFormField<String>(
              key: ValueKey(_model.text),
              initialValue: candidate.id.isEmpty ? null : candidate.id,
              decoration: const InputDecoration(labelText: 'Speech model'),
              items: [
                for (final model in speechModels.entries)
                  DropdownMenuItem(value: model.key, child: Text(model.value)),
              ],
              onChanged: enabled
                  ? (model) => setState(() => _model.text = model!)
                  : null,
            )
          else if (!_router)
            TextField(
              controller: _model,
              decoration: const InputDecoration(labelText: 'Model ID'),
              onChanged: (_) => setState(() {}),
            )
          else if (_model.text.isNotEmpty) ...[
            Text(
              _model.text,
              style: theme.textTheme.labelLarge?.copyWith(
                color: tokens.textPrimary,
              ),
            ),
            SizedBox(height: tokens.spaceXs),
            if (upstreams?.isEmpty == true)
              Text(
                'No compatible upstream is available for this model.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: tokens.warning,
                ),
              )
            else if (upstreams != null)
              DropdownButtonFormField<String>(
                key: ValueKey((_model.text, _pin)),
                initialValue: upstreams.any((item) => item.id == _pin)
                    ? _pin
                    : null,
                decoration: const InputDecoration(labelText: 'Pinned upstream'),
                items: [
                  for (final item in upstreams)
                    DropdownMenuItem(
                      value: item.id,
                      child: Text('${item.name} · ${item.id}'),
                    ),
                ],
                onChanged: enabled
                    ? (value) => setState(() => _pin = value)
                    : null,
              ),
          ],
          if (_working)
            Padding(
              padding: EdgeInsets.only(top: tokens.spaceSm),
              child: Text(
                'Working…',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: tokens.textMuted,
                ),
              ),
            ),
          if (_notice case final message?)
            Padding(
              padding: EdgeInsets.only(top: tokens.spaceSm),
              child: Text(
                message,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: tokens.textSecondary,
                ),
              ),
            ),
          SizedBox(height: tokens.spaceXs),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed:
                  enabled &&
                      !_working &&
                      validProviderModel(profile.provider, candidate.id) &&
                      (!_compatible || _credential != null) &&
                      !profile.models.any(
                        (item) => _compatible && item.id == candidate.id,
                      ) &&
                      (!_router ||
                          (upstreams?.any((item) => item.id == _pin) ??
                              false)) &&
                      !profile.models.contains(candidate)
                  ? () => _run(() async {
                      var saved = candidate;
                      String? notice;
                      if (_compatible) {
                        (saved, notice) = await _checkTools(candidate.id);
                      }
                      await widget.c.setConnectionModels(profile.id, [
                        ...profile.models,
                        saved,
                      ]);
                      if (!mounted) return;
                      setState(() {
                        _model.clear();
                        _pin = null;
                        _notice = notice;
                      });
                    })
                  : null,
              child: Text(_compatible ? 'Check and save model' : 'Save model'),
            ),
          ),
        ],
      ],
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice(this.message);
  final String message;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    return Padding(
      padding: EdgeInsets.symmetric(vertical: tokens.spaceSm),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: tokens.dangerSoft,
          borderRadius: BorderRadius.circular(tokens.radiusMd),
          border: Border.all(color: tokens.danger.withValues(alpha: 0.35)),
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: tokens.spaceMd,
            vertical: tokens.spaceSm,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(
                  Icons.error_outline,
                  size: 16,
                  color: tokens.danger,
                ),
              ),
              SizedBox(width: tokens.spaceSm),
              Expanded(
                child: Text(
                  message,
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: tokens.danger),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The first-run "Connect" sheet. It shows the same choices as Settings › AI
/// models (ChatGPT, an installed agent, or an API key) in place, so a new
/// person connects without leaving Ask. [onOpenSettings] opens the full page.
Future<void> showConnectSheet(
  BuildContext context,
  DesktopController controller, {
  VoidCallback? onOpenSettings,
}) => showDialog<void>(
  context: context,
  builder: (dialog) {
    final tokens = AgpThemeTokens.of(dialog);
    final theme = Theme.of(dialog);
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: ListenableBuilder(
          listenable: controller,
          builder: (context, _) {
            final connected = controller.configuration != null;
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Connect an AI model',
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: tokens.textPrimary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => Navigator.pop(dialog),
                        icon: const Icon(Icons.close_rounded, size: 18),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Duo uses it to answer and to write summaries. Your meetings stay on this computer; text goes to the model only when Duo needs it.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 14),
                  ConnectionsPanel(controller),
                  const SizedBox(height: 10),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      if (onOpenSettings != null)
                        TextButton(
                          onPressed: () {
                            Navigator.pop(dialog);
                            onOpenSettings();
                          },
                          child: const Text('More in Settings › AI models'),
                        ),
                      connected
                          ? FilledButton(
                              onPressed: () => Navigator.pop(dialog),
                              child: const Text('Done'),
                            )
                          : TextButton(
                              onPressed: () => Navigator.pop(dialog),
                              child: const Text('Not now'),
                            ),
                    ],
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  },
);
