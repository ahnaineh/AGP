import 'package:agp_agent/agp_agent.dart';
import 'package:flutter/material.dart';

import 'desktop_controller.dart';
import 'desktop_openrouter.dart';
import 'desktop_provider_profiles.dart';
import 'desktop_settings_form.dart';

Future<void> providerDialog(
  BuildContext context,
  DesktopController controller,
) => showDialog<void>(
  context: context,
  builder: (_) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) => SettingsForm(
      scrollable: true,
      title: const Text('Chat provider'),
      content: SizedBox(
        width: 560,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ProviderRolePanel(controller, ProviderRole.chat),
            const Divider(height: 32),
            ConnectionsPanel(controller),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    ),
  ),
);

String _providerError(Object error) => switch (error) {
  ProviderProfileException(:final message) => message,
  AgentFailure() => 'Check the API key and model settings.',
  _ =>
    'Could not update provider settings. Check your workspace and connection.',
};

class ConnectionsPanel extends StatefulWidget {
  const ConnectionsPanel(this.controller, {super.key});
  final DesktopController controller;

  @override
  State<ConnectionsPanel> createState() => _ConnectionsPanelState();
}

class _ConnectionsPanelState extends State<ConnectionsPanel> {
  String? _error;
  String? _editing;
  bool _adding = false;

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
        const Text('Add a key once, then choose a model for each role.'),
        const SizedBox(height: 12),
        if (_error case final message?) _Notice(message),
        if (c.providerProfilesError case final message?) _Notice(message),
        for (final profile in c.providerProfiles)
          Card(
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
                ],
              ),
            ),
          ),
        if (_adding)
          _ConnectionEditor(
            c,
            close: _close,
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
  });
  final DesktopController c;
  final ProviderProfile? profile;
  final VoidCallback close;
  final bool recovery;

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
      if (mounted) widget.close();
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
              if (!widget.recovery || value != LiveProvider.openrouter)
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

class ProviderRolePanel extends StatefulWidget {
  const ProviderRolePanel(this.c, this.role, {super.key, this.catalogClient});
  final DesktopController c;
  final ProviderRole role;
  final OpenRouterCatalog Function(ProviderCredential)? catalogClient;

  @override
  State<ProviderRolePanel> createState() => _ProviderRolePanelState();
}

class _ProviderRolePanelState extends State<ProviderRolePanel> {
  late String? _id = saved?.connectionId;
  late String? _pin = saved?.upstream;
  late final _model = TextEditingController(text: saved?.model);
  final _query = TextEditingController();
  List<RouterModel>? _models;
  List<RouterUpstream>? _upstreams;
  String? _error;
  bool _loading = false;

  DesktopController get c => widget.c;
  ProviderRole get role => widget.role;
  ProviderRoute? get saved => c.providerRoute(role);
  ProviderProfile? get _profile =>
      c.providerProfiles.where((p) => p.id == _id).firstOrNull;

  @override
  void dispose() {
    _query.dispose();
    _model.dispose();
    super.dispose();
  }

  void _select(String? id) => setState(() {
    _id = id;
    _pin = id == saved?.connectionId ? saved?.upstream : null;
    _model.text = id == saved?.connectionId
        ? saved?.model ?? ''
        : _profile?.modelId ?? '';
    _query.clear();
    _models = null;
    _upstreams = null;
    _error = null;
  });

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) _error = _providerError(error);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  OpenRouterCatalog _catalog() {
    final credential = c.connectionCredential(_id!);
    if (credential == null) {
      throw const ProviderProfileException(
        'Unlock this connection to discover models.',
      );
    }
    return widget.catalogClient?.call(credential) ??
        OpenRouterCatalog(credential);
  }

  @override
  Widget build(BuildContext context) {
    final assigned = saved;
    final profile = _profile;
    final effective = c.providerForRole(role);
    final router = profile?.provider == LiveProvider.openrouter;
    final enabled = !_loading && !c.changingProvider && !c.busy;
    final available = c.providerProfiles
        .where((p) => role.supports(p.provider))
        .toList();
    final needle = _query.text.trim().toLowerCase();
    final results = _models
        ?.where((m) => '${m.name} ${m.id}'.toLowerCase().contains(needle))
        .toList();
    final useDefault = switch (role) {
      ProviderRole.chat => 'No chat provider',
      ProviderRole.transcription => 'Direct speech or local engine',
      _ => 'Inherit chat',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(role.label, style: Theme.of(context).textTheme.titleMedium),
        Text(
          effective != null
              ? '${assigned == null && role.inheritsChat ? "Inherits chat · " : ""}${effective.routeLabel}'
              : (assigned != null
                    ? 'Saved route · connection needs a key'
                    : useDefault),
        ),
        if (role == ProviderRole.chat)
          const Text(
            'Sending a question may share recent chat and relevant meeting evidence with this route.',
          ),
        if (role == ProviderRole.compaction)
          const Text(
            'An override receives conversation context when AGP condenses a long chat.',
          ),
        if (role == ProviderRole.transcription)
          const Text(
            'OpenRouter processes saved audio after you confirm each batch.',
          ),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          key: ValueKey((role, profile?.id)),
          initialValue: profile?.id ?? '',
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Connection'),
          items: [
            DropdownMenuItem(value: '', child: Text(useDefault)),
            for (final item in available)
              DropdownMenuItem(
                value: item.id,
                child: Text('${item.name} · ${providerName(item.provider)}'),
              ),
          ],
          onChanged: enabled ? (id) => _select(id == '' ? null : id) : null,
        ),
        if (profile != null && !c.connectionAuthorized(profile.id))
          ConnectionAuth(c, profile, key: ValueKey(profile.id)),
        if (profile != null && !router)
          TextField(
            controller: _model,
            enabled: enabled,
            decoration: const InputDecoration(labelText: 'Model ID'),
          ),
        if (router) ...[
          const SizedBox(height: 8),
          if (_model.text.isNotEmpty)
            Text('${_model.text}${_pin == null ? "" : " · $_pin"}'),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton(
              onPressed: enabled && c.connectionAuthorized(profile!.id)
                  ? () => _run(() async {
                      final models = await _catalog().models(role);
                      if (mounted) _models = models;
                    })
                  : null,
              child: const Text('Discover OpenRouter models'),
            ),
          ),
          if (results != null) ...[
            TextField(
              controller: _query,
              enabled: enabled,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Search model name or ID',
                prefixIcon: Icon(Icons.search),
              ),
            ),
            if (results.isEmpty) const Text('No matching models.'),
            for (final model in results.take(8))
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(model.name),
                subtitle: Text(model.id),
                onTap: !enabled
                    ? null
                    : () => _run(() async {
                        _model.text = model.id;
                        _pin = null;
                        _upstreams = null;
                        final options = await _catalog().upstreams(
                          role,
                          model.id,
                        );
                        if (mounted) _upstreams = options;
                      }),
              ),
            if (results.length > 8) const Text('Search to narrow the results.'),
          ],
          if (_upstreams case final upstreams?)
            if (upstreams.isEmpty)
              const Text(
                'No upstream offers the required capability for this model.',
              )
            else
              DropdownButtonFormField<String>(
                key: ValueKey(_model.text),
                initialValue: _pin,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Pinned upstream'),
                items: [
                  for (final item in upstreams)
                    DropdownMenuItem(
                      value: item.slug,
                      child: Text('${item.name} · ${item.slug}'),
                    ),
                ],
                onChanged: enabled ? (pin) => setState(() => _pin = pin) : null,
              ),
        ],
        if (_loading) const LinearProgressIndicator(),
        if (_error case final message?) _Notice(message),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed:
                enabled &&
                    (profile != null ||
                        assigned != null ||
                        role == ProviderRole.chat && effective != null) &&
                    (!router || _pin != null)
                ? () => _run(() async {
                    final route = profile == null
                        ? null
                        : (
                            connectionId: profile.id,
                            model: _model.text.trim(),
                            upstream: _pin,
                          );
                    await c.assignProviderRole(role, route);
                    if (role == ProviderRole.chat &&
                        route == null &&
                        c.configuration != null) {
                      c.configure(null);
                    }
                  })
                : null,
            child: const Text('Save routing'),
          ),
        ),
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
