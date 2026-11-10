import 'package:agp_memory/agp_memory.dart';
import 'package:test/test.dart';
import 'memory_store_test.dart' as f;

void main() {
  test('source timestamps reject missing offsets and calendar overflow', () {
    for (final value in [
      '2026-11-10T12:00:00',
      '2026-02-30T12:00:00Z',
      '2026-11-10T24:00:00Z',
      '2026-11-10T12:00:00+02:60',
    ]) {
      final json = f.source().toJson()..['recorded_at'] = value;
      expect(() => SourceInput.fromJson(json), throwsFormatException);
    }
    final json = f.source().toJson()
      ..['recorded_at'] = '2026-11-10T12:00:00+02:00';
    final source = SourceInput.fromJson(json);
    expect(source.recordedAt, DateTime.utc(2026, 11, 10, 10));
    expect(source.toJson()['recorded_at'], '2026-11-10T10:00:00.000Z');
  });
}
