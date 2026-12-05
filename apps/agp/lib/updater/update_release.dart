import 'dart:convert';
import 'dart:ffi' show Abi;

import 'app_version.dart';

/// The GitHub repository Duo's releases come from.
const String updateRepository = 'ahnaineh/AGP';

/// Release asset names written by `.github/workflows/release.yml`.
const String updateManifestAsset = 'latest.json';
const String updateChecksumsAsset = 'SHA256SUMS';

/// A build target that has a release asset.
enum UpdatePlatform {
  windowsX64('windows-x64', 'duo-windows-x64.zip', 'agp.exe'),
  linuxX64('linux-x64', 'duo-linux-x64.tar.gz', 'agp');

  const UpdatePlatform(this.key, this.assetName, this.executableName);

  /// The key in latest.json's `assets` map.
  final String key;

  /// The asset name used when a release has no latest.json.
  final String assetName;

  /// The app binary at the root of the archive.
  final String executableName;

  /// The platform this binary was built for, or null when releases don't
  /// cover it (macOS, ARM Linux).
  static UpdatePlatform? get current => switch (Abi.current()) {
    // Windows on ARM runs the x64 build under emulation.
    Abi.windowsX64 || Abi.windowsArm64 => UpdatePlatform.windowsX64,
    Abi.linuxX64 => UpdatePlatform.linuxX64,
    _ => null,
  };
}

enum UpdateFailureKind { offline, rateLimited, unavailable, invalid, checksum }

/// A failed check, download or install, with a short message for people.
final class UpdateFailure implements Exception {
  const UpdateFailure(this.kind, this.message);

  final UpdateFailureKind kind;
  final String message;

  @override
  String toString() => message;
}

/// One downloadable file of a release.
final class UpdateAsset {
  const UpdateAsset({
    required this.name,
    required this.url,
    this.sha256,
    this.size,
  });

  final String name;
  final Uri url;

  /// The digest latest.json lists. SHA256SUMS is still checked.
  final String? sha256;
  final int? size;
}

/// The newest published release, reduced to what this platform needs.
final class UpdateRelease {
  const UpdateRelease({
    required this.version,
    required this.tag,
    required this.notes,
    required this.page,
    required this.asset,
    required this.checksums,
  });

  final AppVersion version;
  final String tag;
  final String notes;
  final Uri page;

  /// This platform's archive, or null when the release has none.
  final UpdateAsset? asset;

  /// SHA256SUMS. Without it Duo refuses to install.
  final Uri? checksums;
}

/// Accepts only https links on GitHub's own hosts.
Uri? trustedReleaseUrl(Object? value) {
  if (value is! String) return null;
  final uri = Uri.tryParse(value);
  if (uri == null || uri.scheme != 'https' || uri.userInfo.isNotEmpty) {
    return null;
  }
  final host = uri.host.toLowerCase();
  final trusted =
      host == 'github.com' ||
      host == 'api.github.com' ||
      host.endsWith('.githubusercontent.com');
  return trusted ? uri : null;
}

/// Reads the `releases/latest` response and, when present, its latest.json.
///
/// Returns null for drafts and pre-releases, which GitHub should not return
/// from `releases/latest` anyway. Throws [UpdateFailure] when the release is
/// malformed or latest.json contradicts the tag.
UpdateRelease? parseGitHubRelease(
  Map<String, Object?> release, {
  required UpdatePlatform platform,
  Map<String, Object?>? manifest,
}) {
  if (release['draft'] == true || release['prerelease'] == true) return null;
  final tag = release['tag_name'];
  final tagVersion = tag is String ? AppVersion.tryParse(tag) : null;
  if (tag is! String || tagVersion == null) {
    throw const UpdateFailure(
      UpdateFailureKind.invalid,
      "The latest release doesn't have a version tag.",
    );
  }
  final assets = <String, Uri>{
    for (final item in release['assets'] as List? ?? const [])
      if (item case {
        'name': final String name,
        'browser_download_url': final Object? url,
      })
        name: ?trustedReleaseUrl(url),
  };
  final page =
      trustedReleaseUrl(release['html_url']) ??
      Uri.https('github.com', '/$updateRepository/releases/tag/$tag');

  UpdateAsset? asset;
  var notes = (release['body'] as String? ?? '').trim();
  var checksums = assets[updateChecksumsAsset];
  if (manifest != null) {
    final version = AppVersion.tryParse(manifest['version'] as String?);
    if (version == null || version != tagVersion) {
      throw const UpdateFailure(
        UpdateFailureKind.invalid,
        "The release's latest.json doesn't match its tag.",
      );
    }
    if (manifest['notes'] case final String text when text.trim().isNotEmpty) {
      notes = text.trim();
    }
    if (manifest['checksums'] case {'url': final Object? url}) {
      checksums = trustedReleaseUrl(url) ?? checksums;
    }
    if (manifest['assets'] case final Map<Object?, Object?> listed) {
      if (listed[platform.key] case final Map<Object?, Object?> entry) {
        final uri = trustedReleaseUrl(entry['url']);
        if (entry['name'] case final String name when uri != null) {
          asset = UpdateAsset(
            name: name,
            url: uri,
            sha256: _normalizeDigest(entry['sha256']),
            size: switch (entry['size']) {
              final int size => size,
              _ => null,
            },
          );
        }
      }
    }
  }
  if (asset == null) {
    if (assets[platform.assetName] case final uri?) {
      final listing = (release['assets'] as List? ?? const [])
          .whereType<Map<Object?, Object?>>()
          .where((item) => item['name'] == platform.assetName)
          .firstOrNull;
      asset = UpdateAsset(
        name: platform.assetName,
        url: uri,
        size: switch (listing?['size']) {
          final int size => size,
          _ => null,
        },
      );
    }
  }
  return UpdateRelease(
    version: tagVersion,
    tag: tag,
    notes: notes,
    page: page,
    asset: asset,
    checksums: checksums,
  );
}

String? _normalizeDigest(Object? value) {
  if (value is! String) return null;
  final digest = value.trim().toLowerCase();
  return RegExp(r'^[0-9a-f]{64}$').hasMatch(digest) ? digest : null;
}

/// Parses `sha256sum` output: `<hex>  <name>` or `<hex> *<name>` per line.
Map<String, String> parseSha256Sums(String text) {
  final sums = <String, String>{};
  for (final line in const LineSplitter().convert(text)) {
    final match = RegExp(r'^([0-9a-fA-F]{64})\s+\*?(.+?)\s*$')
        .firstMatch(line.trim());
    if (match == null) continue;
    final name = match[2]!.startsWith('./')
        ? match[2]!.substring(2)
        : match[2]!;
    sums[name] = match[1]!.toLowerCase();
  }
  return sums;
}

/// Checks a downloaded file's digest against SHA256SUMS (and latest.json's
/// copy, when it has one). Throws [UpdateFailure] on any mismatch.
void verifyUpdateChecksum({
  required String assetName,
  required String actualSha256,
  required String sha256Sums,
  String? manifestSha256,
}) {
  final expected = parseSha256Sums(sha256Sums)[assetName];
  final actual = actualSha256.toLowerCase();
  if (expected == null) {
    throw UpdateFailure(
      UpdateFailureKind.checksum,
      'SHA256SUMS has no entry for $assetName, so Duo did not install it.',
    );
  }
  if (expected != actual ||
      (manifestSha256 != null && manifestSha256.toLowerCase() != actual)) {
    throw const UpdateFailure(
      UpdateFailureKind.checksum,
      "The download didn't match its published checksum. Duo deleted it and "
      'changed nothing.',
    );
  }
}
