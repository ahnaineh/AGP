import 'dart:convert';

import 'package:agp_agent/agp_agent.dart';
import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart';

// Each alternative consumes the entire question. Only a pronoun or the
// anchored slot's own property can stand in for an omitted scope.
final _adjacentPreferenceFrame = RegExp(
  r'^(?:(?:and|so) )?(?:(?:(?:can|could|would) you )?(?:tell me|remind me) )?'
  r'(?:what|which)(?: (.*?))? '
  r'(?:am i (?:sticking with|going with|using)(?: at present| now| today)?|'
  r'do i go with these days|'
  r'i went with before (?:the switch|that)|'
  r'had i settled on before changing my mind|'
  r'my pick was before i switched)\?$',
);
final _meetingPreferenceFollowUp = RegExp(
  r'^(?:(?:and|so) )?(?:what|which) do i '
  r'(?:(?:usually|normally) )?(?:use|prefer|like|choose) for '
  r'([\p{L}][\p{L} -]{0,63}) there\?$',
  unicode: true,
);

bool isMeetingPreferenceFollowUp(String text) =>
    _meetingPreferenceFollowUp.hasMatch(normalizePersonalMemory(text));

final _ambiguousPreferenceQuestion = RegExp(
  r"\b(?:what|which)\b[^?!]*\b(?:am i|do i|did i|had i|would i|should i|i went|my pick)\b"
  r"[^?!]*\b(?:stick(?:ing)?|go(?:ing)?|use|using|prefer|want|like|chose|choose|"
  r"went|settled|switched)\b[^?!]*\?$",
);

final _leadingRecallScope = RegExp(r'^(?:for|at|in|on|with)(?: my(?: own)?)?$');
final _trailingRecallScope = RegExp(
  r'^[^?!.;]*\b(?:for|at|in|on|with)(?: my(?: own)?)?$',
);

// Capture a complete scope phrase without consulting saved values. Keep
// the same normalized label through recall, delegation and learning.
final _scopeFrame = RegExp(
  r'(?:^|[,;:] +)(?:remember that )?(?:for|at|in|on|with) (?:my own |my )?(?:the (?:project|topic)(?: of)? )?(.+?)(?:,|(?= (?:I|we|my|our) )|$)'
  r'|\b(?:for|at|in|on|with) (?:the (?:project|topic)(?: of)? )?(?:my own |my )?((?!(?:my|our|your|his|her|their|a|an|before|after|at|these)\b)[^?!.;,]+)[?!.]?$',
  caseSensitive: false,
);
final _nestedTrailingScope = RegExp(
  r'\b(?:for|at|in|on|with)\s+([^,;?!]+)$',
  caseSensitive: false,
);
final _preferencePurpose = RegExp(
  r'\b(?:for|to) (?:the purpose of )?([^,.!?;]+?)[.!]?$',
  caseSensitive: false,
);
// A leading named place/project qualifies the assertion. Its trailing
// purpose describes the property of the value, even if a learner calls it a topic.
final _assertedScope = RegExp(
  r'^(?:(?:remember(?: that)?|actually|(?:preference )?correction|from now on)[,.:—\s-]+)?'
  r'(?:for|at|in|on|with) (?:the )?(?:(project|topic)(?: of)? )?'
  r'([^,.!?;]+?)(?:, *| +)(?=(?:I|my) )',
  caseSensitive: false,
);
final _choiceAssertion = RegExp(
  r'\bI (?:[\w’-]+ ){0,3}?(?:prefer|favor|like|use|choose|keep)\b',
  caseSensitive: false,
);
final _statedProperty = RegExp(
  r'\bmy (?:usual |preferred |favorite )?([^,.!?;]+?) (?:is|are) ',
  caseSensitive: false,
);
final _multipleScopeRead = RegExp(
  r'^compare\b|^what are my\b[^?]*\b(?:preferences|settings|choices)\b',
  caseSensitive: false,
);
final _comparisonScope = RegExp(
  r'^.*\bfor ([^?!.,;]+)[?!.]?$',
  caseSensitive: false,
);
final _scopeConjunction = RegExp(r'\s+and\s+', caseSensitive: false);
final _scopeAlternative = RegExp(
  r'\s+(?:and|or|vs\.?)\s+|[/&;]',
  caseSensitive: false,
);
final _namedScopeWord = RegExp(r'\p{Lu}', unicode: true);
final _scopeDeclaration = RegExp(
  r'\b(?:for|at|in|on|with) (?:the )?(?:project|topic)\b',
  caseSensitive: false,
);
// Permit an ordinary, lowercase noun after a complete project label. A
// longer saved or forgotten label always shadows this interpretation.
final _projectUpdateQualifier = RegExp(r'^[ \t]+updates?$');
final _scopeContinuation = RegExp(
  r"^[ \t-]+(?!(?:I|We)\b)(?:[\p{Lu}\p{N}]|['’]s?[-\p{L}])",
  unicode: true,
);

final class PersonalMemoryAuthorization {
  const PersonalMemoryAuthorization._(
    this._mentions,
    this._explicit,
    this._ambiguous,
    this._multipleRead,
  );

  final List<_ScopeMention> _mentions;
  final String? _explicit;
  final bool _ambiguous;
  final bool _multipleRead;

  bool get hasScope => _ambiguous || _explicit != null || _mentions.isNotEmpty;

  bool _allows(PersonalMemoryEntry entry) =>
      !entry.scopeUnverified &&
      (entry.scope == PersonalMemoryScope.global ||
          (!_ambiguous &&
              _mentions.any(
                (mention) =>
                    mention.label == _labelKey(entry.label) &&
                    (mention.exact || entry.scope == PersonalMemoryScope.topic),
              )));
}

enum PersonalMemoryStatus { current, conflict, superseded }

class PersonalMemoryEntry {
  const PersonalMemoryEntry(
    this.row, {
    this.evidencedScope,
    this.scopeUnverified = false,
  });

  final Row row;
  final (PersonalMemoryScope, String)? evidencedScope;
  final bool scopeUnverified;
  int get id => row['id'] as int;
  PersonalMemoryScope get scope =>
      evidencedScope?.$1 ??
      PersonalMemoryScope.values.byName(row['scope'] as String);
  String get label => evidencedScope?.$2 ?? row['label'] as String;
  String get title => row['title'] as String;
  String get statement => row['statement'] as String;
  String get key => row['subject_key'] as String;
  String get subjectId => row['slot'] as String;
  PersonalMemoryStatus get status =>
      PersonalMemoryStatus.values.byName(row['status'] as String);
  int? get supersedes => row['supersedes'] as int?;
  DateTime get recordedAt => DateTime.parse(row['recorded_at'] as String);
  bool get edited => row['edited'] == 1;

  Map<String, Object?> toContext() => {
    'title': title,
    'statement': statement,
    'scope': scope.name,
    if (label.isNotEmpty) 'label': label,
  };
}

typedef PersonalMemorySource = ({
  String submissionId,
  DateTime recordedAt,
  int start,
  String quote,
});

// Local answer provenance. Archive tools and citations never receive these IDs.
final class PersonalMemoryCitation {
  const PersonalMemoryCitation(this.entryId, this.submissionId);

  factory PersonalMemoryCitation.fromJson(Map<String, dynamic> value) =>
      PersonalMemoryCitation(
        value['entry'] as int,
        value['submission'] as String?,
      );

  final int entryId;
  final String? submissionId;

  Map<String, Object?> toJson() => {
    'entry': entryId,
    if (submissionId != null) 'submission': submissionId,
  };
}

class DesktopPersonalMemory {
  DesktopPersonalMemory.open(String path) : _db = sqlite3.open(path) {
    try {
      _db.execute('PRAGMA secure_delete = ON');
      final id = _db.select('PRAGMA application_id').single.values.single;
      final version =
          _db.select('PRAGMA user_version').single.values.single as int;
      if (id == _applicationId && version >= 1 && version <= 3) {
        _db.execute('PRAGMA foreign_keys = ON');
        if (version < 3) {
          _transaction(() {
            if (version == 1) {
              _db.execute(
                'ALTER TABLE submissions ADD COLUMN text_fingerprint TEXT',
              );
            }
            _db.execute(
              'ALTER TABLE submissions ADD COLUMN protects_context INTEGER NOT NULL DEFAULT 1',
            );
            _db.execute('PRAGMA user_version = 3');
          });
        }
        return;
      }
      if (id != 0 ||
          version != 0 ||
          _db.select('SELECT name FROM sqlite_schema').isNotEmpty) {
        throw StateError('Unrecognized personal memory database.');
      }
      _db.execute('PRAGMA foreign_keys = ON');
      _transaction(() {
        _db.execute('''
          PRAGMA application_id = $_applicationId;
          PRAGMA user_version = 3;
          CREATE TABLE revision (value INTEGER NOT NULL);
          INSERT INTO revision VALUES (0);
          CREATE TABLE entries (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            slot TEXT NOT NULL,
            scope TEXT NOT NULL,
            label TEXT NOT NULL,
            subject_key TEXT NOT NULL,
            title TEXT NOT NULL,
            statement TEXT NOT NULL,
            recorded_at TEXT NOT NULL,
            status TEXT NOT NULL CHECK (status IN ('current', 'conflict', 'superseded')),
            supersedes INTEGER,
            edited INTEGER NOT NULL DEFAULT 0
          );
          CREATE INDEX entries_by_slot ON entries(slot, id);
          CREATE UNIQUE INDEX active_slot ON entries(slot) WHERE status = 'current';
          CREATE TABLE sources (
            entry_id INTEGER NOT NULL REFERENCES entries(id) ON DELETE CASCADE,
            submission_id TEXT NOT NULL,
            recorded_at TEXT NOT NULL,
            start_utf16 INTEGER NOT NULL,
            quote TEXT NOT NULL,
            PRIMARY KEY (entry_id, submission_id)
          );
          CREATE TABLE submissions (
            id TEXT PRIMARY KEY,
            text_fingerprint TEXT,
            protects_context INTEGER NOT NULL DEFAULT 1
          );
          CREATE TABLE forgotten (fingerprint TEXT PRIMARY KEY);
        ''');
      });
    } catch (_) {
      _db.close();
      rethrow;
    }
  }

  static const _applicationId = 0x41475050;
  final Database _db;

  int get revision =>
      _db.select('SELECT value FROM revision').single['value'] as int;

  List<PersonalMemoryEntry> entries() =>
      _db.select('SELECT * FROM entries ORDER BY id DESC').map(_entry).toList();

  List<PersonalMemorySource> sources(int entryId) => [
    for (final row in _db.select(
      'SELECT * FROM sources WHERE entry_id = ? ORDER BY recorded_at DESC, submission_id',
      [entryId],
    ))
      (
        submissionId: row['submission_id'] as String,
        recordedAt: DateTime.parse(row['recorded_at'] as String),
        start: row['start_utf16'] as int,
        quote: row['quote'] as String,
      ),
  ];

  (PersonalMemoryScope, String)? _assertionScope(String quote) {
    final match = _assertedScope.firstMatch(quote.trim());
    if (match == null) return null;
    final label = match[2]!.trim();
    if (!validMemoryText(label, 64) || _scopeAlternative.hasMatch(label)) {
      return null;
    }
    final kind = match[1]?.toLowerCase();
    if (kind == 'topic') return (PersonalMemoryScope.topic, label);
    final words = _scopeWord.allMatches(label).toList();
    if (kind == 'project' ||
        (words.isNotEmpty &&
            words.every(
              (word) => _namedScopeWord.matchAsPrefix(word[0]!) != null,
            ))) {
      return (PersonalMemoryScope.project, label);
    }
    return null;
  }

  PersonalMemoryEntry _entry(Row row) {
    final entry = PersonalMemoryEntry(row);
    if (entry.edited) return entry;
    final originals = _db
        .select('SELECT quote FROM sources WHERE entry_id = ?', [entry.id])
        .map((row) => row['quote'] as String)
        .toList();
    final declared = originals.map(_assertionScope).toList();
    final project = declared.nonNulls
        .where((scope) => scope.$1 == PersonalMemoryScope.project)
        .firstOrNull;
    if (project == null) return entry;
    final sameLabel = _labelKey(entry.label) == _labelKey(project.$2);
    if (entry.scope == PersonalMemoryScope.project &&
        sameLabel &&
        declared.nonNulls.every(
          (scope) =>
              scope.$1 == project.$1 &&
              _labelKey(scope.$2) == _labelKey(project.$2),
        )) {
      return entry;
    }
    final consistent = declared.every(
      (scope) =>
          scope?.$1 == project.$1 &&
          _labelKey(scope!.$2) == _labelKey(project.$2),
    );
    final property = _relevantTerms(entry.label);
    final labelIsProperty =
        property.isNotEmpty &&
        originals.every(
          (source) => _sourceProperties(
            source,
            project.$2,
          ).any((original) => _coversProperty(property, original)),
        );
    if (!consistent ||
        (entry.scope == PersonalMemoryScope.project && !sameLabel) ||
        (entry.scope == PersonalMemoryScope.topic &&
            !labelIsProperty &&
            !sameLabel)) {
      return PersonalMemoryEntry(row, scopeUnverified: true);
    }
    final explicitlyProject = originals.every(
      (quote) =>
          _assertedScope.firstMatch(quote.trim())?[1]?.toLowerCase() ==
          'project',
    );
    if (entry.scope == PersonalMemoryScope.topic &&
        sameLabel &&
        !explicitlyProject) {
      return entry;
    }
    return PersonalMemoryEntry(row, evidencedScope: project);
  }

  PersonalMemoryCitation? cite(PersonalMemoryEntry entry) {
    // A settings edit is a local user assertion in its own right.
    if (entry.edited) return PersonalMemoryCitation(entry.id, null);
    final source = sources(entry.id).firstOrNull;
    return source == null
        ? null
        : PersonalMemoryCitation(entry.id, source.submissionId);
  }

  ({PersonalMemoryEntry entry, List<PersonalMemorySource> sources})?
  readCitation(PersonalMemoryCitation citation) {
    final row = _db.select('SELECT * FROM entries WHERE id = ?', [
      citation.entryId,
    ]).firstOrNull;
    if (row == null) return null;
    final entry = _entry(row);
    final submissionId = citation.submissionId;
    if (submissionId == null) {
      return entry.edited ? (entry: entry, sources: const []) : null;
    }
    final source = sources(entry.id)
        .where((source) => source.submissionId == submissionId)
        .singleOrNull;
    return source == null ? null : (entry: entry, sources: [source]);
  }

  Set<String> unresolvedCorrectionSlots() {
    final active = _db.select("""
      SELECT e.*, first.quote AS original_quote FROM entries e
      JOIN sources first ON first.entry_id = e.id
        AND first.recorded_at = e.recorded_at
      WHERE e.status = 'current'
      ORDER BY e.id
    """);
    final unresolved = <String>{};
    for (final correction in active) {
      if (correction['supersedes'] != null ||
          correction['edited'] != 0 ||
          !isExplicitPersonalMemoryCorrection(
            correction['original_quote'] as String,
          )) {
        continue;
      }
      final updated = _entry(correction);
      if (updated.scopeUnverified ||
          updated.scope == PersonalMemoryScope.global) {
        continue;
      }
      final newProperties = _entryProperties(updated).toList();
      for (final earlier in active) {
        if ((earlier['id'] as int) >= (correction['id'] as int)) break;
        if ((earlier['recorded_at'] as String).compareTo(
                  correction['recorded_at'] as String,
                ) <
                0 &&
            earlier['slot'] != correction['slot']) {
          final old = _entry(earlier);
          if (old.scopeUnverified ||
              old.scope != updated.scope ||
              _labelKey(old.label) != _labelKey(updated.label)) {
            continue;
          }
          final oldProperties = _entryProperties(old).toList();
          if (oldProperties.isNotEmpty &&
              newProperties.isNotEmpty &&
              !oldProperties.any(
                (a) => newProperties.any(
                  (b) => _coversProperty(a, b) && _coversProperty(b, a),
                ),
              )) {
            continue;
          }
          unresolved.addAll([old.subjectId, updated.subjectId]);
        }
      }
    }
    return unresolved;
  }

  bool hasUnresolvedCorrection(
    String question,
    PersonalMemoryAuthorization authorization,
  ) {
    if (!_hasExplicitRecallScope(question, authorization)) return false;
    final slots = unresolvedCorrectionSlots();
    final terms = _attributeTerms(question, authorization);
    return entries().any(
      (entry) =>
          entry.status == PersonalMemoryStatus.current &&
          slots.contains(entry.subjectId) &&
          authorization._allows(entry) &&
          (_sourceNamesProperty(entry, terms) ||
              terms.every(
                _relevantTerms('${entry.title} ${entry.key}').contains,
              )),
    );
  }

  /// Reserve one attempt per canonical user submission, even across restarts.
  /// A failed or interrupted request never triggers a paid replay.
  bool reserveSubmission(String id, String text) => _transaction(() {
    final fingerprint = _submissionFingerprint(text);
    final forgotten = _isForgottenFingerprint(fingerprint);
    _db.execute(
      '''
      INSERT OR IGNORE INTO submissions(id, text_fingerprint, protects_context)
      VALUES (?, ?, ?)
      ''',
      [id, fingerprint, forgotten ? 1 : 0],
    );
    return _db.updatedRows == 1 && !forgotten;
  });

  bool isForgottenSubmission(String text) =>
      _isForgottenFingerprint(_submissionFingerprint(text));

  bool _isForgottenFingerprint(String fingerprint) => _db.select(
    'SELECT 1 FROM forgotten WHERE fingerprint = ?',
    [fingerprint],
  ).isNotEmpty;

  void _forgetSubmissionText(String id) {
    _db.execute(
      """
      INSERT OR IGNORE INTO forgotten
      SELECT text_fingerprint FROM submissions WHERE id = ? AND text_fingerprint IS NOT NULL
    """,
      [id],
    );
  }

  Set<String> get knownSubmissions => {
    for (final row in _db.select(
      'SELECT id FROM submissions UNION SELECT submission_id FROM sources',
    ))
      row['id'] as String,
  };

  /// Keep the protection after a value or source is removed. Legacy
  /// reservations lack enough information to clear their protection.
  Set<String> get protectedSubmissions => {
    for (final row in _db.select('''
      SELECT id FROM submissions WHERE protects_context = 1
      UNION SELECT submission_id FROM sources
    '''))
      row['id'] as String,
  };

  /// The chat journal owns source lifetime. Reconcile before exposing recall so
  /// a crash between a chat deletion and its cleanup cannot revive an entry.
  void reconcileSubmissions(Map<String, String> live) {
    final missing = <String>{};
    final invalid = <(int, String)>[];
    final legacy = <String, String>{};
    for (final row in _db.select("""
      SELECT s.entry_id, s.submission_id, s.start_utf16, s.quote, r.text_fingerprint
      FROM sources s LEFT JOIN submissions r ON r.id = s.submission_id
    """)) {
      final id = row['submission_id'] as String;
      final text = live[id];
      if (text == null) {
        missing.add(id);
        continue;
      }
      final start = row['start_utf16'] as int;
      final quote = row['quote'] as String;
      if (start < 0 || start > text.length || !text.startsWith(quote, start)) {
        invalid.add((row['entry_id'] as int, id));
      }
      if (row['text_fingerprint'] == null) legacy[id] = text;
    }
    if (missing.isEmpty && invalid.isEmpty && legacy.isEmpty) return;
    _transaction(() {
      for (final entry in legacy.entries) {
        _db.execute(
          """
          INSERT INTO submissions(id, text_fingerprint) VALUES (?, ?)
          ON CONFLICT(id) DO UPDATE SET text_fingerprint = excluded.text_fingerprint
        """,
          [entry.key, _submissionFingerprint(entry.value)],
        );
      }
      final affected = <int>{};
      for (final (entry, submission) in invalid) {
        affected.add(entry);
        _db.execute(
          'DELETE FROM sources WHERE entry_id = ? AND submission_id = ?',
          [entry, submission],
        );
      }
      for (final id in missing) {
        _db.execute('INSERT OR IGNORE INTO submissions(id) VALUES (?)', [id]);
        _forgetSubmissionText(id);
        for (final row in _db.select(
          'SELECT * FROM sources WHERE submission_id = ?',
          [id],
        )) {
          affected.add(row['entry_id'] as int);
          _rememberFingerprint(_quoteFingerprint(row['quote'] as String));
        }
        _db.execute('DELETE FROM sources WHERE submission_id = ?', [id]);
      }
      for (final id in affected) {
        final row = _db
            .select(
              """
          SELECT * FROM entries WHERE id = ? AND edited = 0
          AND NOT EXISTS (SELECT 1 FROM sources WHERE entry_id = entries.id)
        """,
              [id],
            )
            .firstOrNull;
        if (row == null) continue;
        final entry = _entry(row);
        _rememberFingerprint(
          _valueFingerprint(entry.scope, entry.label, entry.statement),
        );
        _rememberScope(entry);
        // Only retire the key when all support for the entire subject is gone.
        _db.execute('DELETE FROM entries WHERE id = ?', [id]);
        if (_entriesForSlot(entry.subjectId).isEmpty) {
          _rememberFingerprint(entry.subjectId);
        }
      }
      if (missing.isNotEmpty || invalid.isNotEmpty) _bump();
    });
  }

  PersonalMemoryAuthorization resolveScope(String text) {
    final source = text.trim();
    final frame = _scopeFrame.firstMatch(source);
    // A leading preposition without a clause boundary can also be ordinary
    // prose. A final question mark does not turn it into a scope declaration.
    final comparison = _multipleScopeRead.hasMatch(source)
        ? (_comparisonScope.firstMatch(source)?[1])
        : null;
    // In "in the morning for Project", the final complete prepositional
    // phrase is the scope. Earlier prepositions qualify the attribute.
    final trailing =
        comparison ??
        _nestedTrailingScope.allMatches(frame?[2] ?? '').lastOrNull?[1] ??
        frame?[2];
    final multipleRead =
        trailing != null &&
        _multipleScopeRead.hasMatch(source) &&
        _scopeConjunction.hasMatch(trailing);
    final scopes = _scopes(source);
    final phrase =
        frame?[1] ??
        (trailing != null &&
                (multipleRead ||
                    asksOwnPersonalPreference(source) ||
                    _scopeDeclaration.hasMatch(source) ||
                    scopes.any(
                      (mention) =>
                          mention.exact && mention.label == _labelKey(trailing),
                    ) ||
                    _scopeWord
                        .allMatches(trailing)
                        .every(
                          (word) =>
                              _namedScopeWord.matchAsPrefix(word[0]!) != null,
                        ))
            ? trailing
            : null);
    final phraseStart = phrase == null ? -1 : source.lastIndexOf(phrase);
    final qualifierBase = phrase != null && !multipleRead && phraseStart >= 0
        ? scopes.where((mention) {
            final end = phraseStart + phrase.length;
            return mention.exact &&
                mention.start == phraseStart &&
                mention.end < end &&
                _projectUpdateQualifier.hasMatch(
                  source.substring(mention.end, end),
                ) &&
                _db
                    .select(
                      "SELECT DISTINCT label FROM entries WHERE scope = 'project'",
                    )
                    .any(
                      (row) =>
                          _labelKey(row['label'] as String) == mention.label,
                    );
          }).singleOrNull
        : null;
    final explicit =
        qualifierBase?.label ?? (phrase == null ? null : _labelKey(phrase));
    final explicitLabels = phrase == null
        ? const <String>{}
        : {
            if (multipleRead)
              for (final part in phrase.split(_scopeConjunction))
                _labelKey(part)
            else
              explicit!,
          };
    final declared = explicitLabels.isNotEmpty;
    final candidates = scopes
        .where(
          (mention) =>
              !declared ||
              explicitLabels.contains(mention.label) ||
              !mention.topic ||
              _scopeSpellings(
                mention.label,
                topic: true,
              ).any((spelling) => explicitLabels.contains(spelling.$1)),
        )
        .where(
          (mention) =>
              !_scopeContinuation.hasMatch(source.substring(mention.end)),
        )
        .toList();
    final mentions = candidates
        .where((mention) {
          if (explicitLabels.isNotEmpty) {
            if (mention.exact) return explicitLabels.contains(mention.label);
            return _scopeSpellings(
              mention.label,
              topic: true,
            ).any((spelling) => explicitLabels.contains(spelling.$1));
          }
          return true;
        })
        .map(
          (mention) => mention == qualifierBase
              ? (
                  label: mention.label,
                  start: mention.start,
                  end: phraseStart + phrase!.length,
                  words: mention.words,
                  exact: true,
                  topic: mention.topic,
                )
              : mention,
        )
        .toList();
    final ambiguous = multipleRead
        ? phrase!.split(_scopeConjunction).any(_scopeAlternative.hasMatch)
        : (phrase != null && _scopeAlternative.hasMatch(phrase)) ||
              candidates.map((mention) => mention.label).toSet().length > 1;
    return PersonalMemoryAuthorization._(
      mentions,
      explicit,
      ambiguous,
      multipleRead,
    );
  }

  List<PersonalMemoryEntry> synthesisCandidates(
    String userText, {
    PersonalMemoryAuthorization? authorization,
  }) => permitsPersonalMemoryLearning(userText)
      ? _rank(
          userText,
          userText,
          limit: 8,
          forSynthesis: true,
          authorization: authorization,
        )
      : const [];

  List<Map<String, Object?>> search(
    String query, {
    required String userTurn,
    PersonalMemoryAuthorization? authorization,
  }) =>
      _contexts(_rank(query, userTurn, limit: 5, authorization: authorization));

  List<Map<String, Object?>> searchForProvider(
    String query, {
    required String userTurn,
    required PersonalMemoryAuthorization authorization,
  }) => _contexts(
    _rank(
      query,
      userTurn,
      limit: 5,
      authorization: authorization,
      authorizeAttribute: true,
    ),
  );

  bool _hasExplicitRecallScope(
    String text,
    PersonalMemoryAuthorization authorization,
  ) {
    if (authorization._ambiguous ||
        RegExp(r'\bor\b|[.!?;:].+\?$', caseSensitive: false).hasMatch(text)) {
      return false;
    }
    final mentions = authorization._mentions;
    if (mentions.map((mention) => mention.label).toSet().length != 1) {
      return false;
    }
    return mentions.any((mention) {
      final before = normalizePersonalMemory(text.substring(0, mention.start));
      final after = text.substring(mention.end).trimLeft();
      return (_leadingRecallScope.hasMatch(before) && after.startsWith(',')) ||
          (_trailingRecallScope.hasMatch(before) &&
              const {'', '?', '.'}.contains(after.trim()));
    });
  }

  /// A meeting antecedent can supply a scope for a local read of one slot.
  /// Neither the previous answer prose nor a model tool query authorizes it.
  PersonalMemoryEntry? preferFromMeeting(
    String userTurn,
    String antecedent,
    Iterable<String> verifiedOriginals,
  ) {
    final property = _meetingPreferenceFollowUp.firstMatch(
      normalizePersonalMemory(userTurn),
    )?[1];
    if (property == null ||
        !_hasExplicitRecallScope(antecedent, resolveScope(antecedent))) {
      return null;
    }
    final mentions = _scopes(antecedent);
    final labels = mentions
        .where((mention) => mention.exact)
        .map((mention) => mention.label)
        .toSet();
    final label = labels.singleOrNull;
    if (label == null ||
        !verifiedOriginals.any(
          (text) =>
              _scopes(text)
                  .any((mention) => mention.exact && mention.label == label),
        )) {
      return null;
    }
    final key = _labelKey(property);
    final entriesForProperty = entries().where(
      (entry) =>
          !entry.scopeUnverified &&
          entry.scope != PersonalMemoryScope.global &&
          _labelKey(entry.label) == label &&
          (_labelKey(entry.key) == key || _labelKey(entry.title) == key) &&
          entry.status == PersonalMemoryStatus.current,
    );
    final entry = _currentRecallSlot(entriesForProperty.singleOrNull?.id);
    return entry != null && cite(entry) != null ? entry : null;
  }

  int? recallSubject(
    String userTurn, {
    PersonalMemoryAuthorization? authorization,
  }) {
    authorization ??= resolveScope(userTurn);
    if (!asksOwnPersonalPreference(userTurn) ||
        !_hasExplicitRecallScope(userTurn, authorization)) {
      return null;
    }
    final matches = _rank(
      userTurn,
      userTurn,
      limit: 2,
      authorization: authorization,
      authorizeAttribute: true,
    );
    return matches.length == 1 &&
            matches.single.scope != PersonalMemoryScope.global
        ? matches.single.id
        : null;
  }

  PersonalMemoryEntry? _currentRecallSlot(int? id) {
    if (id == null) return null;
    final row = _db.select('SELECT * FROM entries WHERE id = ?', [
      id,
    ]).firstOrNull;
    if (row == null) return null;
    final anchor = _entry(row);
    if (anchor.scopeUnverified || anchor.scope == PersonalMemoryScope.global) {
      return null;
    }
    final slot = _entriesForSlot(anchor.subjectId);
    if (unresolvedCorrectionSlots().contains(anchor.subjectId) ||
        slot.any((entry) => entry.status == PersonalMemoryStatus.conflict)) {
      return null;
    }
    return slot
        .where(
          (entry) =>
              entry.status == PersonalMemoryStatus.current &&
              !entry.scopeUnverified,
        )
        .singleOrNull;
  }

  bool canResolveAdjacentPreference(
    String userTurn,
    int? anchor, {
    PersonalMemoryAuthorization? authorization,
  }) {
    authorization ??= resolveScope(userTurn);
    final current = _currentRecallSlot(anchor);
    if (current == null || userTurn.length > 240 || authorization.hasScope) {
      return false;
    }
    final implicitHistory = isImplicitPreferenceHistory(userTurn);
    if (isImplicitCurrentPreference(userTurn)) return true;
    final frame = _adjacentPreferenceFrame.firstMatch(
      normalizePersonalMemory(userTurn),
    );
    if (!implicitHistory && frame == null) return false;
    final property = implicitHistory
        ? preferenceHistoryProperty(userTurn)
        : frame?[1];
    return property == null ||
        property == 'one' ||
        _labelKey(property) == _labelKey(current.key) ||
        _labelKey(property) == _labelKey(current.title);
  }

  bool needsPreferenceScope(
    String userTurn,
    int? anchor, {
    PersonalMemoryAuthorization? authorization,
  }) {
    authorization ??= resolveScope(userTurn);
    return anchor != null &&
        !authorization._multipleRead &&
        !_hasExplicitRecallScope(userTurn, authorization) &&
        !canResolveAdjacentPreference(
          userTurn,
          anchor,
          authorization: authorization,
        ) &&
        (asksOwnPersonalPreference(userTurn) ||
            asksPersonalPreferenceHistory(userTurn) ||
            _ambiguousPreferenceQuestion.hasMatch(
              normalizePersonalMemory(userTurn),
            ));
  }

  List<Map<String, Object?>> resolveAdjacentPreference(
    String userTurn,
    int anchor,
    PersonalRecallRelation relation, {
    PersonalMemoryAuthorization? authorization,
  }) {
    if (relation == PersonalRecallRelation.unresolved ||
        !canResolveAdjacentPreference(
          userTurn,
          anchor,
          authorization: authorization,
        )) {
      return const [];
    }
    final current = _currentRecallSlot(anchor)!;
    return relation == PersonalRecallRelation.current
        ? _contexts([current])
        : _contexts(_previousPreferenceFor(current, userTurn), corrected: true);
  }

  List<Map<String, Object?>> currentPreference(int? conversationSubject) {
    final current = _currentRecallSlot(conversationSubject);
    return current == null ? const [] : _contexts([current]);
  }

  List<Map<String, Object?>> previousPreference(
    String userTurn, {
    required int? conversationSubject,
    PersonalMemoryAuthorization? authorization,
  }) => _contexts(
    _previousEntries(
      userTurn,
      conversationSubject: conversationSubject,
      authorization: authorization,
    ),
    corrected: true,
  );

  List<PersonalMemoryEntry> _previousEntries(
    String userTurn, {
    required int? conversationSubject,
    PersonalMemoryAuthorization? authorization,
  }) {
    authorization ??= resolveScope(userTurn);
    final PersonalMemoryEntry? current;
    if (isImplicitPreferenceHistory(userTurn)) {
      if (!canResolveAdjacentPreference(
        userTurn,
        conversationSubject,
        authorization: authorization,
      )) {
        return const [];
      }
      current = _currentRecallSlot(conversationSubject);
    } else {
      if (!_hasExplicitRecallScope(userTurn, authorization)) return const [];
      final matches = _rank(
        userTurn,
        userTurn,
        limit: 2,
        authorization: authorization,
        authorizeAttribute: true,
      );
      current =
          matches.length == 1 &&
              matches.single.scope != PersonalMemoryScope.global
          ? matches.single
          : null;
    }
    return _previousPreferenceFor(current, userTurn);
  }

  List<PersonalMemoryEntry> _previousPreferenceFor(
    PersonalMemoryEntry? current,
    String userTurn,
  ) {
    final property = preferenceHistoryProperty(userTurn);
    if (property != null && current != null) {
      final propertyWords = _relevantTerms(property);
      final subjectWords = _relevantTerms('${current.title} ${current.key}');
      if (!allowsGenericPreferenceProperty(property) &&
          propertyWords.isNotEmpty &&
          !propertyWords.any(
            (word) =>
                subjectWords.contains(word) ||
                subjectWords.contains(personalTopicScopeAlternate(word)),
          )) {
        return const [];
      }
    }
    final predecessor = current?.supersedes;
    if (current == null || predecessor == null) return const [];
    final previous = _entriesForSlot(current.subjectId)
        .where(
          (entry) =>
              entry.id == predecessor &&
              !entry.scopeUnverified &&
              entry.scope == current.scope &&
              _labelKey(entry.label) == _labelKey(current.label) &&
              entry.status == PersonalMemoryStatus.superseded,
        )
        .firstOrNull;
    return previous == null ? const [] : [previous];
  }

  List<PersonalMemoryEntry> mixedRecall(
    String question, {
    required PersonalMemoryAuthorization authorization,
    required bool previous,
  }) => previous
      ? _previousEntries(
          question,
          conversationSubject: null,
          authorization: authorization,
        )
      : _rank(
          question,
          question,
          limit: 5,
          authorization: authorization,
          authorizeAttribute: true,
          requireScoped: authorization.hasScope,
        );

  // Suggest a property only after the explicit scope is authorized. The
  // property label can disambiguate an unmatched paraphrase without
  // releasing the saved value or involving the archive provider.
  List<String> mixedScopeChoices(
    String question,
    PersonalMemoryAuthorization authorization,
  ) {
    if (!asksOwnPersonalPreference(question) ||
        !_hasExplicitRecallScope(question, authorization) ||
        authorization._multipleRead) {
      return const [];
    }
    final saved = entries();
    final unresolved = {
      ...unresolvedCorrectionSlots(),
      for (final entry in saved)
        if (entry.status == PersonalMemoryStatus.conflict) entry.subjectId,
    };
    final eligible = saved.where(
      (entry) =>
          entry.scope != PersonalMemoryScope.global &&
          authorization._allows(entry) &&
          entry.status == PersonalMemoryStatus.current &&
          !unresolved.contains(entry.subjectId) &&
          cite(entry) != null,
    );
    return _selectionNames(eligible);
  }

  List<String> ambiguousRecallChoices(
    String question,
    PersonalMemoryAuthorization authorization,
  ) {
    if (!asksOwnPersonalPreference(question) ||
        authorization._ambiguous ||
        authorization._multipleRead) {
      return const [];
    }
    final terms = _attributeTerms(question, authorization);
    final slots = <String, PersonalMemoryEntry>{};
    final unresolved = unresolvedCorrectionSlots();
    for (final entry in entries()) {
      if (entry.scopeUnverified ||
          entry.status != PersonalMemoryStatus.current ||
          unresolved.contains(entry.subjectId) ||
          (authorization._mentions.isNotEmpty &&
              !authorization._allows(entry)) ||
          !_sourceNamesProperty(entry, terms)) {
        continue;
      }
      slots[entry.subjectId] = entry;
    }
    return slots.length < 2 ? const [] : _selectionNames(slots.values);
  }

  // A source-verified rewording can be answered and cited locally.
  List<PersonalMemoryEntry> localParaphrasedRecall(
    String question,
    PersonalMemoryAuthorization authorization,
  ) {
    if (!asksOwnPersonalPreference(question) ||
        !_hasExplicitRecallScope(question, authorization) ||
        authorization._multipleRead) {
      return const [];
    }
    final matches = mixedRecall(
      question,
      authorization: authorization,
      previous: false,
    );
    if (matches.length != 1 ||
        matches.single.scope == PersonalMemoryScope.global ||
        cite(matches.single) == null ||
        (_rank(
              question,
              question,
              limit: 1,
              authorization: authorization,
              authorizeAttribute: true,
              allowSemanticMatch: false,
            ).isNotEmpty &&
            !_sourceNamesProperty(
              matches.single,
              _attributeTerms(question, authorization),
            ))) {
      return const [];
    }
    return matches;
  }

  List<Map<String, Object?>> _contexts(
    Iterable<PersonalMemoryEntry> entries, {
    bool corrected = false,
  }) {
    final result = <Map<String, Object?>>[];
    for (final entry in entries) {
      final item = {...entry.toContext(), if (corrected) 'status': 'corrected'};
      if (jsonEncode([...result, item]).length > 2200) break;
      result.add(item);
    }
    return result;
  }

  List<PersonalMemoryEntry> _rank(
    String query,
    String userTurn, {
    required int limit,
    bool forSynthesis = false,
    bool authorizeAttribute = false,
    bool allowSemanticMatch = true,
    bool requireScoped = false,
    PersonalMemoryAuthorization? authorization,
  }) {
    authorization ??= resolveScope(userTurn);
    final terms = _relevantTerms(query);
    final readText = authorizeAttribute ? userTurn : query;
    final asksForMemory =
        !forSynthesis &&
        (_explicitMemoryRead.hasMatch(readText) ||
            (authorization._multipleRead &&
                _explicitComparisonRead.hasMatch(readText)));
    final hits = <(int, PersonalMemoryEntry)>[];
    final attributeTerms = _attributeTerms(userTurn, authorization);
    final explicitRequest =
        asksOwnPersonalPreference(userTurn) ||
        asksPersonalPreferenceHistory(userTurn) ||
        asksForMemory;
    if (authorizeAttribute &&
        (!explicitRequest ||
            (!authorization._multipleRead &&
                _ambiguousAttributeRequest.hasMatch(userTurn)))) {
      return const [];
    }
    final allowScopedFallback =
        !authorizeAttribute &&
        !forSynthesis &&
        asksOwnPersonalPreference(userTurn);
    final scopedCandidates = <PersonalMemoryEntry>[];
    final isRecallQuestion =
        asksOwnPersonalPreference(userTurn) ||
        _ambiguousPreferenceQuestion.hasMatch(
          normalizePersonalMemory(userTurn),
        );
    final allowScoped =
        authorization._multipleRead ||
        !isRecallQuestion ||
        _hasExplicitRecallScope(userTurn, authorization);
    final unresolved = forSynthesis
        ? const <String>{}
        : unresolvedCorrectionSlots();
    for (final row in _db.select(
      '''
      SELECT * FROM entries AS e WHERE (status = 'current' OR (? AND status = 'conflict'))
        AND (? OR NOT EXISTS (
          SELECT 1 FROM entries WHERE slot = e.slot AND status = 'conflict'
        ))
      ORDER BY id DESC
      ''',
      [forSynthesis ? 1 : 0, forSynthesis ? 1 : 0],
    )) {
      final entry = _entry(row);
      if (entry.scopeUnverified || unresolved.contains(entry.subjectId)) {
        continue;
      }
      final scoped = entry.scope != PersonalMemoryScope.global;
      if (requireScoped && !scoped ||
          scoped && (!allowScoped || !authorization._allows(entry))) {
        continue;
      }
      if (authorizeAttribute) {
        final attributes = _relevantTerms('${entry.title} ${entry.key}')
          ..removeAll(_relevantTerms(entry.label));
        final named = attributeTerms.difference(_genericAttributeTerms);
        final requested = named.isEmpty ? attributeTerms : named;
        final originals = _originalAttributeTerms(entry);
        final meaning = _preferenceMeaning(requested);
        bool matchesTerms(Set<String> known) => requested.every(
          (term) =>
              known.contains(term) ||
              known.contains(personalMemoryWordAlternate(term)),
        );
        final properties = _entriesForSlot(entry.subjectId)
            .expand(_entryProperties)
            .toList();
        final qualifiedTerms = {
          ...attributeTerms,
          for (final mention in authorization._mentions)
            for (final word
                in _scopeWord
                    .allMatches(
                      userTurn.trim().substring(mention.start, mention.end),
                    )
                    .skip(mention.words))
              word[0]!.toLowerCase(),
        };
        // A delivery-format question can name the form of a communication
        // preference while its original gives only the purpose (updates, etc.).
        final deliveryFormat =
            attributeTerms.contains('format') &&
            requested.length == 1 &&
            requested.contains('delivery');
        final lexical = properties.isEmpty
            ? matchesTerms(attributes) ||
                  originals.any(
                    (original) => matchesTerms({...attributes, ...original}),
                  )
            : properties.any(
                (property) =>
                    _coversProperty(requested, property) ||
                    (matchesTerms(attributes) &&
                        (_coversProperty(property, qualifiedTerms) ||
                            (deliveryFormat &&
                                property.any(
                                  _communicationPurposes.contains,
                                )))),
              );
        final matches = meaning == null
            ? (requested.isNotEmpty && lexical) ||
                  (requested.isEmpty &&
                      (asksForMemory ||
                          asksPersonalPreferenceHistory(userTurn)))
            : (lexical &&
                      originals.any(
                        (original) => original.containsAll(requested),
                      )) ||
                  (allowSemanticMatch &&
                      originals.any(
                        (original) =>
                            _preferenceMeaning(original, source: true) ==
                            meaning,
                      ));
        if (!matches) continue;
        final overlap = terms.intersection(attributes).length;
        hits.add((overlap * 2 + (scoped ? 1 : 0), entry));
        continue;
      }
      if (forSynthesis) {
        final property = _relevantTerms('${entry.title} ${entry.key}')
          ..removeAll(_relevantTerms(entry.label))
          ..removeAll(_attributeFraming)
          ..removeAll(_genericAttributeTerms);
        final input = _relevantTerms(userTurn)
          ..removeAll(
            authorization._mentions.expand(
              (mention) => _relevantTerms(mention.label),
            ),
          )
          ..removeAll(_attributeFraming)
          ..removeAll(_genericAttributeTerms);
        final meaning = _preferenceMeaning(input, source: true);
        final originals = _originalAttributeTerms(entry);
        final sharedProperty =
            property.intersection(input).isNotEmpty ||
            originals.any(
              (original) => original.intersection(input).isNotEmpty,
            );
        final sharedMeaning =
            meaning != null &&
            originals.any(
              (original) =>
                  _preferenceMeaning(original, source: true) == meaning,
            );
        final namesStoredProperty = attributeTerms.contains(
          _labelKey(entry.key),
        );
        final incomingProperties = _sourceProperties(
          userTurn,
          entry.label,
        ).toList();
        final knownProperties = _entriesForSlot(entry.subjectId)
            .expand(_entryProperties)
            .toList();
        final sameAttribute = knownProperties.isEmpty
            ? sharedProperty || sharedMeaning || namesStoredProperty
            : incomingProperties.isEmpty
            ? knownProperties.any((known) => _coversProperty(known, input))
            : incomingProperties.any(
                (input) => knownProperties.any(
                  (known) =>
                      _coversProperty(input, known) &&
                      _coversProperty(known, input),
                ),
              );
        if (sameAttribute) {
          hits.add((scoped ? 1 : 0, entry));
        }
        continue;
      }
      if (allowScopedFallback && scoped) {
        scopedCandidates.add(entry);
      }
      final entryTerms = _relevantTerms(
        '${entry.title} ${entry.key} ${entry.statement}',
      )..removeAll(_relevantTerms(entry.label));
      final overlap = terms.intersection(entryTerms).length;
      if (overlap > 0 || asksForMemory) {
        hits.add((overlap * 2 + (scoped ? 1 : 0), entry));
      }
    }
    hits.sort((a, b) {
      final byScore = b.$1.compareTo(a.$1);
      return byScore == 0 ? b.$2.id.compareTo(a.$2.id) : byScore;
    });
    // A scoped question can paraphrase all saved vocabulary. Avoid exposing
    // unrelated entries when more than one scoped value could answer it.
    if (hits.isEmpty && scopedCandidates.length == 1) {
      return scopedCandidates;
    }
    return hits.take(limit).map((hit) => hit.$2).toList();
  }

  Set<String> _attributeTerms(
    String userTurn,
    PersonalMemoryAuthorization authorization,
  ) {
    // Strip the matched scope spans, leaving occurrences of the same words
    // elsewhere in the question available as property wording.
    return _relevantTerms(
      _withoutScopeMentions(userTurn.trim(), authorization._mentions),
    )..removeAll(_attributeFraming);
  }

  static String _withoutScopeMentions(String text, List<_ScopeMention> scopes) {
    var remainder = text;
    final mentions = scopes.toList()
      ..sort((a, b) => b.start.compareTo(a.start));
    for (final mention in mentions) {
      remainder = remainder.replaceRange(mention.start, mention.end, ' ');
    }
    return remainder;
  }

  Iterable<Set<String>> _sourceProperties(String source, String label) sync* {
    if (!permitsPersonalMemoryLearning(source)) return;
    final labelWords = _relevantTerms(label);
    final property = _statedProperty.firstMatch(source)?[1];
    // A purpose modifies the choice. The preference value before it is
    // deliberately excluded from the property used for authorization.
    final assertion = _choiceAssertion.firstMatch(source);
    final marker = assertion == null
        ? null
        : RegExp(
            r'\b(?:for|to) ',
            caseSensitive: false,
          ).allMatches(source, assertion.end).lastOrNull;
    final purpose =
        marker == null ||
            source.substring(assertion!.end, marker.start).trim().isEmpty
        ? null
        : _preferencePurpose.matchAsPrefix(source, marker.start)?[1];
    for (final phrase in [property, purpose].nonNulls) {
      if (label.isNotEmpty && mentionsPersonalMemoryScope(phrase, label)) {
        continue;
      }
      final terms = _relevantTerms(phrase)..removeAll(_attributeFraming);
      if (terms.isNotEmpty && !labelWords.containsAll(terms)) yield terms;
    }
  }

  Iterable<Set<String>> _entryProperties(PersonalMemoryEntry entry) =>
      sources(entry.id)
          .expand((source) => _sourceProperties(source.quote, entry.label));

  bool _sourceNamesProperty(PersonalMemoryEntry entry, Set<String> requested) {
    final terms = requested.difference(_genericAttributeTerms);
    return terms.isNotEmpty &&
        _entriesForSlot(entry.subjectId)
            .expand(_entryProperties)
            .any((property) => _coversProperty(terms, property));
  }

  static bool _coversProperty(Set<String> requested, Set<String> known) =>
      requested.every(
        (term) => known.any(
          (word) =>
              word == term ||
              word == personalMemoryWordAlternate(term) ||
              _activityStem(word) == _activityStem(term),
        ),
      );

  static String _activityStem(String word) {
    if (word.length <= 5 || !word.endsWith('ing')) return word;
    final stem = word.substring(0, word.length - 3);
    return RegExp(r'([b-df-hj-np-tv-z])\1$').hasMatch(stem)
        ? stem.substring(0, stem.length - 1)
        : stem;
  }

  Iterable<Set<String>> _originalAttributeTerms(PersonalMemoryEntry entry) {
    final label = _relevantTerms(entry.label);
    final originals = entry.edited
        ? [entry.statement]
        : sources(entry.id).map((source) => source.quote);
    return originals
        .where((text) => entry.edited || permitsPersonalMemoryLearning(text))
        .map(
          (text) => _relevantTerms(text)
            ..removeAll(label)
            ..removeAll(_attributeFraming),
        );
  }

  List<PersonalMemoryProposal> bindProposals(
    String userText,
    List<PersonalMemoryProposal> proposals,
    List<PersonalMemoryEntry> candidates,
  ) {
    return [
      for (final proposal in proposals)
        _bindProposal(userText, proposal, candidates),
    ];
  }

  PersonalMemoryProposal _bindProposal(
    String userText,
    PersonalMemoryProposal proposal,
    List<PersonalMemoryEntry> candidates,
  ) {
    final asserted = _assertionScope(proposal.quote);
    final full = _assertionScope(userText);
    if (full != null &&
        (asserted?.$1 != full.$1 ||
            _labelKey(asserted!.$2) != _labelKey(full.$2))) {
      throw const FormatException('Personal memory quote is missing its scope');
    }
    final explicitKind = _assertedScope.firstMatch(proposal.quote.trim())?[1];
    final sameTopic =
        proposal.scope == PersonalMemoryScope.topic &&
        asserted != null &&
        _labelKey(asserted.$2) == _labelKey(proposal.label);
    final scope = explicitKind == null && sameTopic
        ? proposal.scope
        : asserted?.$1 ?? proposal.scope;
    final label =
        asserted?.$1 == PersonalMemoryScope.topic &&
            personalTopicScopeAlternate(proposal.label) ==
                _labelKey(asserted!.$2)
        ? proposal.label
        : asserted?.$2 ?? proposal.label;
    final matching = candidates.where(
      (entry) =>
          entry.scope == scope && _labelKey(entry.label) == _labelKey(label),
    );
    final supplied =
        proposal.replaces ?? proposal.retracts ?? proposal.subjectId;
    if (supplied != null) {
      if (!matching.any((entry) => entry.id.toString() == supplied)) {
        throw const FormatException(
          'Personal memory subject is outside its scope',
        );
      }
      return proposal.bind(scope, label);
    }
    final roots = matching.map((entry) => entry.subjectId).toSet();
    if (proposal.explicitlyCorrects && roots.length > 1) {
      throw const FormatException('Ambiguous personal memory correction');
    }
    final current = roots.length == 1
        ? matching
              .where((entry) => entry.status == PersonalMemoryStatus.current)
              .singleOrNull
        : null;
    if (current != null) {
      return proposal.bind(
        scope,
        label,
        existingId: current.id.toString(),
        replace: proposal.explicitlyCorrects,
      );
    }
    return proposal.bind(scope, label);
  }

  void verifyProposalScopes(
    String userText,
    List<PersonalMemoryProposal> proposals, {
    PersonalMemoryAuthorization? authorization,
  }) {
    authorization ??= resolveScope(userText);
    final mentions = _scopes(
      userText,
      additionalLabels: proposals.map((proposal) => proposal.label),
    );
    for (final proposal in proposals) {
      if (proposal.scope == PersonalMemoryScope.global) continue;
      final label = _labelKey(proposal.label);
      if ((proposal.scope == PersonalMemoryScope.project &&
              (authorization._ambiguous ||
                  (authorization._explicit != null &&
                      authorization._explicit != label))) ||
          !mentions.any(
            (mention) =>
                (mention.exact ||
                    proposal.scope == PersonalMemoryScope.topic) &&
                mention.label == label &&
                mention.start >= proposal.start &&
                mention.end <= proposal.start + proposal.quote.length,
          )) {
        throw const FormatException('Invalid personal memory scope');
      }
    }
  }

  List<_ScopeMention> _scopes(
    String text, {
    Iterable<String> additionalLabels = const [],
  }) {
    // Scope recognition uses the user turn and the complete label vocabulary.
    // An ineligible value or an unrelated search term cannot expose a shorter
    // label hidden inside a longer mention.
    final labels = <(String, String, bool, bool)>{
      for (final entry in entries())
        if (!entry.scopeUnverified && entry.scope != PersonalMemoryScope.global)
          for (final (spelling, label, exact) in _scopeSpellings(
            entry.label,
            topic: entry.scope == PersonalMemoryScope.topic,
          ))
            (spelling, label, exact, entry.scope == PersonalMemoryScope.topic),
      for (final label in additionalLabels)
        for (final (spelling, canonical, exact) in _scopeSpellings(label))
          (spelling, canonical, exact, false),
    };
    final forgotten = {
      for (final row in _db.select(
        "SELECT fingerprint FROM forgotten WHERE fingerprint LIKE 'scope:%' OR fingerprint LIKE 'scope-alias:%' OR fingerprint LIKE 'scope-exact:%'",
      ))
        row['fingerprint'] as String,
    };
    final lengths = forgotten
        .map((key) => int.parse(key.split(':')[1]))
        .toSet();
    final tokens = _scopeWord.allMatches(text).toList();
    final matches = <_ScopeMention>{};
    final byFirstWord = <String, List<(List<String>, String, bool, bool)>>{};
    for (final (spelling, label, exact, topic) in labels) {
      final words = spelling.split(' ');
      (byFirstWord[words.first] ??= []).add((words, label, exact, topic));
    }
    final words = tokens.map((token) => token[0]!.toLowerCase()).toList();
    for (var i = 0; i < words.length; i++) {
      for (final (spelling, label, exact, topic)
          in byFirstWord[words[i]] ??
              const <(List<String>, String, bool, bool)>[]) {
        final end = i + spelling.length;
        if (end <= words.length &&
            Iterable<int>.generate(spelling.length)
                .every((j) => words[i + j] == spelling[j])) {
          matches.add((
            label: label,
            start: tokens[i].start,
            end: tokens[end - 1].end,
            words: spelling.length,
            exact: exact,
            topic: topic,
          ));
        }
      }
      for (final length in lengths) {
        final end = i + length;
        if (end > words.length) continue;
        final label = words.sublist(i, end).join(' ');
        final exact =
            forgotten.contains(_scopeFingerprint(label, length)) ||
            forgotten.contains(
              _scopeFingerprint(label, length, type: 'scope-exact'),
            );
        final alias =
            forgotten.contains(
              _scopeFingerprint(label, length, type: 'scope-alias'),
            ) ||
            // Old rows did not record whether the label was a topic. Treat
            // inflection as a shadow only, with lower priority than a live
            // exact label. No deleted label text can be recovered here.
            (length > 1 &&
                _scopeSpellings(label, topic: true)
                    .skip(1)
                    .any(
                      (spelling) => forgotten.contains(
                        _scopeFingerprint(spelling.$1, length),
                      ),
                    ));
        if (exact || alias) {
          matches.add((
            label: exact ? label : '',
            start: tokens[i].start,
            end: tokens[end - 1].end,
            words: length,
            exact: exact,
            topic: alias && !exact,
          ));
        }
      }
    }
    return matches
        .where(
          (mention) => !matches.any(
            (other) =>
                mention.start < other.end &&
                other.start < mention.end &&
                (other.words > mention.words ||
                    (other.words == mention.words &&
                        ((other.exact && !mention.exact) ||
                            (other.exact == mention.exact &&
                                other.label != mention.label) ||
                            (other.exact == mention.exact &&
                                other.label == mention.label &&
                                !other.topic &&
                                mention.topic)))),
          ),
        )
        .toList();
  }

  void _rememberScope(PersonalMemoryEntry entry) {
    if (entry.scope == PersonalMemoryScope.global) return;
    for (final (spelling, _, exact) in _scopeSpellings(
      entry.label,
      topic: entry.scope == PersonalMemoryScope.topic,
    )) {
      _rememberFingerprint(
        _scopeFingerprint(
          spelling,
          spelling.split(' ').length,
          type: exact ? 'scope-exact' : 'scope-alias',
        ),
      );
    }
  }

  List<PersonalMemoryEntry> apply(
    List<PersonalMemoryProposal> proposals, {
    required String submissionId,
    required DateTime recordedAt,
    required int expectedRevision,
  }) {
    if (proposals.isEmpty) return const [];
    return _transaction(() {
      if (revision != expectedRevision) {
        throw StateError('Personal memory changed during synthesis.');
      }
      final seenSlots = <String>{};
      final savedIds = <int>{};
      for (final proposal in proposals) {
        final targetId = int.tryParse(
          proposal.replaces ?? proposal.retracts ?? proposal.subjectId ?? '',
        );
        final targetRow = targetId == null
            ? null
            : _db.select('SELECT * FROM entries WHERE id = ?', [
                targetId,
              ]).firstOrNull;
        final target = targetRow == null ? null : _entry(targetRow);
        if (targetId != null &&
            (target == null ||
                target.status == PersonalMemoryStatus.superseded ||
                target.scope != proposal.scope ||
                _labelKey(target.label) != _labelKey(proposal.label))) {
          throw const FormatException('Invalid personal memory subject');
        }
        final key = target?.key ?? proposal.key;
        final slot =
            target?.subjectId ?? _slot(proposal.scope, proposal.label, key);
        if (!seenSlots.add(slot)) throw const FormatException();
        final related = _entriesForSlot(slot);
        if (proposal.retracts case final id?) {
          if (!related.any(
            (entry) =>
                entry.id.toString() == id &&
                entry.status != PersonalMemoryStatus.superseded &&
                _statementKey(entry.statement) ==
                    _statementKey(proposal.statement),
          )) {
            throw const FormatException();
          }
          _forgetSlot(slot);
          _forgetSubmissionText(submissionId);
          _rememberFingerprint(_quoteFingerprint(proposal.quote));
          continue;
        }
        final current = related
            .where((entry) => entry.status == PersonalMemoryStatus.current)
            .firstOrNull;
        if (proposal.replaces != null &&
            (current == null || current.id.toString() != proposal.replaces)) {
          throw const FormatException();
        }

        final replaces =
            current != null &&
            (proposal.replaces != null || proposal.explicitlyCorrects);
        final value = _statementKey(proposal.statement);
        final fingerprint = _valueFingerprint(
          proposal.scope,
          proposal.label,
          proposal.statement,
        );
        if (_db.select(
          'SELECT 1 FROM forgotten WHERE fingerprint IN (?, ?, ?, ?)',
          [
            slot,
            fingerprint,
            _fingerprint(
              'value',
              proposal.scope,
              proposal.label,
              normalizePersonalMemory(proposal.statement),
            ),
            _quoteFingerprint(proposal.quote),
          ],
        ).isNotEmpty) {
          continue;
        }
        final equalValues = related.where(
          (entry) => _statementKey(entry.statement) == value,
        );
        var entryId = equalValues
            .where((entry) => entry.status != PersonalMemoryStatus.superseded)
            .firstOrNull
            ?.id;
        if (entryId == null && equalValues.isNotEmpty && !replaces) {
          continue;
        }
        if (entryId == null && current == null) {
          // Model keys can vary on replay. Merge exact normalized statements
          // in the same scope, while preserving the established subject key.
          final equivalent = _db
              .select(
                '''
            SELECT * FROM entries
            WHERE scope = ? AND status != 'superseded' ORDER BY id DESC
            ''',
                [proposal.scope.name],
              )
              .map(_entry)
              .where(
                (entry) =>
                    _labelKey(entry.label) == _labelKey(proposal.label) &&
                    _statementKey(entry.statement) == value,
              )
              .firstOrNull;
          entryId = equivalent?.id;
        }

        if (replaces && _statementKey(current.statement) != value) {
          _supersede(slot);
          entryId = null;
        }
        entryId ??= _insert(
          slot: slot,
          scope: proposal.scope,
          label: proposal.label,
          key: key,
          title: proposal.title,
          statement: proposal.statement,
          recordedAt: recordedAt,
          status: current == null || replaces
              ? PersonalMemoryStatus.current
              : PersonalMemoryStatus.conflict,
          supersedes: replaces ? current.id : null,
        );
        _db.execute('INSERT OR IGNORE INTO sources VALUES (?, ?, ?, ?, ?)', [
          entryId,
          submissionId,
          recordedAt.toUtc().toIso8601String(),
          proposal.start,
          proposal.quote,
        ]);
        if (_db.updatedRows == 1) savedIds.add(entryId);
      }
      // Even a proposal blocked by a tombstone identifies claim material.
      _db.execute(
        '''
        INSERT INTO submissions(id) VALUES (?)
        ON CONFLICT(id) DO UPDATE SET protects_context = 1
        ''',
        [submissionId],
      );
      _bump();
      return [
        for (final id in savedIds)
          _entry(_db.select('SELECT * FROM entries WHERE id = ?', [id]).single),
      ];
    });
  }

  void edit(int entryId, {required String title, required String statement}) {
    if (!validMemoryText(title, PersonalMemoryProposal.maxTitle) ||
        !validMemoryText(statement, PersonalMemoryProposal.maxStatement)) {
      throw const FormatException();
    }
    _transaction(() {
      final entry = _editable(entryId);
      if (statement == entry.statement) {
        _db.execute('UPDATE entries SET title = ? WHERE id = ?', [
          title,
          entryId,
        ]);
      } else {
        _supersede(entry.subjectId);
        _insert(
          slot: entry.subjectId,
          scope: entry.scope,
          label: entry.label,
          key: entry.key,
          title: title,
          statement: statement,
          recordedAt: DateTime.now(),
          status: PersonalMemoryStatus.current,
          supersedes: entry.id,
          edited: true,
        );
      }
      _bump();
    });
  }

  void resolve(int entryId) => _transaction(() {
    final entry = _editable(entryId);
    if (!_entriesForSlot(
      entry.subjectId,
    ).any((candidate) => candidate.status == PersonalMemoryStatus.conflict)) {
      throw StateError('Personal memory conflict changed.');
    }
    _supersede(entry.subjectId);
    _db.execute("UPDATE entries SET status = 'current' WHERE id = ?", [
      entryId,
    ]);
    _bump();
  });

  // A destructive selection is allowed only for one slot within an exact
  // scope. Ambiguous and unscoped matches can be offered as local choices.
  ({int? target, List<String> choices}) forgetSelection(String selector) {
    final authorization = resolveScope(selector);
    if (authorization._ambiguous) return (target: null, choices: const []);
    final mentions = authorization._mentions
        .where((mention) => mention.exact)
        .toList();
    final label = mentions.map((mention) => mention.label).toSet().singleOrNull;
    if (authorization.hasScope && label == null) {
      return (target: null, choices: const []);
    }
    final property = _labelKey(
      mentions.isEmpty ? selector : _withoutScopeMentions(selector, mentions),
    );
    final terms = _relevantTerms(property)..removeAll(_attributeFraming);
    final subjects = <String, PersonalMemoryEntry>{};
    for (final entry in entries()) {
      if (entry.scopeUnverified ||
          entry.status == PersonalMemoryStatus.superseded ||
          (label != null &&
              (entry.scope == PersonalMemoryScope.global ||
                  _labelKey(entry.label) != label))) {
        continue;
      }
      final properties = _entriesForSlot(entry.subjectId)
          .expand(_entryProperties);
      final namesProperty = properties.isEmpty
          ? {_labelKey(entry.key), _labelKey(entry.title)}.contains(property)
          : terms.isNotEmpty &&
                properties.any((known) => _coversProperty(terms, known));
      if (!namesProperty) continue;
      subjects.putIfAbsent(entry.subjectId, () => entry);
    }
    final only = subjects.values.singleOrNull;
    return (
      target:
          only != null &&
              (label != null || only.scope == PersonalMemoryScope.global)
          ? only.id
          : null,
      choices: _selectionNames(subjects.values),
    );
  }

  static List<String> _selectionNames(
    Iterable<PersonalMemoryEntry> entries,
  ) => [
    for (final entry in entries.take(5))
      [entry.label, entry.title].where((part) => part.isNotEmpty).join(' · '),
  ];

  /// Forget the entire subject. Store only digests of its keys and evidence to
  /// prevent a later extraction from reconstructing a known forgotten value.
  void forget(int entryId) => _transaction(() {
    final row = _db.select('SELECT slot FROM entries WHERE id = ?', [
      entryId,
    ]).firstOrNull;
    if (row == null) throw StateError('Personal memory entry changed.');
    _forgetSlot(row['slot'] as String);
    _bump();
  });

  void _forgetSlot(String slot) {
    _rememberFingerprint(slot);
    for (final entry in _entriesForSlot(slot)) {
      _rememberScope(entry);
      _rememberFingerprint(_slot(entry.scope, entry.label, entry.key));
      _rememberFingerprint(
        _valueFingerprint(entry.scope, entry.label, entry.statement),
      );
      for (final source in sources(entry.id)) {
        _forgetSubmissionText(source.submissionId);
        _rememberFingerprint(_quoteFingerprint(source.quote));
      }
    }
    _db.execute('DELETE FROM entries WHERE slot = ?', [slot]);
  }

  void _rememberFingerprint(String fingerprint) =>
      _db.execute('INSERT OR IGNORE INTO forgotten VALUES (?)', [fingerprint]);

  List<PersonalMemoryEntry> _entriesForSlot(String slot) => _db
      .select('SELECT * FROM entries WHERE slot = ? ORDER BY id DESC', [slot])
      .map(_entry)
      .toList();

  PersonalMemoryEntry _editable(int id) {
    final rows = _db.select(
      "SELECT * FROM entries WHERE id = ? AND status != 'superseded'",
      [id],
    );
    if (rows.isEmpty) throw StateError('Personal memory entry changed.');
    return _entry(rows.single);
  }

  void _supersede(String slot) => _db.execute(
    "UPDATE entries SET status = 'superseded' WHERE slot = ?",
    [slot],
  );

  int _insert({
    required String slot,
    required PersonalMemoryScope scope,
    required String label,
    required String key,
    required String title,
    required String statement,
    required DateTime recordedAt,
    required PersonalMemoryStatus status,
    int? supersedes,
    bool edited = false,
  }) {
    _db.execute(
      '''
      INSERT INTO entries
        (slot,scope,label,subject_key,title,statement,recorded_at,status,supersedes,edited)
      VALUES (?,?,?,?,?,?,?,?,?,?)
      ''',
      [
        slot,
        scope.name,
        label,
        key,
        title,
        statement,
        recordedAt.toUtc().toIso8601String(),
        status.name,
        supersedes,
        edited ? 1 : 0,
      ],
    );
    return _db.lastInsertRowId;
  }

  void _bump() => _db.execute('UPDATE revision SET value = value + 1');

  T _transaction<T>(T Function() operation) {
    _db.execute('BEGIN IMMEDIATE');
    try {
      final result = operation();
      _db.execute('COMMIT');
      return result;
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }

  void close() => _db.close();
}

typedef _ScopeMention = ({
  String label,
  int start,
  int end,
  int words,
  bool exact,
  bool topic,
});

final _scopeWord = RegExp(r'[\p{L}\p{N}]+', unicode: true);

Iterable<(String, String, bool)> _scopeSpellings(
  String label, {
  bool topic = false,
}) sync* {
  final words = personalMemoryWords(label).toList();
  if (words.isEmpty) return;
  final normalized = words.join(' ');
  yield (normalized, normalized, true);

  if (personalTopicScopeAlternate(normalized) case final alias? when topic) {
    yield (alias, normalized, false);
  }
}

String _scopeFingerprint(String label, int words, {String type = 'scope'}) =>
    '$type:$words:${sha256.convert(utf8.encode(label))}';

String _slot(PersonalMemoryScope scope, String label, String key) =>
    _fingerprint('slot', scope, label, key);

String _valueFingerprint(
  PersonalMemoryScope scope,
  String label,
  String statement,
) => _fingerprint('value', scope, label, _statementKey(statement));

String _labelKey(String text) => personalMemoryWords(text).join(' ');

String _statementKey(String text) =>
    normalizePersonalMemory(text).replaceFirst(RegExp(r'[.!?]+$'), '');

String _submissionFingerprint(String text) => _fingerprint(
  'submission',
  PersonalMemoryScope.global,
  '',
  normalizePersonalMemory(text),
);

String _quoteFingerprint(String quote) =>
    _fingerprint('quote', PersonalMemoryScope.global, '', _statementKey(quote));

String _fingerprint(
  String kind,
  PersonalMemoryScope scope,
  String label,
  String value,
) => sha256
    .convert(
      utf8.encode(jsonEncode([kind, scope.name, _labelKey(label), value])),
    )
    .toString();

Set<String> _relevantTerms(String text) =>
    personalMemoryWords(text)
        .where((word) => word.length > 1 && !_stopWords.contains(word))
        .toSet();

final _explicitMemoryRead = RegExp(
  r'\b(what (?:do|did) you (?:know|remember) about me|'
  r'(?:my|saved|user|personal) (?:preferences|memory|memories))\b',
  caseSensitive: false,
);
final _explicitComparisonRead = RegExp(
  r'\bmy\b[^?!.]{0,72}\b(?:preferences|choices|settings)\b',
  caseSensitive: false,
);
final _ambiguousAttributeRequest = RegExp(
  r'\b(?:and|or)\b|[;?!]\s*\S',
  caseSensitive: false,
);

enum _PreferenceMeaning { wayfindingMaterial, writingTool }

// Every requested content word must fit a single known attribute. For a
// source, accept the attribute plus its asserted value and modifiers.
_PreferenceMeaning? _preferenceMeaning(
  Set<String> terms, {
  bool source = false,
}) {
  const navigation = {'wayfinding', 'navigation', 'direction', 'directions'};
  const materials = {
    'handout',
    'handouts',
    'map',
    'maps',
    'card',
    'cards',
    'booklet',
    'booklets',
  };
  const writing = {'write', 'writing'};
  const tools = {
    'tool',
    'tools',
    'implement',
    'implements',
    'instrument',
    'instruments',
  };
  final route =
      terms.intersection(navigation).isNotEmpty ||
      (terms.contains('route') && terms.intersection(materials).isNotEmpty);
  if ((route &&
          (source ||
              terms.difference({
                ...navigation,
                ...materials,
                'route',
                'information',
                'presented',
              }).isEmpty)) ||
      (source &&
          terms.intersection({'map', 'maps'}).isNotEmpty &&
          terms
              .difference({
                'map',
                'maps',
                'paper',
                'digital',
                'large',
                'small',
                'simple',
              })
              .every(_materialModifier.hasMatch))) {
    return _PreferenceMeaning.wayfindingMaterial;
  }
  if (terms.intersection(writing).isNotEmpty &&
      (terms.intersection(tools).isNotEmpty ||
          (!source && terms.contains('write'))) &&
      (source || terms.difference({...writing, ...tools}).isEmpty)) {
    return _PreferenceMeaning.writingTool;
  }
  return null;
}

final _materialModifier = RegExp(r'^[a-z]{3,}ed$');

const _communicationPurposes = {
  'briefing',
  'briefings',
  'update',
  'updates',
  'report',
  'reports',
  'reporting',
  'notification',
  'notifications',
  'communication',
};

const _genericAttributeTerms = {'format', 'style', 'kind', 'type'};
const _attributeFraming = {
  'choice',
  'choose',
  'compare',
  'did',
  'does',
  'generally',
  'had',
  'have',
  'like',
  'know',
  'memory',
  'memories',
  'normally',
  'one',
  'personal',
  'personally',
  'preference',
  'preferences',
  'preferred',
  'remember',
  'remind',
  'tell',
  'usual',
  'actually',
  'instead',
  'saved',
  'typically',
  'usually',
  'previously',
  'earlier',
  'now',
  'currently',
  'before',
  'switch',
  'change',
  'correction',
};

const _stopWords = {
  'about',
  'am',
  'and',
  'are',
  'at',
  'can',
  'do',
  'for',
  'from',
  'how',
  'in',
  'is',
  'it',
  'me',
  'my',
  'own',
  'of',
  'on',
  'or',
  'please',
  'prefer',
  'prefers',
  'project',
  'should',
  'the',
  'to',
  'use',
  'user',
  'uses',
  'was',
  'what',
  'when',
  'which',
  'with',
  'would',
  'you',
  'your',
};
