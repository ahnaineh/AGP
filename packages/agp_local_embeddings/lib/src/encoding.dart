import 'dart:math' as math;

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

  void validate() {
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
        hidden.shape[2] != 384) {
      throw FormatException(
        'Expected float32 [1|dynamic, dynamic, 384] output',
      );
    }
  }
}

/// Unpadded single-sequence inputs. Offsets are deliberately absent: tokenizer
/// offsets are UTF-8 byte offsets and cannot be used as Dart substring indices.
final class E5Input {
  E5Input.fromTokens(List<int> tokens) : ids = List.unmodifiable(tokens) {
    if (ids.length < 2 ||
        ids.first != 0 ||
        ids.last != 2 ||
        ids.any((id) => id < 0 || id >= 250037)) {
      throw FormatException('Invalid E5 tokens or missing special tokens');
    }
    if (ids.length > 512) {
      throw RangeError('E5 input exceeds 512 tokens including prefix/specials');
    }
  }
  final List<int> ids;
  List<int> get attentionMask => List.filled(ids.length, 1, growable: false);
  List<int> get tokenTypeIds => List.filled(ids.length, 0, growable: false);
}

/// Flat, row-major [1, sequence, 384] output owned by Dart after native release.
final class E5HiddenState {
  E5HiddenState({required List<int> shape, required List<double> values})
    : shape = List.unmodifiable(shape),
      values = List.unmodifiable(values);
  final List<int> shape;
  final List<double> values;
}

/// Attention-mask mean pooling followed by stable L2 normalization.
/// Every value is validated, including masked positions. No zero/NaN fallback.
List<double> e5Pool(E5HiddenState hidden, List<int> mask) {
  if (mask.isEmpty ||
      mask.length > 512 ||
      mask.any((value) => value != 0 && value != 1) ||
      hidden.shape.length != 3 ||
      hidden.shape[0] != 1 ||
      hidden.shape[1] != mask.length ||
      hidden.shape[2] != 384 ||
      hidden.values.length != mask.length * 384 ||
      hidden.values.any((value) => !value.isFinite)) {
    throw FormatException('Invalid E5 hidden state or attention mask');
  }
  final count = mask.fold<int>(0, (sum, value) => sum + value);
  if (count == 0) throw FormatException('Empty attention mask');
  // Scale before summing to keep finite extreme inputs from overflowing.
  var scale = 0.0;
  for (var token = 0; token < mask.length; token++) {
    if (mask[token] == 0) continue;
    for (var dim = 0; dim < 384; dim++) {
      scale = math.max(scale, hidden.values[token * 384 + dim].abs());
    }
  }
  if (scale == 0) throw FormatException('Zero E5 vector');
  final pooled = List<double>.filled(384, 0);
  for (var token = 0; token < mask.length; token++) {
    if (mask[token] == 0) continue;
    for (var dim = 0; dim < 384; dim++) {
      pooled[dim] += (hidden.values[token * 384 + dim] / scale) / count;
    }
  }
  final peak = pooled.fold<double>(0, (s, v) => math.max(s, v.abs()));
  if (peak == 0 || !peak.isFinite) throw FormatException('Zero E5 vector');
  final norm = math.sqrt(
    pooled.fold<double>(0, (s, v) => s + (v / peak) * (v / peak)),
  );
  final result = pooled
      .map((value) => (value / peak) / norm)
      .toList(growable: false);
  if (result.any((v) => !v.isFinite)) {
    throw FormatException('Nonfinite E5 vector');
  }
  return List.unmodifiable(result);
}
