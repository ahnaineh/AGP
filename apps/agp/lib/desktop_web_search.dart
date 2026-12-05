import 'dart:convert';
import 'dart:io';

import 'package:agp_agent/agp_agent.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'desktop_provider_profiles.dart'
    show
        ProviderKeyring,
        ProviderKeyringException,
        isProviderKeySlot,
        newProviderKeySlot;
import 'desktop_usage.dart';

/// Whether the chat may search the web.
enum WebSearchMode {
  /// The search tool is not offered.
  disabled('Disabled'),

  /// Each search shows its exact query and waits for Approve.
  ask('Ask first'),

  /// Searches run at once; the chat shows a receipt with the query.
  allowed('Allowed');

  const WebSearchMode(this.label);
  final String label;
}

/// The web search services Duo can use. Add a service here, with its
/// [WebSearchProvider] and the [LiveProvider] its usage is recorded under.
enum WebSearchService {
  tavily(
    label: 'Tavily',
    keyHint: 'tvly-…',
    signUp: 'https://app.tavily.com',
    ledger: LiveProvider.tavily,
    ledgerModel: 'basic-search',
  );

  const WebSearchService({
    required this.label,
    required this.keyHint,
    required this.signUp,
    required this.ledger,
    required this.ledgerModel,
  });

  final String label, keyHint, signUp;
  final LiveProvider ledger;
  final String ledgerModel;

  WebSearchProvider create(String key, {http.Client? client}) => switch (this) {
    WebSearchService.tavily => TavilySearch(key, client: client),
  };
}

/// Keyring slots holding web search keys, for a data reset.
Set<String> webSearchKeySlots(Directory workspace) {
  try {
    final file = File(p.join(workspace.path, DesktopWebSearch.fileName));
    if (!file.existsSync()) return const {};
    final decoded = jsonDecode(file.readAsStringSync());
    return {
      if (decoded case {'slot': final String slot} when isProviderKeySlot(slot))
        slot,
    };
  } on Object {
    return const {};
  }
}

/// The "Web search" setting and its service key.
///
/// The mode, service and keyring slot are kept in `web-search.json`; the key
/// itself goes to the system keyring like model provider keys. When the
/// keyring cannot store it, the key works until Duo closes.
class DesktopWebSearch extends ChangeNotifier {
  DesktopWebSearch(Directory workspace, {this.keyring, this.client})
    : _file = File(p.join(workspace.path, fileName)) {
    _load();
  }

  static const fileName = 'web-search.json';
  final File _file;
  final ProviderKeyring? keyring;

  /// Used for searches when given (tests); otherwise one per search.
  final http.Client? client;

  var _mode = WebSearchMode.ask;
  var _service = WebSearchService.tavily;
  String? _slot;
  String? _sessionKey;
  bool _closed = false;

  /// Why the key could not be remembered or read, when that happened.
  String? notice;

  WebSearchMode get mode => _mode;
  WebSearchService get service => _service;

  /// Whether a key is saved (in the keyring or for this session).
  bool get hasKey => _slot != null || _sessionKey != null;

  /// The key works only until Duo closes: the keyring could not store it.
  bool get keyForSessionOnly => _sessionKey != null && _slot == null;

  /// Whether the chat offers web search: not Disabled, and a key is saved.
  bool get active => _mode != WebSearchMode.disabled && hasKey;

  void _load() {
    try {
      if (!_file.existsSync()) return;
      final decoded = jsonDecode(_file.readAsStringSync());
      if (decoded is! Map) return;
      _mode = WebSearchMode.values.firstWhere(
        (m) => m.name == decoded['mode'],
        orElse: () => WebSearchMode.ask,
      );
      _service = WebSearchService.values.firstWhere(
        (s) => s.name == decoded['service'],
        orElse: () => WebSearchService.tavily,
      );
      _slot = switch (decoded['slot']) {
        final String slot when isProviderKeySlot(slot) => slot,
        _ => null,
      };
    } on Object {
      // An unreadable file falls back to Ask first with no key.
      _mode = WebSearchMode.ask;
      _slot = null;
    }
  }

  /// Saves run one at a time in the order made, so the last one wins.
  Future<void> _saving = Future.value();

  Future<void> _persist() {
    final content = jsonEncode({
      'version': 1,
      'mode': _mode.name,
      'service': _service.name,
      'slot': ?_slot,
    });
    return _saving = _saving.catchError((Object _) {}).then((_) async {
      final tmp = File('${_file.path}.tmp');
      await tmp.writeAsString(content);
      await tmp.rename(_file.path);
    });
  }

  Future<void> setMode(WebSearchMode mode) {
    if (_closed || mode == _mode) return _saving;
    _mode = mode;
    notifyListeners();
    return _persist();
  }

  /// Saves [key] in the system keyring, replacing any earlier key.
  Future<void> saveKey(String key) async {
    final value = key.trim();
    if (value.isEmpty || value.length > 512 || value.contains(_space)) {
      throw const FormatException('Paste the API key without spaces.');
    }
    if (_closed) return;
    await _removeSlot();
    _sessionKey = null;
    notice = null;
    final keyring = this.keyring;
    if (keyring != null) {
      // The native keyring accepts only provider-style slots.
      final slot = newProviderKeySlot();
      try {
        await keyring.write(slot, value);
        _slot = slot;
      } on ProviderKeyringException {
        notice =
            'The system keyring is unavailable, so this key works only until '
            'Duo closes.';
      }
    }
    if (_slot == null) _sessionKey = value;
    await _persist();
    if (!_closed) notifyListeners();
  }

  Future<void> removeKey() async {
    await _removeSlot();
    _sessionKey = null;
    notice = null;
    await _persist();
    if (!_closed) notifyListeners();
  }

  Future<void> _removeSlot() async {
    final slot = _slot;
    _slot = null;
    if (slot == null) return;
    try {
      await keyring?.remove(slot);
    } on ProviderKeyringException {
      // A leftover keyring item holds no usable reference.
    }
  }

  /// The search tool for one chat turn, or null when web search is off or
  /// has no usable key. Searches are recorded in [ledger].
  Future<WebSearchAccess?> accessFor({
    DesktopUsage? ledger,
    http.Client? client,
  }) async {
    client ??= this.client;
    if (!active) return null;
    String? key = _sessionKey;
    if (key == null) {
      try {
        key = await keyring?.read(_slot!);
      } on ProviderKeyringException catch (e) {
        notice = e.message;
        if (!_closed) notifyListeners();
        return null;
      }
    }
    if (key == null) return null;
    final provider = _service.create(key, client: client);
    return WebSearchAccess(
      provider: ledger == null
          ? provider
          : MeteredWebSearch(provider, ledger, _service),
      askFirst: _mode == WebSearchMode.ask,
    );
  }

  static final _space = RegExp(r'\s');

  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }
}

/// Records every search in the usage ledger: credits, and an estimated cost
/// from the service's per-credit rate.
class MeteredWebSearch implements WebSearchProvider {
  MeteredWebSearch(this.inner, this.ledger, this.service);
  final WebSearchProvider inner;
  final DesktopUsage ledger;
  final WebSearchService service;

  @override
  String get id => inner.id;

  @override
  String get name => inner.name;

  @override
  Future<WebSearchResponse> search(String query, {int maxResults = 5}) async {
    final complete = ledger.begin(
      service.ledger,
      service.ledgerModel,
      UsageFeature.webSearch,
    );
    try {
      final response = await inner.search(query, maxResults: maxResults);
      complete?.call(true, ProviderUsage(searchCredits: response.credits));
      return response;
    } on WebSearchException catch (e) {
      complete?.call(
        false,
        e.charged
            ? const ProviderUsage(unconfirmedCharge: true)
            : const ProviderUsage(),
      );
      rethrow;
    } catch (_) {
      complete?.call(false, const ProviderUsage());
      rethrow;
    }
  }
}
