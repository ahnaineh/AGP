import 'dart:math' as math;

import 'profiles.dart';

/// Exactly one prefixed sequence; tokenization must include <s> and </s>.
enum E5Mode { query, passage }

String e5Text(String text, E5Mode mode) => switch (mode) {
  E5Mode.query => 'query: $text',
  E5Mode.passage => 'passage: $text',
};

/// Metadata read from the loaded ONNX session, never inferred from config.json.
final class E5TensorSpec {
  E5TensorSpec(this.type, List<int?> shape) : shape = List.unmodifiable(shape);
  final String type;
  final List<int?> shape;
}

/// The supported single-sequence, dynamic-length E5 ONNX contract.
/// A future native transport must populate this from session introspection.
final class E5Signature {
  E5Signature({
    required Map<String, E5TensorSpec> inputs,
    required Map<String, E5TensorSpec> outputs,
  }) : inputs = Map.unmodifiable(inputs),
       outputs = Map.unmodifiable(outputs);

  final Map<String, E5TensorSpec> inputs, outputs;

  /// [dimensions] is the hidden width of the selected model profile.
  void validate([int dimensions = 384]) {
    if (!inputs.keys.toSet().containsAll({'input_ids', 'attention_mask'}) ||
        inputs.keys.any(
          (key) =>
              !{'input_ids', 'attention_mask', 'token_type_ids'}.contains(key),
        )) {
      throw FormatException('Unsupported E5 ONNX input names');
    }
    for (final tensor in inputs.values) {
      if (tensor.type != 'int64' ||
          tensor.shape.length != 2 ||
          (tensor.shape[0] != null && tensor.shape[0] != 1) ||
          tensor.shape[1] != null) {
        throw FormatException('Expected int64 [1|dynamic, dynamic] input');
      }
    }
    final hidden = outputs['last_hidden_state'];
    if (hidden == null ||
        hidden.type != 'float32' ||
        hidden.shape.length != 3 ||
        (hidden.shape[0] != null && hidden.shape[0] != 1) ||
        hidden.shape[1] != null ||
        hidden.shape[2] != dimensions) {
      throw FormatException(
        'Expected float32 [1|dynamic, dynamic, $dimensions] output',
      );
    }
  }
}

/// Unpadded single-sequence inputs. Offsets are deliberately absent: tokenizer
/// offsets are UTF-8 byte offsets and cannot be used as Dart substring indices.
final class E5Input {
  E5Input.fromTokens(List<int> tokens, [EmbeddingModelProfile? profile])
    : ids = List.unmodifiable(tokens) {
    final model = profile ?? EmbeddingModels.e5Small;
    if (ids.length < 2 ||
        ids.first != 0 ||
        ids.last != 2 ||
        ids.any((id) => id < 0 || id >= model.vocabSize)) {
      throw FormatException('Invalid model tokens or missing special tokens');
    }
    if (ids.length > model.maxTokens) {
      throw RangeError(
        'Input exceeds ${model.maxTokens} tokens including prefix/specials',
      );
    }
  }
  final List<int> ids;
  List<int> get attentionMask => List.filled(ids.length, 1, growable: false);
  List<int> get tokenTypeIds => List.filled(ids.length, 0, growable: false);
}

/// Checks one inference output before its buffer is read.
void checkHiddenTensor(E5TensorSpec tensor, int length, int dimensions) {
  if (tensor.type != 'float32' ||
      tensor.shape.length != 3 ||
      tensor.shape[0] != 1 ||
      tensor.shape[1] != length ||
      tensor.shape[2] != dimensions) {
    throw const FormatException('Invalid ONNX hidden state shape or type');
  }
}

/// Flat, row-major [1, sequence, dimensions] output owned by Dart after native release.
final class E5HiddenState {
  E5HiddenState({required List<int> shape, required List<double> values})
    : shape = List.unmodifiable(shape),
      values = List.unmodifiable(values);
  final List<int> shape;
  final List<double> values;
}

/// Attention-mask mean pooling (or the first token for CLS profiles), then
/// stable L2 normalisation. Every value is validated, including masked
/// positions. No zero/NaN fallback.
List<double> e5Pool(
  E5HiddenState hidden,
  List<int> mask, [
  EmbeddingModelProfile? profile,
]) {
  final model = profile ?? EmbeddingModels.e5Small;
  final dims = model.dimensions;
  if (mask.isEmpty ||
      mask.length > model.maxTokens ||
      mask.any((value) => value != 0 && value != 1) ||
      hidden.shape.length != 3 ||
      hidden.shape[0] != 1 ||
      hidden.shape[1] != mask.length ||
      hidden.shape[2] != dims ||
      hidden.values.length != mask.length * dims ||
      hidden.values.any((value) => !value.isFinite)) {
    throw FormatException('Invalid hidden state or attention mask');
  }
  // CLS pooling reads the first token only, which must be attended.
  final tokens = model.pooling == EmbeddingPooling.cls
      ? [if (mask[0] == 1) 0]
      : [
          for (var t = 0; t < mask.length; t++)
            if (mask[t] == 1) t,
        ];
  if (tokens.isEmpty) throw FormatException('Empty attention mask');
  // Scale before summing to keep finite extreme inputs from overflowing.
  var scale = 0.0;
  for (final token in tokens) {
    for (var dim = 0; dim < dims; dim++) {
      scale = math.max(scale, hidden.values[token * dims + dim].abs());
    }
  }
  if (scale == 0) throw FormatException('Zero embedding vector');
  final pooled = List<double>.filled(dims, 0);
  for (final token in tokens) {
    for (var dim = 0; dim < dims; dim++) {
      pooled[dim] +=
          (hidden.values[token * dims + dim] / scale) / tokens.length;
    }
  }
  final peak = pooled.fold<double>(0, (s, v) => math.max(s, v.abs()));
  if (peak == 0 || !peak.isFinite) {
    throw FormatException('Zero embedding vector');
  }
  if (!model.normalize) {
    return List.unmodifiable(pooled.map((value) => value * scale));
  }
  final norm = math.sqrt(
    pooled.fold<double>(0, (s, v) => s + (v / peak) * (v / peak)),
  );
  final result = pooled
      .map((value) => (value / peak) / norm)
      .toList(growable: false);
  if (result.any((v) => !v.isFinite)) {
    throw FormatException('Nonfinite embedding vector');
  }
  return List.unmodifiable(result);
}
