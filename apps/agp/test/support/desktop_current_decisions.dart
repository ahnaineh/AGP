import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp/desktop_evidence.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';

import '../../../../packages/agp_agent/test/support/writer_handoff.dart';
import '../desktop_integration_test.dart'
    show call, message, offlineProvider, openAiResponse;

typedef Json = Map<String, dynamic>;

void main() {
  const proposal = "Jo: For the equipment counter, let's accept late returns.";
  const correction =
      'Mo: Correction: late returns are no longer permitted at the equipment counter.';
  const question =
      'Can visitors still return equipment late at the equipment counter?';

  for (final hasCorrection in [false, true]) {
    test(
      'normal desktop ask: ${hasCorrection ? 'explicit' : 'unverified'} decision',
      () async {
        final workspace = await Directory.systemTemp.createTemp(
          'agp-release-decision-',
        );
        addTearDown(() => workspace.delete(recursive: true));
        var controller = await DesktopController.open(workspace);
        addTearDown(() => controller.close());
        final originals = {
          'proposal': proposal,
          if (hasCorrection) 'correction': correction,
        };
        for (final (index, entry) in originals.entries.indexed) {
          await controller.importTranscript(
            meeting: Meeting(
              id: 'equipment-counter-$index',
              title: 'Equipment counter',
              startedAt: DateTime.utc(2031, 5, index + 1),
              timezone: 'UTC',
            ),
            sourceId: entry.key,
            revision: 1,
            text: entry.value,
          );
        }
        final selectedSource = hasCorrection ? 'correction' : 'proposal';
        final selectedQuote = originals[selectedSource]!;
        const query = 'equipment counter';
        var requests = 0;
        final client = MockClient((request) async {
          final body = jsonDecode(request.body) as Json;
          final input = (body['input'] as List<dynamic>).cast<Json>();
          final n = requests++;
          Json toolOutput() =>
              jsonDecode(input.last['output'] as String) as Json;
          Map<String, Object?> response;
          switch (n) {
            case 0:
              response = call('memory_search', {
                'query': query,
              }, 'release-search');
            case 1:
              response = call('agp_search_passages', {
                'query': query,
                'limit': 5,
              }, 'release-passages');
            case 2:
              final hits = (toolOutput()['hits'] as List<dynamic>).cast<Json>();
              expect(
                hits.map((hit) => (hit['source'] as Json)['id']).toSet(),
                originals.keys.toSet(),
              );
              response = message(
                jsonEncode({
                  'text': '',
                  'evidence': hits.map((hit) => hit['passage_id']).toList(),
                  'open_questions': <String>[],
                }),
              );
            case 3:
              final handoff = readWriterHandoff(toolOutput());
              final offers = (handoff['statements'] as List<dynamic>)
                  .cast<Json>();
              final selected = offers.singleWhere(
                (offer) => offer['text'] == selectedQuote,
              );
              response = message(
                jsonEncode({
                  'text': hasCorrection
                      ? 'Late returns are no longer permitted.'
                      : 'Late returns are allowed.',
                  'evidence': [selected['id']],
                }),
              );
            default:
              fail('Unexpected additional transport request');
          }
          return openAiResponse(response);
        });
        addTearDown(client.close);
        controller.configure(offlineProvider());
        await controller.ask(question, client: client);
        expect(requests, 4);
        final turn = controller.turns.single;
        expect(turn.status, RunStatus.succeeded, reason: turn.reason);
        final answer = turn.answer!;
        if (hasCorrection) {
          expect(answer['text'], 'Original excerpt: “$correction”');
        } else {
          expect(answer['text'], contains('couldn’t verify a final decision'));
          expect(answer['text'], contains(proposal));
          expect(answer['text'], isNot(contains('Late returns are allowed.')));
        }
        final refs = (answer['evidence'] as List<dynamic>).cast<Json>();
        final ref = SourceRef.fromJson(refs.single);
        expect(ref.sourceId, selectedSource);
        expect(ref.revision, 1);
        expect(ref.startUtf16, 0);
        expect(ref.endUtf16, selectedQuote.length);
        expect(
          (await readSavedExcerpt(controller.memory, ref)).excerpt.text,
          selectedQuote,
        );
        await controller.close();
        controller = await DesktopController.open(workspace);
        expect(controller.turns.single.answer, answer);
        // ignore: avoid_print
        print(
          jsonEncode({
            'case': selectedSource,
            'scripted_requests': requests,
            'answer': answer['text'],
            'source': ref.toJson(),
            'exact_original': selectedQuote,
            'persisted_after_reopen': true,
          }),
        );
      },
    );
  }
}
