import 'dart:convert';
import 'dart:io';

import 'package:agp_agent/agp_agent.dart';
import 'package:flutter/material.dart';
import 'package:http/io_client.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'desktop_controller.dart';
import 'desktop_openrouter.dart';
import 'desktop_provider_profiles.dart';
import 'desktop_speech_provider.dart';
import 'ui/theme/agp_theme_tokens.dart';

String _providerError(Object error) => switch (error) {
  ProviderProfileException(:final message) => message,
  AgentFailure() => 'Check the API key and model settings.',
  _ =>
    'Could not update provider settings. Check your workspace and connection.',
};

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

  DesktopController get c => widget.controller;

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _error = null);
    try {
      await action();
    } catch (error) {
      if (mounted) setState(() => _error = _providerError(error));
    }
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Connections',
          style: theme.textTheme.titleLarge?.copyWith(
            color: tokens.textPrimary,
          ),
        ),
        SizedBox(height: tokens.spaceXs),
        Text(
          'Save keys and models here. Use a saved model in any compatible role.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: tokens.textSecondary,
          ),
        ),
        SizedBox(height: tokens.spaceMd),
        if (_error case final message?) _Notice(message),
        if (c.providerProfilesError case final message?) _Notice(message),
        for (final profile in c.providerProfiles)
          Builder(
            key: ValueKey(profile.id),
            builder: (context) {
              final authorized = c.connectionAuthorized(profile.id);
              final restoreError = c.connectionRestoreError(profile.id);
              final statusText = authorized
                  ? (profile.provider == LiveProvider.local ||
                            profile.remembersKey && profile.autoConnect
                        ? 'Connected · reconnects at startup'
                        : 'Connected until Duo closes')
                  : restoreError != null
                  ? 'Reconnect needed'
                  : profile.remembersKey
                  ? 'Disconnected · key in system keyring'
                  : 'Disconnected';
              final (Color statusBg, Color statusFg) = authorized
                  ? (tokens.successSoft, tokens.success)
                  : restoreError != null
                  ? (tokens.warningSoft, tokens.warning)
                  : profile.remembersKey
                  ? (tokens.infoSoft, tokens.info)
                  : (tokens.surfaceSubtle, tokens.textMuted);
              return Padding(
                padding: EdgeInsets.only(bottom: tokens.spaceSm + 2),
                child: Material(
                  color: tokens.surfaceElevated,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(tokens.radiusLg),
                    side: BorderSide(color: tokens.borderSubtle),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Padding(
                    padding: EdgeInsets.all(tokens.spaceMd + 2),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Wrap(
                          spacing: tokens.spaceSm,
                          runSpacing: tokens.spaceXs,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              profile.name,
                              style: theme.textTheme.titleMedium?.copyWith(
                                color: tokens.textPrimary,
                              ),
                            ),
                            DecoratedBox(
                              decoration: BoxDecoration(
                                color: tokens.surfaceSubtle,
                                borderRadius: BorderRadius.circular(
                                  tokens.radiusSm,
                                ),
                                border: Border.all(color: tokens.borderSubtle),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 2,
                                ),
                                child: Text(
                                  providerName(profile.provider),
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: tokens.textSecondary,
                                  ),
                                ),
                              ),
                            ),
                            DecoratedBox(
                              decoration: BoxDecoration(
                                color: statusBg,
                                borderRadius: BorderRadius.circular(
                                  tokens.radiusSm,
                                ),
                                border: Border.all(
                                  color: statusFg.withValues(alpha: 0.3),
                                ),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 2,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      width: 6,
                                      height: 6,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: statusFg,
                                      ),
                                    ),
                                    const SizedBox(width: 5),
                                    Text(
                                      statusText,
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(color: statusFg),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                        SizedBox(height: tokens.spaceSm),
                        if (restoreError != null && !authorized)
                          _Notice(
                            'Could not reconnect at startup. $restoreError',
                          ),
                        if (c.connectionNotice(profile.id) case final notice?
                            when authorized)
                          _Notice(notice),
                        if (_editing == profile.id)
                          _ConnectionEditor(c, profile: profile, close: _close)
                        else
                          Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: tokens.spaceSm,
                            runSpacing: tokens.spaceXs,
                            children: [
                              ConnectionAuth(c, profile),
                              TextButton(
                                onPressed: !writable
                                    ? null
                                    : () => setState(() {
                                        _adding = false;
                                        _editing = profile.id;
                                      }),
                                child: const Text('Edit'),
                              ),
                              TextButton(
                                style: TextButton.styleFrom(
                                  foregroundColor: tokens.danger,
                                ),
                                onPressed: !writable
                                    ? null
                                    : () async {
                                        final confirmed = await showDialog<bool>(
                                          context: context,
                                          builder: (context) => AlertDialog(
                                            title: const Text(
                                              'Remove connection?',
                                            ),
                                            content: Text(
                                              profile.name,
                                              style: theme.textTheme.bodyMedium
                                                  ?.copyWith(
                                                    color: tokens.textSecondary,
                                                  ),
                                            ),
                                            actions: [
                                              TextButton(
                                                onPressed: () =>
                                                    Navigator.pop(context),
                                                child: const Text('Cancel'),
                                              ),
                                              FilledButton(
                                                style: FilledButton.styleFrom(
                                                  backgroundColor:
                                                      tokens.danger,
                                                  foregroundColor:
                                                      AgpThemeTokens.contrastingForeground(
                                                        tokens.danger,
                                                      ),
                                                ),
                                                onPressed: () => Navigator.pop(
                                                  context,
                                                  true,
                                                ),
                                                child: const Text('Remove'),
                                              ),
                                            ],
                                          ),
                                        );
                                        if (mounted && confirmed == true) {
                                          await _run(
                                            () => c.deleteProviderProfile(
                                              profile.id,
                                            ),
                                          );
                                        }
                                      },
                                child: const Text('Remove'),
                              ),
                            ],
                          ),
                        SizedBox(height: tokens.spaceXs),
                        Divider(height: 1, color: tokens.borderSubtle),
                        SizedBox(height: tokens.spaceXs),
                        _ConnectionModels(
                          key: ValueKey((profile.id, profile.provider)),
                          c,
                          profile,
                          autofocus: _newConnection == profile.id,
                          catalogClient: widget.catalogClient,
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        if (_adding)
          _ConnectionEditor(
            c,
            close: _close,
            onCreated: (id) => setState(() => _newConnection = id),
            recovery: c.providerProfilesError != null,
          )
        else if (c.providerProfilesError != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: enabled ? () => setState(() => _adding = true) : null,
              child: const Text('Use a chat key until Duo closes'),
            ),
          )
        else
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.tonalIcon(
              style: FilledButton.styleFrom(
                backgroundColor: tokens.accentSoft,
                foregroundColor: tokens.accent,
              ),
              onPressed: !writable
                  ? null
                  : () => setState(() {
                      _editing = null;
                      _adding = true;
                    }),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Add connection'),
            ),
          ),
        if (c.providerKeyringCleanupPending) ...[
          _Notice(
            c.providerKeyringCleanupError ??
                'A retired key is pending removal from the system keyring.',
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: enabled
                  ? () => _run(c.retryProviderKeyringCleanup)
                  : null,
              child: const Text('Retry keyring cleanup'),
            ),
          ),
        ],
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
  late LiveProvider _provider =
      widget.profile?.provider ??
      (widget.recovery ? LiveProvider.openai : LiveProvider.openrouter);
  bool _working = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _key.dispose();
    super.dispose();
  }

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
        authorizeForSession: key.isNotEmpty || _provider == LiveProvider.local,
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
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.radiusMd),
          side: BorderSide(color: tokens.borderSubtle),
        ),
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
                  for (final value in LiveProvider.values)
                    if (!widget.recovery ||
                        (value != LiveProvider.openrouter && !value.speechOnly))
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
            if (keyring || local)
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
                child: Text(keyring ? 'Use a different key' : 'Enter key'),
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

class ProviderRolePanel extends StatelessWidget {
  const ProviderRolePanel(this.c, this.role, {super.key});
  final DesktopController c;
  final ProviderRole role;

  @override
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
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
      ProviderRole.noteSuggestions => 'Use memory model',
      _ => 'Inherit chat model',
    };
    final routeSummary = effective != null
        ? '${inherited ? "Inherits $parent · " : ""}${effective.routeLabel}'
        : assigned != null
        ? '${c.routeLabel(assigned)} · Connect in Connections'
        : inherited
        ? 'Inherits $parent · no $parent model connected'
        : fallback;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                role.label,
                style: theme.textTheme.titleMedium?.copyWith(
                  color: tokens.textPrimary,
                ),
              ),
            ),
            if (effective != null)
              DecoratedBox(
                decoration: BoxDecoration(
                  color: tokens.successSoft,
                  borderRadius: BorderRadius.circular(tokens.radiusSm),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  child: Text(
                    'Active',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: tokens.success,
                    ),
                  ),
                ),
              ),
          ],
        ),
        SizedBox(height: tokens.spaceXs),
        Text(
          routeSummary,
          style: theme.textTheme.bodySmall?.copyWith(
            color: effective != null
                ? tokens.textSecondary
                : assigned != null
                ? tokens.warning
                : tokens.textMuted,
          ),
        ),
        if (choices.isEmpty) ...[
          SizedBox(height: tokens.spaceXs),
          Text(
            'Add a compatible model in Connections.',
            style: theme.textTheme.bodySmall?.copyWith(color: tokens.textMuted),
          ),
        ] else ...[
          if (role == ProviderRole.chat) ...[
            SizedBox(height: tokens.spaceXs),
            Text(
              'Sending may share recent chat and relevant meeting evidence with this model.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: tokens.textSecondary,
              ),
            ),
          ],
          SizedBox(height: tokens.spaceSm + 2),
          DropdownButtonFormField<ProviderRoute>(
            key: ValueKey((role, assigned)),
            initialValue: assigned,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: role == ProviderRole.dictation
                  ? 'Dictation model'
                  : 'Use model',
            ),
            items: [
              DropdownMenuItem(child: Text(fallback)),
              for (final route in choices)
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
        ],
      ],
    );
  }
}

class _ConnectionModels extends StatefulWidget {
  const _ConnectionModels(
    this.c,
    this.profile, {
    super.key,
    required this.autofocus,
    this.catalogClient,
  });
  final DesktopController c;
  final ProviderProfile profile;
  final bool autofocus;
  final OpenRouterCatalog Function(ProviderCredential)? catalogClient;

  @override
  State<_ConnectionModels> createState() => _ConnectionModelsState();
}

class _ConnectionModelsState extends State<_ConnectionModels> {
  final _model = TextEditingController();
  final _search = TextEditingController();
  late bool _open = widget.autofocus;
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
    if (_router || _ollama) {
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
    final discovery = _router || _ollama;
    final enabled = !_working && !widget.c.busy && !widget.c.changingProvider;
    final models = _catalog[_ollama ? 'ollama' : _modelsKey];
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
        TextButton.icon(
          style: TextButton.styleFrom(
            alignment: Alignment.centerLeft,
            foregroundColor: tokens.textPrimary,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          ),
          onPressed: () => setState(() => _open = !_open),
          icon: Icon(
            _open ? Icons.expand_less : Icons.expand_more,
            size: 18,
            color: tokens.textSecondary,
          ),
          label: Text('Models (${profile.models.length})'),
        ),
        if (_open) ...[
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
                    model.capability.label,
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
                label: const Text('Refresh catalog'),
              ),
            ),
            if (_router && _credential == null)
              Padding(
                padding: EdgeInsets.only(bottom: tokens.spaceXs),
                child: Text(
                  'Unlock the connection to refresh the catalog.',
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
                      (!_router ||
                          (upstreams?.any((item) => item.id == _pin) ??
                              false)) &&
                      !profile.models.contains(candidate)
                  ? () => _run(() async {
                      await widget.c.setConnectionModels(profile.id, [
                        ...profile.models,
                        candidate,
                      ]);
                      if (!mounted) return;
                      setState(() {
                        _model.clear();
                        _pin = null;
                      });
                    })
                  : null,
              child: const Text('Save model'),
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
