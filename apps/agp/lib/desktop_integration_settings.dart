import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import 'desktop_integrations.dart';
import 'ui/theme/agp_theme_tokens.dart';
import 'ui/duo/duo_loader.dart';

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
    builder: (context, _) {
      final tokens = AgpThemeTokens.of(context);
      final theme = Theme.of(context);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Material(
            color: tokens.surfaceElevated,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(tokens.radiusLg),
              side: BorderSide(color: tokens.borderSubtle),
            ),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: tokens.cardPadding,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Connected apps',
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: tokens.textPrimary,
                    ),
                  ),
                  SizedBox(height: tokens.spaceXs),
                  Text(
                    'Choose what Duo can access. Connections and permissions are remembered after restart until you turn them off or disconnect. Every write needs its own review.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.textSecondary,
                    ),
                  ),
                  SizedBox(height: tokens.spaceMd),
                  if (_busy)
                    Padding(
                      padding: EdgeInsets.only(bottom: tokens.spaceSm),
                      child: const DuoLoader.inline(),
                    ),
                  if (_notice case final notice?)
                    Padding(
                      padding: EdgeInsets.only(bottom: tokens.spaceSm),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: tokens.infoSoft,
                          borderRadius: BorderRadius.circular(tokens.radiusMd),
                          border: Border.all(
                            color: tokens.info.withValues(alpha: 0.3),
                          ),
                        ),
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: tokens.spaceMd,
                            vertical: tokens.spaceSm,
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                Icons.info_outline,
                                size: 16,
                                color: tokens.info,
                              ),
                              SizedBox(width: tokens.spaceSm),
                              Expanded(
                                child: Text(
                                  notice,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: tokens.info,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  if (_error case final error?)
                    Padding(
                      padding: EdgeInsets.only(bottom: tokens.spaceSm),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: tokens.dangerSoft,
                          borderRadius: BorderRadius.circular(tokens.radiusMd),
                          border: Border.all(
                            color: tokens.danger.withValues(alpha: 0.35),
                          ),
                        ),
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: tokens.spaceMd,
                            vertical: tokens.spaceSm,
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                Icons.error_outline,
                                size: 16,
                                color: tokens.danger,
                              ),
                              SizedBox(width: tokens.spaceSm),
                              Expanded(
                                child: Text(
                                  error,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: tokens.danger,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  for (final provider in IntegrationProvider.values)
                    _provider(context, provider),
                ],
              ),
            ),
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
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Custom extensions',
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: tokens.textPrimary,
                    ),
                  ),
                  SizedBox(height: tokens.spaceXs),
                  Text(
                    'Import a manifest that requests specific Calendar or Slack permissions.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.textSecondary,
                    ),
                  ),
                  SizedBox(height: tokens.spaceMd),
                  Wrap(
                    spacing: tokens.spaceSm,
                    runSpacing: tokens.spaceSm,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _busy ? null : () => _run(_importZip),
                        icon: const Icon(Icons.folder_zip_outlined, size: 17),
                        label: const Text('Import ZIP'),
                      ),
                      OutlinedButton.icon(
                        onPressed: _busy ? null : () => _run(_importGitHub),
                        icon: const Icon(Icons.link, size: 17),
                        label: const Text('Import from GitHub'),
                      ),
                    ],
                  ),
                  SizedBox(height: tokens.spaceSm),
                  for (final extension in integrations.installedExtensions)
                    _extension(context, extension),
                ],
              ),
            ),
          ),
        ],
      );
    },
  );

  Widget _provider(BuildContext context, IntegrationProvider provider) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final account = integrations.connectedAccount(provider);
    final available = integrations.permissions(provider);
    final registration = integrations.oauthClient(provider);
    final reconnect = integrations.reconnectReason(provider);
    final connectLabel = reconnect == null
        ? 'Connect in browser'
        : 'Reconnect in browser';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Divider(height: tokens.spaceLg, color: tokens.borderSubtle),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: DecoratedBox(
            decoration: BoxDecoration(
              color: account != null ? tokens.accentSoft : tokens.surfaceSubtle,
              borderRadius: BorderRadius.circular(tokens.radiusSm),
              border: Border.all(color: tokens.borderSubtle),
            ),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Icon(
                provider == IntegrationProvider.calendar
                    ? Icons.calendar_month_outlined
                    : Icons.forum_outlined,
                size: 20,
                color: account != null ? tokens.accent : tokens.textSecondary,
              ),
            ),
          ),
          title: Text(
            provider.label,
            style: theme.textTheme.titleSmall?.copyWith(
              color: tokens.textPrimary,
            ),
          ),
          subtitle: Text(
            account ??
                (reconnect != null
                    ? 'Reconnect needed · $reconnect'
                    : registration != null
                    ? 'Sign in with your browser'
                    : 'Unavailable in this build'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: account != null
                  ? tokens.success
                  : reconnect != null
                  ? tokens.warning
                  : tokens.textMuted,
            ),
          ),
          trailing: account == null && registration?.write == true
              ? PopupMenuButton<bool>(
                  tooltip: connectLabel,
                  enabled: !_busy,
                  onSelected: (write) =>
                      _run(() => _connect(provider, write: write)),
                  itemBuilder: (_) => const [
                    PopupMenuItem(
                      value: false,
                      child: Text('Connect with read access'),
                    ),
                    PopupMenuItem(
                      value: true,
                      child: Text(
                        'Connect with read and reviewed write access',
                      ),
                    ),
                  ],
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: tokens.surfaceSubtle,
                      borderRadius: BorderRadius.circular(tokens.radiusMd),
                      border: Border.all(color: tokens.borderSubtle),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: Text(
                        connectLabel,
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: _busy ? tokens.textMuted : tokens.textPrimary,
                        ),
                      ),
                    ),
                  ),
                )
              : OutlinedButton(
                  onPressed: _busy || registration == null && account == null
                      ? null
                      : () => _run(
                          account == null
                              ? () => _connect(provider)
                              : () => _disconnect(provider),
                        ),
                  child: Text(account == null ? connectLabel : 'Disconnect'),
                ),
        ),
        if (account == null && reconnect != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: _busy ? null : () => _run(() => _disconnect(provider)),
              child: const Text('Disconnect and forget'),
            ),
          ),
        if (integrations.rememberNotice(provider) case final notice?)
          Padding(
            padding: EdgeInsets.only(bottom: tokens.spaceSm),
            child: Text(
              notice,
              style: theme.textTheme.bodySmall?.copyWith(color: tokens.warning),
            ),
          ),
        if (account != null && provider == IntegrationProvider.calendar)
          for (final operation in available)
            _access(context, (operation: operation, target: 'primary')),
        if (account != null && provider == IntegrationProvider.slack) ...[
          for (final destination in integrations.grants().where(
            (destination) => destination.operation.provider == provider,
          ))
            _access(context, destination),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _busy ? null : () => _run(_addChannel),
              icon: const Icon(Icons.add, size: 17),
              label: const Text('Allow a channel'),
            ),
          ),
        ],
        if (_previewOf case final destination?
            when destination.operation.provider == provider &&
                integrations.allows(destination))
          Padding(
            padding: EdgeInsets.only(
              top: tokens.spaceXs,
              bottom: tokens.spaceSm,
            ),
            child: Material(
              color: tokens.surfaceSubtle,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(tokens.radiusMd),
                side: BorderSide(color: tokens.borderSubtle),
              ),
              clipBehavior: Clip.antiAlias,
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: tokens.spaceMd,
                  vertical: tokens.spaceSm,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_preview.isEmpty)
                      Text(
                        'No items with source links in this preview.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: tokens.textMuted,
                        ),
                      ),
                    for (final source in _preview)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        title: Text(
                          source.text,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: tokens.textPrimary,
                          ),
                        ),
                        subtitle: source.time == null
                            ? null
                            : Text(
                                source.time!,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: tokens.textMuted,
                                ),
                              ),
                        trailing: IconButton(
                          tooltip: 'Open original',
                          icon: const Icon(Icons.open_in_new, size: 17),
                          onPressed: _busy
                              ? null
                              : () => _run(
                                  () => integrations.openUrl(source.url),
                                ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _access(BuildContext context, IntegrationDestination destination) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    final granted = integrations.allows(destination);
    final label = destination.operation.provider == IntegrationProvider.calendar
        ? destination.operation.label
        : '${destination.operation.label} · ${destination.target}';
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.only(left: 46),
      title: Text(
        label,
        style: theme.textTheme.bodyMedium?.copyWith(color: tokens.textPrimary),
      ),
      subtitle: Text(
        granted ? 'Allowed · remembered' : 'Permission off',
        style: theme.textTheme.labelSmall?.copyWith(
          color: granted ? tokens.success : tokens.textMuted,
        ),
      ),
      trailing: Wrap(
        spacing: 4,
        children: [
          if (granted && !destination.operation.writes)
            TextButton(
              onPressed: _busy ? null : () => _run(() => _read(destination)),
              child: const Text('Preview'),
            ),
          TextButton(
            style: granted
                ? TextButton.styleFrom(foregroundColor: tokens.danger)
                : null,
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

  Future<void> _connect(
    IntegrationProvider provider, {
    bool write = false,
  }) async {
    setState(() => _notice = 'Finish authorization in your browser.');
    try {
      await integrations.connect(provider: provider, write: write);
    } finally {
      if (mounted) setState(() => _notice = null);
    }
  }

  Future<void> _disconnect(IntegrationProvider provider) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        final tokens = AgpThemeTokens.of(context);
        return AlertDialog(
          title: Text('Disconnect ${provider.label}?'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Text(
              'AGP will remove its credentials and revoke local access to this app and its extensions.',
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: tokens.textSecondary),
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
              child: const Text('Disconnect'),
            ),
          ],
        );
      },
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
      builder: (context) {
        final tokens = AgpThemeTokens.of(context);
        final theme = Theme.of(context);
        return AlertDialog(
          title: Text('Install ${extension.name}?'),
          scrollable: true,
          content: SizedBox(
            width: 460,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: tokens.surfaceSubtle,
                    borderRadius: BorderRadius.circular(tokens.radiusMd),
                    border: Border.all(color: tokens.borderSubtle),
                  ),
                  child: Padding(
                    padding: EdgeInsets.all(tokens.spaceMd),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SelectableText(
                          extension.origin,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: tokens.textSecondary,
                          ),
                        ),
                        SizedBox(height: tokens.spaceMd),
                        Text(
                          'Requested permissions',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: tokens.textMuted,
                          ),
                        ),
                        SizedBox(height: tokens.spaceXs),
                        for (final request in extension.requests)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 3),
                            child: Text(
                              '${request.operation.label} · ${request.target}',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: tokens.textPrimary,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                SizedBox(height: tokens.spaceMd),
                Text(
                  'After installation you can allow each permission separately.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: tokens.textSecondary,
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
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Install extension'),
            ),
          ],
        );
      },
    );
    if (confirmed == true && mounted) integrations.install(extension);
  }

  Widget _extension(BuildContext context, IntegrationExtension extension) {
    final tokens = AgpThemeTokens.of(context);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Divider(height: tokens.spaceLg, color: tokens.borderSubtle),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(
            extension.name,
            style: theme.textTheme.titleSmall?.copyWith(
              color: tokens.textPrimary,
            ),
          ),
          subtitle: SelectableText(
            extension.origin,
            style: theme.textTheme.bodySmall?.copyWith(
              color: tokens.textSecondary,
            ),
          ),
          trailing: TextButton(
            style: TextButton.styleFrom(foregroundColor: tokens.danger),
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
            title: Text(
              '${permission.operation.label} · ${permission.target}',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: tokens.textPrimary,
              ),
            ),
            subtitle: integrations.allows(permission)
                ? null
                : Text(
                    'Allow this destination in Connected apps first',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: tokens.textMuted,
                    ),
                  ),
            value: integrations.allows(permission, extensionId: extension.id),
            onChanged: _busy || !integrations.allows(permission)
                ? null
                : (enabled) => _run(() async {
                    if (enabled == true) {
                      integrations.grant(permission, extensionId: extension.id);
                    } else {
                      integrations.revoke(
                        permission,
                        extensionId: extension.id,
                      );
                    }
                  }),
          ),
      ],
    );
  }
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
  Widget build(BuildContext context) {
    final tokens = AgpThemeTokens.of(context);
    return AlertDialog(
      title: const Text('Allow a Slack channel'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _channel,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Channel ID',
                hintText: 'C0123456789',
              ),
            ),
            SizedBox(height: tokens.spaceMd),
            InputDecorator(
              decoration: const InputDecoration(
                labelText: 'Permission',
                contentPadding: EdgeInsets.symmetric(horizontal: 12),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<IntegrationOperation>(
                  isExpanded: true,
                  value: _operation,
                  onChanged: (operation) =>
                      setState(() => _operation = operation!),
                  items: [
                    for (final operation in widget.operations)
                      DropdownMenuItem(
                        value: operation,
                        child: Text(operation.label),
                      ),
                  ],
                ),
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
          onPressed: () => Navigator.pop(context, (
            operation: _operation,
            target: _channel.text.trim(),
          )),
          child: const Text('Allow channel'),
        ),
      ],
    );
  }
}
