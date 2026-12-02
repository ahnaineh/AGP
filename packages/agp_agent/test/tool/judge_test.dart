import 'package:test/test.dart';

import '../../tool/judge.dart';

void main() {
  test('the first JSON object is taken, ignoring a trailing note', () {
    final j = parseJudgeReply(
      'Here you go:\n{"verdict": "correct", "notes": "uses {braces} and \\"quotes\\""}\n'
      'Correction: the propositions array must have one entry {per proposition}.',
    );
    expect(j['verdict'], 'correct');
    expect(j['notes'], 'uses {braces} and "quotes"');
  });

  test('nested objects and arrays stay inside the object', () {
    final j = parseJudgeReply('{"propositions": [true, false], "x": {"y": 1}}');
    expect(j['propositions'], [true, false]);
  });

  test('a reply without a complete object is an error', () {
    expect(() => parseJudgeReply('no json {here'), throwsFormatException);
  });
}
