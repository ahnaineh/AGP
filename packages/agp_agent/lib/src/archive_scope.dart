part of 'runtime.dart';

// A contextual "these meetings" can refer to a subset named in a prior turn.
bool _isStandaloneMeetingOverview(String query, {required bool hasHistory}) =>
    _isMeetingOverview(query) &&
    (!hasHistory || !_theseMeetings.hasMatch(query));

final _theseMeetings = RegExp(r'\bthese\b', caseSensitive: false);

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
