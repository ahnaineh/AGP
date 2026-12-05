import 'dart:async';
import 'dart:math';

import 'package:agp_chat/agp_chat.dart' show RunStatus;
import 'package:agp_memory/agp_memory.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import 'desktop_controller.dart';
import 'desktop_heads_up.dart';
import 'desktop_media_import.dart' show importedTrackId;
import 'desktop_mcp_server.dart';
import 'export/desktop_export.dart' show loadChatReport;
import 'export/export_content.dart' show headsUpKindLabel;
import 'export/export_markdown.dart' show renderMarkdown;

/// The MCP server's tools, answered from the open workspace with the same
/// code paths the app uses: the archive's meeting list and transcript
/// reader, the assistant's hybrid keyword and semantic search, the saved
/// meeting account, Heads Up, and a normal read-only chat turn for `ask`.
///
/// Transcript reads use active sources. Meeting lookups hide deleted meetings
/// and meetings whose sources have all been excluded or deleted. Recordings
/// with no sources can still have notes. Heads Up rechecks its quotes against
/// the archive on every read.
class DesktopMeetingTools implements McpMeetingData {
  DesktopMeetingTools(this.controller);

  final DesktopController controller;

  /// Heads Up items for a meeting, as stored. Set by the shell, which owns
  /// Heads Up, through [connectHeadsUp]. Every read is filtered by
  /// [eligibleHeadsUpItems] before it leaves Duo.
  @visibleForTesting
  List<HeadsUpItem> Function(String meetingId)? headsUpItems;

  /// Serves [headsUp]'s stored items to other apps.
  void connectHeadsUp(DesktopHeadsUp headsUp) => headsUpItems = headsUp.items;

  void disconnectHeadsUp(DesktopHeadsUp headsUp) {
    if (headsUpItems == headsUp.items) headsUpItems = null;
  }

  MemoryStore get _memory => controller.memory;

  /// A meeting lookup uses the same visibility rule as the note tools.
  Future<Meeting> _meeting(String id) async =>
      await controller.visibleMeeting(id) ??
      (throw McpToolFailure('No meeting has the id "$id".'));

  static String _clock(int ms) {
    final d = Duration(milliseconds: ms);
    String pad(int v) => v.toString().padLeft(2, '0');
    return '${pad(d.inHours)}:${pad(d.inMinutes.remainder(60))}:'
        '${pad(d.inSeconds.remainder(60))}';
  }

  @override
  Future<Map<String, Object?>> listMeetings({
    DateTime? from,
    DateTime? before,
    String? query,
    int limit = 50,
  }) async {
    final words = (query ?? '')
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    // The transcript catalog gets speakers and durations from active chunks.
    final summaries = await _memory.meetingSummaries(
      startedFrom: from,
      startedBefore: before,
      limit: words.isEmpty ? limit + 1 : 1 << 30,
    );
    final deleted = controller.deletedMeetings;
    final matches = [
      for (final s in summaries)
        if (!deleted.contains(s.meeting.id) &&
            words.every(
              (w) =>
                  s.meeting.title.toLowerCase().contains(w) ||
                  s.speakers.any((sp) => sp.toLowerCase().contains(w)),
            ))
          s,
    ];
    return {
      'meetings': [
        for (final s in matches.take(limit))
          {
            'id': s.meeting.id,
            'title': s.meeting.title,
            'date': s.meeting.startedAt.toUtc().toIso8601String(),
            'timezone': s.meeting.timezone,
            if (s.durationMs case final ms?) ...{
              'duration_seconds': ms ~/ 1000,
              'duration': _clock(ms),
            },
            'speakers': s.speakers,
          },
      ],
      if (matches.length > limit) 'more': true,
    };
  }

  @override
  Future<Map<String, Object?>> search(
    String query, {
    int limit = 10,
    String? meetingId,
  }) async {
    if (meetingId != null) await _meeting(meetingId);
    Map<(String, int, int), double>? vectors;
    String? note;
    // The same semantic scorer the assistant's search tool uses.
    if (await controller.embeddings.semanticScores() case final score?) {
      try {
        vectors = await score(query).timeout(const Duration(seconds: 20));
      } on Object {
        note = 'Semantic search was unavailable; results are keyword-only.';
      }
    }
    final result = await _memory.searchChunks(
      ChunkSearchRequest(
        query: query,
        limit: limit,
        candidateLimit: max(100, limit),
        meetingIds: meetingId == null ? null : {meetingId},
        kinds: {SourceKind.transcript},
        vectorScores: vectors,
      ),
    );
    final deleted = controller.deletedMeetings;
    final passages = [
      for (final p in result.passages)
        if (p.meetingId case final id? when !deleted.contains(id))
          {
            'meeting_id': id,
            'meeting': ?p.meetingTitle,
            'speaker': p.speakers.isEmpty ? null : p.speakers.join(', '),
            'when': p.spokenAt.toUtc().toIso8601String(),
            if (p.offsetStartMs case final ms?) ...{
              'timestamp': _clock(ms),
              'seconds': ms / 1000,
            },
            'text': p.displayText,
          },
    ];
    return {
      'passages': passages,
      'semantic': result.semantic,
      'note': ?note,
      if (passages.isEmpty) 'hint': 'No matches. Try other words.',
    };
  }

  @override
  Future<Map<String, Object?>> transcript(
    String meetingId, {
    int? fromMs,
    int? toMs,
    String? cursor,
    int maxChars = 20000,
  }) async => (await _memory.observeRun(() async {
    final meeting = await _meeting(meetingId);
    final names = await _memory.speakerNames(meeting.id);
    final inputs = <SourceInput>[];
    for (var offset = 0; ; offset += 100) {
      final page = await _memory.listSources(
        meetingId: meetingId,
        offset: offset,
      );
      inputs.addAll(
        page
            .map((s) => s.input)
            .where((s) => s.kind == SourceKind.transcript && s.finalized),
      );
      if (page.length < 100) break;
    }
    inputs.sort(compareTranscriptSources);
    final parts = <({SourceInput input, String text, int? startMs})>[];
    for (final input in inputs) {
      String displayText(String text) =>
          input.speakerLabel == null ? names.transcript(text) : text;
      if (fromMs == null && toMs == null) {
        parts.add((
          input: input,
          text: displayText(input.content),
          startMs: input.startMs,
        ));
        continue;
      }
      // The same time-window reader the assistant uses.
      final window = await _memory.readSourceWindow(
        input.sourceId,
        offsetFromMs: fromMs,
        offsetToMs: toMs,
        maxChars: input.content.length,
      );
      if (window != null) {
        parts.add((
          input: input,
          text: displayText(window.text),
          startMs: window.offsetStartMs ?? input.startMs,
        ));
      }
    }
    var (index, start) = (0, 0);
    if (cursor != null) {
      final match = RegExp(r'^(\d+):(\d+)$').firstMatch(cursor);
      index = int.tryParse(match?.group(1) ?? '') ?? -1;
      start = int.tryParse(match?.group(2) ?? '') ?? -1;
      if (index < 0 ||
          index > parts.length ||
          (index < parts.length && start > parts[index].text.length)) {
        throw const McpToolFailure(
          'That cursor does not match this transcript. Start again without '
          'a cursor.',
        );
      }
    }
    final page = <Map<String, Object?>>[];
    var budget = maxChars;
    while (index < parts.length && budget > 0) {
      final part = parts[index];
      var end = min(part.text.length, start + budget);
      if (end < part.text.length) {
        // Break at a space when one is near, and never inside a pair.
        final space = part.text.lastIndexOf(' ', end);
        if (space > start + budget ~/ 2) end = space + 1;
        final unit = part.text.codeUnitAt(end - 1);
        if (unit >= 0xd800 && unit <= 0xdbff) end--;
      }
      if (end <= start) break;
      final speaker = part.input.speakerLabel?.trim();
      page.add({
        'speaker': speaker == null || speaker.isEmpty
            ? null
            : names.label(speaker),
        if (part.startMs case final ms? when start == 0) ...{
          'timestamp': _clock(ms),
          'seconds': ms / 1000,
        },
        if (start > 0) 'continued': true,
        'text': part.text.substring(start, end),
      });
      budget -= end - start;
      if (end >= part.text.length) {
        index++;
        start = 0;
      } else {
        start = end;
        break;
      }
    }
    return {
      'meeting_id': meeting.id,
      'title': meeting.title,
      'turns': page,
      if (index < parts.length) 'next_cursor': '$index:$start',
      if (parts.isEmpty)
        'note': fromMs == null && toMs == null
            ? 'This meeting has no transcript yet.'
            : 'Nothing was said in that time range.',
    };
  })).value;

  @override
  Future<Map<String, Object?>> summary(String meetingId) async {
    final meeting = await _meeting(meetingId);
    final account = await _memory.readPage(
      SynthesisWorker.accountId(meetingId),
    );
    final page = account?.page;
    if (account == null ||
        page == null ||
        account.health != EvidenceHealth.supported) {
      return {
        'meeting_id': meeting.id,
        'title': meeting.title,
        'available': false,
        'note': account == null || page == null
            ? 'Duo has not written a summary for this meeting yet.'
            : 'The summary no longer matches the transcript, so it is '
                  'withheld until Duo writes it again.',
      };
    }
    return {
      'meeting_id': meeting.id,
      'title': meeting.title,
      'available': true,
      'summary': [
        for (final block in page.blocks)
          '## ${block.heading}\n\n${block.body.trim()}',
      ].join('\n\n'),
    };
  }

  @override
  Future<Map<String, Object?>> headsUp(String meetingId) async {
    final meeting = await _meeting(meetingId);
    final read = headsUpItems;
    final items = await eligibleHeadsUpItems(
      controller,
      read?.call(meetingId) ?? const <HeadsUpItem>[],
    );
    final names = {
      for (final id in {
        for (final item in items) ...{
          item.meetingId,
          for (final e in item.history.last.evidence) e.turn.meetingId,
        },
      })
        id: await _memory.speakerNames(id),
    };
    return {
      'meeting_id': meeting.id,
      'title': meeting.title,
      'items': [
        for (final item in items)
          {
            // Every Heads Up type, including ones added later.
            'kind': item.history.last.kind.name.replaceAllMapped(
              RegExp('[A-Z]'),
              (m) => '_${m[0]!.toLowerCase()}',
            ),
            'label': headsUpKindLabel(item.history.last.kind),
            'title': headsUpTitle(item),
            if (item.history.last.action case (:final name, :final args?))
              'action': {
                'name': name,
                'details': args['asked_by'] is String
                    ? {
                        ...args,
                        'asked_by':
                            (names[item.meetingId] ??
                                    const SpeakerNames.empty())
                                .label(args['asked_by']! as String),
                      }
                    : args,
              },
            'quotes': [
              for (final e in item.history.last.evidence)
                {
                  'speaker': names[e.turn.meetingId]!.label(e.turn.speaker),
                  'timestamp': _clock(e.turn.startMs),
                  'text': e.quote,
                },
            ],
          },
      ],
      if (read == null) 'note': 'Heads Up is not available right now.',
    };
  }

  @override
  Future<Map<String, Object?>> ask(String question, {String? meetingId}) async {
    if (question.length > 4000) {
      throw const McpToolFailure('Keep the question under 4,000 characters.');
    }
    if (meetingId != null) await _meeting(meetingId);
    if (controller.configuration == null) {
      throw const McpToolFailure(
        'Duo has no AI model connected. Connect one in Duo first.',
      );
    }
    if (!controller.canStartOtherAppAnswer) {
      throw const McpToolFailure(
        'Duo is busy answering another question. Try again in a moment.',
      );
    }
    // A fresh context per call: none of the user's desktop chat or personal
    // memory goes in, and the turn is deleted once its answer is read.
    try {
      return await controller.askFromOtherApp(
        question,
        scopedMeetingId: meetingId,
        read: (turn) async {
          if (turn == null) {
            throw const McpToolFailure('Duo could not save the answer.');
          }
          if (turn.status != RunStatus.succeeded) {
            throw McpToolFailure(turn.failureDescription);
          }
          final report = await loadChatReport(controller, [
            turn,
          ], answerOnly: true);
          return {
            'answer': renderMarkdown(report).trim(),
            'sources': turn.citationView.sources.length,
          };
        },
      );
    } on StateError {
      throw const McpToolFailure(
        'Duo is busy answering another question. Try again in a moment.',
      );
    }
  }
}

/// The Heads Up items that may leave Duo: not dismissed, and every quote
/// still backed by the single archived turn it cites. A quote counts only
/// while its meeting is not deleted and one active, finalized transcript
/// source contains its words and is that turn: on the same recording track
/// and epoch, by the same speaker, around the same time. Heads Up records no
/// archive segment ID for a turn, so speaker and time pick it out. Words
/// another speaker said nearby, or text joined from neighbouring turns, never
/// keep an item: once the cited turn is excluded, deleted or corrected away,
/// the item is dropped. So is an item with no quote. Heads Up stores quotes
/// outside the archive, so this check runs on every read, not once when the
/// item was made.
Future<List<HeadsUpItem>> eligibleHeadsUpItems(
  DesktopController controller,
  Iterable<HeadsUpItem> items,
) async {
  final memory = controller.memory;
  final deleted = <String, bool>{};
  final transcripts = <String, List<SourceInput>>{};
  Future<bool> backed(HeadsUpEvidence evidence) async {
    final turn = evidence.turn;
    final meeting = turn.meetingId;
    if (deleted[meeting] ??=
        controller.deletedMeetings.contains(meeting) ||
        await memory.isMeetingDeleted(meeting)) {
      return false;
    }
    final active = transcripts[meeting] ??= await _activeTranscripts(
      memory,
      meeting,
    );
    final quote = _comparable(evidence.quote);
    if (quote.isEmpty) return false;
    const slackMs = 2000;
    final speaker = _speaker(turn.speaker);
    return active.any(
      (source) =>
          transcriptTrack(source, meeting) == (turn.track, turn.epoch) &&
          _speaker(source.speakerLabel) == speaker &&
          (source.startMs ?? -1) < turn.endMs + slackMs &&
          (source.endMs ?? -1) > turn.startMs - slackMs &&
          _comparable(source.content).contains(quote),
    );
  }

  final kept = <HeadsUpItem>[];
  for (final item in items) {
    if (item.dismissed) continue;
    final evidence = item.history.last.evidence;
    if (evidence.isEmpty) continue;
    var ok = true;
    for (final quote in evidence) {
      if (!await backed(quote)) {
        ok = false;
        break;
      }
    }
    if (ok) kept.add(item);
  }
  return kept;
}

/// The recording track and epoch a transcript source of [meetingId] belongs
/// to, as Heads Up names them. Live and batch speech saves
/// `asr/<meeting>/<track>/<epoch>/…`. Imported subtitles
/// (`subtitles/<meeting>/…`) and any other imported transcript are the
/// imported track, which Heads Up reads as [importedTrackId] in the initial
/// epoch.
@visibleForTesting
(String, String) transcriptTrack(SourceInput source, String meetingId) {
  final asr = 'asr/$meetingId/';
  if (source.sourceId.startsWith(asr)) {
    final parts = source.sourceId.substring(asr.length).split('/');
    if (parts.length >= 2) return (parts[0], parts[1]);
  }
  return (importedTrackId, 'initial');
}

/// A speaker label as Heads Up and the archive both write it; a missing
/// label is "Unknown speaker".
String _speaker(String? label) {
  final trimmed = label?.trim() ?? '';
  return (trimmed.isEmpty ? 'Unknown speaker' : trimmed).toLowerCase();
}

/// Active, finalized transcript sources of [meetingId], in archive order.
Future<List<SourceInput>> _activeTranscripts(
  MemoryStore memory,
  String meetingId,
) async {
  final inputs = <SourceInput>[];
  for (var offset = 0; ; offset += 100) {
    final page = await memory.listSources(meetingId: meetingId, offset: offset);
    inputs.addAll(
      page
          .where((s) => s.state == SourceState.active)
          .map((s) => s.input)
          .where((s) => s.kind == SourceKind.transcript && s.finalized),
    );
    if (page.length < 100) break;
  }
  return inputs;
}

final _separators = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

/// Case and punctuation do not matter; words and their order do.
String _comparable(String text) =>
    text.toLowerCase().replaceAll(_separators, ' ').trim();
