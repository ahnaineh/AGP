// ONNX Runtime C API table (MIT), pinned to the 1.24.4 desktop x64 runtime.
// The C API gains entries by appending them. The slots below are in the
// original table prefix, in the order specified by onnxruntime_c_api.h.
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

import '../encoding.dart';

typedef _Handle = Pointer<Void>;
typedef _Out = Pointer<_Handle>;
typedef _OutSize = Pointer<Size>;
typedef _CreateNative = _Handle Function(_Out);
typedef _ReleaseNative = Void Function(_Handle);
typedef _CountNative = _Handle Function(_Handle, _OutSize);
typedef _NameNative = _Handle Function(_Handle, Size, _Handle, _Out);
typedef _TypeNative = _Handle Function(_Handle, Size, _Out);
typedef _InfoNative = _Handle Function(_Handle, _Out);
typedef _OptionNative = _Handle Function(_Handle, Int);

abstract final class _OrtSlot {
  static const getErrorMessage = 2;
  static const createEnv = 3;
  static const createSession = 7;
  static const runSession = 9;
  static const createSessionOptions = 10;
  static const setGraphOptimizationLevel = 23;
  static const setIntraOpNumThreads = 24;
  static const getInputCount = 30;
  static const getOutputCount = 31;
  static const getInputTypeInfo = 33;
  static const getOutputTypeInfo = 34;
  static const getInputName = 36;
  static const getOutputName = 37;
  static const createTensorWithData = 49;
  static const getTensorMutableData = 51;
  static const castTypeInfoToTensorInfo = 55;
  static const getTensorElementType = 60;
  static const getDimensionsCount = 61;
  static const getDimensions = 62;
  static const getTensorTypeAndShape = 65;
  static const createCpuMemoryInfo = 69;
  static const allocatorFree = 76;
  static const getDefaultAllocator = 78;
  static const releaseEnv = 92;
  static const releaseStatus = 93;
  static const releaseMemoryInfo = 94;
  static const releaseSession = 95;
  static const releaseValue = 96;
  static const releaseTypeInfo = 98;
  static const releaseTensorTypeAndShapeInfo = 99;
  static const releaseSessionOptions = 100;
}

final class OrtSession {
  OrtSession(String library, String model)
    : _library = DynamicLibrary.open(library) {
    try {
      final base = _library
          .lookupFunction<_Handle Function(), _Handle Function()>(
            'OrtGetApiBase',
          )()
          .cast<_Handle>();
      final version = base[1]
          .cast<NativeFunction<Pointer<Utf8> Function()>>()
          .asFunction<Pointer<Utf8> Function()>()()
          .toDartString();
      if (version != '1.24.4') {
        throw FormatException('Unexpected ONNX Runtime version: $version');
      }
      _api = base[0]
          .cast<NativeFunction<_Handle Function(Uint32)>>()
          .asFunction<_Handle Function(int)>()(24)
          .cast<_Handle>();
      if (_api == nullptr) {
        throw StateError('ONNX Runtime C API 24 unavailable');
      }
      signature = using((arena) {
        final out = arena<_Handle>();
        _check(
          _slot<_Handle Function(Int, Pointer<Utf8>, _Out)>(
            _OrtSlot.createEnv,
          ).asFunction<_Handle Function(int, Pointer<Utf8>, _Out)>()(
            3,
            'agp-e5'.toNativeUtf8(allocator: arena),
            out,
          ),
        );
        _environment = out.value;
        _check(
          _slot<_CreateNative>(
            _OrtSlot.createSessionOptions,
          ).asFunction<_Handle Function(_Out)>()(out),
        );
        final options = out.value;
        try {
          // CPU EP is the default and only EP registered. Use one intra-op
          // thread and default sequential execution with extended optimization.
          _check(
            _slot<_OptionNative>(
              _OrtSlot.setIntraOpNumThreads,
            ).asFunction<_Handle Function(_Handle, int)>()(options, 1),
          );
          _check(
            _slot<_OptionNative>(
              _OrtSlot.setGraphOptimizationLevel,
            ).asFunction<_Handle Function(_Handle, int)>()(options, 2),
          );
          _check(
            _slot<_Handle Function(_Handle, Pointer<Void>, _Handle, _Out)>(
                  _OrtSlot.createSession,
                )
                .asFunction<
                  _Handle Function(_Handle, Pointer<Void>, _Handle, _Out)
                >()(
              _environment,
              Platform.isWindows
                  ? model.toNativeUtf16(allocator: arena).cast<Void>()
                  : model.toNativeUtf8(allocator: arena).cast<Void>(),
              options,
              out,
            ),
          );
          _session = out.value;
        } finally {
          _release(_OrtSlot.releaseSessionOptions, options);
        }
        // OrtArenaAllocator = 1, OrtMemTypeDefault = 0.
        _check(
          _slot<_Handle Function(Int, Int, _Out)>(
            _OrtSlot.createCpuMemoryInfo,
          ).asFunction<_Handle Function(int, int, _Out)>()(1, 0, out),
        );
        _memory = out.value;
        _check(
          _slot<_CreateNative>(
            _OrtSlot.getDefaultAllocator,
          ).asFunction<_Handle Function(_Out)>()(out),
        );
        final allocator = out.value;
        final info = E5Signature(
          inputs: _specs(arena, allocator, input: true),
          outputs: _specs(arena, allocator, input: false),
        );
        info.validate();
        return info;
      });
    } catch (_) {
      dispose();
      rethrow;
    }
  }

  final DynamicLibrary _library;
  Pointer<_Handle> _api = nullptr;
  _Handle _environment = nullptr;
  _Handle _session = nullptr;
  _Handle _memory = nullptr;
  late final E5Signature signature;

  Pointer<NativeFunction<T>> _slot<T extends Function>(int index) =>
      _api[index].cast<NativeFunction<T>>();

  void _check(_Handle status) {
    if (status == nullptr) return;
    try {
      final message = _slot<Pointer<Utf8> Function(_Handle)>(
        _OrtSlot.getErrorMessage,
      ).asFunction<Pointer<Utf8> Function(_Handle)>()(status).toDartString();
      throw StateError('ONNX Runtime: $message');
    } finally {
      _release(_OrtSlot.releaseStatus, status);
    }
  }

  void _release(int index, _Handle handle) {
    if (handle != nullptr) {
      _slot<_ReleaseNative>(index).asFunction<void Function(_Handle)>()(handle);
    }
  }

  Map<String, E5TensorSpec> _specs(
    Arena arena,
    _Handle allocator, {
    required bool input,
  }) {
    final count = arena<Size>();
    _check(
      _slot<_CountNative>(
        input ? _OrtSlot.getInputCount : _OrtSlot.getOutputCount,
      ).asFunction<_Handle Function(_Handle, _OutSize)>()(_session, count),
    );
    final result = <String, E5TensorSpec>{};
    for (var i = 0; i < count.value; i++) {
      final out = arena<_Handle>();
      _check(
        _slot<_NameNative>(
          input ? _OrtSlot.getInputName : _OrtSlot.getOutputName,
        ).asFunction<_Handle Function(_Handle, int, _Handle, _Out)>()(
          _session,
          i,
          allocator,
          out,
        ),
      );
      final String name;
      try {
        name = out.value.cast<Utf8>().toDartString();
      } finally {
        _check(
          _slot<_Handle Function(_Handle, _Handle)>(
            _OrtSlot.allocatorFree,
          ).asFunction<_Handle Function(_Handle, _Handle)>()(
            allocator,
            out.value,
          ),
        );
      }
      _check(
        _slot<_TypeNative>(
          input ? _OrtSlot.getInputTypeInfo : _OrtSlot.getOutputTypeInfo,
        ).asFunction<_Handle Function(_Handle, int, _Out)>()(_session, i, out),
      );
      final type = out.value;
      try {
        _check(
          _slot<_InfoNative>(
            _OrtSlot.castTypeInfoToTensorInfo,
          ).asFunction<_Handle Function(_Handle, _Out)>()(type, out),
        );
        result[name] = _tensorSpec(arena, out.value);
      } finally {
        _release(_OrtSlot.releaseTypeInfo, type);
      }
    }
    return result;
  }

  E5TensorSpec _tensorSpec(Arena arena, _Handle info) {
    if (info == nullptr) throw const FormatException('Expected an ONNX tensor');
    final elementType = arena<Uint32>();
    final rank = arena<Size>();
    _check(
      _slot<_Handle Function(_Handle, Pointer<Uint32>)>(
        _OrtSlot.getTensorElementType,
      ).asFunction<_Handle Function(_Handle, Pointer<Uint32>)>()(
        info,
        elementType,
      ),
    );
    _check(
      _slot<_CountNative>(
        _OrtSlot.getDimensionsCount,
      ).asFunction<_Handle Function(_Handle, _OutSize)>()(info, rank),
    );
    final dims = arena<Int64>(rank.value);
    _check(
      _slot<_Handle Function(_Handle, Pointer<Int64>, Size)>(
        _OrtSlot.getDimensions,
      ).asFunction<_Handle Function(_Handle, Pointer<Int64>, int)>()(
        info,
        dims,
        rank.value,
      ),
    );
    final type = switch (elementType.value) {
      1 => 'float32',
      7 => 'int64',
      _ => 'unsupported',
    };
    return E5TensorSpec(type, [
      for (var i = 0; i < rank.value; i++) dims[i] < 0 ? null : dims[i],
    ]);
  }

  E5HiddenState run(E5Input input) => using((arena) {
    final length = input.ids.length;
    final inputs = <String, List<int>>{
      'input_ids': input.ids,
      'attention_mask': input.attentionMask,
      if (signature.inputs.containsKey('token_type_ids'))
        'token_type_ids': input.tokenTypeIds,
    };
    final names = arena<Pointer<Utf8>>(inputs.length);
    final values = arena<_Handle>(inputs.length);
    final shapes = arena<Int64>(2);
    shapes[0] = 1;
    shapes[1] = length;
    final outputNames = arena<Pointer<Utf8>>();
    outputNames.value = 'last_hidden_state'.toNativeUtf8(allocator: arena);
    final output = arena<_Handle>();
    try {
      var i = 0;
      for (final entry in inputs.entries) {
        final data = arena<Int64>(length);
        data.asTypedList(length).setAll(0, entry.value);
        names[i] = entry.key.toNativeUtf8(allocator: arena);
        _check(
          _slot<
                _Handle Function(
                  _Handle,
                  _Handle,
                  Size,
                  Pointer<Int64>,
                  Size,
                  Uint32,
                  _Out,
                )
              >(_OrtSlot.createTensorWithData)
              .asFunction<
                _Handle Function(
                  _Handle,
                  _Handle,
                  int,
                  Pointer<Int64>,
                  int,
                  int,
                  _Out,
                )
              >()(
            _memory,
            data.cast(),
            length * sizeOf<Int64>(),
            shapes,
            2,
            7,
            values + i,
          ),
        );
        i++;
      }
      _check(
        _slot<
              _Handle Function(
                _Handle,
                _Handle,
                Pointer<Pointer<Utf8>>,
                _Out,
                Size,
                Pointer<Pointer<Utf8>>,
                Size,
                _Out,
              )
            >(_OrtSlot.runSession)
            .asFunction<
              _Handle Function(
                _Handle,
                _Handle,
                Pointer<Pointer<Utf8>>,
                _Out,
                int,
                Pointer<Pointer<Utf8>>,
                int,
                _Out,
              )
            >()(
          _session,
          nullptr,
          names,
          values,
          inputs.length,
          outputNames,
          1,
          output,
        ),
      );
      final info = arena<_Handle>();
      _check(
        _slot<_InfoNative>(
          _OrtSlot.getTensorTypeAndShape,
        ).asFunction<_Handle Function(_Handle, _Out)>()(output.value, info),
      );
      try {
        final tensor = _tensorSpec(arena, info.value);
        if (tensor.type != 'float32' ||
            tensor.shape.length != 3 ||
            tensor.shape[0] != 1 ||
            tensor.shape[1] != length ||
            tensor.shape[2] != 384) {
          throw const FormatException(
            'Invalid ONNX hidden state shape or type',
          );
        }
      } finally {
        _release(_OrtSlot.releaseTensorTypeAndShapeInfo, info.value);
      }
      final data = arena<_Handle>();
      _check(
        _slot<_InfoNative>(
          _OrtSlot.getTensorMutableData,
        ).asFunction<_Handle Function(_Handle, _Out)>()(output.value, data),
      );
      return E5HiddenState(
        shape: [1, length, 384],
        values: data.value.cast<Float>().asTypedList(length * 384),
      );
    } finally {
      _release(_OrtSlot.releaseValue, output.value);
      for (var i = 0; i < inputs.length; i++) {
        _release(_OrtSlot.releaseValue, values[i]);
      }
    }
  });

  void dispose() {
    _release(_OrtSlot.releaseMemoryInfo, _memory);
    _release(_OrtSlot.releaseSession, _session);
    _release(_OrtSlot.releaseEnv, _environment);
    _library.close();
  }
}
