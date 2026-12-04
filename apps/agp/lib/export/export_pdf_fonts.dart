import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'export_pdf_opentype.dart';

final class PdfGlyphCoverageException implements Exception {
  static const message =
      "This PDF can't display some characters on this computer. Export as Word "
      'or Markdown instead, or install a font that covers them.';
}

Future<List<pw.Font>> pdfFallbackFonts(
  Set<int> missing, {
  Iterable<String>? fontPaths,
}) async {
  if (missing.isEmpty) return const [];
  final result = <pw.Font>[];
  for (final path in fontPaths ?? await _systemFontPaths()) {
    try {
      final file = await File(path).readAsBytes();
      for (final face in _fontFaces(file)) {
        try {
          final font = TtfParser(face);
          final kind = font.tableOffsets.containsKey('CFF ');
          final os2 = font.tableOffsets['OS/2'];
          if (os2 == null || font.tableSize['OS/2']! < 10) continue;
          final embedding = face.getUint16(os2 + 8);
          if ((embedding & 0x202) != 0 || !kind && (embedding & 0x100) != 0) {
            continue; // Embedding restricted, bitmap-only, or no TTF subsetting.
          }
          if (!kind &&
              (!font.unicode || font.glyphOffsets.isEmpty && !font.isBitmap)) {
            continue;
          }
          final covered = missing.where((rune) {
            final glyph = font.charToGlyphIndexMap[rune];
            return glyph != null &&
                glyph > 0 &&
                glyph < font.numGlyphs &&
                (kind ||
                    (font.isBitmap
                        ? font.getBitmap(rune) != null
                        : font.glyphSizes[glyph] > 0 ||
                              String.fromCharCode(rune).trim().isEmpty));
          }).toList();
          if (covered.isEmpty) continue;
          if (kind) {
            final subset = (embedding & 0x100) == 0
                ? await subsetOpenTypeFont(font, covered)
                : null;
            result.add(subset ?? OpenTypePdfFont(font));
          } else {
            result.add(pw.Font.ttf(face));
          }
          missing.removeAll(covered);
          if (missing.isEmpty) return result;
        } on FormatException {
          // An unsupported face does not prevent us from trying other fonts.
        } on RangeError {
          // Ignore invalid table offsets.
        } on AssertionError {
          // The PDF parser rejects unsupported SFNT flavours in debug mode.
        }
      }
    } on FileSystemException {
      // A system font may have been removed after discovery.
    } on RangeError {
      // Ignore invalid collection offsets.
    }
  }
  throw PdfGlyphCoverageException();
}

Future<List<String>> _systemFontPaths() async {
  final found = <String>{};
  final directories = <String>[];
  if (Platform.isLinux) {
    try {
      final fonts = await Process.run('fc-list', ['-f', '%{file}\n']);
      if (fonts.exitCode == 0) {
        found.addAll((fonts.stdout as String).split('\n').where(p.isAbsolute));
      }
    } on ProcessException {
      // Some minimal Linux installations do not ship the fontconfig CLI.
    }
    directories.addAll(['/usr/share/fonts', '/usr/local/share/fonts']);
  } else if (Platform.isWindows) {
    final windows = Platform.environment['WINDIR'];
    final local = Platform.environment['LOCALAPPDATA'];
    if (windows != null) directories.add(p.join(windows, 'Fonts'));
    if (local != null) {
      directories.add(p.join(local, 'Microsoft', 'Windows', 'Fonts'));
    }
  } else if (Platform.isMacOS) {
    directories.addAll(['/System/Library/Fonts', '/Library/Fonts']);
    for (final root in [
      '/System/Library/AssetsV2',
      '/System/Library/AssetsV2/PreinstalledAssetsV2/InstallWithOs',
    ]) {
      try {
        await for (final entry in Directory(root).list(followLinks: false)) {
          if (entry is Directory &&
              p.basename(entry.path).startsWith('com_apple_MobileAsset_Font')) {
            directories.add(entry.path);
          }
        }
      } on FileSystemException {
        // This OS version may not use font assets.
      }
    }
    final home = Platform.environment['HOME'];
    if (home != null) directories.add(p.join(home, 'Library', 'Fonts'));
  }

  for (final root in directories) {
    try {
      await for (final entry in Directory(root).list(recursive: true)) {
        if (entry is File || entry is Link) found.add(entry.path);
      }
    } on FileSystemException {
      // The optional font directory is missing or cannot be read.
    }
  }
  final fonts = found.where((path) {
    return const {
          '.ttf',
          '.ttc',
          '.otf',
          '.otc',
        }.contains(p.extension(path).toLowerCase()) &&
        !p.basename(path).toLowerCase().contains('lastresort');
  }).toList();
  final preferred = RegExp(
    r'notosanscjk|msyh|yugoth|malgun|pingfang',
    caseSensitive: false,
  );
  bool preferredRegular(String path) =>
      preferred.hasMatch(p.basename(path)) &&
      !RegExp(
        r'bold|light|medium|bd\.',
        caseSensitive: false,
      ).hasMatch(p.basename(path));
  fonts.sort((a, b) {
    final priority = (preferredRegular(b) ? 1 : 0).compareTo(
      preferredRegular(a) ? 1 : 0,
    );
    return priority == 0 ? a.compareTo(b) : priority;
  });
  return fonts;
}

// Collections store absolute table offsets and share tables among faces.
// Repack each requested face into an independent SFNT for the PDF parser.
Iterable<ByteData> _fontFaces(Uint8List file) sync* {
  final data = ByteData.sublistView(file);
  if (data.lengthInBytes < 12) return;
  const ttc = 0x74746366;
  const ttf = 0x00010000;
  const otf = 0x4f54544f;
  final format = data.getUint32(0);
  if (format != ttc) {
    if (format == ttf || format == otf) yield data;
    return;
  }
  final faces = data.getUint32(8);
  if (faces > (file.length - 12) ~/ 4) return;
  for (var f = 0; f < faces; f++) {
    final start = data.getUint32(12 + 4 * f);
    final kind = data.getUint32(start);
    if (kind != ttf && kind != otf) continue;
    final tables = data.getUint16(start + 4);
    final end = 12 + tables * 16;
    final bytes = BytesBuilder()
      ..add(Uint8List.sublistView(file, start, start + end));
    final offsets = <int>[];
    int? head;
    for (var i = 0; i < tables; i++) {
      final record = start + 12 + i * 16;
      final offset = data.getUint32(record + 8);
      final length = data.getUint32(record + 12);
      if (data.getUint32(record) == 0x68656164) head = bytes.length;
      offsets.add(bytes.length);
      bytes.add(Uint8List.sublistView(file, offset, offset + length));
      bytes.add(Uint8List((-length) & 3));
    }
    final face = ByteData.sublistView(bytes.takeBytes());
    for (final (i, offset) in offsets.indexed) {
      face.setUint32(12 + i * 16 + 8, offset);
    }
    if (head != null) {
      face.setUint32(head + 8, 0);
      var checksum = 0;
      for (var i = 0; i < face.lengthInBytes; i += 4) {
        checksum = (checksum + face.getUint32(i)) & 0xffffffff;
      }
      face.setUint32(head + 8, (0xb1b0afba - checksum) & 0xffffffff);
    }
    yield face;
  }
}
