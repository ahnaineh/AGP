import 'dart:math' as math;

import 'package:agp_local_embeddings/agp_local_embeddings.dart';
import 'package:test/test.dart';

void main() {
  test('prefix preserves whitespace, Unicode and embedded NUL exactly', () {
    const text = ' مرحبا 😀\u0000\n';
    expect(e5Text(text, E5Mode.query), 'query: $text');
    expect(e5Text(text, E5Mode.passage), 'passage: $text');
    expect(e5Text('query: x', E5Mode.query), 'query: query: x');
  });

  test('512 total tokens admitted, 513 rejected; no truncation', () {
    final tokens = [0, ...List.filled(510, 42), 2];
    final input = E5Input.fromTokens(tokens);
    tokens[0] = 99;
    expect(input.ids.first, 0);
    expect(input.ids.length, 512);
    expect(input.attentionMask, everyElement(1));
    expect(input.tokenTypeIds, everyElement(0));
    expect(
      () => E5Input.fromTokens([0, ...List.filled(511, 42), 2]),
      throwsRangeError,
    );
    for (final bad in <List<int>>[
      [],
      [0],
      [42, 2],
      [0, 42],
      [0, -1, 2],
      [0, 250037, 2],
    ]) {
      expect(() => E5Input.fromTokens(bad), throwsFormatException);
    }
  });

  test(
    'attention mean includes specials and excludes padding, then normalizes',
    () {
      final values = List<double>.filled(3 * 384, 0);
      values[0] = 3;
      values[384 + 1] = 4;
      values[768] = 1000;
      final vector = e5Pool(E5HiddenState(shape: [1, 3, 384], values: values), [
        1,
        1,
        0,
      ]);
      expect(vector.length, 384);
      expect(vector[0], closeTo(0.6, 1e-14));
      expect(vector[1], closeTo(0.8, 1e-14));
      expect(
        math.sqrt(vector.fold<double>(0, (s, v) => s + v * v)),
        closeTo(1, 1e-14),
      );
      expect(() => vector[0] = 1, throwsUnsupportedError);
    },
  );

  test('stable for finite extremes and masked large values', () {
    for (final value in [1e308, 1e-300]) {
      final values = List<double>.filled(2 * 384, 0);
      values[0] = value;
      values[384] = 1e308;
      expect(
        e5Pool(E5HiddenState(shape: [1, 2, 384], values: values), [1, 0])[0],
        1,
      );
    }
  });

  test('rejects nonfinite, zero, cancelled mean and malformed tensors', () {
    E5HiddenState hidden(List<double> values, [List<int>? shape]) =>
        E5HiddenState(shape: shape ?? [1, 1, 384], values: values);
    final zeros = List<double>.filled(384, 0);
    for (final value in [
      double.nan,
      double.infinity,
      double.negativeInfinity,
    ]) {
      final values = [...zeros]..[0] = value;
      expect(() => e5Pool(hidden(values), [1]), throwsFormatException);
      expect(() => e5Pool(hidden(values), [0]), throwsFormatException);
    }
    expect(() => e5Pool(hidden(zeros), [1]), throwsFormatException);
    final opposite = [...zeros]..[0] = 1;
    expect(
      () => e5Pool(
        hidden([...opposite, ...opposite.map((v) => -v)], [1, 2, 384]),
        [1, 1],
      ),
      throwsFormatException,
    );
    expect(() => e5Pool(hidden(zeros), [0]), throwsFormatException);
    expect(() => e5Pool(hidden(zeros), [2]), throwsFormatException);
    expect(
      () => e5Pool(hidden(zeros, [1, 1, 383]), [1]),
      throwsFormatException,
    );
    expect(() => e5Pool(hidden([1]), [1]), throwsFormatException);
    expect(() => e5Pool(hidden(zeros), []), throwsFormatException);
  });

  test('validates observed names, types, ranks and dimensions', () {
    E5Signature signature({
      Map<String, E5TensorSpec>? inputs,
      E5TensorSpec? output,
    }) => E5Signature(
      inputs:
          inputs ??
          {
            'input_ids': E5TensorSpec('int64', [null, null]),
            'attention_mask': E5TensorSpec('int64', [1, null]),
            'token_type_ids': E5TensorSpec('int64', [1, null]),
          },
      outputs: {
        'last_hidden_state':
            output ?? E5TensorSpec('float32', [null, null, 384]),
      },
    );
    signature().validate();
    for (final inputs in [
      <String, E5TensorSpec>{},
      {
        'input_ids': E5TensorSpec('int64', [1, null]),
      },
      {
        ...signature().inputs,
        'position_ids': E5TensorSpec('int64', [1, null]),
      },
      {
        ...signature().inputs,
        'attention_mask': E5TensorSpec('int32', [1, null]),
      },
      {
        ...signature().inputs,
        'input_ids': E5TensorSpec('int64', [1, 512]),
      },
      {
        ...signature().inputs,
        'input_ids': E5TensorSpec('int64', [2, null]),
      },
    ]) {
      expect(() => signature(inputs: inputs).validate(), throwsFormatException);
    }
    for (final spec in [
      E5TensorSpec('float16', [1, null, 384]),
      E5TensorSpec('float32', [1, 384]),
      E5TensorSpec('float32', [1, null, 768]),
      E5TensorSpec('float32', [1, null, null]),
    ]) {
      expect(() => signature(output: spec).validate(), throwsFormatException);
    }
  });
}
