import 'dart:async';
import 'dart:math';

import 'package:agp_chat/agp_chat.dart' show RunStatus;
import 'package:agp_memory/agp_memory.dart';

import 'desktop_controller.dart';
import 'desktop_heads_up.dart';
import 'desktop_mcp_server.dart';
import 'export/desktop_export.dart' show loadChatReport;
import 'export/export_content.dart' show headsUpKindLabel;
import 'export/export_markdown.dart' show renderMarkdown;

/// The MCP server's tools, answered from the open workspace with the same
/// code paths the app uses: the archive's meeting list and transcript
/// reader, the assistant's hybrid keyword and semantic search, the saved
/// meeting account, Heads Up, and a normal read-only chat turn for `ask`.
///
/// Deleted meetings and excluded sources never appear: every read goes
/// through active sources only, and meeting ids are checked against the
/// deletion record first.
class DesktopMeetingTools implements McpMeetingData {
  DesktopMeetingTools(this.controller);

  final DesktopController controller;

  /// Heads Up items for a meeting. Set by the shell, which owns Heads Up.
  List<HeadsUpItem> Function(String meetingId)? headsUpItems;

  MemoryStore get _memory => controller.memory;

  Future<bool> _hidden(String id) async =>
      controller.deletedMeetings.contains(id) ||
      await _memory.isMeetingDeleted(id);

  Future<Meeting> _meeting(String id) async {
    if (!await _hidden(id)) {
      for (var offset = 0; ; offset += 100) {
        final page = await _memory.listMeetings(offset: offset);
        for (final meeting in page) {
          if (meeting.id == id) return meeting;
        }
        if (page.length < 100) break;
      }
    }
    throw McpToolFailure('No meeting has the id "$id".');
  }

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
            'text': p.text,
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
  }) async {
    final meeting = await _meeting(meetingId);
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
      if (fromMs == null && toMs == null) {
        parts.add((input: input, text: input.content, startMs: input.startMs));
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
          text: window.text,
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
        'speaker': speaker == null || speaker.isEmpty ? null : speaker,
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
  }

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
    final items = [
      for (final item in read?.call(meetingId) ?? const <HeadsUpItem>[])
        if (!item.dismissed) item,
    ];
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
              'action': {'name': name, 'details': args},
            'quotes': [
              for (final e in item.history.last.evidence)
                {
                  'speaker': e.turn.speaker,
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
    if (!controller.canStartAnswer) {
      throw const McpToolFailure(
        'Duo is busy answering another question. Try again in a moment.',
      );
    }
    final before = {for (final t in controller.turns) t.runId};
    try {
      await controller.ask(
        question,
        scopedMeetingId: meetingId,
        useExplicitScope: true,
        fromOtherApp: true,
      );
    } on StateError {
      throw const McpToolFailure(
        'Duo is busy answering another question. Try again in a moment.',
      );
    }
    final turn = controller.turns
        .where((t) => !before.contains(t.runId) && t.question == question)
        .lastOrNull;
    if (turn == null) {
      throw const McpToolFailure('Duo could not save the answer.');
    }
    if (turn.status != RunStatus.succeeded) {
      throw McpToolFailure(turn.failureDescription);
    }
    final report = await loadChatReport(controller, [turn], answerOnly: true);
    return {
      'answer': renderMarkdown(report).trim(),
      'sources': turn.citationView.sources.length,
    };
  }
}
