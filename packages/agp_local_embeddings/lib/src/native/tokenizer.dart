// Installed hf_tokenizers C ABI, pinned to the rebuilt v0.5.0 release.
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

final class NativeE5Tokenizer {
  NativeE5Tokenizer(String library, String tokenizer)
    : _library = DynamicLibrary.open(library) {
    try {
      _tokenizer = using((arena) {
        final bytes = File(tokenizer).readAsBytesSync();
        final data = arena<Uint8>(bytes.length);
        data.asTypedList(bytes.length).setAll(0, bytes);
        return _library.lookupFunction<
          Pointer<Void> Function(Pointer<Uint8>, Size),
          Pointer<Void> Function(Pointer<Uint8>, int)
        >('tk_from_bytes')(data, bytes.length);
      });
      if (_tokenizer == nullptr) {
        throw const FormatException('Unable to load the verified E5 tokenizer');
      }
    } catch (_) {
      _library.close();
      rethrow;
    }
  }

  final DynamicLibrary _library;
  late final Pointer<Void> _tokenizer;

  late final _encode = _library
      .lookupFunction<
        Pointer<Uint32> Function(
          Pointer<Void>,
          Pointer<Uint8>,
          Size,
          Bool,
          Pointer<Size>,
        ),
        Pointer<Uint32> Function(
          Pointer<Void>,
          Pointer<Uint8>,
          int,
          bool,
          Pointer<Size>,
        )
      >('tk_encode');

  late final _freeIds = _library
      .lookupFunction<
        Void Function(Pointer<Uint32>, Size),
        void Function(Pointer<Uint32>, int)
      >('tk_free_ids');

  List<int> tokenize(String text) => using((arena) {
    final utf8Bytes = utf8.encode(text);
    final data = arena<Uint8>(utf8Bytes.length + 1);
    data.asTypedList(utf8Bytes.length).setAll(0, utf8Bytes);
    final length = arena<Size>();
    final ids = _encode(_tokenizer, data, utf8Bytes.length, true, length);
    if (ids == nullptr) {
      throw const FormatException('Unable to tokenize E5 input');
    }
    try {
      return Uint32List.fromList(ids.asTypedList(length.value));
    } finally {
      _freeIds(ids, length.value);
    }
  });

  void dispose() {
    _library.lookupFunction<
      Void Function(Pointer<Void>),
      void Function(Pointer<Void>)
    >('tk_free')(_tokenizer);
    _library.close();
  }
}
