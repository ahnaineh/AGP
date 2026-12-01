import 'package:agp_media/agp_media.dart';
import 'package:test/test.dart';

void main() {
  test('segment IDs allow only one to 100 ASCII identifier characters', () {
    SegmentSpec spec(String id) => SegmentSpec(
      sessionId: id,
      trackId: 'track',
      epochId: 'epoch',
      segmentId: 'segment',
      relativePath: 'recording.wav',
      format: PcmFormat(sampleRate: 16000, channels: 1),
      startFrame: 0,
      maxFrames: 10,
    );

    for (final id in ['_', '-9_Az', 'x' * 100]) {
      expect(spec(id).sessionId, id);
    }
    for (final id in ['', 'x' * 101, 'a.b', 'x/y', 'é', 'x\n']) {
      expect(() => spec(id), throwsArgumentError, reason: id);
    }
  });

  test('WAV path components preserve ASCII and Windows device name rules', () {
    for (final path in [
      '-a/_0.wav',
      'COM10.wav',
      'LPTx.wav',
      'console.wav',
      'com9-safe/a.wav',
      'a' * 117 + '.wav',
    ]) {
      expect(() => validateAssetPath(path), returnsNormally, reason: path);
    }
    for (final path in [
      'cOn.wav',
      'AuX.more.wav',
      'lPt0/a.wav',
      'CoM9.wav',
      'NUL.dir/x.wav',
      '.hidden.wav',
      'a./b.wav',
      'a' * 118 + '.wav',
      'é.wav',
      'a\n.wav',
      'a.WAV',
    ]) {
      expect(() => validateAssetPath(path), throwsArgumentError, reason: path);
    }
  });
}
