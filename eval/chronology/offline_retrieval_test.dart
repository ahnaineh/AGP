import 'dart:convert';
import 'dart:io';

import 'package:agp/desktop_controller.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

const originalHash =
    '3809a55dcba986238fd335edd2bc094f5dd9182d59bca8ee8b539f8bf2f40efc';
const occurrence = 'When did the HarborPulse demonstration happen?';
const followup = 'Was that the original target?';
const passageLimit = 5;
const byteLimit = 5600;

typedef Json = Map<String, Object?>;
typedef MeetingInput = ({
  String id,
  DateTime recorded,
  String body,
  int offset,
});

enum RetrievalRoute { originalOnly, accountScopedSearch, accountProvenance }

List<MeetingInput> parseMeetings(String transcript) {
  final matches = RegExp(
    r'^Meeting: (.+)\nRecorded: (.+)\nSpeaker identity: .+\n\n',
    multiLine: true,
  ).allMatches(transcript).toList();
  return [
    for (final (index, header) in matches.indexed)
      (
        id: header[1]!,
        recorded: DateTime.parse(header[2]!),
        body: transcript.substring(
          header.end,
          index + 1 < matches.length ? matches[index + 1].start : null,
        ),
        offset: header.end,
      ),
  ];
}

Future<void> installAccount(MemoryStore store, MeetingInput input) async {
  final source = (await store.readSource(input.id))!;
  // Uniform extractive account built from the title and opening paragraph of
  // each visible meeting, independent of the questions and scoring spans.
  final body = input.body.split('\n\n').first;
  final id = 'account-${input.id}';
  final ref = SourceRef(
    sourceId: input.id,
    revision: 1,
    startUtf16: 0,
    endUtf16: body.length,
  );
  await store.commit(
    ChangeSet(
      operationId: 'build-$id',
      runId: 'build-accounts',
      expectedPageRevisions: {id: 0},
      sourceReads: [
        SourceRead(
          sourceId: input.id,
          revision: 1,
          generation: source.generation,
        ),
      ],
      observedSourceRefs: [ref],
      pages: [
        PageDraft(
          id: id,
          title: input.id.replaceAll('-', ' '),
          reason: 'Question-independent opening-paragraph extract',
          blocks: [
            MemoryBlock(
              id: 'opening',
              heading: 'Opening discussion',
              body: body,
              evidence: [ref],
            ),
          ],
        ),
      ],
    ),
  );
}

Future<Json> retrieve(
  MemoryStore store,
  String question,
  Map<String, MeetingInput> visible, {
  required RetrievalRoute route,
}) async {
  final query = question == followup
      ? '$question HarborPulse demonstration'
      : question;
  final all = <SourcePassage>[];
  final calls = <Json>[];
  Future<void> search({String? meeting}) async {
    final result = await store.searchPassages(
      query,
      meetingId: meeting,
      limit: meeting == null ? passageLimit : 1,
    );
    calls.add({
      'operation': 'search_passages',
      'meeting_id': meeting,
      'limit': meeting == null ? passageLimit : 1,
      'hits': result.hits.length,
      'scan_limited': result.scanLimited,
    });
    all.addAll(result.hits);
  }

  if (route != RetrievalRoute.originalOnly) {
    // The fixed referent is a topic label from the first question. The title
    // convention allows a literal page search without a model or gold.
    final pages = await store.findPages('demo');
    final ranked =
        pages
            .where((page) => page.page!.title.split(' ').contains('demo'))
            .toList()
          ..sort((a, b) {
            DateTime date(PageSnapshot page) =>
                visible[page.page!.blocks.single.evidence.single.sourceId]!
                    .recorded;
            final byDate = date(b).compareTo(date(a));
            return byDate == 0 ? a.pageId.compareTo(b.pageId) : byDate;
          });
    calls.add({
      'operation': 'find_pages',
      'query': 'demo',
      'hits': pages.map((page) => page.pageId).toList(),
      'title_matches': ranked.map((page) => page.pageId).toList(),
    });
    for (final page in ranked.take(2)) {
      final ref = page.page!.blocks.single.evidence.single;
      if (route == RetrievalRoute.accountScopedSearch) {
        await search(meeting: ref.sourceId);
        continue;
      }
      final source = (await store.readSource(ref.sourceId))!;
      calls.add({'operation': 'read_source', 'source_id': ref.sourceId});
      final passage = await store.openRankedPassage(
        SourceRead(
          sourceId: ref.sourceId,
          revision: ref.revision,
          generation: source.generation,
        ),
        ref.startUtf16!,
      );
      calls.add({
        'operation': 'open_ranked_passage',
        'source_id': ref.sourceId,
        'offset': ref.startUtf16,
        'hits': passage == null ? 0 : 1,
      });
      if (passage != null) all.add(passage);
    }
  }
  await search();

  Json render(SourcePassage passage) {
    final source = visible[passage.source.sourceId]!;
    expect(source.body.substring(passage.start, passage.end), passage.text);
    return {
      ...passage.toJson(),
      'archive_start_utf16': source.offset + passage.start,
      'archive_end_utf16': source.offset + passage.end,
    };
  }

  final delivered = <Json>[];
  final selected = <SourcePassage>[];
  for (final hit in all) {
    if (selected.any(
      (other) =>
          other.source.sourceId == hit.source.sourceId &&
          other.start < hit.end &&
          hit.start < other.end,
    )) {
      continue;
    }
    final entry = render(hit);
    if (utf8.encode(jsonEncode([...delivered, entry])).length > byteLimit) {
      continue;
    }
    delivered.add(entry);
    selected.add(hit);
    if (delivered.length == passageLimit) break;
  }
  return {
    'question': question,
    'query': query,
    'tool_calls': calls,
    'candidates': all.map(render).toList(),
    'delivered': delivered,
    'delivered_bytes': utf8.encode(jsonEncode(delivered)).length,
    'model_calls': 0,
  };
}

void main() {
  test('compare chronology retrieval at two source frontiers', () async {
    final env = Platform.environment;
    final bytes = File(env['AGP_HARBOR_LIVE_TRANSCRIPT']!).readAsBytesSync();
    expect(sha256.convert(bytes).toString(), originalHash);
    final meetings = parseMeetings(utf8.decode(bytes));
    expect(meetings.length, 15);

    final cells = <Json>[];
    for (final beforeRetrospective in [false, true]) {
      final cutoff = DateTime.utc(2027, 1, 20);
      final visible = {
        for (final meeting in meetings)
          if (!beforeRetrospective || meeting.recorded.isBefore(cutoff))
            meeting.id: meeting,
      };
      expect(visible.length, beforeRetrospective ? 14 : 15);
      for (final route in RetrievalRoute.values) {
        final scratch = await Directory.systemTemp.createTemp(
          'agp-chronology-',
        );
        final controller = await DesktopController.open(scratch);
        try {
          for (final input in visible.values) {
            await controller.importTranscript(
              meeting: Meeting(
                id: input.id,
                title: input.id,
                startedAt: input.recorded,
                timezone: 'UTC',
              ),
              sourceId: input.id,
              revision: 1,
              text: input.body,
            );
            if (route != RetrievalRoute.originalOnly) {
              await installAccount(controller.memory, input);
            }
          }
          cells.add({
            'snapshot': beforeRetrospective ? 'pre-retrospective' : 'full',
            'route': route.name,
            'visible_meetings': visible.keys.toList(),
            'questions': [
              await retrieve(
                controller.memory,
                occurrence,
                visible,
                route: route,
              ),
              if (!beforeRetrospective)
                await retrieve(
                  controller.memory,
                  followup,
                  visible,
                  route: route,
                ),
            ],
          });
        } finally {
          await controller.close();
          await scratch.delete(recursive: true);
        }
      }
    }
    final output = File(env['AGP_CHRONOLOGY_TRACE']!)
      ..createSync(exclusive: true);
    output.writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert({'input_sha256': originalHash, 'passage_limit': passageLimit, 'byte_limit': byteLimit, 'cells': cells})}\n',
      flush: true,
    );
  });
}
