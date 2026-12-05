import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'update_release.dart';

/// Where the running app is installed, and the sibling folders an update
/// uses. Duo's data lives elsewhere (see `launchDesktop`), so swapping this
/// folder never touches the workspace, settings or keyring.
final class InstallLayout {
  InstallLayout(this.installDir, this.executableName);

  /// The folder that holds the running binary.
  factory InstallLayout.current() {
    final executable = Platform.resolvedExecutable;
    return InstallLayout(
      Directory(p.dirname(executable)),
      p.basename(executable),
    );
  }

  final Directory installDir;
  final String executableName;

  /// Where the new version is unpacked: next to the install folder, so the
  /// swap is a rename on the same volume.
  Directory get stagingDir => Directory('${installDir.path}.update');

  /// The previous version, kept after a successful update.
  Directory get backupDir => Directory('${installDir.path}.previous');

  String get executable => p.join(installDir.path, executableName);

  /// Whether Duo can create folders beside its install folder and write
  /// inside it. Both are needed to rename it.
  Future<bool> canReplace() async {
    final suffix = Random().nextInt(1 << 32).toRadixString(16);
    final parent = installDir.parent;
    final probes = [
      Directory(p.join(parent.path, '.duo-update-probe-$suffix')),
      Directory(p.join(installDir.path, '.duo-update-probe-$suffix')),
    ];
    try {
      if (!await installDir.exists()) return false;
      for (final probe in probes) {
        await probe.create();
        await probe.delete();
      }
      return true;
    } on FileSystemException {
      for (final probe in probes) {
        try {
          if (await probe.exists()) await probe.delete();
        } on FileSystemException {
          // Nothing more to clean up.
        }
      }
      return false;
    }
  }
}

/// Unpacks a release archive into [target] and returns the folder that holds
/// [executableName] (the archive root, or its single top-level folder).
///
/// When [expectedSha256] is given, the archive is opened once, hashed through
/// that handle, and unpacked from the same handle, so the bytes that were
/// checked are the bytes that are used. A link at [archive] is refused.
///
/// Refuses entries that would land outside [target], absolute paths and
/// links that point outside the archive.
Future<Directory> extractUpdateArchive(
  File archive,
  Directory target, {
  required String executableName,
  String? expectedSha256,
  Directory? scratch,
}) async {
  final name = archive.path.toLowerCase();
  final isZip = name.endsWith('.zip');
  final isTarGz = name.endsWith('.tar.gz') || name.endsWith('.tgz');
  if (!isZip && !isTarGz) {
    throw const UpdateFailure(
      UpdateFailureKind.invalid,
      'The update is not a .zip or .tar.gz file.',
    );
  }
  await refuseLinkedPath(archive.path, within: scratch?.path);
  final handle = await archive.open();
  try {
    if (expectedSha256 != null) {
      final actual = await _hashHandle(handle);
      if (actual != expectedSha256.toLowerCase()) {
        throw const UpdateFailure(
          UpdateFailureKind.checksum,
          'The update changed after it was checked, so Duo did not install '
          'it.',
        );
      }
    }
    if (await target.exists()) await target.delete(recursive: true);
    await target.create(recursive: true);
    if (isZip) {
      await handle.setPosition(0);
      final input = InputFileStream.withFileHandle(_OpenFileHandle(handle));
      await _writeEntries(ZipDecoder().decodeStream(input), target);
    } else {
      // Gunzip into a fresh private file and read it back through the same
      // handle, never by path.
      final temp = await (scratch ?? Directory.systemTemp).createTemp(
        'duo-tar-',
      );
      await restrictToOwner(temp);
      final tar = await File(p.join(temp.path, 'update.tar'))
          .open(mode: FileMode.write);
      try {
        await handle.setPosition(0);
        final sink = _HandleSink(tar);
        final inflate = gzip.decoder.startChunkedConversion(sink);
        await for (final chunk in _readChunks(handle)) {
          inflate.add(chunk);
        }
        inflate.close();
        await tar.setPosition(0);
        final input = InputFileStream.withFileHandle(_OpenFileHandle(tar));
        await _writeEntries(TarDecoder().decodeStream(input), target);
      } finally {
        await tar.close();
        await temp.delete(recursive: true);
      }
    }
  } finally {
    await handle.close();
  }
  if (await File(p.join(target.path, executableName)).exists()) return target;
  final children = await target.list().toList();
  if (children case [final Directory only]
      when await File(p.join(only.path, executableName)).exists()) {
    return only;
  }
  throw UpdateFailure(
    UpdateFailureKind.invalid,
    "The update doesn't contain $executableName.",
  );
}

/// SHA-256 of everything readable from [handle], from the start.
Future<String> _hashHandle(RandomAccessFile handle) async {
  await handle.setPosition(0);
  final out = _DigestCapture();
  final hasher = sha256.startChunkedConversion(out);
  await for (final chunk in _readChunks(handle)) {
    hasher.add(chunk);
  }
  hasher.close();
  return out.value.toString();
}

Stream<Uint8List> _readChunks(RandomAccessFile handle) async* {
  while (true) {
    final chunk = await handle.read(1 << 20);
    if (chunk.isEmpty) return;
    yield chunk;
  }
}

/// Throws when [path], or any folder between it and [within] (inclusive),
/// is a symbolic link. Update files only live in Duo's own folders, so a
/// link there means something redirected them. Folders above [within] belong
/// to the system (some distributions link /home) and aren't checked.
Future<void> refuseLinkedPath(String path, {String? within}) async {
  var current = p.normalize(p.absolute(path));
  final root = within == null ? null : p.normalize(p.absolute(within));
  while (true) {
    if (await FileSystemEntity.isLink(current)) {
      throw UpdateFailure(
        UpdateFailureKind.invalid,
        'An update file or folder is a link ($current), so Duo refused to '
        'use it.',
      );
    }
    if (root == null || current == root || !p.isWithin(root, current)) return;
    current = p.dirname(current);
  }
}

/// Makes [dir] private to the current user on Linux (0700). Windows folders
/// under the user profile are already private.
Future<void> restrictToOwner(Directory dir) async {
  if (Platform.isWindows) return;
  final result = await Process.run('chmod', ['700', dir.path]);
  if (result.exitCode != 0) {
    throw UpdateFailure(
      UpdateFailureKind.invalid,
      "Duo couldn't make ${dir.path} private, so it stopped the update.",
    );
  }
}

/// Lets the archive package read from a file Duo already opened.
class _OpenFileHandle extends AbstractFileHandle {
  _OpenFileHandle(this._file) : _length = _file.lengthSync();

  final RandomAccessFile _file;
  final int _length;
  int _position = 0;

  @override
  int get position => _position;

  @override
  set position(int value) {
    if (value == _position) return;
    _position = value;
    _file.setPositionSync(value);
  }

  @override
  int get length => _length;

  @override
  bool get isOpen => true;

  // The caller owns the file and closes it.
  @override
  Future<void> close() async {}

  @override
  void closeSync() {}

  @override
  int readInto(Uint8List buffer, [int? length]) {
    if (_file.positionSync() != _position) _file.setPositionSync(_position);
    final size = _file.readIntoSync(buffer, 0, length);
    _position += size;
    return size;
  }

  @override
  void writeFromSync(List<int> buffer, [int start = 0, int? end]) =>
      throw UnsupportedError('Update archives are read-only.');
}

class _HandleSink implements Sink<List<int>> {
  _HandleSink(this._file);

  final RandomAccessFile _file;

  @override
  void add(List<int> data) => _file.writeFromSync(data);

  @override
  void close() {}
}

class _DigestCapture implements Sink<Digest> {
  late Digest value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}

Future<void> _writeEntries(Archive archive, Directory target) async {
  final root = p.normalize(p.absolute(target.path));
  for (final entry in archive) {
    final relative = entry.name.replaceAll('\\', '/');
    final parts = p.posix
        .split(relative)
        .where((part) => part.isNotEmpty && part != '.')
        .toList();
    if (parts.isEmpty) continue;
    if (p.posix.isAbsolute(relative) ||
        relative.contains(':') ||
        parts.contains('..')) {
      throw UpdateFailure(
        UpdateFailureKind.invalid,
        'The update contains an unsafe path: ${entry.name}',
      );
    }
    final destination = p.normalize(p.join(root, p.joinAll(parts)));
    if (!p.isWithin(root, destination)) {
      throw UpdateFailure(
        UpdateFailureKind.invalid,
        'The update contains an unsafe path: ${entry.name}',
      );
    }
    if (entry.isSymbolicLink) {
      final link = entry.symbolicLink!;
      final resolved = p.normalize(p.join(p.dirname(destination), link));
      if (p.isAbsolute(link) || !p.isWithin(root, resolved)) {
        throw UpdateFailure(
          UpdateFailureKind.invalid,
          'The update contains a link outside its folder: ${entry.name}',
        );
      }
      await Directory(p.dirname(destination)).create(recursive: true);
      await Link(destination).create(link);
      continue;
    }
    if (entry.isDirectory) {
      await Directory(destination).create(recursive: true);
      continue;
    }
    await Directory(p.dirname(destination)).create(recursive: true);
    final output = OutputFileStream(destination);
    try {
      entry.writeContent(output);
    } finally {
      await output.close();
    }
    // New files are 0644 under the usual umask; only executables need more.
    final mode = entry.unixPermissions;
    if (!Platform.isWindows && mode & 0x49 != 0) {
      await Process.run('chmod', [mode.toRadixString(8), destination]);
    }
  }
}

/// How the swap helper is started once Duo is about to exit.
final class UpdateHelperCommand {
  const UpdateHelperCommand(
    this.executable,
    this.arguments, {
    required this.workingDirectory,
  });

  final String executable;
  final List<String> arguments;

  /// Outside the install folder, so the helper never holds it open.
  final String workingDirectory;
}

/// Writes the platform's swap helper into [workDir] and returns the command
/// that runs it.
///
/// The helper waits for [appPid] to exit, renames the install folder to its
/// backup, renames [staged] into place, and starts the app. If the new app
/// can't start or exits within [healthSeconds], it puts the backup back and
/// starts the old version. On failure it
/// renames the backup back and starts the old version. It writes one line to
/// [result] (and holds `<result>.lock` while it runs): `ok <version>`,
/// `rolled-back <reason>`, `cancelled <reason>` or
/// `failed <reason>`.
Future<UpdateHelperCommand> writeUpdateHelper({
  required Directory workDir,
  required InstallLayout layout,
  required Directory staged,
  required String version,
  required File result,
  required int appPid,
  bool windows = false,
  int timeoutSeconds = 600,
  int healthSeconds = 15,
}) async {
  await workDir.create(recursive: true);
  if (windows) {
    final script = File(p.join(workDir.path, 'apply-update.ps1'));
    await script.writeAsString(windowsUpdateHelper, flush: true);
    return UpdateHelperCommand('powershell.exe', [
      '-NoProfile',
      '-NonInteractive',
      '-ExecutionPolicy',
      'Bypass',
      '-WindowStyle',
      'Hidden',
      '-File',
      script.path,
      ...windowsUpdateHelperArguments(
        appPid: appPid,
        layout: layout,
        staged: staged,
        version: version,
        result: result,
        timeoutSeconds: timeoutSeconds,
        healthSeconds: healthSeconds,
      ),
    ], workingDirectory: workDir.path);
  }
  final script = File(p.join(workDir.path, 'apply-update.sh'));
  await script.writeAsString(linuxUpdateHelper, flush: true);
  return UpdateHelperCommand('/bin/bash', [
    script.path,
    ...linuxUpdateHelperArguments(
      appPid: appPid,
      layout: layout,
      staged: staged,
      version: version,
      result: result,
      timeoutSeconds: timeoutSeconds,
      healthSeconds: healthSeconds,
    ),
  ], workingDirectory: workDir.path);
}

List<String> windowsUpdateHelperArguments({
  required int appPid,
  required InstallLayout layout,
  required Directory staged,
  required String version,
  required File result,
  int timeoutSeconds = 600,
  int healthSeconds = 15,
}) => [
  '-AppPid',
  '$appPid',
  '-Install',
  layout.installDir.path,
  '-Staged',
  staged.path,
  '-Exe',
  layout.executable,
  '-Version',
  version,
  '-Result',
  result.path,
  '-TimeoutSeconds',
  '$timeoutSeconds',
  '-HealthSeconds',
  '$healthSeconds',
];

List<String> linuxUpdateHelperArguments({
  required int appPid,
  required InstallLayout layout,
  required Directory staged,
  required String version,
  required File result,
  int timeoutSeconds = 600,
  int healthSeconds = 15,
}) => [
  '$appPid',
  layout.installDir.path,
  staged.path,
  layout.executable,
  version,
  result.path,
  '$timeoutSeconds',
  '$healthSeconds',
];

/// Windows PowerShell 5.1 helper. ASCII only, so it reads the same with or
/// without a byte-order mark.
const String windowsUpdateHelper = r'''
param(
  [Parameter(Mandatory = $true)][int]$AppPid,
  [Parameter(Mandatory = $true)][string]$Install,
  [Parameter(Mandatory = $true)][string]$Staged,
  [Parameter(Mandatory = $true)][string]$Exe,
  [Parameter(Mandatory = $true)][string]$Version,
  [Parameter(Mandatory = $true)][string]$Result,
  [int]$TimeoutSeconds = 600,
  [int]$HealthSeconds = 15
)
$ErrorActionPreference = 'Stop'

# While this lock exists, the relaunched Duo leaves the update folders alone
# and waits for the final result.
$Lock = "$Result.lock"
try { Set-Content -LiteralPath $Lock -Value $PID -Encoding ASCII } catch { }
function Finish([int]$Code) {
  Remove-Item -LiteralPath $Lock -Force -ErrorAction SilentlyContinue
  exit $Code
}

function Write-Result([string]$Line) {
  try { Set-Content -LiteralPath $Result -Value $Line -Encoding UTF8 } catch { }
}

function Start-Duo {
  try {
    Start-Process -FilePath $Exe -WorkingDirectory (Split-Path -Parent $Exe) | Out-Null
  } catch { }
}

# Antivirus scanners and Explorer can hold a folder for a moment after the
# app exits, so each rename retries for up to 10 seconds.
function Move-WithRetry([string]$From, [string]$To) {
  for ($i = 0; $i -lt 40; $i++) {
    try {
      Move-Item -LiteralPath $From -Destination $To -ErrorAction Stop
      return $true
    } catch {
      Start-Sleep -Milliseconds 250
    }
  }
  return $false
}

$deadline = (Get-Date).AddSeconds($TimeoutSeconds)
while (Get-Process -Id $AppPid -ErrorAction SilentlyContinue) {
  if ((Get-Date) -ge $deadline) {
    Write-Result 'cancelled Duo did not close, so nothing was changed.'
    Finish 2
  }
  Start-Sleep -Milliseconds 200
}

if (-not (Test-Path -LiteralPath $Staged -PathType Container)) {
  Write-Result 'rolled-back The downloaded update was missing, so nothing was changed.'
  Start-Duo
  Finish 3
}

# Keep one backup. If an old one can't be removed, use a fresh name.
$Backup = "$Install.previous"
if (Test-Path -LiteralPath $Backup) {
  try {
    Remove-Item -LiteralPath $Backup -Recurse -Force -ErrorAction Stop
  } catch {
    $Backup = "$Install.previous-" + (Get-Date -Format 'yyyyMMddHHmmss')
  }
}

if (-not (Move-WithRetry $Install $Backup)) {
  Write-Result 'rolled-back The Duo folder was still in use, so nothing was changed.'
  Start-Duo
  Finish 3
}

if (-not (Move-WithRetry $Staged $Install) -or -not (Test-Path -LiteralPath $Exe -PathType Leaf)) {
  if (Test-Path -LiteralPath $Install) {
    Move-WithRetry $Install "$Staged.failed" | Out-Null
  }
  if (Move-WithRetry $Backup $Install) {
    Write-Result 'rolled-back The new version could not be put in place, so Duo kept the old one.'
  } else {
    Write-Result "failed The update could not finish. The old version is in $Backup."
  }
  Start-Duo
  Finish 4
}

# Start the new version and make sure it keeps running. One that can't start
# or exits straight away (a crash, a missing DLL) is rolled back.
$started = $false
try {
  $app = Start-Process -FilePath $Exe -WorkingDirectory (Split-Path -Parent $Exe) -PassThru
  $started = ($HealthSeconds -le 0) -or -not $app.WaitForExit($HealthSeconds * 1000)
} catch { }
if (-not $started) {
  Remove-Item -LiteralPath "$Staged.failed" -Recurse -Force -ErrorAction SilentlyContinue
  Move-WithRetry $Install "$Staged.failed" | Out-Null
  if (Move-WithRetry $Backup $Install) {
    Write-Result 'rolled-back The new version did not start, so Duo went back to the old one.'
  } else {
    Write-Result "failed The new version did not start. The old version is in $Backup."
  }
  Start-Duo
  Finish 5
}

Write-Result "ok $Version"
Finish 0
''';

/// Linux helper for the tarball install. Bash, because every desktop
/// distribution ships it and `kill -0` and /proc make the checks simple.
const String linuxUpdateHelper = r'''#!/bin/bash
set -u
pid=$1
install=$2
staged=$3
exe=$4
version=$5
result=$6
timeout=${7:-600}
health=${8:-15}

# While this lock exists, the relaunched Duo leaves the update folders alone
# and waits for the final result. Removed on every exit, after the result.
lock="$result.lock"
printf '%s\n' "$$" > "$lock" 2>/dev/null || true
trap 'rm -f -- "$lock"' EXIT

write_result() { printf '%s\n' "$1" > "$result" 2>/dev/null || true; }

start_duo() {
  (
    cd "$(dirname "$exe")" || exit 0
    nohup "$exe" </dev/null >/dev/null 2>&1 &
  )
}

# Starts the new version and checks it is still running after $health
# seconds. A zombie counts as exited.
launch_new() {
  [ -x "$exe" ] || return 1
  cd "$(dirname "$exe")" || return 1
  nohup "$exe" </dev/null >/dev/null 2>&1 &
  child=$!
  cd / || true
  [ "$health" -le 0 ] && return 0
  # Count 0.2 s steps: $SECONDS only has whole-second resolution, so a short
  # window could end before the first check.
  steps=$((health * 5))
  i=0
  while [ "$i" -lt "$steps" ]; do
    still_running || return 1
    sleep 0.2
    i=$((i + 1))
  done
  still_running
}

still_running() {
  state=$(awk '{print $3}' "/proc/$child/stat" 2>/dev/null)
  [ -n "$state" ] && [ "$state" != Z ]
}

move_with_retry() {
  for _ in $(seq 1 40); do
    if [ ! -e "$2" ] && mv -T "$1" "$2" 2>/dev/null; then return 0; fi
    sleep 0.25
  done
  return 1
}

deadline=$((SECONDS + timeout))
while kill -0 "$pid" 2>/dev/null; do
  if [ "$SECONDS" -ge "$deadline" ]; then
    write_result 'cancelled Duo did not close, so nothing was changed.'
    exit 2
  fi
  sleep 0.2
done

if [ ! -d "$staged" ]; then
  write_result 'rolled-back The downloaded update was missing, so nothing was changed.'
  start_duo
  exit 3
fi

backup="$install.previous"
if [ -e "$backup" ] && ! rm -rf -- "$backup" 2>/dev/null; then
  backup="$install.previous-$(date +%Y%m%d%H%M%S)"
fi

if ! move_with_retry "$install" "$backup"; then
  write_result 'rolled-back The Duo folder was still in use, so nothing was changed.'
  start_duo
  exit 3
fi

if ! move_with_retry "$staged" "$install" || [ ! -f "$exe" ]; then
  if [ -e "$install" ]; then move_with_retry "$install" "$staged.failed" || true; fi
  if move_with_retry "$backup" "$install"; then
    write_result 'rolled-back The new version could not be put in place, so Duo kept the old one.'
  else
    write_result "failed The update could not finish. The old version is in $backup."
  fi
  start_duo
  exit 4
fi

if ! launch_new; then
  rm -rf -- "$staged.failed" 2>/dev/null
  move_with_retry "$install" "$staged.failed" || true
  if move_with_retry "$backup" "$install"; then
    write_result 'rolled-back The new version did not start, so Duo went back to the old one.'
  else
    write_result "failed The new version did not start. The old version is in $backup."
  fi
  start_duo
  exit 5
fi

write_result "ok $version"
exit 0
''';
