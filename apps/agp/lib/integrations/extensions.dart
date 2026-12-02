import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart'
    show CompressionType, InputMemoryStream, ZipDirectory, getCrc32;
import 'package:crypto/crypto.dart';

import 'models.dart';
import 'transport.dart';

const extensionManifestName = 'agp-extension.json';
const _manifestLimit = 16 * 1024;
const _zipLimit = 64 * 1024;

class IntegrationExtension {
  IntegrationExtension._({
    required this.id,
    required this.name,
    required this.origin,
    required this.digest,
    required List<IntegrationDestination> requests,
    required this.manifest,
  }) : requests = List.unmodifiable(requests);

  final String id;
  final String name;
  final String origin;
  final String digest;
  final List<IntegrationDestination> requests;
  final String manifest;

  static IntegrationExtension parse(List<int> bytes, String origin) {
    try {
      if (bytes.length > _manifestLimit) throw const FormatException();
      final manifest = utf8.decode(bytes);
      final root = jsonDecode(manifest);
      if (root
          case {
            'version': 1,
            'id': final String id,
            'name': final String name,
            'permissions': final List<Object?> permissions,
          }
          when root is Map<String, Object?> &&
              root.length == 4 &&
              _isExtensionId(id) &&
              validText(name, 80) &&
              permissions.isNotEmpty &&
              permissions.length <= 12) {
        final requests = <IntegrationDestination>{};
        for (final permission in permissions) {
          if (permission
              case {
                'operation': final String operationName,
                'target': final String target,
              }
              when permission is Map<String, Object?> &&
                  permission.length == 2) {
            final operation = IntegrationOperation.values.byName(operationName);
            if (operation.accepts(target) &&
                requests.add((operation: operation, target: target))) {
              continue;
            }
          }
          throw const FormatException();
        }
        return IntegrationExtension._(
          id: id,
          name: name,
          origin: origin,
          digest: sha256.convert(bytes).toString(),
          requests: requests.toList(),
          manifest: manifest,
        );
      }
    } on FormatException {
      // Return only the schema error, never the untrusted manifest.
    } on ArgumentError {
      // Unknown operation.
    }
    throw const IntegrationFailure(
      'Use a version 1 extension manifest with supported operations and exact destinations.',
    );
  }
}

class ExtensionImporter {
  ExtensionImporter(this.transport);
  final IntegrationTransport transport;

  Future<IntegrationExtension> fromZip(File file) async {
    final Uint8List zip;
    try {
      zip = await readBounded(file.openRead(), _zipLimit);
    } on FileSystemException {
      throw const IntegrationFailure(
        'AGP could not read the selected ZIP file.',
      );
    }
    final Uint8List manifest;
    try {
      final directory = ZipDirectory()..read(InputMemoryStream(zip));
      final header = directory.fileHeaders.single;
      final entry = header.file!;
      final fileType = (header.externalFileAttributes >> 16) & 0xf000;
      if (directory.numberOfThisDisk != 0 ||
          directory.totalCentralDirectoryEntries != 1 ||
          header.filename != extensionManifestName ||
          entry.filename != extensionManifestName ||
          (fileType != 0 && fileType != 0x8000) ||
          entry.flags & 1 != 0 ||
          !{0, 8}.contains(header.compressionMethod) ||
          header.uncompressedSize > _manifestLimit) {
        throw const FormatException();
      }
      final raw = entry.getRawContent();
      manifest = switch (entry.compressionMethod) {
        CompressionType.none => raw,
        CompressionType.deflate => await readBounded(
          Stream<List<int>>.value(raw).transform(ZLibCodec(raw: true).decoder),
          _manifestLimit,
        ),
        _ => throw const FormatException(),
      };
      if (manifest.length != header.uncompressedSize ||
          getCrc32(manifest) != header.crc32) {
        throw const FormatException();
      }
    } catch (_) {
      throw const IntegrationFailure(
        'Choose a ZIP containing only agp-extension.json at its root.',
      );
    }
    return IntegrationExtension.parse(
      manifest,
      'ZIP · ${file.uri.pathSegments.last}',
    );
  }

  Future<IntegrationExtension> fromGitHub(Uri pin) async {
    final parts = pin.pathSegments;
    if (pin.scheme != 'https' ||
        pin.host != 'github.com' ||
        pin.hasPort ||
        pin.userInfo.isNotEmpty ||
        pin.hasQuery ||
        pin.hasFragment ||
        parts.length != 4 ||
        parts[2] != 'tree' ||
        !_isGitHubOwner(parts[0]) ||
        !_isGitHubRepository(parts[1]) ||
        parts[1] == '.' ||
        parts[1] == '..' ||
        !_isCommitSha(parts[3])) {
      throw const IntegrationFailure(
        'Use a public GitHub repository URL ending in /tree/ and a full commit SHA.',
      );
    }
    final response = await transport.request(
      'GET',
      Uri.https(
        'raw.githubusercontent.com',
        '/${parts[0]}/${parts[1]}/${parts[3]}/$extensionManifestName',
      ),
      maxBytes: _manifestLimit,
    );
    if (response.status != 200) {
      throw IntegrationFailure(
        'GitHub did not return the pinned manifest (HTTP ${response.status}).',
      );
    }
    return IntegrationExtension.parse(response.body, pin.toString());
  }
}

bool _isAsciiDigit(int code) => code >= 0x30 && code <= 0x39;

bool _isAsciiLowercase(int code) => code >= 0x61 && code <= 0x7a;

bool _isAsciiAlphanumeric(int code) =>
    _isAsciiDigit(code) ||
    _isAsciiLowercase(code) ||
    (code >= 0x41 && code <= 0x5a);

bool _isExtensionId(String value) =>
    value.length >= 3 &&
    value.length <= 64 &&
    _isAsciiLowercase(value.codeUnitAt(0)) &&
    value.codeUnits
        .skip(1)
        .every(
          (code) =>
              _isAsciiLowercase(code) || _isAsciiDigit(code) || code == 0x2d,
        );

bool _isGitHubOwner(String value) =>
    value.isNotEmpty &&
    value.length <= 39 &&
    _isAsciiAlphanumeric(value.codeUnitAt(0)) &&
    value.codeUnits
        .skip(1)
        .every((code) => _isAsciiAlphanumeric(code) || code == 0x2d);

bool _isGitHubRepository(String value) =>
    value.isNotEmpty &&
    value.length <= 100 &&
    value.codeUnits.every(
      (code) =>
          _isAsciiAlphanumeric(code) ||
          code == 0x5f ||
          code == 0x2e ||
          code == 0x2d,
    );

bool _isCommitSha(String value) =>
    value.length == 40 &&
    value.codeUnits.every(
      (code) => _isAsciiDigit(code) || (code >= 0x61 && code <= 0x66),
    );
