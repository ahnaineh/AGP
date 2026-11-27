import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import 'desktop_integrations.dart';

class DesktopIntegrationSettings extends StatefulWidget {
  const DesktopIntegrationSettings(this.integrations, {super.key});
  final DesktopIntegrations integrations;

  @override
  State<DesktopIntegrationSettings> createState() =>
      _DesktopIntegrationSettingsState();
}

class _DesktopIntegrationSettingsState
    extends State<DesktopIntegrationSettings> {
  DesktopIntegrations get integrations => widget.integrations;
  bool _busy = false;
  String? _notice;
  String? _error;
  IntegrationDestination? _previewOf;
  List<IntegrationSource> _preview = const [];

  @override
  void initState() {
    super.initState();
    integrations.addListener(_clearRevokedPreview);
  }

  @override
  void dispose() {
    integrations.removeListener(_clearRevokedPreview);
    super.dispose();
  }

  void _clearRevokedPreview() {
    if (_previewOf case final destination?
        when !integrations.allows(destination)) {
      setState(() {
        _previewOf = null;
        _preview = const [];
      });
    }
  }

  Future<void> _run(Future<void> Function() run) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      await run();
    } on IntegrationFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on Exception {
      if (mounted) {
        setState(
          () => _error = 'The integration could not complete this request.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: integrations,
    builder: (context, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Connected apps', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 5),
        const Text(
          'Choose what AGP can access in this session. Every write needs its own review.',
        ),
        const SizedBox(height: 14),
        if (_busy) const LinearProgressIndicator(),
        if (_notice case final notice?) Text(notice),
        if (_error case final error?)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              error,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        for (final provider in IntegrationProvider.values) _provider(provider),
        const Divider(height: 30),
        Text(
          'Custom extensions',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 5),
        const Text(
          'Import a manifest that requests specific Calendar or Slack permissions.',
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: _busy ? null : () => _run(_importZip),
              icon: const Icon(Icons.folder_zip_outlined),
              label: const Text('Import ZIP'),
            ),
            OutlinedButton.icon(
              onPressed: _busy ? null : () => _run(_importGitHub),
              icon: const Icon(Icons.link),
              label: const Text('Import from GitHub'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        for (final extension in integrations.installedExtensions)
          _extension(extension),
      ],
    ),
  );

  Widget _provider(IntegrationProvider provider) {
    final account = integrations.connectedAccount(provider);
    final available = integrations.permissions(provider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: DecoratedBox(
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.secondaryContainer,
              borderRadius: BorderRadius.circular(7),
            ),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Icon(
                provider == IntegrationProvider.calendar
                    ? Icons.calendar_month_outlined
                    : Icons.forum_outlined,
                size: 20,
                color: Theme.of(context).colorScheme.onSecondaryContainer,
              ),
            ),
          ),
          title: Text(
            provider.label,
            style: Theme.of(context).textTheme.titleSmall,
          ),
          subtitle: Text(account ?? 'Disconnected'),
          trailing: OutlinedButton(
            onPressed: _busy
                ? null
                : () => _run(
                    account == null
                        ? () => _connect(provider)
                        : () => _disconnect(provider),
                  ),
            child: Text(account == null ? 'Connect' : 'Disconnect'),
          ),
        ),
        if (account != null && provider == IntegrationProvider.calendar)
          for (final operation in available)
            _access((operation: operation, target: 'primary')),
        if (account != null && provider == IntegrationProvider.slack) ...[
          for (final destination in integrations.grants().where(
            (destination) => destination.operation.provider == provider,
          ))
            _access(destination),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _busy ? null : () => _run(_addChannel),
              icon: const Icon(Icons.add),
              label: const Text('Allow a channel'),
            ),
          ),
        ],
        if (_previewOf case final destination?
            when destination.operation.provider == provider &&
                integrations.allows(destination))
          Padding(
            padding: const EdgeInsets.only(left: 12, bottom: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_preview.isEmpty)
                  const Text('No items with source links in this preview.'),
                for (final source in _preview)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text(
                      source.text,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: source.time == null ? null : Text(source.time!),
                    trailing: IconButton(
                      tooltip: 'Open original',
                      icon: const Icon(Icons.open_in_new),
                      onPressed: _busy
                          ? null
                          : () => _run(() => integrations.openUrl(source.url)),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _access(IntegrationDestination destination) {
    final granted = integrations.allows(destination);
    final label = destination.operation.provider == IntegrationProvider.calendar
        ? destination.operation.label
        : '${destination.operation.label} · ${destination.target}';
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.only(left: 46),
      title: Text(label),
      subtitle: Text(granted ? 'Allowed for this session' : 'Permission off'),
      trailing: Wrap(
        children: [
          if (granted && !destination.operation.writes)
            TextButton(
              onPressed: _busy ? null : () => _run(() => _read(destination)),
              child: const Text('Preview'),
            ),
          TextButton(
            onPressed: _busy
                ? null
                : () => _run(() async {
                    if (granted) {
                      integrations.revoke(destination);
                      if (_previewOf == destination) {
                        setState(() {
                          _previewOf = null;
                          _preview = const [];
                        });
                      }
                    } else {
                      integrations.grant(destination);
                    }
                  }),
            child: Text(granted ? 'Revoke' : 'Allow'),
          ),
        ],
      ),
    );
  }

  Future<void> _connect(IntegrationProvider provider) async {
    final credentials = await showDialog<_Connection>(
      context: context,
      builder: (_) => _ConnectionDialog(provider),
    );
    if (credentials == null || !mounted) return;
    setState(() => _notice = 'Finish authorization in your browser.');
    try {
      await integrations.connect(
        provider: provider,
        clientId: credentials.clientId,
        clientSecret: credentials.secret,
        read: credentials.read,
        write: credentials.write,
      );
    } finally {
      if (mounted) setState(() => _notice = null);
    }
  }

  Future<void> _disconnect(IntegrationProvider provider) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Disconnect ${provider.label}?'),
        content: const Text(
          'AGP will remove its credentials and revoke local access to this app and its extensions.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Disconnect'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final revoked = await integrations.disconnect(provider);
    if (mounted) {
      setState(
        () => _notice = revoked
            ? 'Disconnected. The provider confirmed token revocation.'
            : 'Disconnected from AGP. Check your provider account to finish revoking access.',
      );
    }
  }

  Future<void> _addChannel() async {
    final result = await showDialog<IntegrationDestination>(
      context: context,
      builder: (_) =>
          _ChannelDialog(integrations.permissions(IntegrationProvider.slack)),
    );
    if (result != null && mounted) integrations.grant(result);
  }

  Future<void> _read(IntegrationDestination destination) async {
    final now = DateTime.now();
    final result = switch (destination.operation) {
      IntegrationOperation.calendarRead => await integrations.readCalendar(
        from: now,
        until: now.add(const Duration(days: 14)),
      ),
      IntegrationOperation.slackRead => await integrations.readSlack(
        channel: destination.target,
      ),
      _ => const <IntegrationSource>[],
    };
    if (mounted) {
      setState(() {
        _previewOf = destination;
        _preview = result;
      });
    }
  }

  Future<void> _importZip() async {
    final zip = await openFile(
      acceptedTypeGroups: [
        const XTypeGroup(label: 'Extension ZIP', extensions: ['zip']),
      ],
    );
    if (zip != null && mounted) {
      await _reviewImport(await integrations.inspectZip(File(zip.path)));
    }
  }

  Future<void> _importGitHub() async {
    final url = await showDialog<String>(
      context: context,
      builder: (_) => const _InputDialog(
        title: 'Import from GitHub',
        label: 'Pinned repository URL',
        helper: 'https://github.com/owner/repo/tree/full-commit-sha',
        submit: 'Inspect manifest',
      ),
    );
    if (url == null || !mounted) return;
    final uri = Uri.tryParse(url);
    if (uri == null) {
      throw const IntegrationFailure('Enter a valid GitHub URL.');
    }
    await _reviewImport(await integrations.inspectGitHub(uri));
  }

  Future<void> _reviewImport(IntegrationExtension extension) async {
    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Install ${extension.name}?'),
        scrollable: true,
        content: SizedBox(
          width: 460,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText(extension.origin),
              const SizedBox(height: 12),
              const Text('Requested permissions'),
              for (final request in extension.requests)
                Text('${request.operation.label} · ${request.target}'),
              const SizedBox(height: 12),
              const Text(
                'After installation you can allow each permission separately.',
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Install extension'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) integrations.install(extension);
  }

  Widget _extension(IntegrationExtension extension) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Divider(),
      ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(extension.name),
        subtitle: SelectableText(extension.origin),
        trailing: TextButton(
          onPressed: _busy
              ? null
              : () => _run(
                  () async => integrations.removeExtension(extension.id),
                ),
          child: const Text('Remove'),
        ),
      ),
      for (final permission in extension.requests)
        CheckboxListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: Text('${permission.operation.label} · ${permission.target}'),
          subtitle: integrations.allows(permission)
              ? null
              : const Text('Allow this destination in Connected apps first'),
          value: integrations.allows(permission, extensionId: extension.id),
          onChanged: _busy || !integrations.allows(permission)
              ? null
              : (enabled) => _run(() async {
                  if (enabled == true) {
                    integrations.grant(permission, extensionId: extension.id);
                  } else {
                    integrations.revoke(permission, extensionId: extension.id);
                  }
                }),
        ),
    ],
  );
}

typedef _Connection = ({String clientId, String secret, bool read, bool write});

class _ConnectionDialog extends StatefulWidget {
  const _ConnectionDialog(this.provider);
  final IntegrationProvider provider;

  @override
  State<_ConnectionDialog> createState() => _ConnectionDialogState();
}

class _ConnectionDialogState extends State<_ConnectionDialog> {
  final _id = TextEditingController();
  final _secret = TextEditingController();
  bool _read = true;
  bool _write = false;
  bool get _calendar => widget.provider == IntegrationProvider.calendar;
  @override
  void dispose() {
    _id.dispose();
    _secret.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Connect ${widget.provider.label}'),
    scrollable: true,
    content: SizedBox(
      width: 460,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_calendar)
            const Text(
              'Use credentials from a Google OAuth Desktop app with the Calendar API enabled.',
            )
          else ...[
            const Text(
              'Enable PKCE in your Slack app and add this redirect URL. Slack actions use your workspace account.',
            ),
            const SelectableText(DesktopIntegrations.slackRedirect),
          ],
          const SizedBox(height: 12),
          TextField(
            controller: _id,
            decoration: const InputDecoration(labelText: 'OAuth client ID'),
          ),
          if (_calendar)
            TextField(
              controller: _secret,
              obscureText: true,
              enableSuggestions: false,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: 'Desktop client secret',
              ),
            ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _read,
            onChanged: (value) => setState(() => _read = value!),
            title: Text(
              _calendar ? 'Read primary calendar' : 'Read allowed channels',
            ),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _write,
            onChanged: (value) => setState(() => _write = value!),
            title: Text(
              _calendar ? 'Create reviewed events' : 'Post reviewed messages',
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: !_read && !_write
            ? null
            : () => Navigator.pop(context, (
                clientId: _id.text,
                secret: _secret.text,
                read: _read,
                write: _write,
              )),
        child: const Text('Open browser'),
      ),
    ],
  );
}

class _InputDialog extends StatefulWidget {
  const _InputDialog({
    required this.title,
    required this.label,
    required this.helper,
    required this.submit,
  });
  final String title, label, helper, submit;

  @override
  State<_InputDialog> createState() => _InputDialogState();
}

class _InputDialogState extends State<_InputDialog> {
  final _input = TextEditingController();
  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SizedBox(
      width: 480,
      child: TextField(
        autofocus: true,
        controller: _input,
        decoration: InputDecoration(
          labelText: widget.label,
          hintText: widget.helper,
        ),
        onSubmitted: (_) => Navigator.pop(context, _input.text.trim()),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _input.text.trim()),
        child: Text(widget.submit),
      ),
    ],
  );
}

class _ChannelDialog extends StatefulWidget {
  const _ChannelDialog(this.operations);
  final Set<IntegrationOperation> operations;

  @override
  State<_ChannelDialog> createState() => _ChannelDialogState();
}

class _ChannelDialogState extends State<_ChannelDialog> {
  final _channel = TextEditingController();
  late var _operation = widget.operations.first;
  @override
  void dispose() {
    _channel.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Allow a Slack channel'),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _channel,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'Channel ID',
              hintText: 'C0123456789',
            ),
          ),
          DropdownButton<IntegrationOperation>(
            isExpanded: true,
            value: _operation,
            onChanged: (operation) => setState(() => _operation = operation!),
            items: [
              for (final operation in widget.operations)
                DropdownMenuItem(
                  value: operation,
                  child: Text(operation.label),
                ),
            ],
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, (
          operation: _operation,
          target: _channel.text.trim(),
        )),
        child: const Text('Allow channel'),
      ),
    ],
  );
}
