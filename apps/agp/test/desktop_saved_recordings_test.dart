import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_saved_recordings.dart';
import 'package:agp_agent/agp_agent.dart';
import 'package:agp_media/agp_media.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _session = 'capture-1795000000000000-a1';
const _rate = 48000;

void main() {
  late Directory root;
  late Directory media;
  late Directory workspace;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('agp-recordings-test-');
    media = Directory('${root.path}/media');
    workspace = Directory('${root.path}/workspace');
  });

  tearDown(() => root.delete(recursive: true));

  test(
    'saved captures accept decimal timestamps and lowercase hex suffixes',
    () async {
      final library = await MediaLibrary.open(libraryRoot: media);
      addTearDown(library.close);
      const valid = 'capture-00042-0af';
      for (final (index, session) in [
        valid,
        'capture-0x42-0af',
        'capture--0af',
        'capture-42-',
        'capture-42-0Af',
        'capture-42-0af-extra',
        'Capture-42-0af',
        'capture-99999999999999999999-0af',
      ].indexed) {
        final writer = await library.begin(
          SegmentSpec(
            sessionId: session,
            trackId: 'microphone',
            epochId: 'initial',
            segmentId: 'first',
            relativePath: 'segment-$index.wav',
            format: PcmFormat(sampleRate: _rate, channels: 1),
            startFrame: 0,
            maxFrames: 1,
          ),
        );
        await writer.write(Uint8List(2));
        await writer.finalize();
      }
      final memory = MemoryStore.open(
        File('${root.path}/capture-parsing.sqlite'),
      );
      addTearDown(memory.close);
      final saved = (await DesktopSavedRecordings(
        memory: memory,
        inspectMedia: library.reconcileCatalog,
      ).recordings()).single;
      expect(saved.id, valid);
      expect(
        saved.startedAt,
        DateTime.fromMicrosecondsSinceEpoch(42, isUtc: true),
      );
    },
  );

  test('saved captures count playable parts, missing parts and gaps, and skip deleted meetings', () async {
    const kept = 'capture-1795000000000000-a1';
    const deleted = 'capture-1795000000000001-b2';
    final library = await MediaLibrary.open(libraryRoot: media);
    addTearDown(library.close);
    SegmentSpec spec(String session, String part, {int? gap}) => SegmentSpec(
      sessionId: session,
      trackId: 'microphone',
      epochId: 'initial',
      segmentId: part,
      relativePath: '$session/$part.wav',
      format: PcmFormat(sampleRate: _rate, channels: 1),
      startFrame: 0,
      maxFrames: 4,
      gaps: [
        if (gap != null) MediaGap(beforeFrame: gap, reason: 'fixture loss'),
      ],
    );
    Future<void> write(SegmentSpec s) async {
      final writer = await library.begin(s);
      await writer.write(Uint8List(8));
      await writer.finalize();
    }

    final track = spec(kept, 'part-1');
    await library.beginTrack(track);
    await write(track);
    await write(spec(kept, 'part-2', gap: 2));
    await write(spec(kept, 'part-3'));
    await library.endTrack(track, interruption: 'deviceUnavailable');
    await File('${media.path}/$kept/part-3.wav').delete();
    await write(spec(deleted, 'part-1'));

    final memory = MemoryStore.open(File('${root.path}/counts.sqlite'));
    addTearDown(memory.close);
    await memory.deleteMeeting(deleted);
    final saved = await DesktopSavedRecordings(
      memory: memory,
      inspectMedia: library.reconcileCatalog,
    ).recordings();
    expect(saved.map((r) => r.id), [kept]);
    // Two playable parts, one missing file, one segment gap + one track gap.
    expect(
      (saved.single.available, saved.single.unavailable, saved.single.gaps),
      (2, 1, 2),
    );
  });

  test('a finalized source batch wakes synthesis once', () async {
    final desktop = await DesktopController.open(workspace);
    addTearDown(desktop.close);
    final meeting = Meeting(
      id: _session,
      title: 'Recording',
      startedAt: DateTime.utc(2026),
      timezone: 'UTC',
    );
    Future<void> saveBatch() => desktop.withFinalizedSourceBatch(() async {
      for (final window in [1, 2]) {
        final windowId = '$_session/microphone/$window';
        await desktop.memory.commitCaptureWindow(
          meeting: meeting,
          decoder: 'fixture-decoder',
          windowId: windowId,
          fingerprint: 'fixture-$window',
          segments: [
            SourceInput(
              eventId: 'asr-ingest/$windowId/0',
              sourceId: 'asr/$windowId/0',
              revision: 1,
              kind: SourceKind.transcript,
              content: 'Transcript window $window.',
              recordedAt: meeting.startedAt,
              ingestedAt: DateTime.utc(2026),
              finalized: true,
              meetingId: _session,
              startMs: window * 1000,
              endMs: window * 1000 + 500,
            ),
          ],
        );
      }
    });

    var requests = 0;
    final client = MockClient((request) async {
      requests++;
      final wire = jsonDecode(request.body) as Map<String, dynamic>;
      final input = (wire['input'] as List).last as Map;
      final packet = jsonDecode(input['content'] as String) as Map;
      final sources = (packet['sources'] as List).cast<Map<String, dynamic>>();
      expect(sources.map((source) => source['text']), [
        'Transcript window 1.',
        'Transcript window 2.',
      ]);
      return http.Response(
        jsonEncode({
          'model': 'offline-model',
          'status': 'completed',
          'output': [
            {
              'type': 'message',
              'status': 'completed',
              'role': 'assistant',
              'content': [
                {
                  'type': 'output_text',
                  'text': jsonEncode({
                    'blocks': [
                      {
                        'id': 'summary',
                        'heading': 'Transcript',
                        'body': 'Both windows were reviewed.',
                        'sources': [1, 2],
                      },
                    ],
                  }),
                },
              ],
            },
          ],
        }),
        200,
      );
    });
    addTearDown(client.close);
    desktop.configure(
      SessionProvider(LiveProvider.openai, 'offline-model', 'OFFLINE-ONLY'),
    );
    desktop.enableBackgroundSynthesis(client: client);
    await desktop.waitForBackgroundSynthesis();
    expect(requests, 0);

    await saveBatch();
    await desktop.waitForBackgroundSynthesis();
    expect(requests, 1);
    expect(
      (await desktop.memory.readPage(SynthesisWorker.accountId(_session)))
          ?.page
          ?.blocks
          .single
          .evidence,
      hasLength(2),
    );
    await saveBatch();
    await desktop.waitForBackgroundSynthesis();
    expect(requests, 1);
  });
}
