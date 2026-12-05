import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'app_version.dart';
import 'update_install.dart';
import 'update_release.dart';

export 'app_version.dart';
export 'update_release.dart';

enum UpdateStatus {
  /// Not checked yet this session.
  idle,
  checking,
  upToDate,

  /// A newer [DesktopUpdater.release] exists.
  available,
  downloading,
  verifying,

  /// Unpacking and handing over to the swap helper.
  installing,

  /// Verified, but Duo can't replace its own folder. The download folder is
  /// open instead.
  manualInstall,

  /// The last check failed. [DesktopUpdater.error] says why.
  failed,
}

/// Starts the swap helper and closes Duo. Returns false when Duo did not
/// close (for example, the person kept a recording going); the helper is
/// then stopped and nothing changes.
typedef UpdateRestart = Future<bool> Function(UpdateHelperCommand helper);

/// Checks GitHub Releases for a newer Duo, downloads it, verifies it against
/// SHA256SUMS and hands it to a helper that swaps the install folder after
/// Duo exits.
class DesktopUpdater extends ChangeNotifier {
  DesktopUpdater({
    required this.settingsDirectory,
    http.Client? client,
    UpdatePlatform? platform,
    bool usePlatformDefault = true,
    AppVersion? current,
    bool? installable,
    this._layout,
    Directory? workDirectory,
    DateTime Function()? now,
    this.restart,
    Future<void> Function(Directory folder)? openFolder,
    this.startupDelay = const Duration(seconds: 8),
    this.helperPollInterval = const Duration(seconds: 2),
    Future<Process> Function(UpdateHelperCommand helper)? startHelper,
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null,
       platform =
           platform ?? (usePlatformDefault ? UpdatePlatform.current : null),
       current = current ?? currentAppVersion,
       installable = installable ?? isReleaseBuild,
       // Private per-user folder in app support, never a shared temp path.
       workDirectory =
           workDirectory ??
           Directory(p.join(settingsDirectory.path, 'downloads')),
       _now = now ?? DateTime.now,
       _openFolder = openFolder ?? openUpdateFolder,
       _startHelper = startHelper ?? _startDetached;

  static const String settingsFileName = 'updates.json';
  static const Duration checkInterval = Duration(days: 1);
  static const Duration requestTimeout = Duration(seconds: 20);
  static final Uri latestReleaseUri = Uri.https(
    'api.github.com',
    '/repos/$updateRepository/releases/latest',
  );

  final Directory settingsDirectory;
  final UpdatePlatform? platform;
  final AppVersion current;

  /// False for development builds: they download and verify, then open the
  /// folder instead of replacing themselves.
  final bool installable;
  final Directory workDirectory;
  final Duration startupDelay;

  /// How often a relaunched Duo looks for the helper's final result.
  final Duration helperPollInterval;

  /// A helper lock older than this belongs to a helper that died.
  static const Duration helperLockLifetime = Duration(minutes: 15);
  UpdateRestart? restart;

  final http.Client _client;
  final bool _ownsClient;
  final InstallLayout? _layout;
  final DateTime Function() _now;
  final Future<void> Function(Directory folder) _openFolder;
  final Future<Process> Function(UpdateHelperCommand helper) _startHelper;

  UpdateStatus _status = UpdateStatus.idle;
  UpdateRelease? _release;
  double? _progress;
  String? _error;
  String? _lastUpdateNote;
  Directory? _downloadFolder;
  bool _autoCheck = true;
  DateTime? _lastCheck;
  String? _skippedVersion;
  bool _dismissed = false;
  bool _automaticOffer = false;
  Timer? _startupTimer;
  Timer? _helperWait;
  bool _disposed = false;

  UpdateStatus get status => _status;
  UpdateRelease? get release => _release;
  double? get progress => _progress;
  String? get error => _error;
  bool get autoCheck => _autoCheck;
  DateTime? get lastCheck => _lastCheck;
  String? get skippedVersion => _skippedVersion;
  Directory? get downloadFolder => _downloadFolder;

  /// What happened to the last update, from the helper. Shown once.
  String? get lastUpdateNote => _lastUpdateNote;

  bool get supported => platform != null;

  bool get busy => switch (_status) {
    UpdateStatus.checking ||
    UpdateStatus.downloading ||
    UpdateStatus.verifying ||
    UpdateStatus.installing => true,
    _ => false,
  };

  /// Whether there's a release to offer or an update in progress, regardless
  /// of "Later" and "Skip". Settings shows it inline.
  bool get hasOffer => switch (_status) {
    UpdateStatus.available ||
    UpdateStatus.downloading ||
    UpdateStatus.verifying ||
    UpdateStatus.installing ||
    UpdateStatus.manualInstall => _release != null,
    _ => false,
  };

  /// Whether the main window should show the update banner.
  bool get bannerVisible {
    final release = _release;
    if (release == null || _dismissed) return false;
    if (_automaticOffer && release.version.toString() == _skippedVersion) {
      return false;
    }
    return switch (_status) {
      UpdateStatus.available ||
      UpdateStatus.downloading ||
      UpdateStatus.verifying ||
      UpdateStatus.installing ||
      UpdateStatus.manualInstall => true,
      _ => false,
    };
  }

  File get _settingsFile =>
      File(p.join(settingsDirectory.path, settingsFileName));

  /// The helper's report and lock live with the settings, outside
  /// [workDirectory], which startup clears.
  File get _resultFile =>
      File(p.join(settingsDirectory.path, 'last-update.txt'));
  File get _lockFile => File('${_resultFile.path}.lock');
  InstallLayout get layout => _layout ?? InstallLayout.current();

  /// Reads saved settings and the helper's report from the last update, and
  /// clears leftovers from earlier downloads.
  Future<void> load() async {
    try {
      if (await FileSystemEntity.type(_settingsFile.path, followLinks: false) ==
          FileSystemEntityType.file) {
        final saved = jsonDecode(await _settingsFile.readAsString());
        if (saved is Map) {
          _autoCheck = saved['autoCheck'] as bool? ?? true;
          _lastCheck = DateTime.tryParse(saved['lastCheck'] as String? ?? '');
          _skippedVersion = saved['skippedVersion'] as String?;
        }
      }
    } on Object {
      // A damaged file falls back to the defaults.
    }
    if (await _helperRunning()) {
      // The helper that started this Duo is still checking that it runs.
      // Leave its files alone and pick up its result when it finishes.
      _waitForHelper();
    } else {
      await _finishLastUpdate();
    }
    _notify();
  }

  /// Whether a swap helper holds a fresh lock.
  Future<bool> _helperRunning() async {
    try {
      final stat = await _lockFile.stat();
      if (stat.type != FileSystemEntityType.file) return false;
      final age = _now().difference(stat.modified);
      return age < helperLockLifetime;
    } on FileSystemException {
      return false;
    }
  }

  void _waitForHelper() {
    _helperWait?.cancel();
    var checking = false;
    _helperWait = Timer.periodic(helperPollInterval, (timer) async {
      if (checking || _disposed) return;
      checking = true;
      try {
        if (!await _helperRunning()) {
          timer.cancel();
          if (!_disposed) {
            await _finishLastUpdate();
            _notify();
          }
        }
      } finally {
        checking = false;
      }
    });
  }

  /// Reads the helper's final report once, then clears downloads, leftovers
  /// and any stale lock.
  Future<void> _finishLastUpdate() async {
    String? note;
    try {
      if (await _resultFile.exists()) {
        final line = (await _resultFile.readAsString()).trim();
        note = describeHelperResult(line, current);
        await _resultFile.delete();
      }
      if (await _lockFile.exists()) await _lockFile.delete();
      if (await workDirectory.exists()) {
        await workDirectory.delete(recursive: true);
      }
      if (installable && supported) {
        for (final leftover in [
          layout.stagingDir,
          Directory('${layout.stagingDir.path}.failed'),
        ]) {
          if (await leftover.exists()) await leftover.delete(recursive: true);
        }
      }
    } on Object {
      // Cleanup is best-effort.
    }
    // Published after cleanup, so the report shows once everything settled.
    _lastUpdateNote = note ?? _lastUpdateNote;
  }

  /// Schedules the daily check when it's on and due. Call once at startup.
  void scheduleAutomaticCheck() {
    if (!_autoCheck || !supported || !_due) return;
    _startupTimer?.cancel();
    _startupTimer = Timer(startupDelay, () {
      if (!_disposed) unawaited(check(automatic: true));
    });
  }

  bool get _due {
    final last = _lastCheck;
    if (last == null) return true;
    final elapsed = _now().difference(last);
    // A clock set backwards shouldn't stop checks for good.
    return elapsed >= checkInterval || elapsed.isNegative;
  }

  Future<void> setAutoCheck(bool value) async {
    _autoCheck = value;
    if (!value) _startupTimer?.cancel();
    _notify();
    await _save();
  }

  /// Asks GitHub for the latest release. Automatic checks fail silently.
  Future<void> check({bool automatic = false}) async {
    if (busy || !supported) return;
    _status = UpdateStatus.checking;
    _error = null;
    _automaticOffer = automatic;
    if (!automatic) _dismissed = false;
    _notify();
    _lastCheck = _now();
    await _save();
    try {
      final release = await fetchLatestRelease();
      if (release == null || !(release.version > current)) {
        _release = null;
        _status = UpdateStatus.upToDate;
      } else {
        _release = release;
        _status = UpdateStatus.available;
      }
    } on UpdateFailure catch (failure) {
      _release = null;
      if (automatic) {
        _status = UpdateStatus.idle;
      } else {
        _status = UpdateStatus.failed;
        _error = failure.message;
      }
    }
    _notify();
  }

  /// The newest release for this platform, or null when there is none.
  Future<UpdateRelease?> fetchLatestRelease() async {
    final platform = this.platform;
    if (platform == null) return null;
    final response = await _get(latestReleaseUri, json: true);
    if (response.statusCode == 404) return null;
    _requireOk(response);
    final Object? body;
    try {
      body = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      throw const UpdateFailure(
        UpdateFailureKind.invalid,
        'GitHub sent an unreadable reply.',
      );
    }
    if (body is! Map<String, Object?>) {
      throw const UpdateFailure(
        UpdateFailureKind.invalid,
        'GitHub sent an unreadable reply.',
      );
    }
    Map<String, Object?>? manifest;
    for (final asset in body['assets'] as List? ?? const []) {
      if (asset case {
        'name': updateManifestAsset,
        'browser_download_url': final Object? url,
      }) {
        if (trustedReleaseUrl(url) case final uri?) {
          final reply = await _get(uri);
          _requireOk(reply);
          try {
            final decoded = jsonDecode(utf8.decode(reply.bodyBytes));
            if (decoded is Map<String, Object?>) manifest = decoded;
          } on FormatException {
            manifest = null;
          }
          if (manifest == null) {
            throw const UpdateFailure(
              UpdateFailureKind.invalid,
              "The release's latest.json is unreadable.",
            );
          }
        }
      }
    }
    return parseGitHubRelease(body, platform: platform, manifest: manifest);
  }

  Future<http.Response> _get(Uri uri, {bool json = false}) async {
    try {
      return await _client
          .get(
            uri,
            headers: {
              'Accept': json
                  ? 'application/vnd.github+json'
                  : 'application/octet-stream',
              'User-Agent': 'Duo-desktop-updater',
              if (json) 'X-GitHub-Api-Version': '2022-11-28',
            },
          )
          .timeout(requestTimeout);
    } on TimeoutException {
      throw _offline;
    } on SocketException {
      throw _offline;
    } on http.ClientException {
      throw _offline;
    } on HandshakeException {
      throw _offline;
    }
  }

  static const _offline = UpdateFailure(
    UpdateFailureKind.offline,
    "Couldn't reach GitHub. Check your connection and try again.",
  );

  static void _requireOk(http.BaseResponse response) {
    final code = response.statusCode;
    if (code >= 200 && code < 300) return;
    final limited =
        code == 429 ||
        (code == 403 && response.headers['x-ratelimit-remaining'] == '0');
    if (limited) {
      throw const UpdateFailure(
        UpdateFailureKind.rateLimited,
        'GitHub is limiting update checks right now. Try again in an hour.',
      );
    }
    throw UpdateFailure(
      UpdateFailureKind.unavailable,
      'GitHub returned an error ($code). Try again later.',
    );
  }

  /// Hides the banner until the next check.
  void later() {
    _dismissed = true;
    _notify();
  }

  /// Stops offering [release] automatically. A manual check still shows it.
  Future<void> skip() async {
    final release = _release;
    if (release == null) return;
    _skippedVersion = release.version.toString();
    _dismissed = true;
    _notify();
    await _save();
  }

  /// Downloads the release, verifies it and restarts into it. When Duo can't
  /// replace its own folder, opens the verified download instead.
  Future<void> downloadAndRestart() async {
    final release = _release;
    final asset = release?.asset;
    if (release == null || busy) return;
    _error = null;
    if (asset == null) {
      return _fail(
        'This release has no download for ${platform?.key ?? 'this computer'}.',
      );
    }
    final checksums = release.checksums;
    if (checksums == null) {
      return _fail("This release has no SHA256SUMS, so Duo won't install it.");
    }
    final folder = Directory(
      p.join(workDirectory.path, release.version.toString()),
    );
    final file = File(p.join(folder.path, p.basename(asset.name)));
    try {
      _status = UpdateStatus.downloading;
      _progress = 0;
      _notify();
      await _preparePrivateFolder(folder);
      await refuseLinkedPath(file.path, within: workDirectory.path);
      if (await file.exists()) await file.delete();
      final digest = await _download(asset, file);

      _status = UpdateStatus.verifying;
      _progress = null;
      _notify();
      final sums = await _get(checksums);
      _requireOk(sums);
      try {
        verifyUpdateChecksum(
          assetName: asset.name,
          actualSha256: digest,
          sha256Sums: utf8.decode(sums.bodyBytes, allowMalformed: true),
          manifestSha256: asset.sha256,
        );
      } on UpdateFailure {
        if (await file.exists()) await file.delete();
        rethrow;
      }

      if (!installable || !await layout.canReplace()) {
        _downloadFolder = folder;
        _status = UpdateStatus.manualInstall;
        _notify();
        await _openFolder(folder);
        return;
      }

      _status = UpdateStatus.installing;
      _notify();
      await _install(release, file, digest);
    } on UpdateFailure catch (failure) {
      _fail(failure.message);
    } on FileSystemException catch (error) {
      _fail(
        "Duo couldn't save the update (${error.osError?.message ?? error.message}).",
      );
    }
  }

  Future<String> _download(UpdateAsset asset, File file) async {
    final http.StreamedResponse response;
    try {
      final request = http.Request('GET', asset.url)
        ..headers['Accept'] = 'application/octet-stream'
        ..headers['User-Agent'] = 'Duo-desktop-updater';
      response = await _client.send(request).timeout(requestTimeout);
    } on TimeoutException {
      throw _offline;
    } on SocketException {
      throw _offline;
    } on http.ClientException {
      throw _offline;
    }
    _requireOk(response);
    final total = response.contentLength ?? asset.size;
    final sink = file.openWrite();
    final digestSink = _DigestSink();
    final hasher = sha256.startChunkedConversion(digestSink);
    var received = 0;
    var lastNotified = 0.0;
    try {
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 60),
      )) {
        sink.add(chunk);
        hasher.add(chunk);
        received += chunk.length;
        if (total != null && total > 0) {
          final value = (received / total).clamp(0.0, 1.0);
          if (value - lastNotified >= 0.01 || value == 1) {
            lastNotified = value;
            _progress = value;
            _notify();
          }
        }
      }
    } on TimeoutException {
      throw _offline;
    } on http.ClientException {
      throw _offline;
    } on SocketException {
      throw _offline;
    } finally {
      await sink.close();
    }
    hasher.close();
    return digestSink.value.toString();
  }

  /// Creates [folder] inside [workDirectory], private to this user, and
  /// refuses links anywhere from [workDirectory] down.
  Future<void> _preparePrivateFolder(Directory folder) async {
    await refuseLinkedPath(workDirectory.path);
    await workDirectory.create(recursive: true);
    await restrictToOwner(workDirectory);
    await refuseLinkedPath(folder.path, within: workDirectory.path);
    await folder.create(recursive: true);
    await restrictToOwner(folder);
  }

  Future<void> _install(
    UpdateRelease release,
    File archive,
    String verifiedSha256,
  ) async {
    final platform = this.platform!;
    final layout = this.layout;
    // Hash and unpack through one open handle, so nothing can swap the file
    // between the checksum and the install.
    final staged = await extractUpdateArchive(
      archive,
      layout.stagingDir,
      executableName: platform.executableName,
      expectedSha256: verifiedSha256,
      scratch: workDirectory,
    );
    // The archive is unpacked; free the space before the swap.
    await archive.delete();
    // The helper reports into the settings folder. Clear an old report so
    // it can't be mistaken for this update's.
    await settingsDirectory.create(recursive: true);
    if (await _resultFile.exists()) await _resultFile.delete();
    final helper = await writeUpdateHelper(
      workDir: workDirectory,
      layout: layout,
      staged: staged,
      version: release.version.toString(),
      result: _resultFile,
      appPid: pid,
      windows: platform == UpdatePlatform.windowsX64,
    );
    final restart = this.restart;
    if (restart == null) {
      throw const UpdateFailure(
        UpdateFailureKind.unavailable,
        "Duo can't restart itself here. Close and reopen it to finish.",
      );
    }
    final closed = await restart(helper);
    if (!closed && !_disposed) {
      // The helper was stopped before it could remove its lock.
      if (await _lockFile.exists()) await _lockFile.delete();
      if (await layout.stagingDir.exists()) {
        await layout.stagingDir.delete(recursive: true);
      }
      throw const UpdateFailure(
        UpdateFailureKind.unavailable,
        "Duo didn't close, so the update wasn't installed. Try again when "
        "you're done.",
      );
    }
  }

  /// Starts [helper] detached so it outlives Duo.
  Future<Process> launchHelper(UpdateHelperCommand helper) =>
      _startHelper(helper);

  static Future<Process> _startDetached(UpdateHelperCommand helper) =>
      Process.start(
        helper.executable,
        helper.arguments,
        workingDirectory: helper.workingDirectory,
        mode: ProcessStartMode.detached,
      );

  Future<void> openDownloadFolder() async {
    if (_downloadFolder case final folder?) await _openFolder(folder);
  }

  void _fail(String message) {
    _status = UpdateStatus.available;
    _progress = null;
    _error = message;
    _notify();
  }

  Future<void> _save() async {
    try {
      final saved = {
        'autoCheck': _autoCheck,
        'lastCheck': ?_lastCheck?.toUtc().toIso8601String(),
        'skippedVersion': ?_skippedVersion,
      };
      if (await FileSystemEntity.type(_settingsFile.path, followLinks: false) ==
          FileSystemEntityType.link) {
        return;
      }
      await settingsDirectory.create(recursive: true);
      final temp = File('${_settingsFile.path}.tmp');
      await temp.writeAsString(jsonEncode(saved), flush: true);
      await temp.rename(_settingsFile.path);
    } on FileSystemException {
      // Settings stay in memory for this session.
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _startupTimer?.cancel();
    _helperWait?.cancel();
    if (_ownsClient) _client.close();
    super.dispose();
  }
}

/// Turns the helper's one-line report into a sentence, or null when there's
/// nothing to say.
String? describeHelperResult(String line, AppVersion current) {
  final space = line.indexOf(' ');
  final word = space < 0 ? line : line.substring(0, space);
  final rest = space < 0 ? '' : line.substring(space + 1).trim();
  return switch (word) {
    'ok' => 'Updated to ${AppVersion.tryParse(rest) ?? current}.',
    'rolled-back' ||
    'cancelled' ||
    'failed' when rest.isNotEmpty => "The last update didn't finish. $rest",
    'rolled-back' ||
    'cancelled' ||
    'failed' => "The last update didn't finish, so Duo kept $current.",
    _ => null,
  };
}

/// Opens [folder] in Explorer or the Linux file manager.
Future<void> openUpdateFolder(Directory folder) async {
  try {
    if (Platform.isWindows) {
      await Process.start('explorer.exe', [
        folder.path,
      ], mode: ProcessStartMode.detached);
    } else if (Platform.isLinux) {
      await Process.start('xdg-open', [
        Uri.directory(folder.path).toString(),
      ], mode: ProcessStartMode.detached);
    }
  } on ProcessException {
    // The banner still shows the folder's path.
  }
}

class _DigestSink implements Sink<Digest> {
  late Digest value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}
