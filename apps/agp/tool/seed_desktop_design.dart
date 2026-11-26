// Creates a fresh synthetic archive for native desktop design review.
import 'dart:convert';
import 'dart:io';

import 'package:agp_chat/agp_chat.dart';
import 'package:agp_memory/agp_memory.dart';

Future<void> main(List<String> args) async {
  final dir = Directory(args.first);
  final populateConversation = args.skip(1).contains('--conversation');
  if (await dir.exists()) {
    throw ArgumentError('Choose a new directory for the synthetic workspace.');
  }
  await dir.create(recursive: true);
  final archive = MemoryStore.open(File('${dir.path}/memory.sqlite'));
  try {
    final triage = [
      (
        'Triage Monday',
        'Jo: We have 12 open tickets.\nJo: The triage review is scheduled for 22 May 2031.',
      ),
      (
        'Triage Thursday',
        'Kai: We have 8 open tickets.\nKai: The triage review is scheduled for 19 May 2031.',
      ),
    ];
    for (final (i, (title, text)) in triage.indexed) {
      final start = DateTime.utc(2031, 5, 12 + i * 3);
      await archive.ingestMeetingSource(
        Meeting(
          id: 'triage-$i',
          title: title,
          startedAt: start,
          timezone: 'UTC',
        ),
        SourceInput(
          eventId: 'seed-triage-$i',
          sourceId: 'triage-transcript-$i',
          revision: 1,
          kind: SourceKind.transcript,
          content: text,
          recordedAt: start,
          ingestedAt: start,
          finalized: true,
          meetingId: 'triage-$i',
        ),
      );
    }
    final sessions = {
      'Design handoff': 'Nora: The empty states are ready for review.\nRami: I will check keyboard traversal before handoff.',
      'Pilot planning': 'Maya: Move the pilot to the second week of June.\nOmar: I will schedule the onboarding call.',
      'Support weekly': 'Omar: Add the audio routes guide to the setup checklist.\nLeila: I will update the guide by Thursday.',
      'Research readout': 'Nora: Participants found the transcript easier to scan by speaker.\nMaya: Keep the timestamps visible when a quote is opened.',
      'Release readiness': 'Leila: The Linux build is ready for the internal cohort.\nOmar: Keep distribution limited to the pilot until we review the logs.',
    };
    for (final (i, entry) in sessions.entries.indexed) {
      final start = DateTime.utc(2031, 5, 20 + i, 14);
      await archive.ingestMeetingSource(
        Meeting(
          id: 'preview-$i',
          title: entry.key,
          startedAt: start,
          timezone: 'UTC',
        ),
        SourceInput(
          eventId: 'seed-preview-$i',
          sourceId: 'preview-transcript-$i',
          revision: 1,
          kind: SourceKind.transcript,
          content: entry.value,
          recordedAt: start,
          ingestedAt: start,
          finalized: true,
          meetingId: 'preview-$i',
        ),
      );
    }
    final start = DateTime.utc(2031, 5, 27, 10, 30);
    const speakers = ['Maya', 'Omar', 'Nora', 'Leila'];
    const paragraphs = [
      'We can open the design pilot on Tuesday. Let’s invite the five people who already tested the transcript library.',
      'I’ll send the invitations by Monday at noon. The setup note should link to the audio routes guide.',
      'We agreed to keep the first review to thirty minutes. We’ll use the first ten minutes to check capture and the rest for questions.',
      'I’ll add the session to the release checklist. If a participant cannot capture playback, we can import their written notes.',
    ];
    final meeting = Meeting(
      id: 'pilot-kickoff',
      title: 'Design pilot kickoff',
      startedAt: start,
      timezone: 'UTC',
    );
    for (var i = 0; i < speakers.length; i++) {
      final offset = 15 + i * 14;
      await archive.ingestMeetingSource(
        meeting,
        SourceInput(
          eventId: 'preview-kickoff-event-$i',
          sourceId: 'asr/pilot-kickoff/microphone/initial/live/mono/$i',
          revision: 1,
          kind: SourceKind.transcript,
          content: paragraphs[i],
          recordedAt: start.add(Duration(seconds: offset)),
          ingestedAt: start.add(Duration(minutes: 40)),
          finalized: true,
          meetingId: meeting.id,
          startMs: 1000 * offset,
          endMs: 1000 * (offset + 12),
          speakerLabel: speakers[i],
        ),
      );
    }
    if (populateConversation) {
      await _seedConversation(dir, await archive.sequence, paragraphs);
    }
  } finally {
    await archive.close();
  }
}

Future<void> _seedConversation(
  Directory dir,
  int sequence,
  List<String> paragraphs,
) async {
  final chat = ChatStore.open(File('${dir.path}/chat.sqlite'));
  try {
    const branch = 'desktop-main';
    final writer = await chat.acquireWriter('synthetic-desktop-review');
    await chat.createConversation(
      writer,
      conversationId: 'desktop',
      branchId: branch,
      title: 'Meeting investigations',
    );
    final turns = [
      (
        question: 'When can we open the design pilot?',
        answer: 'Maya proposed opening the design pilot on Tuesday and inviting the five people who helped test the transcript library.',
        evidence: [0],
      ),
      (
        question:
            'Who is handling the invitations and what should the note include?',
        answer: 'Omar will send the invitations by Monday at noon. The setup note should include a link to the audio routes guide.',
        evidence: [1],
      ),
      (
        question: 'What did we agree on for the first review?',
        answer: 'The team agreed to keep the review to 30 minutes. The first 10 minutes cover capture, with the rest set aside for questions. Leila will add the session to the release checklist.',
        evidence: [2, 3],
      ),
    ];
    for (final (i, turn) in turns.indexed) {
      final runId = 'preview-run-$i';
      await chat.submit(
        writer,
        branchId: branch,
        expectedVersion: (await chat.branchHead(branch)).version,
        submissionId: 'preview-question-$i',
        runId: runId,
        text: turn.question,
      );
      await chat.startRun(writer, runId);
      await chat.completeText(writer, runId, [
        jsonEncode({
          'version': 2,
          'text': turn.answer,
          'provider': 'fixture',
          'model': 'synthetic-desktop-review',
          'modelCalls': 0,
          'toolCalls': 0,
          'internalOperations': 0,
          'sourceSequence': sequence,
          'evidence': [
            for (final i in turn.evidence)
              SourceRef(
                sourceId: 'asr/pilot-kickoff/microphone/initial/live/mono/$i',
                revision: 1,
                startUtf16: 0,
                endUtf16: paragraphs[i].length,
              ).toJson(),
          ],
        }),
      ], isCancelled: () => false);
    }
  } finally {
    await chat.close();
  }
}
