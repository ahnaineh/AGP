part of 'runtime.dart';

final _theseMeetings = RegExp(r'\bthese\b', caseSensitive: false);

String _scopeQuestionKey(String query) =>
    _overviewNormalize(query).toLowerCase();

final _scopeRepair = RegExp(r'^(?:what|huh)[?!]+$');

List<String> _priorOverviewTitles(String query, List<PortableTurn> turns) {
  final current = _scopeQuestionKey(query);
  for (final turn in turns.reversed) {
    if (turn.status != RunStatus.succeeded && turn.status != RunStatus.failed) {
      break;
    }
    final question = _scopeQuestionKey(turn.request.text);
    if (question == current || _scopeRepair.hasMatch(question)) continue;
    // Only a concrete selection in a user request can carry scope forward.
    // A timing question, answer prose, or a partial title match is insufficient.
    final selection = _namedMeetingSelection.firstMatch(
      turn.request.text.trim(),
    );
    if (selection == null) break;
    final titles = selection[1]!.split(_meetingTitleSeparator);
    if (titles.length < 2 || titles.length > 10) break;
    return titles.map((title) => title.trim()).toList();
  }
  return const [];
}

final _namedMeetingSelection = RegExp(
  r'^(?:compare|summari[sz]e|recap) (.+?)[.!?]*$',
  caseSensitive: false,
);

final _meetingTitleSeparator = RegExp(
  r',\s*(?:and\s+)?|\s+and\s+',
  caseSensitive: false,
);

bool _repeatsFailedSearch(String query, List<PortableTurn> turns) {
  final current = _scopeQuestionKey(query);
  return turns.any(
    (turn) =>
        turn.status == RunStatus.failed &&
        _scopeQuestionKey(turn.request.text) == current,
  );
}

// This check authorizes the model's archive tool request. Match the whole
// current question, so a date, named meeting, topic or other qualifier cannot
// be dropped by copying a broad phrase into the tool arguments. Unrecognized
// wording stays with focused search. The explicit archive command is also
// available for free-form archive requests.
bool _authorizesModelArchiveOverview(String query) {
  final normalized = _overviewNormalize(query);
  return _wholeArchiveEnglish.hasMatch(normalized) ||
      _wholeArchiveFrench.hasMatch(normalized);
}

const _englishArchiveSubject =
    r'(?:all (?:of )?(?:(?:the|my|our) )?meetings'
    r'|(?:the |my |our )?(?:(?:entire|full|whole) )?meeting archive)';

final _wholeArchiveEnglish = RegExp(
  r'^(?:(?:(?:can|could|would) you |please )?'
  r'(?:summari[sz]e|recap|give (?:me|us) (?:an overview|a summary) of) '
  '$_englishArchiveSubject'
  r'|(?:what (?:are|were) the |give (?:me|us) the )?'
  r'(?:(?:main|key) (?:points|takeaways)|highlights) (?:from|across|of) '
  '$_englishArchiveSubject'
  r')(?:,? from (?:the )?oldest to (?:the )?newest)?[.!?]*$',
  caseSensitive: false,
);

const _frenchArchiveSubject =
    r'(?:toutes (?:nos|mes|les) réunions'
    r'|la totalité de (?:nos|mes) réunions)';

final _wholeArchiveFrench = RegExp(
  r'^(?:(?:fais|faites|donne|donnez)(?:-moi)? (?:un résumé|une synthèse) de '
  '$_frenchArchiveSubject'
  r'|(?:résume|résumez) '
  '$_frenchArchiveSubject'
  r'|quels sont les (?:faits marquants|points clés) (?:de|sur) '
  '$_frenchArchiveSubject'
  r')(?:,? même les plus anciennes)? *[.!?]*$',
  caseSensitive: false,
);
