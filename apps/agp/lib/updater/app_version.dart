/// Duo's version and how versions compare.
library;

/// The version a release build embeds with `--dart-define=AGP_VERSION=…`.
/// Empty in development builds.
const String embeddedAppVersion = String.fromEnvironment('AGP_VERSION');

/// The `version:` in pubspec.yaml, without the build number. A test keeps the
/// two in step.
const String pubspecAppVersion = '0.1.1';

/// Whether this binary came from the release workflow. Only release builds
/// replace their own install folder.
bool get isReleaseBuild => embeddedAppVersion.isNotEmpty;

/// The version Duo shows and compares against GitHub.
AppVersion get currentAppVersion =>
    AppVersion.tryParse(embeddedAppVersion) ??
    AppVersion.parse(pubspecAppVersion);

/// A semantic version: `1.2.3`, `v1.2.3`, `1.2.3-beta.1`, `1.2.3+4`.
///
/// Build metadata (`+4`) is kept for display but ignored when comparing, as
/// semver says. A pre-release sorts before its release.
final class AppVersion implements Comparable<AppVersion> {
  const AppVersion(
    this.major,
    this.minor,
    this.patch, {
    this.preRelease = const [],
    this.build = '',
  });

  static final RegExp _pattern = RegExp(
    r'^[vV]?(\d+)\.(\d+)(?:\.(\d+))?'
    r'(?:-([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?'
    r'(?:\+([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?$',
  );

  final int major;
  final int minor;
  final int patch;
  final List<String> preRelease;
  final String build;

  bool get isPreRelease => preRelease.isNotEmpty;

  static AppVersion? tryParse(String? text) {
    final match = _pattern.firstMatch(text?.trim() ?? '');
    if (match == null) return null;
    final major = int.tryParse(match[1]!);
    final minor = int.tryParse(match[2]!);
    final patch = int.tryParse(match[3] ?? '0');
    if (major == null || minor == null || patch == null) return null;
    return AppVersion(
      major,
      minor,
      patch,
      preRelease: match[4]?.split('.') ?? const [],
      build: match[5] ?? '',
    );
  }

  static AppVersion parse(String text) =>
      tryParse(text) ?? (throw FormatException('Not a version: "$text"', text));

  bool operator >(AppVersion other) => compareTo(other) > 0;
  bool operator <(AppVersion other) => compareTo(other) < 0;

  @override
  int compareTo(AppVersion other) {
    for (final (a, b) in [
      (major, other.major),
      (minor, other.minor),
      (patch, other.patch),
    ]) {
      if (a != b) return a.compareTo(b);
    }
    if (preRelease.isEmpty || other.preRelease.isEmpty) {
      // A release outranks any pre-release of the same version.
      return (other.preRelease.isEmpty ? 0 : 1) - (preRelease.isEmpty ? 0 : 1);
    }
    for (var i = 0; i < preRelease.length && i < other.preRelease.length; i++) {
      final a = preRelease[i];
      final b = other.preRelease[i];
      final an = int.tryParse(a);
      final bn = int.tryParse(b);
      final order = switch ((an, bn)) {
        (final x?, final y?) => x.compareTo(y),
        // Numeric identifiers sort before alphanumeric ones.
        (_?, null) => -1,
        (null, _?) => 1,
        _ => a.compareTo(b),
      };
      if (order != 0) return order;
    }
    return preRelease.length.compareTo(other.preRelease.length);
  }

  @override
  bool operator ==(Object other) =>
      other is AppVersion && compareTo(other) == 0;

  @override
  int get hashCode => Object.hash(major, minor, patch, preRelease.join('.'));

  /// `1.2.3` or `1.2.3-beta.1`, without build metadata.
  @override
  String toString() =>
      '$major.$minor.$patch${isPreRelease ? '-${preRelease.join('.')}' : ''}';
}
