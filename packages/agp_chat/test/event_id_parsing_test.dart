import 'package:agp_chat/agp_chat.dart';
import 'package:test/test.dart';

void main() {
  test('event IDs retain leading alphanumeric and 128-character bounds', () {
    Object? serialized(String id) =>
        UserSubmitted(id, 'run', 'message').toJson()['submissionId'];

    final max = '7._:/-${'Z' * 122}';
    for (final id in ['A', '0', 'a._:/-Z9', max]) {
      expect(serialized(id), id);
    }
    for (final id in ['', '_a', '.a', 'a?b', 'á1', 'a１', 'a\n', '${max}a']) {
      expect(() => serialized(id), throwsArgumentError, reason: id);
    }
  });
}
