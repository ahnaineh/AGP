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
    final enabled = !c.busy && !c.changingProvider;
    final writable = enabled && c.providerProfilesError == null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Connections', style: Theme.of(context).textTheme.titleLarge),
        const Text(
          'Save keys and models here. Use a saved model in any compatible role.',
        ),
        const SizedBox(height: 12),
        if (_error case final message?) _Notice(message),
        if (c.providerProfilesError case final message?) _Notice(message),
        for (final profile in c.providerProfiles)
          Card(
            key: ValueKey(profile.id),
            margin: const EdgeInsets.only(bottom: 8),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    profile.name,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(providerName(profile.provider)),
                  Text(
                    c.connectionAuthorized(profile.id)
                        ? (profile.provider == LiveProvider.local
                              ? 'Enabled for this session'
                              : 'Key available for this session')
                        : profile.remembersKey
                        ? 'Key in system keyring'
                        : 'Disconnected',
                  ),
                  if (_editing == profile.id)
                    _ConnectionEditor(c, profile: profile, close: _close)
                  else
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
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
                          onPressed: !writable
                              ? null
                              : () async {
                                  final confirmed = await showDialog<bool>(
                                    context: context,
                                    builder: (context) => AlertDialog(
                                      title: const Text('Remove connection?'),
                                      content: Text(profile.name),
                                      actions: [
                                        TextButton(
                                          onPressed: () =>
                                              Navigator.pop(context),
                                          child: const Text('Cancel'),
                                        ),
                                        FilledButton(
                                          onPressed: () =>
                                              Navigator.pop(context, true),
                                          child: const Text('Remove'),
                                        ),
                                      ],
                                    ),
                                  );
                                  if (mounted && confirmed == true) {
                                    await _run(
                                      () => c.deleteProviderProfile(profile.id),
                                    );
                                  }
                                },
                          child: const Text('Remove'),
                        ),
                      ],
                    ),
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
              child: const Text('Use chat for this session'),
            ),
          )
        else
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.tonalIcon(
              onPressed: !writable
                  ? null
                  : () => setState(() {
                      _editing = null;
                      _adding = true;
                    }),
              icon: const Icon(Icons.add),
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
  late bool _remember = widget.profile?.remembersKey ?? false;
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
      if (_remember && key.isEmpty && prior?.remembersKey != true) {
        throw const ProviderProfileException('Enter the API key to remember.');
      }
      final newName = _name.text.trim();
      await c.saveProviderProfile(
        id: prior?.id,
        name: newName,
        provider: _provider,
        model: prior?.modelId ?? '',
        keyChange: _remember
            ? (key.isEmpty ? ProfileKeyChange.keep : ProfileKeyChange.remember)
            : ProfileKeyChange.forget,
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
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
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
                    _remember = false;
                  });
                },
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _name,
          enabled: !_working,
          decoration: InputDecoration(
            labelText: widget.recovery ? 'Model ID' : 'Connection name',
          ),
        ),
        if (_provider == LiveProvider.local)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text('Uses a tool-capable Ollama model at 127.0.0.1:11434.'),
          )
        else ...[
          const SizedBox(height: 8),
          _KeyField(_key, enabled: !_working),
          if (!widget.recovery)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _remember,
              onChanged: _working
                  ? null
                  : (value) => setState(() => _remember = value!),
              title: const Text('Remember in the system keyring'),
            ),
        ],
        if (_error case final error?) _Notice(error),
        Wrap(
          spacing: 8,
          children: [
            FilledButton(
              onPressed: _working ? null : _save,
              child: Text(
                widget.recovery
                    ? 'Connect for this session'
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
  );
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
                child: Text(local ? 'Connect Ollama' : 'Use keyring'),
              ),
            if (!local && !_open)
              TextButton(
                onPressed: enabled ? () => setState(() => _open = true) : null,
                child: const Text('Enter session key'),
              ),
          ],
        ),
        if (_open) ...[
          SizedBox(width: 280, child: _KeyField(_key, enabled: enabled)),
          TextButton(
            onPressed: enabled
                ? () => _run(
                    () =>
                        c.authorizeConnection(id, sessionKey: _key.text.trim()),
                  )
                : null,
            child: const Text('Connect for this session'),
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
    final assigned = c.providerRoute(role);
    final effective = c.providerForRole(role);
    final choices = c.configuredRoutes(role);
    final inherited = role.inheritsChat && assigned == null;
    final fallback = switch (role) {
      ProviderRole.chat => 'No chat model',
      ProviderRole.transcription => 'Local speech engine',
      _ => 'Inherit chat model',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(role.label, style: Theme.of(context).textTheme.titleMedium),
        Text(
          effective != null
              ? '${inherited ? "Inherits chat · " : ""}${effective.routeLabel}'
              : assigned != null
              ? '${c.routeLabel(assigned)} · Unlock in Connections'
              : inherited
              ? 'Inherits chat · no chat model connected'
              : fallback,
        ),
        if (choices.isEmpty)
          const Text('Add a compatible model in Connections.')
        else ...[
          if (role == ProviderRole.chat)
            const Text(
              'Sending may share recent chat and relevant meeting evidence with this model.',
            ),
          const SizedBox(height: 8),
          DropdownButtonFormField<ProviderRoute>(
            key: ValueKey((role, assigned)),
            initialValue: assigned,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Use model'),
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
          style: TextButton.styleFrom(alignment: Alignment.centerLeft),
          onPressed: () => setState(() => _open = !_open),
          icon: Icon(_open ? Icons.expand_less : Icons.expand_more),
          label: Text('Models (${profile.models.length})'),
        ),
        if (_open) ...[
          for (final model in profile.models)
            ListTile(
              dense: true,
              title: Text(
                '${model.id}${model.upstream == null ? "" : " via ${model.upstream}"}',
              ),
              subtitle: Text(model.capability.label),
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
                icon: const Icon(Icons.remove_circle_outline, size: 17),
              ),
            ),
          if (_router)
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
          if (discovery) ...[
            TextButton.icon(
              onPressed: enabled && (_ollama || _credential != null)
                  ? _refresh
                  : null,
              icon: const Icon(Icons.refresh, size: 17),
              label: const Text('Refresh catalog'),
            ),
            if (_router && _credential == null)
              const Text('Unlock the connection to refresh the catalog.'),
            if (models != null)
              TextField(
                controller: _search,
                decoration: const InputDecoration(labelText: 'Search catalog'),
                onChanged: (_) => setState(() {}),
              ),
            for (final model in catalogMatches ?? <RouterModel>[])
              ListTile(
                dense: true,
                enabled: enabled,
                title: Text(model.name),
                subtitle: model.name == model.id ? null : Text(model.id),
                onTap: enabled ? () => _choose(model) : null,
              ),
          ],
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
            Text(_model.text),
            if (upstreams?.isEmpty == true)
              const Text('No compatible upstream is available for this model.')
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
          if (_working) const Text('Working…'),
          if (_notice case final message?) Text(message),
          TextButton(
            onPressed:
                enabled &&
                    !_working &&
                    validProviderModel(profile.provider, candidate.id) &&
                    (!_router ||
                        (upstreams?.any((item) => item.id == _pin) ?? false)) &&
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
        ],
      ],
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice(this.message);
  final String message;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Text(
      message,
      style: TextStyle(color: Theme.of(context).colorScheme.error),
    ),
  );
}
