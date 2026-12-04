import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:agp_agent/agp_agent.dart' show LiveProvider, ProviderCredential;
import 'package:path/path.dart' as p;

import 'desktop_provider_profiles.dart';

/// A consent saved for one exact provider route and credential.
///
/// The file holds the route and a keyed proof of the credential, never the
/// key. A consent given for one key does not carry over to another key.
typedef RouteConsent = ({
  ProviderRoute route,
  LiveProvider provider,
  bool inherited,
  String nonce,
  String proof,
  Map<String, Object?> extra,
});

enum RouteConsentState {
  /// The route and credential match. The consent applies.
  active,

  /// The route matches but its connection is not connected yet.
  waiting,

  /// The route or credential changed. The consent no longer applies.
  stale,
}

/// Binds a saved consent to a credential without storing the key.
String routeConsentProof(ProviderCredential credential, String nonce) =>
    credential.backgroundSynthesisProof(nonce);

RouteConsentState routeConsentState(
  RouteConsent saved, {
  required ProviderRoute? route,
  required bool inherited,
  required SessionProvider? config,
}) {
  if (saved.route != route || saved.inherited != inherited) {
    return RouteConsentState.stale;
  }
  if (config == null) return RouteConsentState.waiting;
  if (config.provider != saved.provider ||
      routeConsentProof(config.credential, saved.nonce) != saved.proof) {
    return RouteConsentState.stale;
  }
  return RouteConsentState.active;
}

/// Records a second route a consent also covers, such as the memory model
/// that learns from chat under personal memory sharing. The proof is null
/// when that route was not connected when the consent was given.
Map<String, Object?> routeBinding(
  ProviderRoute route,
  SessionProvider? config, {
  required bool inherited,
}) {
  final random = Random.secure();
  final nonce = base64Url.encode(List.generate(32, (_) => random.nextInt(256)));
  return {
    'connection': route.connectionId,
    'model': route.model,
    'upstream': route.upstream,
    'inherited': inherited,
    'nonce': nonce,
    'proof': config == null
        ? null
        : routeConsentProof(config.credential, nonce),
  };
}

/// Whether a [routeBinding] still matches. A route that is not connected now
/// waits; a changed route, or a key the consent was not given for, is stale.
RouteConsentState routeBindingState(
  Object? binding, {
  required ProviderRoute? route,
  required bool inherited,
  required SessionProvider? config,
}) {
  if (binding is! Map ||
      route == null ||
      binding['connection'] != route.connectionId ||
      binding['model'] != route.model ||
      binding['upstream'] != route.upstream ||
      binding['inherited'] != inherited) {
    return RouteConsentState.stale;
  }
  if (config == null) return RouteConsentState.waiting;
  final nonce = binding['nonce'];
  return nonce is String &&
          binding['proof'] == routeConsentProof(config.credential, nonce)
      ? RouteConsentState.active
      : RouteConsentState.stale;
}

/// One small settings file per consent, so each data reset category can
/// remove exactly the consents it covers.
final class RouteConsentFile {
  RouteConsentFile(Directory workspace, this.name)
    : _file = File(p.join(workspace.path, name));

  final String name;
  final File _file;
  RouteConsent? _cached;
  bool _loaded = false;

  RouteConsent? read() {
    if (_loaded) return _cached;
    _loaded = true;
    try {
      if (!_file.existsSync() || _file.lengthSync() > 4096) return null;
      final data = jsonDecode(_file.readAsStringSync());
      if (data case {
        'version': 1,
        'connection': final String connection,
        'model': final String model,
        'upstream': final String? upstream,
        'provider': final String provider,
        'inherited': final bool inherited,
        'nonce': final String nonce,
        'proof': final String proof,
      }) {
        return _cached = (
          route: (connectionId: connection, model: model, upstream: upstream),
          provider: LiveProvider.values.byName(provider),
          inherited: inherited,
          nonce: nonce,
          proof: proof,
          extra: Map<String, Object?>.unmodifiable(
            (data['extra'] as Map?)?.cast<String, Object?>() ?? const {},
          ),
        );
      }
    } on Object {
      // An unreadable consent is treated as no consent.
    }
    return null;
  }

  void write(
    ProviderRoute route,
    SessionProvider config, {
    bool inherited = false,
    Map<String, Object?> extra = const {},
  }) {
    final random = Random.secure();
    final nonce = base64Url.encode(
      List.generate(32, (_) => random.nextInt(256)),
    );
    final proof = routeConsentProof(config.credential, nonce);
    final temporary = File('${_file.path}.tmp');
    temporary.writeAsStringSync(
      jsonEncode({
        'version': 1,
        'connection': route.connectionId,
        'model': route.model,
        'upstream': route.upstream,
        'provider': config.provider.name,
        'inherited': inherited,
        'nonce': nonce,
        'proof': proof,
        'extra': extra,
      }),
      flush: true,
    );
    temporary.renameSync(_file.path);
    _loaded = true;
    _cached = (
      route: route,
      provider: config.provider,
      inherited: inherited,
      nonce: nonce,
      proof: proof,
      extra: Map.unmodifiable(extra),
    );
  }

  void clear() {
    _loaded = true;
    _cached = null;
    // Turning a consent off must reach disk, so a failure is reported.
    if (_file.existsSync()) _file.deleteSync();
  }
}
