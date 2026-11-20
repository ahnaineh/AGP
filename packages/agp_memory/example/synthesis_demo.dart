import 'dart:convert';
import 'dart:io';

import 'package:agp_memory/agp_memory.dart';

/// Synthetic literal transcript account; no model and no quality claim.
Future<void> main(List<String> args) async {
  final now = DateTime.utc(2026);
  final path = args.where((a) => a.startsWith('--database=')).firstOrNull;
  final store = path == null
      ? MemoryStore.inMemory(clock: () => now)
      : MemoryStore.open(
          File(path.substring('--database='.length)),
          clock: () => now,
        );
  try {
    await store.putMeeting(
      Meeting(
        id: 'demo',
        title: 'Synthetic meeting',
        startedAt: now,
        timezone: 'UTC',
      ),
    );
    for (var i = 0; i < 2; i++) {
      await store.ingest(
        SourceInput(
          eventId: 'demo-$i',
          sourceId: 'demo-$i',
          revision: 1,
          kind: SourceKind.transcript,
          meetingId: 'demo',
          content: i == 0
              ? 'Proposal: Friday if review passes.'
              : 'Later discussion: Monday, still conditional on review.',
          recordedAt: now.add(Duration(seconds: i)),
          ingestedAt: now,
          finalized: true,
        ),
      );
    }
    final worker = SynthesisWorker(
      store,
      (input) async {
        if (args.contains('--crash=before')) exit(71);
        return PageDraft(
          id: SynthesisWorker.accountId(input.manifest.meetingId),
          title: 'Synthetic transcript account',
          kind: 'meeting',
          reason: 'Literal scripted pass',
          blocks: [
            for (final source in input.manifest.sources)
              MemoryBlock(
                id: source.input.sourceId,
                heading: 'Original evidence',
                body: source.input.content,
                evidence: [
                  SourceRef(
                    sourceId: source.input.sourceId,
                    revision: source.input.revision,
                  ),
                ],
              ),
          ],
        );
      },
      afterCommit: (_) async {
        if (args.contains('--crash=after')) exit(72);
      },
    );
    final background = args.contains('--background');
    final first = await worker.runOne(background: background);
    final second = await worker.runOne(background: background);
    final page = await store.readPage('meeting-account:demo');
    stdout.writeln(
      const JsonEncoder.withIndent('  ').convert({
        'executor': 'scripted-literal-v1',
        'semantic_quality': 'ungraded',
        'first': first.status,
        'second': second.status,
        'first_receipt': first.receipt?.toJson(),
        'second_receipt': second.receipt?.toJson(),
        'page_revision': page?.revision,
        'coverage': await store.inspectSynthesis(first.jobId!),
        'unsupported_jobs': (await store.inspectJobs())
            .where((j) => j['kind'] != 'synthesize_source')
            .toList(),
      }),
    );
  } finally {
    await store.close();
  }
}
