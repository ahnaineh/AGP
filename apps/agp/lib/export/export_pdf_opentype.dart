// The widget API exposes a custom Font hook, but its PDF dictionary types
// are not all exported from package:pdf/pdf.dart.
// ignore_for_file: implementation_imports
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart';
import 'package:pdf/src/pdf/format/array.dart';
import 'package:pdf/src/pdf/format/dict.dart';
import 'package:pdf/src/pdf/format/num.dart';
import 'package:pdf/src/pdf/format/string.dart';
import 'package:pdf/src/pdf/obj/object_stream.dart';
import 'package:pdf/widgets.dart' as pw;

/// Subset CFF outlines with the HarfBuzz tool supplied by the Flutter SDK.
Future<OpenTypePdfFont?> subsetOpenTypeFont(
  TtfParser face,
  List<int> runes,
) async {
  final name = Platform.isWindows ? 'font-subset.exe' : 'font-subset';
  final runner = Platform.resolvedExecutable;
  final directory = p.dirname(runner);
  // Flutter tests run beside the SDK tool. Desktop builds install their copy.
  final helper = p.basenameWithoutExtension(runner) == 'flutter_tester'
      ? p.join(directory, name)
      : p.join(directory, 'data', name);
  if (!await File(helper).exists()) return null;

  Directory? temp;
  Process? process;
  try {
    temp = await Directory.systemTemp.createTemp('agp-pdf-font-');
    final source = File(p.join(temp.path, 'source.otf'));
    final output = File(p.join(temp.path, 'subset.otf'));
    await source.writeAsBytes(
      face.bytes.buffer.asUint8List(
        face.bytes.offsetInBytes,
        face.bytes.lengthInBytes,
      ),
    );
    process = await Process.start(helper, [output.path, source.path]);
    process.stdin.writeln(runes.join(' '));
    final results = await Future.wait<Object?>([
      process.exitCode,
      process.stdout.drain<void>(),
      process.stderr.drain<void>(),
      process.stdin.close(),
    ]).timeout(const Duration(seconds: 15));
    if (results.first != 0) return null;
    final subset = TtfParser(ByteData.sublistView(await output.readAsBytes()));
    if (runes.any((rune) => (subset.charToGlyphIndexMap[rune] ?? 0) == 0)) {
      return null;
    }
    return OpenTypePdfFont(subset, subset: true);
  } on IOException {
    return null;
  } on TimeoutException {
    return null;
  } on FormatException {
    return null;
  } on RangeError {
    return null;
  } on AssertionError {
    return null;
  } finally {
    if (process != null && process.kill()) await process.exitCode;
    await temp?.delete(recursive: true);
  }
}

/// Embed an OpenType face and map the used characters to its CIDs.
final class OpenTypePdfFont extends pw.Font {
  OpenTypePdfFont(this.face, {this.subset = false})
    : _program = _CffProgram(face);
  final TtfParser face;
  final bool subset;
  final _CffProgram _program;

  @override
  String get fontName => face.fontName;

  @override
  PdfFont buildFont(PdfDocument pdfDocument) =>
      _PdfCffFont(pdfDocument, face, _program, subset);
}

typedef _Ros = ({String registry, String ordering, int supplement});

final class _CffProgram {
  _CffProgram(TtfParser face)
    : bytes = ByteData.sublistView(
        face.bytes.buffer.asUint8List(
          face.tableOffsets['CFF ']!,
          face.tableSize['CFF ']!,
        ),
      ) {
    if (bytes.getUint8(0) != 1) {
      throw const FormatException('Unsupported CFF version');
    }
    final names = _CffIndex(bytes, bytes.getUint8(2));
    final top = _CffIndex(bytes, names.end);
    final strings = _CffIndex(bytes, top.end);
    final (start, end) = top.span(0);
    final args = <int>[];
    var charset = 0;
    for (var i = start; i < end; i++) {
      final b = bytes.getUint8(i);
      if (b >= 32 && b <= 246) {
        args.add(b - 139);
        continue;
      }
      if (b >= 247 && b <= 254) {
        final n = bytes.getUint8(++i);
        args.add(
          b <= 250 ? (b - 247) * 256 + n + 108 : -(b - 251) * 256 - n - 108,
        );
        continue;
      }
      if (b == 28 || b == 29) {
        args.add(b == 28 ? bytes.getInt16(i + 1) : bytes.getInt32(i + 1));
        i += b == 28 ? 2 : 4;
        continue;
      }
      if (b == 30) {
        int nibble;
        do {
          nibble = bytes.getUint8(++i);
        } while ((nibble & 15) != 15 && nibble >> 4 != 15);
        continue;
      }
      if (b == 15 && args.isNotEmpty) charset = args.last;
      if (b == 12 && bytes.getUint8(++i) == 30 && args.length == 3) {
        String text(int sid) {
          final (from, to) = strings.span(sid - 391);
          final value = ascii.decode(
            bytes.buffer.asUint8List(bytes.offsetInBytes + from, to - from),
          );
          if (!RegExp(r'^[A-Za-z0-9_.-]+$').hasMatch(value)) {
            throw const FormatException('Unsupported CFF character collection');
          }
          return value;
        }

        ros = (
          registry: text(args[0]),
          ordering: text(args[1]),
          supplement: args[2],
        );
      }
      args.clear();
    }
    if (ros == null) return; // For name-keyed OpenType, CIDs are glyph indices.
    final format = bytes.getUint8(charset++);
    if (format > 2) throw const FormatException('Unsupported CFF charset');
    cids.add(0);
    while (cids.length < face.numGlyphs) {
      final first = bytes.getUint16(charset);
      charset += 2;
      var more = 0;
      if (format == 1) more = bytes.getUint8(charset++);
      if (format == 2) {
        more = bytes.getUint16(charset);
        charset += 2;
      }
      if (cids.length + more >= face.numGlyphs) {
        throw const FormatException('Invalid CFF charset range');
      }
      for (var offset = 0; offset <= more; offset++) {
        cids.add(first + offset);
      }
    }
  }

  final ByteData bytes;
  _Ros? ros;
  final cids = <int>[];
  int cid(int glyph) => cids.isEmpty ? glyph : cids[glyph];
}

final class _CffIndex {
  _CffIndex(this.bytes, this.start)
    : count = bytes.getUint16(start),
      size = bytes.getUint16(start) == 0 ? 0 : bytes.getUint8(start + 2);
  final ByteData bytes;
  final int start, count, size;
  int get data => start + 3 + (count + 1) * size;
  int get end => count == 0 ? start + 2 : data + _offset(count) - 1;
  int _offset(int index) {
    if (size < 1 || size > 4) throw const FormatException('Invalid CFF index');
    var result = 0;
    for (var i = 0; i < size; i++) {
      result = (result << 8) | bytes.getUint8(start + 3 + index * size + i);
    }
    return result;
  }

  (int, int) span(int index) {
    if (index < 0 || index >= count) {
      throw const FormatException('Invalid CFF index');
    }
    return (data + _offset(index) - 1, data + _offset(index + 1) - 1);
  }
}

final class _PdfCffFont extends PdfFont {
  _PdfCffFont(super.pdfDocument, this.face, this.program, this.subset)
    : file = PdfObjectStream(pdfDocument, isBinary: true),
      encoding = PdfObjectStream(pdfDocument),
      unicode = PdfObjectStream(pdfDocument),
      super.create(subtype: '/Type0');

  final TtfParser face;
  final _CffProgram program;
  final bool subset;
  final PdfObjectStream file, encoding, unicode;
  final _codes = <int, int>{};

  @override
  String get fontName {
    final name = face.fontName.replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '');
    if (!subset) return name;
    // The PDF subset tag is six letters and unique within this document.
    var id = objser;
    final tag = String.fromCharCodes(
      List.generate(6, (_) {
        final letter = 65 + id % 26;
        id ~/= 26;
        return letter;
      }),
    );
    return '$tag+$name';
  }

  @override
  int get unitsPerEm => face.unitsPerEm;
  @override
  double get ascent => face.ascent / unitsPerEm;
  @override
  double get descent => face.descent / unitsPerEm;
  @override
  bool isRuneSupported(int rune) => face.charToGlyphIndexMap.containsKey(rune);

  @override
  PdfFontMetrics glyphMetrics(int charCode) {
    final glyph = face.charToGlyphIndexMap[charCode];
    if (glyph == null) return PdfFontMetrics.zero;
    final hmtx = face.tableOffsets['hmtx']!;
    final width =
        face.bytes.getUint16(
          hmtx + min(glyph, face.numOfLongHorMetrics - 1) * 4,
        ) /
        unitsPerEm;
    return PdfFontMetrics(left: 0, top: descent, right: width, bottom: ascent);
  }

  @override
  PdfFontMetrics stringMetrics(String value, {double letterSpacing = 0}) =>
      PdfFontMetrics.append(
        value.runes.map(glyphMetrics),
        letterSpacing: letterSpacing,
      );

  @override
  void putText(PdfStream stream, String text) {
    final codes = text.runes.map(
      (rune) => _codes.putIfAbsent(rune, () => _codes.length + 1),
    );
    stream.putString('<${codes.map(_hex).join()}>');
  }

  int _cid(int rune) => program.cid(face.charToGlyphIndexMap[rune]!);
  static String _hex(int value) => value.toRadixString(16).padLeft(4, '0');
  static String _utf16(int rune) =>
      String.fromCharCode(rune).codeUnits.map(_hex).join();

  @override
  void prepare() {
    super.prepare();
    final ros =
        program.ros ?? (registry: 'Adobe', ordering: 'Identity', supplement: 0);
    final system = PdfDict.values({
      '/Registry': PdfString.fromString(ros.registry),
      '/Ordering': PdfString.fromString(ros.ordering),
      '/Supplement': PdfNum(ros.supplement),
    });
    final font = PdfName('/$fontName');
    file.params['/Subtype'] = PdfName(
      program.ros == null ? '/OpenType' : '/CIDFontType0C',
    );
    final embedded = program.ros == null ? face.bytes : program.bytes;
    file.buf.putBytes(
      embedded.buffer.asUint8List(
        embedded.offsetInBytes,
        embedded.lengthInBytes,
      ),
    );
    final width = <int, int>{
      for (final rune in _codes.keys)
        _cid(rune): (glyphMetrics(rune).advanceWidth * 1000).round(),
    };
    int scale(int value) => (value * 1000 / unitsPerEm).round();
    params['/BaseFont'] = font;
    params['/Encoding'] = encoding.ref();
    params['/ToUnicode'] = unicode.ref();
    params['/DescendantFonts'] = PdfArray([
      PdfDict.values({
        '/Type': const PdfName('/Font'),
        '/Subtype': const PdfName('/CIDFontType0'),
        '/BaseFont': font,
        '/CIDSystemInfo': system,
        '/W': PdfArray([
          for (final entry in width.entries) ...[
            PdfNum(entry.key),
            PdfArray([PdfNum(entry.value)]),
          ],
        ]),
        '/FontDescriptor': PdfDict.values({
          '/Type': const PdfName('/FontDescriptor'),
          '/FontName': font,
          '/FontFile3': file.ref(),
          '/Flags': const PdfNum(4),
          '/FontBBox': PdfArray(
            [
              face.xMin,
              face.yMin,
              face.xMax,
              face.yMax,
            ].map((n) => PdfNum(scale(n))),
          ),
          '/ItalicAngle': const PdfNum(0),
          '/Ascent': PdfNum(scale(face.ascent)),
          '/Descent': PdfNum(scale(face.descent)),
          '/CapHeight': PdfNum(scale(face.ascent)),
          '/StemV': const PdfNum(80),
        }),
      }),
    ]);
    _writeCMap(
      encoding,
      'AGP-CID',
      'cidchar',
      ros.registry,
      ros.ordering,
      ros.supplement,
    );
    _writeCMap(unicode, 'AGP-Unicode', 'bfchar', 'Adobe', 'UCS', 0);
  }

  void _writeCMap(
    PdfObjectStream output,
    String name,
    String type,
    String registry,
    String ordering,
    int supplement,
  ) {
    final cid = type == 'cidchar';
    final text = StringBuffer(
      '/CIDInit /ProcSet findresource begin\n12 dict begin\nbegincmap\n'
      '/CIDSystemInfo << /Registry ($registry) /Ordering ($ordering) '
      '/Supplement $supplement >> def\n/CMapName /$name def\n'
      '/CMapType ${cid ? 1 : 2} def\n'
      '1 begincodespacerange\n<0000> <FFFF>\nendcodespacerange\n',
    );
    final entries = _codes.entries.toList();
    for (var start = 0; start < entries.length; start += 100) {
      final end = min(start + 100, entries.length);
      text.writeln('${end - start} begin$type');
      for (var i = start; i < end; i++) {
        final entry = entries[i];
        final mapped = cid ? _cid(entry.key) : '<${_utf16(entry.key)}>';
        text.writeln('<${_hex(entry.value)}> $mapped');
      }
      text.writeln('end$type');
    }
    text.write(
      'endcmap\nCMapName currentdict /CMap defineresource pop\nend\nend',
    );
    output.buf.putString(text.toString());
  }
}
