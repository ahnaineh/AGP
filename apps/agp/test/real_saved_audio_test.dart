import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_evidence.dart';
import 'package:agp/desktop_speech_profiles.dart';
import 'package:agp/desktop_speech_provider.dart';
import 'package:agp/desktop_speech_run.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_media/agp_media.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

import '../../../packages/agp_agent/test/support/writer_handoff.dart';
import 'desktop_integration_test.dart'
    show call, message, offlineProvider, openAiResponse;

/// Opt-in acoustic acceptance. The speech models are real and offline; the
/// final-answer transport is scripted to verify citation plumbing, not LLM quality.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final configPath = Platform.environment['AGP_REAL_SPEECH_CONFIG'];
  test(
    'real saved audio reaches speaker evidence, SQLite and durable citations',
    () async {
      final config = jsonDecode(await File(configPath!).readAsString()) as Map;
      final wav = File(config['wav'] as String);
      expect(await wav.length(), lessThanOrEqualTo(44 + 16000 * 2 * 300));
      final bytes = await wav.readAsBytes();
      final header = ByteData.sublistView(bytes);
      expect(ascii.decode(bytes.sublist(0, 4)), 'RIFF');
      expect(ascii.decode(bytes.sublist(36, 40)), 'data');
      expect(header.getUint16(20, Endian.little), 1);
      expect(header.getUint16(22, Endian.little), 1);
      expect(header.getUint32(24, Endian.little), 16000);
      expect(header.getUint16(34, Endian.little), 16);
      expect(header.getUint32(40, Endian.little), bytes.length - 44);
      expect(bytes.skip(44).any((byte) => byte != 0), isTrue);
      final firstFrame = config['start_frame'] as int;
      final frames = (bytes.length - 44) ~/ 2;
      const id = 'capture-1795000000000000-a1';
      final root = await Directory.systemTemp.createTemp('agp-real-audio-');
      var desktop = await DesktopController.open(root);
      final media = Directory(p.join(root.path, 'media'));
      final profiles = DesktopSpeechProfiles(root);
      final run = DesktopSpeechRun(
        profiles: profiles,
        memory: desktop.memory,
        mediaRoot: media,
        inspectMedia: () async {
          final library = await MediaLibrary.open(libraryRoot: media);
          try {
            return await library.reconcileCatalog();
          } finally {
            await library.close();
          }
        },
        save: desktop.withFinalizedSourceBatch,
        onSaved: (_, source, _) async {
          if (source != null) {
            await desktop.recordSavedTranscriptWindow(source, 1);
          }
        },
      );
      final watch = Stopwatch()..start();
      final report = <String, Object?>{
        'status': 'failed',
        'scope': 'Real offline speech; scripted answer transport; no native capture or LLM-quality claim',
      };
      try {
        final library = await MediaLibrary.open(libraryRoot: media);
        try {
          final writer = await library.begin(
            SegmentSpec(
              sessionId: id,
              trackId: 'playbackStream',
              epochId: 'initial',
              segmentId: 'part-1',
              relativePath: '$id/playbackStream/part-1.wav',
              format: PcmFormat(sampleRate: 16000, channels: 1),
              maxFrames: frames,
              startFrame: firstFrame,
            ),
          );
          for (var offset = 44; offset < bytes.length; offset += 65536) {
            await writer.write(
              Uint8List.sublistView(
                bytes,
                offset,
                min(offset + 65536, bytes.length),
              ),
            );
          }
          await writer.finalize();
        } finally {
          await library.close();
        }
        final profile = (
          provider: SpeechProvider.local,
          model: 'whisper-community-1',
          language: SpeechOption.detect,
          python: config['python'] as String,
          whisper: config['whisper'] as String,
          diarizer: config['diarizer'] as String,
        );
        await profiles.validateAndSave(profile, '', remember: false);
        await run.batch(id, profile);
        final sources = <SourceSnapshot>[];
        for (var offset = 0; ; offset += 100) {
          final page = await desktop.memory.listSources(
            meetingId: id,
            offset: offset,
          );
          sources.addAll(page);
          if (page.length < 100) break;
        }
        expect(sources, isNotEmpty);
        final speakers = <String>{};
        for (final source in sources) {
          final input = source.input;
          expect(
            input.startMs!,
            greaterThanOrEqualTo(firstFrame * 1000 ~/ 16000),
          );
          expect(
            input.endMs!,
            lessThanOrEqualTo((firstFrame + frames) * 1000 ~/ 16000),
          );
          expect(input.speakerPersonId, isNull);
          if (input.speakerLabel case final label?
              when label.startsWith('Speaker ')) {
            speakers.add(label);
          }
        }
        expect(speakers, isNotEmpty);
        final anchor = sources
            .expand(
              (s) =>
                  RegExp(r'[a-z]{7,}')
                      .allMatches(s.input.content.toLowerCase()),
            )
            .first
            .group(0)!;
        expect(await desktop.memory.findSources(anchor), isNotEmpty);
        await run.batch(
          id,
          profile,
        ); // Idempotent replay must use saved evidence.
        desktop.configure(offlineProvider());
        var requests = 0;
        late Map<String, dynamic> expanded;
        final client = MockClient((request) async {
          final body = jsonDecode(request.body) as Map;
          final input = body['input'] as List;
          Map<String, dynamic> output() =>
              jsonDecode(input.last['output'] as String)
                  as Map<String, dynamic>;
          final item = switch (requests++) {
            0 => call('memory_search', {'query': anchor}, 'delegate'),
            1 => call('agp_search_passages', {'query': anchor}, 'search'),
            2 => call('agp_expand_passage', {
              'passage_id': (output()['hits'] as List).first['passage_id'],
            }, 'expand'),
            3 => message(
              jsonEncode({
                'text': (expanded = output())['text'],
                'evidence': [expanded['source']],
                'open_questions': <String>[],
              }),
            ),
            4 => message(
              jsonEncode({
                'claims': [
                  {
                    'kind': 'report',
                    'evidence': [
                      (readWriterHandoff(output())['statements'] as List)
                          .first['id'],
                    ],
                  },
                ],
                'gaps': <String>[],
              }),
            ),
            _ => throw StateError('Unexpected scripted request'),
          };
          return openAiResponse(item);
        });
        try {
          await desktop.ask(
            'Quote saved speech mentioning $anchor.',
            client: client,
            primeDecisionSearch: false,
          );
        } finally {
          client.close();
        }
        final turn = desktop.turns.single;
        expect(turn.status, RunStatus.succeeded, reason: turn.reason);
        expect(requests, 5);
        final citations = (turn.answer!['evidence'] as List)
            .cast<Map<String, dynamic>>();
        expect(citations, isNotEmpty);
        final citation = SourceRef.fromJson(citations.first);
        final before = await readSavedExcerpt(desktop.memory, citation);
        expect(before.excerpt.text, isNotEmpty);
        expect(expanded['text'] as String, contains(before.excerpt.text));
        await desktop.close();
        desktop = await DesktopController.open(root);
        final after = await readSavedExcerpt(desktop.memory, citation);
        expect(after.excerpt.text, before.excerpt.text);
        expect(desktop.turns.single.answer!['evidence'], citations);
        report.addAll({
          'status': 'passed',
          'audio_seconds': frames / 16000,
          'anonymous_speakers': speakers.length,
          'passages': sources.length,
          'scripted_model_requests': requests,
          'citation_valid_after_restart': true,
          'sources': [
            for (final source in sources)
              {
                'start_ms': source.input.startMs,
                'end_ms': source.input.endMs,
                'speaker': source.input.speakerLabel,
              },
          ],
        });
      } finally {
        run.dispose();
        profiles.dispose();
        await desktop.close();
        report['wall_seconds'] = watch.elapsedMilliseconds / 1000;
        await File(config['report'] as String)
            .writeAsString('${jsonEncode(report)}\n');
        await root.delete(recursive: true);
      }
    },
    skip: configPath == null
        ? 'Set AGP_REAL_SPEECH_CONFIG for provisioned local models and real audio.'
        : false,
    timeout: const Timeout(Duration(minutes: 15)),
  );
}
