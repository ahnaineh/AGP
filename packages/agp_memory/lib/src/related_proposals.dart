part of 'memory_store.dart';

// Compare literal event dates. A recording timestamp never supplies a year.
const _spokenDay =
    r'(?:first|second|third|fourth|fifth|sixth|seventh|eighth|ninth|tenth|'
    r'eleventh|twelfth|thirteenth|fourteenth|fifteenth|sixteenth|seventeenth|'
    r'eighteenth|nineteenth|twentieth|thirtieth|thirty[ -]first|'
    r'twenty[ -](?:first|second|third|fourth|fifth|sixth|seventh|eighth|ninth))';
final _localDate = RegExp(
  r'\b(?:\d{4}-\d{2}-\d{2}|' +
      _decisionMonth +
      r' (?:' +
      _spokenDay +
      r'|(?:3[01]|[12]\d|0?[1-9])(?:st|nd|rd|th)?)(?:,? \d{4})?)\b',
  caseSensitive: false,
);
final _proposalCue = RegExp(
  r'\b(?:propos(?:e|ed|ing)|suggest(?:ed)?|can (?:we|i) announce|shall we schedule|initial target (?:is|was))\b',
  caseSensitive: false,
);
final _calendarCue = RegExp(r'\bcalendar\b', caseSensitive: false);
final _replaceCue = RegExp(
  r'\b(?:replace|moved from|rescheduled from)\s*$',
  caseSensitive: false,
);
final _replacementLink = RegExp(
  r'^\s+(?:with|to)\s+(?:(?:monday|tuesday|wednesday|thursday|friday|saturday|sunday),?\s+)?$',
  caseSensitive: false,
);
final _disavowed = RegExp(
  r"\b(?:not|never|withdrawn|incorrect|superseded|instead|cancelled|canceled|didn't|rejected)\b",
  caseSensitive: false,
);
final _dateLink = RegExp(
  r'^(?:as|is|was|reserves|lists|in (?:our|the) (?:internal )?calendar as)?$',
  caseSensitive: false,
);
final _clauses = RegExp(r'[^.!?;\n]+');
final _mixedSubjects = RegExp(
  r'\b(?:but|whereas|while|although|and|this year|next year|last year)\b',
  caseSensitive: false,
);

typedef _LocalDecision = ({String date, bool named, SourcePassage passage});

class _RelatedProposals {
  _RelatedProposals(String topic)
    : full = _subject(topic),
      project = RegExp(
        r'^\s*' +
            RegExp.escape(topic.trim().split(RegExp(r'\s+')).first) +
            r'\b',
        caseSensitive: false,
      ),
      shorthand = topic.trim().split(RegExp(r'\s+')).length == 2
          ? _subject(topic.trim().split(RegExp(r'\s+')).last)
          : null;

  // Require both boundaries of the subject. "The coastal rehearsal" does
  // not match "the rehearsal". Only a locally project-qualified record
  // may supply an omitted project name.
  static RegExp _subject(String name) => RegExp(
    r'\b(?:the|a|an|our|for|as|first|tentative|proposed)\s+(?:(?:public|private|tentative|initial|first|restricted)\s+)*' +
        RegExp.escape(name.trim()) +
        r'\s+(?:date|target|calendar|for|on)\b',
    caseSensitive: false,
  );

  final RegExp full, project;
  final RegExp? shorthand;
  final candidates = <_LocalDecision>[];
  final openings = <_LocalDecision>[];
  bool overflow = false;

  void consider(QueryRow row, String text, bool limited) {
    var scoped = false;
    var previousWasMeeting = false;
    var start = 0;
    while (!overflow && start < text.length) {
      final newline = text.indexOf('\n', start);
      if (newline < 0 && limited) break;
      final end = newline < 0 ? text.length : newline + 1;
      final line = text.substring(start, end).trimRight();
      final meeting = line.startsWith('Meeting:');
      if (meeting) {
        scoped = project.hasMatch(line.substring(8));
      } else if (line.startsWith('Recorded:') && !previousWasMeeting) {
        scoped = false;
      } else if (end - start < _passageWidth &&
          !_decisionMetadata.hasMatch(line) &&
          (full.hasMatch(line) ||
              (scoped && shorthand?.hasMatch(line) == true))) {
        for (final clause in _clauses.allMatches(line)) {
          final words = clause[0]!;
          final named = full.firstMatch(words);
          final subject =
              named ?? (scoped ? shorthand?.firstMatch(words) : null);
          if (subject == null ||
              _disavowed.hasMatch(words) ||
              _mixedSubjects.hasMatch(words)) {
            continue;
          }
          final dates = _localDate.allMatches(words).take(3).toList();
          if (dates.isEmpty || dates.length > 2) continue;
          final old = dates.first;
          final change =
              dates.length == 2 &&
              _replaceCue.hasMatch(words.substring(0, old.start)) &&
              _replacementLink.hasMatch(
                words.substring(old.end, dates.last.start),
              );
          if (dates.length == 2 && !change) continue;
          final attached = dates.last;
          // A shared date elsewhere in the sentence can describe another event.
          final between = subject.end <= attached.start
              ? words.substring(subject.end, attached.start)
              : attached.end <= subject.start
              ? words.substring(attached.end, subject.start)
              : null;
          if (between == null || !_dateLink.hasMatch(between.trim())) continue;
          // A qualifier following the apparent subject or date can identify a
          // parallel event ("the induction date for the coastal team").
          if (words
              .substring(math.max(subject.end, attached.end))
              .trim()
              .isNotEmpty) {
            continue;
          }
          final opening = change || _calendarCue.hasMatch(words);
          if (!opening && !_proposalCue.hasMatch(words)) continue;
          if (candidates.length + openings.length >= 64) {
            overflow = true;
            return;
          }
          final passage = _makePassage(
            row,
            text,
            opening ? start + clause.start : (start == 0 ? 0 : start - 1),
            opening
                ? start + clause.end
                : _contextEnd(text, start, end, limited),
            sourceLimited: limited,
          );
          (opening ? openings : candidates).add((
            date: old[0]!.toLowerCase(),
            named: named != null,
            passage: passage,
          ));
        }
      }
      previousWasMeeting = meeting;
      start = end;
    }
  }

  int _contextEnd(String text, int start, int end, bool limited) {
    for (var i = 0; i < 2 && end < text.length; i++) {
      final next = text.indexOf('\n', end);
      if (next < 0 && limited) break;
      final nextEnd = next < 0 ? text.length : next + 1;
      if (nextEnd - start >= _passageWidth) break;
      final context = text.substring(end, nextEnd).trim();
      if (context.isEmpty || _decisionMetadata.hasMatch(context)) break;
      end = nextEnd;
    }
    return end;
  }

  ({RelatedProposal proposal, SourcePassage pivot})? fromOpenings(
    List<SourcePassage> retained,
    List<SourcePassage> hits,
  ) {
    if (overflow || candidates.isEmpty) return null;
    ({RelatedProposal proposal, SourcePassage pivot})? match;
    for (final opening in openings) {
      final anchor = opening.passage;
      final visible = retained
          .where(
            (h) =>
                h.source.sourceId == anchor.source.sourceId &&
                h.start <= anchor.start &&
                anchor.end <= h.end,
          )
          .firstOrNull;
      if (visible == null) continue;
      for (final candidate in candidates) {
        if (candidate.date != opening.date) continue;
        final p = candidate.passage;
        if (!(opening.named && candidate.named) &&
            p.source.sourceId != anchor.source.sourceId) {
          continue;
        }
        if (_overlapsPassage(p, [anchor])) continue;
        if (match != null && match.proposal.passage != p) return null;
        match ??= (
          proposal: (passage: p, anchor: visible, sharedDate: opening.date),
          pivot: anchor,
        );
      }
    }
    if (match == null || _overlapsPassage(match.proposal.passage, hits)) {
      return null;
    }
    return match;
  }
}
