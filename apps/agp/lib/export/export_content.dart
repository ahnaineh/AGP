import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:markdown/markdown.dart' as md;

import '../desktop_controller.dart';
import '../desktop_heads_up.dart';
import '../desktop_speech_run.dart';
import 'export_document.dart';

typedef ExportMeeting = ({
  Meeting meeting,
  PageSnapshot? account,
  List<HeadsUpItem> headsUp,
});

typedef ExportChatTurn = ({SavedTurn turn, List<ExportFootnote> sources});

ExportDocument generatedReport(
  ReportDraft report,
  List<ExportFootnote> sources,
) => ExportDocument(report.title, [
  if (report.summary case final summary?) ExportParagraph(summary),
  for (final section in report.sections) ...[
    ExportHeading(2, section.heading),
    for (final block in section.blocks)
      switch (block) {
        ReportParagraph(:final value) => ExportParagraph(value),
        ReportQuote(:final value, :final source) => ExportQuote(
          '$value $source',
        ),
        ReportBullets(:final items) => ExportList(items),
        ReportTable(:final columns, :final rows) => ExportTable(columns, rows),
      },
  ],
  if (sources.isNotEmpty) ...[const ExportHeading(2, 'Sources'), ...sources],
]);

ExportDocument meetingNotesReport(ExportMeeting data) =>
    ExportDocument(data.meeting.title, _meetingNotes(data));

Iterable<ExportBlock> _meetingNotes(ExportMeeting data) sync* {
  yield ExportParagraph(exportLocalDate(data.meeting.startedAt));
  const level = 2;
  yield ExportHeading(level, 'Meeting account');
  final account = data.account;
  final page = account?.page;
  if (account?.health == EvidenceHealth.supported && page != null) {
    for (final block in page.blocks) {
      yield ExportHeading(level + 1, block.heading);
      yield* _prose(block.body, level + 2);
    }
  } else {
    yield const ExportParagraph('No current meeting account is available.');
  }

  yield ExportHeading(level, 'Heads Up');
  final items = data.headsUp.where((item) => !item.dismissed).toList();
  if (items.isEmpty) {
    yield const ExportParagraph('No Heads Up items.');
  } else {
    yield ExportList([
      for (final item in items)
        '${_kindLabel(item.history.last.kind)}: ${headsUpTitle(item)}',
    ]);
  }
}

ExportDocument transcriptReport(Meeting meeting, Iterable<SourceInput> inputs) {
  final transcript = [...inputs]..sort(_compareTurns);
  return ExportDocument(meeting.title, [
    for (final turn in transcript)
      ExportParagraph(
        '${_speaker(turn)} · ${_timestamp(turn)} · '
        '${exportText(turn.content).replaceAll(RegExp(r'\s*\n\s*'), ' ')}',
      ),
  ]);
}

String renderTranscriptText(ExportDocument transcript) => transcript.blocks
    .whereType<ExportParagraph>()
    .map((line) => '${line.text}\n')
    .join();

ExportDocument chatReport(
  List<ExportChatTurn> turns, {
  bool answerOnly = false,
}) => ExportDocument(answerOnly ? 'Chat answer' : 'Chat conversation', [
  for (final (:turn, :sources) in turns) ...[
    if (!answerOnly) ...[
      const ExportHeading(2, 'Question'),
      ExportParagraph(turn.question),
      const ExportHeading(2, 'Answer'),
    ],
    if (turn.citationView case (
      markdown: final String text,
      :final token,
      text: _,
      sources: _,
    ))
      ..._prose(text, answerOnly ? 2 : 3, answer: true, citationToken: token)
    else
      const ExportParagraph('No completed answer.'),
    if (turn.limitations.isNotEmpty) ...[
      ExportHeading(answerOnly ? 2 : 3, 'Limitations'),
      ExportList(turn.limitations),
    ],
    if (sources.isNotEmpty) ...[
      ExportHeading(answerOnly ? 2 : 3, 'Sources'),
      ...sources,
    ],
  ],
]);

Iterable<ExportBlock> _prose(
  String text,
  int headingLevel, {
  bool answer = false,
  String? citationToken,
}) sync* {
  final prefix = '\uE000agp-export-${newId()}:';
  final literals = <String>[];

  String preserve(String code) {
    final index = literals.length;
    literals.add(code);
    return '$prefix$index\uE001';
  }

  String clean(String value) {
    if (!answer) return value;
    var result = stripUnmappedCitationMarkers(value);
    if (citationToken != null) {
      final label = RegExp(
        '\uE000${RegExp.escape(citationToken)}:'
        r'([0-9]+)\uE001',
      );
      result = result.replaceAllMapped(
        RegExp('(?:${label.pattern})+'),
        (run) =>
            '[${label.allMatches(run[0]!).map((match) => match[1]!).join(', ')}]',
      );
    }
    return result.replaceAllMapped(
      RegExp(
        '${RegExp.escape(prefix)}'
        r'([0-9]+)\uE001',
      ),
      (match) => literals[int.parse(match[1]!)],
    );
  }

  String inline(md.Node node) =>
      clean(_inline(node, preserveCode: answer ? preserve : null));

  final nodes = md.Document(
    extensionSet: md.ExtensionSet.gitHubFlavored,
    encodeHtml: false,
  ).parseLines(exportText(text).split('\n'));
  for (final node in nodes) {
    if (node is! md.Element) {
      if (node.textContent.trim().isNotEmpty) {
        yield ExportParagraph(clean(node.textContent));
      }
      continue;
    }
    switch (node.tag) {
      case 'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6':
        final level = headingLevel + int.parse(node.tag[1]) - 1;
        yield ExportHeading(level.clamp(1, 6), inline(node));
      case 'ul' || 'ol':
        yield ExportList(
          node.children!.map(inline).toList(),
          numbered: node.tag == 'ol',
        );
      case 'blockquote':
        yield ExportQuote(inline(node));
      case 'pre':
        yield ExportCodeBlock(node.textContent);
      case 'table':
        List<List<String>> rows(md.Node section) => [
          for (final row in (section as md.Element).children!)
            (row as md.Element).children!.map(inline).toList(),
        ];
        yield ExportTable(
          rows(node.children!.first).single,
          node.children!.skip(1).expand(rows).toList(),
        );
      case 'hr':
        break;
      default:
        yield ExportParagraph(inline(node));
    }
  }
}

String _inline(md.Node node, {String Function(String)? preserveCode}) {
  if (node is! md.Element) return node.textContent;
  if (preserveCode != null && (node.tag == 'pre' || node.tag == 'code')) {
    return preserveCode(node.textContent);
  }
  if (preserveCode != null && node.tag == 'a') {
    final label = '[${node.textContent}]';
    if (stripUnmappedCitationMarkers(label).isEmpty) return label;
  }
  if (node.tag == 'br') return '\n';
  if (node.tag == 'img') return node.attributes['alt'] ?? '';
  final text = StringBuffer();
  var previousWasBlock = false;
  for (final child in node.children ?? const <md.Node>[]) {
    final contents = _inline(child, preserveCode: preserveCode);
    if (contents.isEmpty) continue;
    final isBlock =
        child is md.Element &&
        const {
          'p',
          'blockquote',
          'pre',
          'ul',
          'ol',
          'li',
          'table',
          'h1',
          'h2',
          'h3',
          'h4',
          'h5',
          'h6',
        }.contains(child.tag);
    if (text.isNotEmpty && (previousWasBlock || isBlock)) text.writeln();
    text.write(contents);
    previousWasBlock = isBlock;
  }
  return text.toString();
}

String exportLocalDate(DateTime date) {
  final local = date.toLocal();
  String pad(int value) => value.toString().padLeft(2, '0');
  return '${local.year}-${pad(local.month)}-${pad(local.day)} '
      '${pad(local.hour)}:${pad(local.minute)} ${local.timeZoneName}';
}

String _speaker(SourceInput source) =>
    source.speakerLabel?.trim().isNotEmpty == true
    ? source.speakerLabel!
    : 'Unknown speaker';

String _timestamp(SourceInput turn) {
  String offset(int ms) {
    final duration = Duration(milliseconds: ms);
    String pad(int value) => value.toString().padLeft(2, '0');
    return '${pad(duration.inHours)}:${pad(duration.inMinutes.remainder(60))}:'
        '${pad(duration.inSeconds.remainder(60))}.'
        '${duration.inMilliseconds.remainder(1000).toString().padLeft(3, '0')}';
  }

  final start = turn.startMs;
  if (start == null) return exportLocalDate(turn.recordedAt);
  final range = '${offset(start)}–${offset(turn.endMs!)}';
  final speech = speechSource(turn);
  return speech == null ? range : '${speech.route} · $range';
}

int _compareTurns(SourceInput left, SourceInput right) {
  final date = left.recordedAt.compareTo(right.recordedAt);
  if (date != 0) return date;
  String clock(SourceInput source) => speechSource(source) == null
      ? ''
      : source.sourceId.split('/').take(4).join('/');
  final clockOrder = clock(left).compareTo(clock(right));
  if (clockOrder != 0) return clockOrder;
  final position = (left.startMs ?? 0).compareTo(right.startMs ?? 0);
  return position == 0 ? left.sourceId.compareTo(right.sourceId) : position;
}

String _kindLabel(HeadsUpKind kind) => switch (kind) {
  HeadsUpKind.proposal => 'Proposal',
  HeadsUpKind.agreed => 'Decision',
  HeadsUpKind.corrected => 'Correction',
  HeadsUpKind.conflict => 'Conflict',
  HeadsUpKind.action => 'Action',
};
