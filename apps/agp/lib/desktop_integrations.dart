import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'desktop_provider_profiles.dart'
    show KeyringProblem, ProviderKeyring, ProviderKeyringException;
import 'integrations/adapters.dart';
import 'integrations/extensions.dart';
import 'integrations/journal.dart';
import 'integrations/models.dart';
import 'integrations/oauth.dart';
import 'integrations/transport.dart';

export 'integrations/extensions.dart' show IntegrationExtension;
export 'integrations/models.dart'
    show
        CalendarEventAction,
        IntegrationAction,
        IntegrationDestination,
        IntegrationFailure,
        IntegrationOperation,
        IntegrationOutcome,
        IntegrationProvider,
        IntegrationReceipt,
        IntegrationSource,
        SlackMessageAction;
export 'integrations/transport.dart'
    show OpenIntegrationUrl, openIntegrationUrl;

typedef DesktopOAuthClient = ({String clientId, bool write});

DesktopOAuthClient? desktopOAuthClientFromBuild(IntegrationProvider provider) {
  final (clientId, write) = switch (provider) {
    IntegrationProvider.calendar => (
      const String.fromEnvironment('AGP_GOOGLE_DESKTOP_CLIENT_ID'),
      const bool.fromEnvironment('AGP_GOOGLE_DESKTOP_WRITE'),
    ),
    IntegrationProvider.slack => (
      const String.fromEnvironment('AGP_SLACK_DESKTOP_CLIENT_ID'),
      const bool.fromEnvironment('AGP_SLACK_DESKTOP_WRITE'),
    ),
  };
  return clientId.trim().isEmpty
      ? null
      : (clientId: clientId.trim(), write: write);
}

class IntegrationDraft {
  IntegrationDraft._(this._grant, this.operationId, this.action);

  final _Grant _grant;
  final String operationId;
  final IntegrationAction action;
  String get account => _grant.session.label;
  String? get extensionId => _grant.extensionId;
}

class IntegrationApproval {
  IntegrationApproval._(this._draft);
  final IntegrationDraft _draft;
}

typedef _GrantKey = ({IntegrationDestination destination, String? extensionId});

class _Grant {
  _Grant(this.session, this.destination, this.extensionId);
  final ProviderSession session;
  final IntegrationDestination destination;
  final String? extensionId;
}

/// The read/draft surface for an assigned extension. It carries the trusted
/// extension ID so a caller cannot substitute the workspace or another grant.
final class IntegrationAdapter {
  IntegrationAdapter._(this._host, this._extensionId);

  final DesktopIntegrations _host;
  final String? _extensionId;

  Future<List<IntegrationSource>> readCalendar({
    required DateTime from,
    required DateTime until,
    int limit = 10,
  }) => _host.readCalendar(
    from: from,
    until: until,
    limit: limit,
    extensionId: _extensionId,
  );

  Future<List<IntegrationSource>> readSlack({
    required String channel,
    int limit = 5,
  }) => _host.readSlack(
    channel: channel,
    limit: limit,
    extensionId: _extensionId,
  );

  IntegrationDraft draft({
    required String operationId,
    required IntegrationAction action,
  }) => _host.draft(
    operationId: operationId,
    action: action,
    extensionId: _extensionId,
  );
}

/// One host instance per desktop workspace. Route trusted UI and adapters through
/// the same instance. The supplied client, if any, remains caller-owned.
///
/// With a [keyring], connections and grants are remembered: the long-lived
/// token goes to the system keyring and the grants to the workspace store.
/// [restore] reconnects them silently at startup. Without one, they last
/// until the host is disposed.
class DesktopIntegrations extends ChangeNotifier {
  DesktopIntegrations(
    Directory workspace, {
    http.Client? client,
    this.openUrl = openIntegrationUrl,
    this.oauthClient = desktopOAuthClientFromBuild,
    this.keyring,
  }) : _ownedClient = client == null ? http.Client() : null,
       _journal = IntegrationJournal(workspace) {
    final transport = _transport = IntegrationTransport(
      client ?? _ownedClient!,
    );
    _oauth = IntegrationOAuth(transport);
    _adapters = ProviderAdapters(transport);
    _importer = ExtensionImporter(transport);
  }

  static const slackRedirect = IntegrationOAuth.slackRedirect;
  final DesktopOAuthClient? Function(IntegrationProvider) oauthClient;
  final OpenIntegrationUrl openUrl;
  final http.Client? _ownedClient;

  /// Where remembered tokens live. Null keeps connections for this run only.
  final ProviderKeyring? keyring;
  late final IntegrationTransport _transport;
  final IntegrationJournal _journal;
  final _reconnect = <IntegrationProvider, String>{};
  final _notices = <IntegrationProvider, String>{};
  Future<void>? _restoring;
  final _writingSlots = <String>{};

  /// Rotated-token writes still in flight, by slot. Slot removal waits for
  /// them so a late write cannot recreate a forgotten keyring item.
  final _pendingWrites = <String, Future<void>>{};
  late final IntegrationOAuth _oauth;
  late final ProviderAdapters _adapters;
  late final ExtensionImporter _importer;
  final _sessions = <IntegrationProvider, ProviderSession>{};
  final _connecting = <IntegrationProvider>{};
  final _revoking = <IntegrationProvider>{};
  final _grants = <_GrantKey, _Grant>{};
  final _inFlight = <String, Future<IntegrationReceipt>>{};
  bool _closed = false;

  /// Pass this view to upstream features as their assigned read/draft surface.
  IntegrationAdapter adapter({String? extensionId}) {
    _assertOpen();
    return IntegrationAdapter._(this, extensionId);
  }

  String? connectedAccount(IntegrationProvider provider) =>
      _sessions[provider]?.label;

  /// Why a remembered connection did not reconnect at startup.
  String? reconnectReason(IntegrationProvider provider) =>
      _sessions.containsKey(provider) ? null : _reconnect[provider];

  /// Explains a connection that could not be remembered.
  String? rememberNotice(IntegrationProvider provider) =>
      _sessions.containsKey(provider) ? _notices[provider] : null;

  bool get remembers => keyring != null;

  /// Reconnects remembered accounts and their grants without opening a
  /// browser. A refusal leaves the account waiting for Reconnect.
  Future<void> restore() => _restoring ??= _restore().catchError((Object _) {
    // An unreadable store is reported when the user opens Integrations.
  });

  Future<void> _restore() async {
    final keyring = this.keyring;
    if (keyring == null || _closed || !_journal.exists) return;
    await _removeRetiredSlots();
    for (final provider in IntegrationProvider.values) {
      if (_closed || _sessions.containsKey(provider)) continue;
      final account = _journal.account(provider);
      if (account == null || !_connecting.add(provider)) continue;
      try {
        final secret = await keyring.read(account.slot);
        final session = await ProviderSession.restore(
          transport: _transport,
          provider: provider,
          principal: account.principal,
          secret: secret,
          onRotated: (rotated) => _persist(account.slot, rotated),
        );
        if (_closed) return;
        _attach(provider, session, account.slot);
        // The startup refresh may have rotated the token. Keep the new one.
        if (session.toSecret() != secret) {
          await _rewrite(provider, session, account.slot);
          if (_closed) return;
        }
        _restoreGrants(provider, session);
        _reconnect.remove(provider);
      } on IntegrationFailure catch (error) {
        _reconnect[provider] = error.message;
      } on Exception {
        _reconnect[provider] = 'The saved connection could not be restored. Reconnect from Settings.';
      } finally {
        _connecting.remove(provider);
      }
      if (!_closed) notifyListeners();
    }
  }

  void _attach(
    IntegrationProvider provider,
    ProviderSession session,
    String slot,
  ) {
    _sessions[provider] = session;
    session.onCredentialChanged = () =>
        unawaited(_rewrite(provider, session, slot));
  }

  /// Keeps a rotated refresh token. A failed write only means the next
  /// startup asks the user to reconnect.
  Future<void> _rewrite(
    IntegrationProvider provider,
    ProviderSession session,
    String slot,
  ) async {
    final secret = session.toSecret();
    final keyring = this.keyring;
    if (secret == null ||
        keyring == null ||
        _closed ||
        !identical(_sessions[provider], session)) {
      return;
    }
    await _persist(slot, secret);
  }

  /// Writes [secret] to [slot], queued behind earlier writes to that slot so
  /// slot removal can drain them.
  Future<void> _persist(String slot, String secret) async {
    final keyring = this.keyring;
    if (keyring == null || _closed) return;
    final previous = _pendingWrites[slot] ?? Future<void>.value();
    final write = previous.then((_) async {
      try {
        await keyring.write(slot, secret);
      } on Exception {
        // Reconnect at the next startup restores a working token.
      }
    });
    _pendingWrites[slot] = write;
    try {
      await write;
    } finally {
      if (identical(_pendingWrites[slot], write)) _pendingWrites.remove(slot);
    }
  }

  /// Saves the token in the keyring and the account in the workspace store.
  Future<void> _remember(
    IntegrationProvider provider,
    ProviderSession session,
  ) async {
    final keyring = this.keyring;
    if (keyring == null) return;
    final secret = session.toSecret();
    final previous = _journal.account(provider);
    if (previous != null && previous.principal != session.principal) {
      // Grants belong to the account they were given for.
      _journal.removeGrants(provider);
    }
    if (secret == null) {
      _notices[provider] =
          '${provider.label} did not issue a lasting token, so this connection works only until Duo closes.';
      if (previous != null) _journal.removeAccount(provider);
      return;
    }
    final slot = _newSlot();
    // Record the slot first so an interrupted write is still cleaned up.
    _journal.retireSlot(slot);
    _writingSlots.add(slot);
    try {
      await keyring.write(slot, secret);
    } on Exception {
      _writingSlots.remove(slot);
      _notices[provider] =
          'The system keyring is unavailable, so this connection works only until Duo closes. '
          'Check your desktop keyring, then reconnect to remember it.';
      if (previous != null) _journal.removeAccount(provider);
      unawaited(_removeRetiredSlots());
      return;
    }
    _writingSlots.remove(slot);
    // A slot written after close stays retired and is removed next startup.
    if (_closed) return;
    _journal.saveAccount(provider, (slot: slot, principal: session.principal));
    _journal.forgetRetiredSlot(slot);
    _notices.remove(provider);
    session.onCredentialChanged = () =>
        unawaited(_rewrite(provider, session, slot));
    unawaited(_removeRetiredSlots());
  }

  Future<void> _removeRetiredSlots() async {
    final keyring = this.keyring;
    if (keyring == null || _closed) return;
    for (final slot in _journal.retiredSlots) {
      if (_writingSlots.contains(slot)) continue;
      // Let a rotated-token write finish first, or it would recreate the
      // item after removal and leave it with no cleanup reference.
      for (
        var pending = _pendingWrites[slot];
        pending != null;
        pending = _pendingWrites[slot]
      ) {
        await pending;
      }
      if (_closed) return;
      if (IntegrationProvider.values.any(
        (provider) => _journal.account(provider)?.slot == slot,
      )) {
        _journal.forgetRetiredSlot(slot);
        continue;
      }
      try {
        await keyring.remove(slot);
      } on ProviderKeyringException catch (error) {
        // A locked keyring is retried at the next startup.
        if (error.problem != KeyringProblem.missing) continue;
      }
      if (_closed) return;
      _journal.forgetRetiredSlot(slot);
    }
  }

  static String _newSlot() {
    final random = Random.secure();
    return List.generate(
      16,
      (_) => random.nextInt(256),
    ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  }

  /// Reactivates grants given to this same account. Grants given to another
  /// account, or no longer valid, are removed.
  void _restoreGrants(IntegrationProvider provider, ProviderSession session) {
    for (final stored in _journal.grants(provider)) {
      final destination = stored.destination;
      final extensionId = stored.extensionId;
      final valid =
          stored.principal == session.principal &&
          session.permissions.contains(destination.operation) &&
          destination.operation.accepts(destination.target) &&
          (extensionId == null ||
              (allows(destination) &&
                  installedExtensions.any(
                    (item) =>
                        item.id == extensionId &&
                        item.requests.contains(destination),
                  )));
      if (!valid) {
        _journal.removeGrant(destination, extensionId ?? '');
        continue;
      }
      _grants.putIfAbsent((
        destination: destination,
        extensionId: extensionId,
      ), () => _Grant(session, destination, extensionId));
    }
  }

  bool get canClear =>
      _connecting.isEmpty && _revoking.isEmpty && _inFlight.isEmpty;
  int get connectedCount => _sessions.length;
  int get extensionCount => _journal.extensionCount;

  Future<void> disconnectAll() async {
    await Future.wait(
      {..._sessions.keys, ..._reconnect.keys}.toList().map(disconnect),
    );
  }

  Set<IntegrationOperation> permissions(IntegrationProvider provider) =>
      _sessions[provider]?.permissions ?? const {};

  List<IntegrationDestination> grants({String? extensionId}) => [
    for (final key in _grants.keys)
      if (key.extensionId == extensionId) key.destination,
  ];

  bool allows(IntegrationDestination destination, {String? extensionId}) =>
      _grants.containsKey((destination: destination, extensionId: extensionId));

  Future<void> connect({
    required IntegrationProvider provider,
    bool read = true,
    bool write = false,
  }) async {
    _assertOpen();
    final registration = oauthClient(provider);
    if (registration == null || (write && !registration.write)) {
      throw const IntegrationFailure(
        'This build is not provisioned for the requested access.',
      );
    }
    if (_sessions.containsKey(provider) ||
        _revoking.contains(provider) ||
        !_connecting.add(provider)) {
      throw const IntegrationFailure(
        'Finish or disconnect the current connection first.',
      );
    }
    try {
      final session = await _oauth.authorize(
        provider: provider,
        clientId: registration.clientId,
        read: read,
        write: write,
        open: openUrl,
      );
      if (_closed) {
        await session.revoke();
        return;
      }
      _sessions[provider] = session;
      _reconnect.remove(provider);
      await _remember(provider, session);
      if (_closed) return;
      // Reconnecting the same account brings back its saved grants.
      if (keyring != null) _restoreGrants(provider, session);
      notifyListeners();
    } finally {
      _connecting.remove(provider);
    }
  }

  /// Removes local credentials and grants, including remembered ones, before
  /// attempting provider revocation. True means the provider confirmed its
  /// token revocation request.
  Future<bool> disconnect(IntegrationProvider provider) async {
    final remembered = keyring == null ? null : _journal.account(provider);
    var session = _sessions.remove(provider);
    _reconnect.remove(provider);
    _notices.remove(provider);
    if (session != null) {
      _grants.removeWhere((_, grant) => identical(grant.session, session));
    }
    if (keyring != null) _journal.removeAccount(provider);
    if (session == null && remembered != null) {
      // A connection waiting for Reconnect is still revoked at the provider.
      try {
        session = ProviderSession.fromSecret(
          transport: _transport,
          provider: provider,
          secret: await keyring!.read(remembered.slot),
        );
      } on Exception {
        session = null;
      }
    }
    unawaited(_removeRetiredSlots());
    if (session == null) {
      notifyListeners();
      return false;
    }
    _revoking.add(provider);
    notifyListeners();
    try {
      return await session.revoke();
    } on IntegrationFailure {
      return false;
    } finally {
      _revoking.remove(provider);
    }
  }

  /// Consent boundary for the trusted settings UI.
  void grant(IntegrationDestination destination, {String? extensionId}) {
    _assertOpen();
    final session = _sessions[destination.operation.provider];
    if (session == null ||
        !session.permissions.contains(destination.operation) ||
        !destination.operation.accepts(destination.target)) {
      throw const IntegrationFailure(
        'Connect the provider with this permission and choose an exact destination.',
      );
    }
    if (extensionId != null &&
        (!allows(destination) ||
            !installedExtensions.any(
              (item) =>
                  item.id == extensionId && item.requests.contains(destination),
            ))) {
      throw const IntegrationFailure(
        'The extension must request a destination already allowed by the workspace.',
      );
    }
    final key = (destination: destination, extensionId: extensionId);
    _grants.putIfAbsent(key, () => _Grant(session, destination, extensionId));
    if (keyring != null) {
      _journal.addGrant(destination, extensionId, session.principal);
    }
    notifyListeners();
  }

  /// Turning a grant off is remembered.
  void revoke(IntegrationDestination destination, {String? extensionId}) {
    _assertOpen();
    _grants.removeWhere(
      (key, _) =>
          key.destination == destination &&
          (extensionId == null || key.extensionId == extensionId),
    );
    if (keyring != null) _journal.removeGrant(destination, extensionId);
    notifyListeners();
  }

  List<IntegrationExtension> get installedExtensions => _journal.extensions();
  Future<IntegrationExtension> inspectZip(File file) => _importer.fromZip(file);
  Future<IntegrationExtension> inspectGitHub(Uri pinnedRepo) =>
      _importer.fromGitHub(pinnedRepo);

  /// Install a previously inspected manifest. An installation grants no access.
  void install(IntegrationExtension extension) {
    _assertOpen();
    if (installedExtensions.any((item) => item.id == extension.id)) {
      throw const IntegrationFailure(
        'Remove the installed extension before importing that ID again.',
      );
    }
    _journal.install(extension);
    notifyListeners();
  }

  void removeExtension(String id) {
    _assertOpen();
    _journal.remove(id);
    _journal.removeExtensionGrants(id);
    _grants.removeWhere((key, _) => key.extensionId == id);
    notifyListeners();
  }

  Future<List<IntegrationSource>> readCalendar({
    required DateTime from,
    required DateTime until,
    int limit = 10,
    String? extensionId,
  }) async {
    if (!until.isAfter(from) ||
        until.difference(from) > const Duration(days: 90)) {
      throw const IntegrationFailure('Choose a Calendar range up to 90 days.');
    }
    const destination = (
      operation: IntegrationOperation.calendarRead,
      target: 'primary',
    );
    final grant = _resolve(destination, extensionId);
    final token = await grant.session.token(destination.operation);
    _check(grant);
    final results = await _adapters.readCalendar(
      token,
      from,
      until,
      limit.clamp(1, 25),
    );
    _check(grant);
    return results;
  }

  Future<List<IntegrationSource>> readSlack({
    required String channel,
    int limit = 5,
    String? extensionId,
  }) async {
    final destination = (
      operation: IntegrationOperation.slackRead,
      target: channel,
    );
    final grant = _resolve(destination, extensionId);
    final token = await grant.session.token(destination.operation);
    _check(grant);
    final results = await _adapters.readSlack(
      token,
      channel,
      limit.clamp(1, 10),
      () => _check(grant),
    );
    _check(grant);
    return results;
  }

  IntegrationDraft draft({
    required String operationId,
    required IntegrationAction action,
    String? extensionId,
  }) {
    if (!_isOperationId(operationId)) {
      throw const IntegrationFailure(
        'This action needs a stable operation ID.',
      );
    }
    return IntegrationDraft._(
      _resolve((
        operation: action.operation,
        target: action.target,
      ), extensionId),
      operationId,
      action,
    );
  }

  /// A Calendar retry can only recover the original event.
  bool isCalendarRetry(IntegrationDraft draft) =>
      draft.action is CalendarEventAction &&
      _journal.hasClaim(_hash(draft.operationId));

  /// Trusted UI only. Call after explicit confirmation of this exact draft.
  IntegrationApproval approve(IntegrationDraft draft) {
    _check(draft._grant);
    return IntegrationApproval._(draft);
  }

  Future<IntegrationReceipt> execute(IntegrationApproval approval) async {
    final draft = approval._draft;
    _check(draft._grant);
    final key = _hash(draft.operationId);
    final fingerprint = _hash(
      jsonEncode([
        draft.action.operation.name,
        draft.action.target,
        draft.action.toJson(),
        draft._grant.session.principal,
        draft.extensionId,
      ]),
    );
    // Include the reviewed payload so conflicting uses of the same key never
    // share another action's receipt.
    final pendingKey = '$key/$fingerprint';
    final pending = _inFlight.putIfAbsent(
      pendingKey,
      () => _execute(draft, key, fingerprint),
    );
    try {
      final result = await pending;
      return _isActive(draft._grant)
          ? result
          : IntegrationReceipt(outcome: result.outcome);
    } finally {
      if (identical(_inFlight[pendingKey], pending)) {
        _inFlight.remove(pendingKey);
      }
    }
  }

  Future<IntegrationReceipt> _execute(
    IntegrationDraft draft,
    String key,
    String fingerprint,
  ) async {
    final action = draft.action;
    final grant = draft._grant;
    final session = grant.session;
    final token = await session.token(action.operation);
    _check(grant);
    final eventId = 'agp${_hash('$key/$fingerprint')}';
    final first = _journal.claim(key, fingerprint);
    RemoteAction? remote;
    if (!first) {
      final entry = _journal.entry(key);
      if (entry['fingerprint'] != fingerprint) {
        throw const IntegrationFailure(
          'This action ID already belongs to a different approved request.',
        );
      }
      if (entry['remote_id'] case final String id) {
        remote = (
          id: id,
          url: providerLink(action.operation.provider, entry['source_url']),
        );
      }
    }
    if (remote == null) {
      try {
        if (first) {
          remote = await _adapters.send(token, action, eventId);
        } else if (action is CalendarEventAction) {
          remote = await _adapters.recoverCalendar(token, eventId);
        }
      } on IntegrationFailure {
        // The provider may have applied the write before reporting failure.
        // The durable claim prevents another dispatch after an uncertain result.
      }
      if (_closed || remote == null) {
        return const IntegrationReceipt(outcome: IntegrationOutcome.uncertain);
      }
      _journal.record(key, remote.id, remote.url);
    }
    if (!_isActive(grant)) {
      return const IntegrationReceipt(outcome: IntegrationOutcome.sent);
    }
    if (remote.url == null && action is SlackMessageAction) {
      Uri? url;
      try {
        url = await _adapters.slackLink(token, action.target, remote.id);
      } on IntegrationFailure {
        // An acknowledged message remains sent even if link lookup fails.
      }
      if (url != null && _isActive(grant)) {
        _journal.record(key, remote.id, url);
        remote = (id: remote.id, url: url);
      }
    }
    return IntegrationReceipt(
      outcome: IntegrationOutcome.sent,
      remoteId: remote.id,
      sourceUrl: remote.url,
    );
  }

  static String _hash(String value) =>
      sha256.convert(utf8.encode(value)).toString();

  _Grant _resolve(IntegrationDestination destination, String? extensionId) {
    _assertOpen();
    final grant = _grants[(destination: destination, extensionId: extensionId)];
    if (grant != null) return grant;
    throw IntegrationFailure(
      'Allow ${destination.operation.label.toLowerCase()} for ${destination.target} in Settings → Integrations.',
    );
  }

  void _check(_Grant grant) {
    _assertOpen();
    if (!_isActive(grant)) {
      throw const IntegrationFailure(
        'The permission changed. Open a new review after authorizing this destination.',
      );
    }
  }

  bool _isActive(_Grant grant) =>
      !_closed &&
      identical(
        _grants[(
          destination: grant.destination,
          extensionId: grant.extensionId,
        )],
        grant,
      );

  void _assertOpen() {
    if (_closed) {
      throw const IntegrationFailure('The integration workspace is closed.');
    }
  }

  @override
  void dispose() {
    _closed = true;
    _grants.clear();
    _sessions.clear();
    _ownedClient?.close();
    _journal.close();
    super.dispose();
  }
}

bool _isAsciiAlphanumeric(int code) =>
    (code >= 0x30 && code <= 0x39) ||
    (code >= 0x41 && code <= 0x5a) ||
    (code >= 0x61 && code <= 0x7a);

bool _isOperationId(String value) {
  if (value.isEmpty || value.length > 256) return false;
  for (var i = 0; i < value.length; i++) {
    if (!_isAsciiAlphanumeric(value.codeUnitAt(i)) &&
        !'._:/-'.contains(value[i])) {
      return false;
    }
  }
  return true;
}
