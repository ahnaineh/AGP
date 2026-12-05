import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:agp/updater/desktop_updater.dart';
import 'package:agp/updater/update_install.dart';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

const _base = 'https://github.com/ahnaineh/AGP/releases/download/v0.2.0';

Map<String, Object?> _githubRelease({
  String tag = 'v0.2.0',
  bool manifest = true,
  String body = 'Generated notes',
}) => {
  'tag_name': tag,
  'html_url': 'https://github.com/ahnaineh/AGP/releases/tag/$tag',
  'body': body,
  'draft': false,
  'prerelease': false,
  'assets': [
    for (final name in [
      'duo-windows-x64.zip',
      'duo-linux-x64.tar.gz',
      'SHA256SUMS',
      if (manifest) 'latest.json',
    ])
      {'name': name, 'browser_download_url': '$_base/$name', 'size': 10},
  ],
};

Map<String, Object?> _manifest({
  String version = '0.2.0',
  String? linuxSha,
  String notes = '- Faster search\n- New Heads Up',
}) => {
  'version': version,
  'notes': notes,
  'checksums': {'url': '$_base/SHA256SUMS'},
  'assets': {
    'windows-x64': {
      'name': 'duo-windows-x64.zip',
      'url': '$_base/duo-windows-x64.zip',
      'sha256': 'a' * 64,
      'size': 4,
    },
    'linux-x64': {
      'name': 'duo-linux-x64.tar.gz',
      'url': '$_base/duo-linux-x64.tar.gz',
      'sha256': ?linuxSha,
      'size': 4,
    },
  },
};

Uint8List _tarGz(Map<String, String> files, {int mode = 0x1ed}) {
  final archive = Archive();
  for (final MapEntry(:key, :value) in files.entries) {
    archive.add(ArchiveFile.bytes(key, utf8.encode(value))..mode = mode);
  }
  return Uint8List.fromList(GZipEncoder().encode(TarEncoder().encode(archive)));
}

Uint8List _zip(Map<String, String> files) {
  final archive = Archive();
  for (final MapEntry(:key, :value) in files.entries) {
    archive.add(ArchiveFile.bytes(key, utf8.encode(value)));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

/// Whether [dir]'s file system keeps POSIX modes. NTFS and FAT mounts on
/// Linux accept chmod but ignore it.
bool _keepsPosixModes(Directory dir) {
  if (Platform.isWindows) return false;
  final probe = File(p.join(dir.path, '.mode-probe'))..writeAsStringSync('');
  Process.runSync('chmod', ['600', probe.path]);
  final kept = probe.statSync().mode & 0x1ff == 0x180;
  probe.deleteSync();
  return kept;
}

void main() {
  group('AppVersion', () {
    test('parses tags and compares by semver', () {
      expect(AppVersion.parse('v1.2.3').toString(), '1.2.3');
      expect(AppVersion.parse('1.2').toString(), '1.2.0');
      expect(AppVersion.parse('1.2.3+7').build, '7');
      expect(AppVersion.tryParse('one.two'), isNull);
      expect(AppVersion.tryParse(''), isNull);
      final ordered = [
        '0.9.9',
        '1.0.0-alpha',
        '1.0.0-alpha.1',
        '1.0.0-alpha.beta',
        '1.0.0-beta.2',
        '1.0.0-beta.11',
        '1.0.0-rc.1',
        '1.0.0',
        '1.0.1',
        '1.10.0',
        '2.0.0',
      ].map(AppVersion.parse).toList();
      for (var i = 0; i + 1 < ordered.length; i++) {
        expect(ordered[i] < ordered[i + 1], isTrue, reason: '${ordered[i]}');
      }
      expect(AppVersion.parse('1.0.0+1'), AppVersion.parse('1.0.0+2'));
    });

    test('pubspecAppVersion matches pubspec.yaml', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      final line = RegExp(
        r'^version:\s*([^+\s]+)',
        multiLine: true,
      ).firstMatch(pubspec)!;
      expect(pubspecAppVersion, line[1]);
    });
  });

  group('parseGitHubRelease', () {
    test('uses latest.json for notes, asset and digest', () {
      final release = parseGitHubRelease(
        _githubRelease(),
        platform: UpdatePlatform.windowsX64,
        manifest: _manifest(),
      )!;
      expect(release.version.toString(), '0.2.0');
      expect(release.notes, startsWith('- Faster search'));
      expect(release.asset!.name, 'duo-windows-x64.zip');
      expect(release.asset!.sha256, 'a' * 64);
      expect(release.checksums.toString(), '$_base/SHA256SUMS');
    });

    test('falls back to asset names and the release body', () {
      final release = parseGitHubRelease(
        _githubRelease(manifest: false),
        platform: UpdatePlatform.linuxX64,
      )!;
      expect(release.notes, 'Generated notes');
      expect(release.asset!.url.toString(), '$_base/duo-linux-x64.tar.gz');
      expect(release.asset!.sha256, isNull);
    });

    test('refuses a manifest that contradicts the tag', () {
      expect(
        () => parseGitHubRelease(
          _githubRelease(),
          platform: UpdatePlatform.linuxX64,
          manifest: _manifest(version: '9.9.9'),
        ),
        throwsA(isA<UpdateFailure>()),
      );
    });

    test('ignores links outside GitHub and skips pre-releases', () {
      final hostile = _githubRelease(manifest: false)
        ..['assets'] = [
          {
            'name': 'duo-linux-x64.tar.gz',
            'browser_download_url': 'https://evil.example/duo.tar.gz',
          },
          {
            'name': 'SHA256SUMS',
            'browser_download_url': 'http://github.com/x/SHA256SUMS',
          },
        ];
      final release = parseGitHubRelease(
        hostile,
        platform: UpdatePlatform.linuxX64,
      )!;
      expect(release.asset, isNull);
      expect(release.checksums, isNull);
      expect(
        parseGitHubRelease(
          _githubRelease()..['prerelease'] = true,
          platform: UpdatePlatform.linuxX64,
        ),
        isNull,
      );
    });
  });

  group('checksums', () {
    final digest = 'b' * 64;
    final sums =
        '$digest  duo-linux-x64.tar.gz\n${'c' * 64} *duo-windows-x64.zip\n';

    test('parses sha256sum output in text and binary mode', () {
      expect(parseSha256Sums(sums), {
        'duo-linux-x64.tar.gz': digest,
        'duo-windows-x64.zip': 'c' * 64,
      });
    });

    test('accepts a match and refuses any mismatch', () {
      verifyUpdateChecksum(
        assetName: 'duo-linux-x64.tar.gz',
        actualSha256: digest.toUpperCase(),
        sha256Sums: sums,
        manifestSha256: digest,
      );
      for (final (actual, manifest, name) in [
        ('d' * 64, null, 'duo-linux-x64.tar.gz'),
        (digest, 'e' * 64, 'duo-linux-x64.tar.gz'),
        (digest, null, 'missing.tar.gz'),
      ]) {
        expect(
          () => verifyUpdateChecksum(
            assetName: name,
            actualSha256: actual,
            sha256Sums: sums,
            manifestSha256: manifest,
          ),
          throwsA(
            isA<UpdateFailure>().having(
              (f) => f.kind,
              'kind',
              UpdateFailureKind.checksum,
            ),
          ),
        );
      }
    });
  });

  group('extractUpdateArchive', () {
    late Directory temp;
    setUp(() => temp = Directory.systemTemp.createTempSync('duo-extract-'));
    tearDown(() => temp.deleteSync(recursive: true));

    test('unpacks a zip with the executable at its root', () async {
      final zip = File(p.join(temp.path, 'duo.zip'))
        ..writeAsBytesSync(_zip({'agp.exe': 'exe', 'data/app.so': 'lib'}));
      final staged = await extractUpdateArchive(
        zip,
        Directory(p.join(temp.path, 'out')),
        executableName: 'agp.exe',
      );
      expect(
        File(p.join(staged.path, 'data', 'app.so')).readAsStringSync(),
        'lib',
      );
    });

    test('unpacks a tarball inside one top-level folder', () async {
      final tar = File(p.join(temp.path, 'duo.tar.gz'))
        ..writeAsBytesSync(_tarGz({'bundle/agp': '#!/bin/sh'}));
      final staged = await extractUpdateArchive(
        tar,
        Directory(p.join(temp.path, 'out')),
        executableName: 'agp',
      );
      expect(p.basename(staged.path), 'bundle');
      if (!Platform.isWindows) {
        final mode = FileStat.statSync(p.join(staged.path, 'agp')).mode;
        expect(mode & 0x40, isNot(0), reason: 'owner execute bit');
      }
    });

    test('refuses paths that escape the folder', () async {
      for (final name in ['../evil', '/etc/evil', 'C:/evil', r'a\..\..\evil']) {
        final zip = File(p.join(temp.path, 'bad.zip'))
          ..writeAsBytesSync(_zip({'agp.exe': 'x', name: 'x'}));
        await expectLater(
          extractUpdateArchive(
            zip,
            Directory(p.join(temp.path, 'out')),
            executableName: 'agp.exe',
          ),
          throwsA(isA<UpdateFailure>()),
          reason: name,
        );
      }
      expect(File(p.join(temp.path, 'evil')).existsSync(), isFalse);
    });

    test('re-hashes the exact file it unpacks and refuses a swap', () async {
      final bytes = _zip({'agp.exe': 'exe'});
      final zip = File(p.join(temp.path, 'duo.zip'))..writeAsBytesSync(bytes);
      final verified = sha256.convert(bytes).toString();
      final out = Directory(p.join(temp.path, 'out'));
      // Swapped after the download was checked.
      zip.writeAsBytesSync(_zip({'agp.exe': 'evil'}));
      await expectLater(
        extractUpdateArchive(
          zip,
          out,
          executableName: 'agp.exe',
          expectedSha256: verified,
        ),
        throwsA(
          isA<UpdateFailure>().having(
            (f) => f.kind,
            'kind',
            UpdateFailureKind.checksum,
          ),
        ),
      );
      expect(out.existsSync(), isFalse, reason: 'nothing unpacked');

      zip.writeAsBytesSync(bytes);
      final tar = File(p.join(temp.path, 'duo.tar.gz'))
        ..writeAsBytesSync(_tarGz({'agp': 'ok'}));
      final staged = await extractUpdateArchive(
        tar,
        out,
        executableName: 'agp',
        expectedSha256: sha256.convert(tar.readAsBytesSync()).toString(),
        scratch: temp,
      );
      expect(File(p.join(staged.path, 'agp')).readAsStringSync(), 'ok');
      expect(
        temp.listSync().where((e) => p.basename(e.path).startsWith('duo-tar')),
        isEmpty,
        reason: 'scratch tar removed',
      );
    });

    test('refuses an archive reached through a link', () async {
      final real = Directory(p.join(temp.path, 'elsewhere'))..createSync();
      File(p.join(real.path, 'duo.zip'))
          .writeAsBytesSync(_zip({'agp.exe': 'x'}));
      final work = Directory(p.join(temp.path, 'work'))..createSync();
      Link(p.join(work.path, '0.2.0')).createSync(real.path);
      await expectLater(
        extractUpdateArchive(
          File(p.join(work.path, '0.2.0', 'duo.zip')),
          Directory(p.join(temp.path, 'out')),
          executableName: 'agp.exe',
          scratch: work,
        ),
        throwsA(isA<UpdateFailure>()),
      );
      await expectLater(
        refuseLinkedPath(p.join(work.path, '0.2.0'), within: work.path),
        throwsA(isA<UpdateFailure>()),
      );
      // Links above Duo's own folder (like a linked /home) are allowed.
      final linkedHome = Link(p.join(temp.path, 'home'))..createSync(real.path);
      await refuseLinkedPath(
        p.join(linkedHome.path, 'duo.zip'),
        within: p.join(linkedHome.path, 'duo.zip'),
      );
    }, skip: Platform.isWindows ? 'Symlinks need admin on Windows.' : null);

    test('refuses an archive without the app', () async {
      final zip = File(p.join(temp.path, 'empty.zip'))
        ..writeAsBytesSync(_zip({'readme.txt': 'x'}));
      await expectLater(
        extractUpdateArchive(
          zip,
          Directory(p.join(temp.path, 'out')),
          executableName: 'agp.exe',
        ),
        throwsA(isA<UpdateFailure>()),
      );
    });
  });

  group('describeHelperResult', () {
    final current = AppVersion.parse('0.1.0');
    test('turns helper lines into sentences', () {
      expect(describeHelperResult('ok 0.2.0', current), 'Updated to 0.2.0.');
      expect(
        describeHelperResult('rolled-back Folder busy.', current),
        "The last update didn't finish. Folder busy.",
      );
      expect(
        describeHelperResult('failed', current),
        "The last update didn't finish, so Duo kept 0.1.0.",
      );
      expect(describeHelperResult('', current), isNull);
    });
  });

  group('DesktopUpdater', () {
    late Directory temp;
    late Directory install;
    late Uint8List archive;
    late String sums;
    late List<Uri> requested;
    int status = 200;
    Map<String, String> headers = const {};
    bool offline = false;

    setUp(() {
      temp = Directory.systemTemp.createTempSync('duo-updater-');
      install = Directory(p.join(temp.path, 'Duo'))..createSync();
      File(p.join(install.path, 'agp')).writeAsStringSync('old');
      archive = _tarGz({'agp': 'new', 'lib/libapp.so': 'lib'});
      sums = '${sha256.convert(archive)}  duo-linux-x64.tar.gz\n';
      requested = [];
      status = 200;
      headers = const {};
      offline = false;
    });
    tearDown(() => temp.deleteSync(recursive: true));

    http.Client client({bool manifest = true}) => MockClient((request) async {
      requested.add(request.url);
      if (offline) throw http.ClientException('offline', request.url);
      final path = request.url.path;
      if (path.endsWith('/releases/latest')) {
        return http.Response(
          jsonEncode(_githubRelease(manifest: manifest)),
          status,
          headers: headers,
        );
      }
      if (path.endsWith('latest.json')) {
        return http.Response(jsonEncode(_manifest()), 200);
      }
      if (path.endsWith('SHA256SUMS')) return http.Response(sums, 200);
      if (path.endsWith('.tar.gz')) return http.Response.bytes(archive, 200);
      return http.Response('', 404);
    });

    DesktopUpdater updater({
      http.Client? http,
      bool installable = true,
      String current = '0.1.0',
      DateTime? now,
      UpdateRestart? restart,
      List<Directory>? opened,
    }) => DesktopUpdater(
      settingsDirectory: Directory(p.join(temp.path, 'settings')),
      workDirectory: Directory(p.join(temp.path, 'work')),
      client: http ?? client(),
      platform: UpdatePlatform.linuxX64,
      current: AppVersion.parse(current),
      installable: installable,
      layout: InstallLayout(install, 'agp'),
      now: now == null ? null : () => now,
      restart: restart,
      openFolder: (folder) async => opened?.add(folder),
      startupDelay: Duration.zero,
    );

    test('keeps downloads in a private per-user folder', () async {
      final defaults = DesktopUpdater(
        settingsDirectory: Directory(p.join(temp.path, 'support')),
        client: client(),
      );
      expect(
        p.isWithin(temp.path, defaults.workDirectory.path),
        isTrue,
        reason: 'not a shared temp path',
      );
      defaults.dispose();

      final opened = <Directory>[];
      final u = updater(installable: false, opened: opened);
      await u.check();
      await u.downloadAndRestart();
      expect(u.status, UpdateStatus.manualInstall);
      if (_keepsPosixModes(temp)) {
        for (final dir in [u.workDirectory, opened.single]) {
          expect(
            FileStat.statSync(dir.path).mode & 0x1ff,
            0x1c0, // 0700
            reason: dir.path,
          );
        }
      }
      u.dispose();
    });

    test('refuses a work folder that is a link', () async {
      final elsewhere = Directory(p.join(temp.path, 'elsewhere'))..createSync();
      Link(p.join(temp.path, 'work')).createSync(elsewhere.path);
      final u = updater();
      await u.check();
      await u.downloadAndRestart();
      expect(u.status, UpdateStatus.available);
      expect(u.error, contains('link'));
      expect(elsewhere.listSync(), isEmpty);
      u.dispose();
    }, skip: Platform.isWindows ? 'Symlinks need admin on Windows.' : null);

    test('finds a newer release and stays quiet when up to date', () async {
      final u = updater();
      await u.check();
      expect(u.status, UpdateStatus.available);
      expect(u.release!.notes, contains('Faster search'));
      expect(u.bannerVisible, isTrue);
      u.dispose();

      final same = updater(current: '0.2.0');
      await same.check();
      expect(same.status, UpdateStatus.upToDate);
      expect(same.bannerVisible, isFalse);
      same.dispose();
    });

    test('handles rate limits and offline quietly', () async {
      status = 403;
      headers = {'x-ratelimit-remaining': '0'};
      final limited = updater();
      await limited.check();
      expect(limited.status, UpdateStatus.failed);
      expect(limited.error, contains('limiting'));
      await limited.check(automatic: true);
      expect(limited.status, UpdateStatus.idle, reason: 'automatic is silent');
      expect(limited.error, isNull);
      limited.dispose();

      status = 200;
      offline = true;
      final away = updater();
      await away.check();
      expect(away.error, contains("Couldn't reach GitHub"));
      away.dispose();
    });

    test('saves settings, checks once a day and honours skip', () async {
      final now = DateTime.utc(2026, 12, 5, 9);
      final first = updater(now: now);
      await first.load();
      await first.check(automatic: true);
      await first.skip();
      expect(first.bannerVisible, isFalse);
      await first.setAutoCheck(false);
      first.dispose();

      final saved = jsonDecode(
        File(p.join(temp.path, 'settings', 'updates.json')).readAsStringSync(),
      );
      expect(saved['skippedVersion'], '0.2.0');
      expect(saved['autoCheck'], isFalse);

      final second = updater(now: now.add(const Duration(hours: 3)));
      await second.load();
      expect(second.autoCheck, isFalse);
      await second.setAutoCheck(true);
      requested.clear();
      second.scheduleAutomaticCheck();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(requested, isEmpty, reason: 'checked under a day ago');
      // A manual check still offers the skipped version.
      await second.check();
      expect(second.bannerVisible, isTrue);
      second.dispose();

      final later = updater(now: now.add(const Duration(days: 2)));
      await later.load();
      requested.clear();
      later.scheduleAutomaticCheck();
      final clock = Stopwatch()..start();
      while ((requested.isEmpty || later.busy) &&
          clock.elapsed < const Duration(seconds: 10)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(requested, isNotEmpty);
      expect(later.status, UpdateStatus.available);
      expect(later.bannerVisible, isFalse, reason: 'skipped automatically');
      later.dispose();
    });

    test('downloads, verifies, stages and hands over to the helper', () async {
      UpdateHelperCommand? helper;
      final progress = <double>[];
      final u = updater(
        restart: (command) async {
          helper = command;
          return true;
        },
      );
      u.addListener(() {
        if (u.progress case final value?) progress.add(value);
      });
      await u.check();
      await u.downloadAndRestart();
      expect(u.error, isNull);
      expect(u.status, UpdateStatus.installing);
      expect(progress.last, 1.0);
      final staged = Directory('${install.path}.update');
      expect(File(p.join(staged.path, 'agp')).readAsStringSync(), 'new');
      expect(helper!.executable, '/bin/bash');
      expect(helper!.workingDirectory, isNot(install.path));
      expect(helper!.arguments, contains(install.path));
      expect(File(helper!.arguments.first).existsSync(), isTrue);
      u.dispose();
    });

    test('refuses a download that fails its checksum', () async {
      sums = '${'0' * 64}  duo-linux-x64.tar.gz\n';
      var restarted = false;
      final u = updater(restart: (_) async => restarted = true);
      await u.check();
      await u.downloadAndRestart();
      expect(restarted, isFalse);
      expect(u.status, UpdateStatus.available);
      expect(u.error, contains("didn't match"));
      expect(Directory('${install.path}.update').existsSync(), isFalse);
      final leftovers = Directory(p.join(temp.path, 'work'))
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.tar.gz'));
      expect(leftovers, isEmpty);
      expect(File(p.join(install.path, 'agp')).readAsStringSync(), 'old');
      u.dispose();
    });

    test('opens the download folder when it cannot replace itself', () async {
      final opened = <Directory>[];
      final u = updater(installable: false, opened: opened);
      await u.check();
      await u.downloadAndRestart();
      expect(u.status, UpdateStatus.manualInstall);
      expect(opened.single.path, u.downloadFolder!.path);
      expect(
        File(p.join(opened.single.path, 'duo-linux-x64.tar.gz')).existsSync(),
        isTrue,
      );
      u.dispose();
    });

    test('keeps the old version when Duo does not close', () async {
      final u = updater(restart: (_) async => false);
      await u.check();
      await u.downloadAndRestart();
      expect(u.error, contains("didn't close"));
      expect(Directory('${install.path}.update').existsSync(), isFalse);
      u.dispose();
    });
  });

  group('swap helper', () {
    late Directory temp;
    late Directory install;
    late Directory staged;
    late File result;
    late File marker;

    setUp(() {
      temp = Directory.systemTemp.createTempSync('duo-helper-');
      install = Directory(p.join(temp.path, 'Duo'))..createSync();
      staged = Directory(p.join(temp.path, 'Duo.update'))..createSync();
      result = File(p.join(temp.path, 'work', 'result.txt'));
      marker = File(p.join(temp.path, 'launched.txt'));
    });
    // A stand-in app may still be running from the folder for a moment.
    tearDown(() async {
      for (var i = 0; i < 50; i++) {
        try {
          temp.deleteSync(recursive: true);
          return;
        } on FileSystemException {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      }
    });

    String readMarker() {
      final clock = Stopwatch()..start();
      while (!marker.existsSync() && clock.elapsed.inSeconds < 10) {
        sleep(const Duration(milliseconds: 50));
      }
      return marker.existsSync() ? marker.readAsStringSync().trim() : '';
    }

    Future<int> runHelper(InstallLayout layout, int appPid) async {
      final command = await writeUpdateHelper(
        workDir: Directory(p.join(temp.path, 'work')),
        layout: layout,
        staged: staged,
        version: '0.2.0',
        result: result,
        appPid: appPid,
        windows: Platform.isWindows,
        timeoutSeconds: 20,
        healthSeconds: 1,
      );
      final run = await Process.run(
        command.executable,
        command.arguments,
        workingDirectory: command.workingDirectory,
      );
      return run.exitCode;
    }

    /// An app stand-in that writes which version started, then stays up
    /// past the helper's 1 s health check. [crash] exits at once instead.
    void writeApp(
      Directory dir,
      String version, {
      bool crash = false,
      bool executable = true,
    }) {
      if (Platform.isWindows) {
        File(p.join(dir.path, 'agp.cmd')).writeAsStringSync(
          '@echo $version> "${marker.path}"\r\n'
          '${crash ? 'exit /b 1' : 'ping -n 3 127.0.0.1 >nul'}\r\n',
        );
      } else {
        final file = File(p.join(dir.path, 'agp'))
          ..writeAsStringSync(
            '#!/bin/sh\necho $version > "${marker.path}"\n'
            '${crash ? 'exit 1' : 'sleep 2'}\n',
          );
        if (executable) Process.runSync('chmod', ['+x', file.path]);
      }
    }

    final exeName = Platform.isWindows ? 'agp.cmd' : 'agp';

    Future<int> exitedPid() async {
      final process = Platform.isWindows
          ? await Process.start('cmd', ['/c', 'exit 0'])
          : await Process.start('true', []);
      await process.exitCode;
      return process.pid;
    }

    test(
      'waits for Duo, swaps the folder, keeps a backup and relaunches',
      () async {
        writeApp(install, 'old');
        File(p.join(install.path, 'only-in-old.txt')).writeAsStringSync('x');
        writeApp(staged, 'new');
        final app = Platform.isWindows
            ? await Process.start('powershell.exe', [
                '-NoProfile',
                '-Command',
                'Start-Sleep -Milliseconds 800',
              ])
            : await Process.start('sleep', ['0.8']);
        final clock = Stopwatch()..start();
        final code = await runHelper(InstallLayout(install, exeName), app.pid);
        expect(code, 0);
        expect(clock.elapsedMilliseconds, greaterThan(500), reason: 'waited');
        expect(result.readAsStringSync().trim(), 'ok 0.2.0');
        expect(
          File('${result.path}.lock').existsSync(),
          isFalse,
          reason: 'lock removed on exit',
        );
        expect(staged.existsSync(), isFalse);
        expect(
          File(p.join(install.path, 'only-in-old.txt')).existsSync(),
          isFalse,
        );
        expect(
          File(p.join('${install.path}.previous', 'only-in-old.txt'))
              .existsSync(),
          isTrue,
        );
        expect(readMarker(), 'new');
      },
    );

    test(
      'a relaunched Duo leaves the helper alone and then shows its report',
      () async {
        final settings = Directory(p.join(temp.path, 'settings'))..createSync();
        final work = Directory(p.join(temp.path, 'work'));
        final report = File(p.join(settings.path, 'last-update.txt'));
        writeApp(install, 'old');
        // Runs for 2 s, past the helper's 1 s health check.
        writeApp(staged, 'new');
        final layout = InstallLayout(install, exeName);
        final command = await writeUpdateHelper(
          workDir: work,
          layout: layout,
          staged: staged,
          version: '0.2.0',
          result: report,
          appPid: await exitedPid(),
          windows: Platform.isWindows,
          timeoutSeconds: 20,
          healthSeconds: 1,
        );
        final helper = await Process.start(
          command.executable,
          command.arguments,
          workingDirectory: command.workingDirectory,
        );
        helper.stdout.drain<void>().ignore();
        helper.stderr.drain<void>().ignore();

        // The new version is up; the helper is in its health check. This is
        // the moment the relaunched Duo runs its startup cleanup.
        expect(readMarker(), 'new');
        expect(File('${report.path}.lock').existsSync(), isTrue);
        final relaunched = DesktopUpdater(
          settingsDirectory: settings,
          workDirectory: work,
          client: MockClient((_) async => http.Response('', 500)),
          platform: Platform.isWindows
              ? UpdatePlatform.windowsX64
              : UpdatePlatform.linuxX64,
          current: AppVersion.parse('0.2.0'),
          installable: true,
          layout: layout,
          helperPollInterval: const Duration(milliseconds: 50),
        );
        addTearDown(relaunched.dispose);
        await relaunched.load();
        expect(work.existsSync(), isTrue, reason: 'cleanup waits for helper');
        expect(relaunched.lastUpdateNote, isNull);

        expect(await helper.exitCode, 0);
        final clock = Stopwatch()..start();
        while (relaunched.lastUpdateNote == null &&
            clock.elapsed < const Duration(seconds: 10)) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        expect(relaunched.lastUpdateNote, 'Updated to 0.2.0.');
        expect(report.existsSync(), isFalse, reason: 'shown once');
        expect(File('${report.path}.lock').existsSync(), isFalse);
        expect(work.existsSync(), isFalse, reason: 'cleaned after the result');
      },
    );

    test('a stale helper lock does not block startup cleanup', () async {
      final settings = Directory(p.join(temp.path, 'settings'))..createSync();
      final work = Directory(p.join(temp.path, 'work'))..createSync();
      final report = File(p.join(settings.path, 'last-update.txt'))
        ..writeAsStringSync('ok 0.2.0\n');
      final lock = File('${report.path}.lock')..writeAsStringSync('1');
      lock.setLastModifiedSync(
        DateTime.now().subtract(const Duration(hours: 1)),
      );
      final u = DesktopUpdater(
        settingsDirectory: settings,
        workDirectory: work,
        client: MockClient((_) async => http.Response('', 500)),
        platform: UpdatePlatform.linuxX64,
        current: AppVersion.parse('0.2.0'),
        installable: false,
      );
      addTearDown(u.dispose);
      await u.load();
      expect(u.lastUpdateNote, 'Updated to 0.2.0.');
      expect(lock.existsSync(), isFalse);
      expect(work.existsSync(), isFalse);
    });

    test('rolls back when the new version crashes on start', () async {
      writeApp(install, 'old');
      writeApp(staged, 'new', crash: true);
      final code = await runHelper(
        InstallLayout(install, exeName),
        await exitedPid(),
      );
      expect(
        code,
        5,
        reason: result.existsSync() ? result.readAsStringSync() : 'no report',
      );
      expect(result.readAsStringSync(), contains('did not start'));
      expect(
        File(p.join(install.path, exeName)).readAsStringSync(),
        contains('old'),
      );
      expect(Directory('${staged.path}.failed').existsSync(), isTrue);
      // The new one ran and wrote "new"; then the old one is relaunched.
      final clock = Stopwatch()..start();
      while (readMarker() != 'old' && clock.elapsed.inSeconds < 10) {
        sleep(const Duration(milliseconds: 50));
      }
      expect(readMarker(), 'old');
    });

    test('rolls back when the new app is not executable', () async {
      if (!_keepsPosixModes(temp)) {
        markTestSkipped('This file system ignores the execute bit.');
        return;
      }
      writeApp(install, 'old');
      writeApp(staged, 'new', executable: false);
      final code = await runHelper(
        InstallLayout(install, exeName),
        await exitedPid(),
      );
      expect(code, 5);
      expect(result.readAsStringSync(), startsWith('rolled-back'));
      expect(readMarker(), 'old');
    }, skip: Platform.isWindows ? 'Windows has no execute bit.' : null);

    test('rolls back when the new folder has no app', () async {
      writeApp(install, 'old');
      File(p.join(staged.path, 'readme.txt')).writeAsStringSync('broken');
      final code = await runHelper(
        InstallLayout(install, exeName),
        await exitedPid(),
      );
      expect(code, 4);
      expect(result.readAsStringSync(), startsWith('rolled-back'));
      expect(File(p.join(install.path, exeName)).existsSync(), isTrue);
      expect(readMarker(), 'old');
    });

    test('changes nothing when the download is missing', () async {
      writeApp(install, 'old');
      staged.deleteSync();
      final code = await runHelper(
        InstallLayout(install, exeName),
        await exitedPid(),
      );
      expect(code, 3);
      expect(result.readAsStringSync(), startsWith('rolled-back'));
      expect(readMarker(), 'old');
    });

    test('passes paths with spaces as single arguments', () {
      final layout = InstallLayout(Directory('/opt/My Duo'), 'agp');
      final args = linuxUpdateHelperArguments(
        appPid: 1,
        layout: layout,
        staged: Directory('/opt/My Duo.update'),
        version: '1.0.0',
        result: File('/tmp/r t.txt'),
      );
      expect(args, contains('/opt/My Duo'));
      final win = windowsUpdateHelperArguments(
        appPid: 1,
        layout: InstallLayout(Directory(r'C:\Program Files\Duo'), 'agp.exe'),
        staged: Directory(r'C:\Program Files\Duo.update'),
        version: '1.0.0',
        result: File(r'C:\Temp\r.txt'),
      );
      expect(win[win.indexOf('-Install') + 1], r'C:\Program Files\Duo');
      expect(windowsUpdateHelper.codeUnits.every((c) => c < 128), isTrue);
    });
  }, skip: Platform.isMacOS ? 'Releases cover Windows and Linux.' : null);
}
