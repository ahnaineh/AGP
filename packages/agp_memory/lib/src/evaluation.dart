import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'answer_run.dart';
import 'chunk_search_models.dart';
import 'chunking.dart' show words;
import 'memory_store.dart';
import 'models.dart';
import 'timestamps.dart';

/// A benchmark is a directory you can write by hand:
///
///   meetings/ID.txt       transcript with an optional header block:
///                           title: Launch planning
///                           started_at: 2026-11-02T10:00:00Z
///                           timezone: Asia/Beirut
///                           ---
///                           [00:00:12] Sarah: ...
///   questions.json        {"questions": [ ...BenchmarkQuestion... ]}
///
/// Gold evidence is a list of alternative groups of short phrases copied from
/// the transcript. A group is satisfied when every phrase appears in what the
/// system retrieved or cited. This is independent of chunking and IDs.
class Benchmark {
  Benchmark._(this.id, this.meetings, this.questions, this.hash);
  final String id;
  final List<BenchmarkMeeting> meetings;
  final List<BenchmarkQuestion> questions;
  final String hash;

  static Future<Benchmark> load(
    Directory dir, {
    void Function(Object?)? inspectSource,
  }) async {
    final digest = <int>[];
    final meetingDir = Directory('${dir.path}/meetings');
    final files =
        (await meetingDir.list().toList())
            .whereType<File>()
            .where((f) => f.path.endsWith('.txt'))
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    final meetings = <BenchmarkMeeting>[];
    for (final file in files) {
      final raw = await file.readAsString();
      inspectSource?.call([file.uri.pathSegments.last, raw]);
      digest.addAll(utf8.encode(raw));
      final name = file.uri.pathSegments.last.replaceAll('.txt', '');
      meetings.add(BenchmarkMeeting.parse(name, raw));
    }
    if (meetings.isEmpty) throw FormatException('No meetings/*.txt found');
    // Optional story metadata: each meeting's spoken languages. Not part of
    // the benchmark hash, which covers transcripts and questions.
    final story = File('${dir.path}/story.json');
    if (story.existsSync()) {
      final raw = await story.readAsString();
      inspectSource?.call(raw);
      final metadata = jsonDecode(raw) as Map;
      inspectSource?.call(metadata);
      final spoken = {
        for (final m in metadata['meetings'] as List? ?? const [])
          if (m case {
            'id': final String id,
            'spoken_languages': final List<Object?> l,
          })
            id: l.cast<String>(),
      };
      for (final (i, m) in meetings.indexed) {
        if (spoken[m.meeting.id] case final languages?) {
          meetings[i] = BenchmarkMeeting(
            m.meeting,
            m.transcript,
            languages: languages,
          );
        }
      }
    }
    final questionsRaw = await File(
      '${dir.path}/questions.json',
    ).readAsString();
    inspectSource?.call(questionsRaw);
    digest.addAll(utf8.encode(questionsRaw));
    final json = jsonDecode(questionsRaw) as Map<String, dynamic>;
    inspectSource?.call(json);
    final ids = meetings.map((m) => m.meeting.id).toSet();
    final questions = [
      for (final q in json['questions'] as List)
        BenchmarkQuestion.fromJson(Map<String, dynamic>.from(q as Map)),
    ];
    final seen = <String>{};
    for (final q in questions) {
      if (!seen.add(q.id)) throw FormatException('Duplicate question ${q.id}');
      for (final m in q.meetingIds ?? const <String>{}) {
        if (!ids.contains(m)) {
          throw FormatException('Question ${q.id}: unknown meeting $m');
        }
      }
      // Every gold phrase must exist in the corpus, or the label is wrong.
      for (final group in q.evidence) {
        for (final phrase in group) {
          final needle = normalizeForMatch(phrase);
          if (!meetings.any(
            (m) => normalizeForMatch(m.transcript).contains(needle),
          )) {
            throw FormatException(
              'Question ${q.id}: gold phrase not in any transcript: "$phrase"',
            );
          }
        }
      }
    }
    return Benchmark._(
      (json['id'] as String?) ??
          dir.uri.pathSegments.lastWhere((s) => s.isNotEmpty),
      meetings,
      questions,
      sha256.convert(digest).toString(),
    );
  }

  /// A fresh in-memory store containing every meeting.
  Future<MemoryStore> materialize() async {
    final store = MemoryStore.inMemory();
    try {
      for (final m in meetings) {
        await store.ingestMeetingSource(m.meeting, m.source());
      }
      return store;
    } catch (_) {
      await store.close();
      rethrow;
    }
  }
}

class BenchmarkMeeting {
  BenchmarkMeeting(this.meeting, this.transcript, {this.languages = const []});
  final Meeting meeting;
  final String transcript;

  /// The meeting's spoken languages from the benchmark's `story.json`, stored
  /// as the recording's configured languages, as the app stores a user's.
  final List<String> languages;

  String get sourceId => 'meeting:${meeting.id}';

  SourceInput source() => SourceInput(
    eventId: 'ingest:${meeting.id}:1',
    sourceId: sourceId,
    revision: 1,
    kind: SourceKind.transcript,
    content: transcript,
    recordedAt: meeting.startedAt,
    ingestedAt: meeting.startedAt,
    finalized: true,
    meetingId: meeting.id,
    configuredLanguages: languages,
  );

  static BenchmarkMeeting parse(String id, String raw) {
    final header = <String, String>{};
    var body = raw;
    // Optional header: "key: value" lines, then a line that is just "---".
    final lines = raw.split('\n');
    final separator = lines.indexWhere((l) => l.trim() == '---');
    if (separator > 0) {
      final fields = <String, String>{};
      var valid = true;
      for (final line in lines.take(separator)) {
        if (line.trim().isEmpty) continue;
        final colon = line.indexOf(':');
        final key = colon < 0 ? '' : line.substring(0, colon).trim();
        final value = colon < 0 ? '' : line.substring(colon + 1).trim();
        if (key.isEmpty ||
            value.isEmpty ||
            !key.codeUnits.every(
              (c) => (c >= 0x61 && c <= 0x7A) || c == 0x5F,
            )) {
          valid = false;
          break;
        }
        fields[key] = value;
      }
      if (valid) {
        header.addAll(fields);
        body = lines.skip(separator + 1).join('\n');
      }
    }
    final started = header['started_at'];
    if (started == null) {
      throw FormatException('Meeting $id needs a started_at header');
    }
    return BenchmarkMeeting(
      Meeting(
        id: header['id'] ?? id,
        title: header['title'] ?? id,
        startedAt: parseTimestamp(started),
        timezone: header['timezone'] ?? 'UTC',
      ),
      body.trim(),
    );
  }
}

class BenchmarkQuestion {
  BenchmarkQuestion({
    required this.id,
    required this.query,
    required this.split,
    required this.category,
    required this.evidence,
    this.meetingIds,
    this.requiredPropositions = const [],
    this.forbiddenClaims = const [],
    this.expectAbstain = false,
    this.queryLanguage,
    this.evidenceLanguages = const {},
    this.codeSwitchedEvidence = false,
  });
  final String id, query, split, category;
  final Set<String>? meetingIds;
  final List<List<String>> evidence;
  final List<String> requiredPropositions, forbiddenClaims;

  /// The corpus does not contain the answer; a good system says so.
  final bool expectAbstain;
  final String? queryLanguage;
  final Set<String> evidenceLanguages;
  final bool codeSwitchedEvidence;

  /// Language slices for answerable questions. Untagged monolingual
  /// baselines can explicitly supply their language.
  Iterable<String> retrievalSlices({String? defaultLanguage}) sync* {
    if (expectAbstain) return;
    final query = queryLanguage ?? defaultLanguage;
    final evidence = queryLanguage == null && defaultLanguage != null
        ? {defaultLanguage}
        : evidenceLanguages;
    if (query != null) yield 'query/$query';
    if (evidence.length == 1) {
      yield 'evidence/${evidence.single}';
      yield query == evidence.single ? 'same-language' : 'cross-lingual';
    }
    if (codeSwitchedEvidence) yield 'code-switched';
  }

  factory BenchmarkQuestion.fromJson(Map<String, dynamic> j) {
    const allowed = {
      'id',
      'query',
      'split',
      'category',
      'meeting_ids',
      'evidence',
      'required_propositions',
      'forbidden_claims',
      'expect_abstain',
      'notes',
      'fact_ids',
      'query_language',
      'evidence_languages',
      'code_switched_evidence',
    };
    final unknown = j.keys.toSet().difference(allowed);
    if (unknown.isNotEmpty) throw FormatException('Unknown keys: $unknown');
    final language = j['query_language'] as String?;
    final evidenceLanguages = (j['evidence_languages'] as List?)
        ?.cast<String>();
    final q = BenchmarkQuestion(
      id: j['id'] as String,
      query: j['query'] as String,
      split: (j['split'] as String?) ?? 'test',
      category: (j['category'] as String?) ?? 'general',
      meetingIds: (j['meeting_ids'] as List?)?.cast<String>().toSet(),
      evidence: [
        for (final g in (j['evidence'] as List? ?? []))
          (g as List).cast<String>(),
      ],
      requiredPropositions: (j['required_propositions'] as List? ?? [])
          .cast<String>(),
      forbiddenClaims: (j['forbidden_claims'] as List? ?? []).cast<String>(),
      expectAbstain: (j['expect_abstain'] as bool?) ?? false,
      queryLanguage: language,
      evidenceLanguages: Set.unmodifiable(evidenceLanguages ?? const []),
      codeSwitchedEvidence: (j['code_switched_evidence'] as bool?) ?? false,
    );
    if (!{'dev', 'test'}.contains(q.split)) {
      throw FormatException('Question ${q.id}: split must be dev or test');
    }
    if (q.evidence.isEmpty && !q.expectAbstain) {
      throw FormatException('Question ${q.id}: needs evidence or abstention');
    }
    if (language != null ||
        evidenceLanguages != null ||
        q.codeSwitchedEvidence) {
      final tag = RegExp(r'^[a-z]{2,3}$');
      if (language == null ||
          !tag.hasMatch(language) ||
          evidenceLanguages == null ||
          evidenceLanguages.any((value) => !tag.hasMatch(value)) ||
          evidenceLanguages.length != q.evidenceLanguages.length ||
          evidenceLanguages.isEmpty != q.expectAbstain ||
          (q.codeSwitchedEvidence && evidenceLanguages.length < 2)) {
        throw FormatException('Question ${q.id}: inconsistent language labels');
      }
    }
    return q;
  }
}

String normalizeForMatch(String text) => words(text).join(' ');

/// 1-based rank at which the top-ranked texts first satisfy a gold group.
int? firstSatisfiedRank(List<String> rankedTexts, List<List<String>> groups) {
  final remaining = [
    for (final group in groups)
      {for (final phrase in group) ' ${normalizeForMatch(phrase)} '},
  ];
  for (var i = 0; i < rankedTexts.length; i++) {
    final text = ' ${normalizeForMatch(rankedTexts[i])} ';
    for (final group in remaining) {
      group.removeWhere(text.contains);
      if (group.isEmpty) return i + 1;
    }
  }
  return null;
}

typedef RetrievalAdapter =
    Future<List<ChunkPassage>> Function(
      BenchmarkQuestion q,
      AnswerRun run,
      int k,
    );

/// BM25 over chunks.
Future<List<ChunkPassage>> lexicalAdapter(
  BenchmarkQuestion q,
  AnswerRun run,
  int k,
) async => (await run.search(
  ChunkSearchRequest(query: q.query, meetingIds: q.meetingIds, limit: k),
)).passages;

/// BM25 fused with semantic chunk scores from [scores] (e.g. the E5 index).
RetrievalAdapter semanticAdapter(
  Future<Map<(String, int, int), double>?> Function(String query) scores,
) =>
    (q, run, k) async => (await run.search(
      ChunkSearchRequest(
        query: q.query,
        meetingIds: q.meetingIds,
        limit: k,
        vectorScores: await scores(q.query),
      ),
    )).passages;

/// Retrieval-only scoring: does the gold evidence reach the model?
Future<Map<String, Object?>> evaluateRetrieval(
  Benchmark benchmark,
  MemoryStore store, {
  required RetrievalAdapter adapter,
  required String adapterId,
  Set<String> splits = const {'test'},
  Set<String>? only,
  int k = 10,
  String? defaultLanguage,
}) async {
  final rows = <Map<String, Object?>>[];
  for (final q in benchmark.questions) {
    if (!splits.contains(q.split) ||
        q.expectAbstain ||
        (only != null && !only.contains(q.id))) {
      continue;
    }
    final run = await AnswerRun.start(store, runId: 'eval-${q.id}');
    final watch = Stopwatch()..start();
    final passages = await adapter(q, run, k);
    final rank = firstSatisfiedRank(
      passages.map((p) => p.text).toList(),
      q.evidence,
    );
    rows.add({
      'id': q.id,
      'split': q.split,
      'category': q.category,
      'rank': rank,
      'slices': q.retrievalSlices(defaultLanguage: defaultLanguage).toList(),
      'returned': passages.length,
      'elapsed_ms': watch.elapsedMilliseconds,
    });
  }
  return {
    'benchmark': benchmark.id,
    'benchmark_hash': benchmark.hash,
    'adapter': adapterId,
    'splits': splits.toList(),
    'k': k,
    'summary': summarizeRanks(rows),
    'by_category': {
      for (final c in rows.map((r) => r['category'] as String).toSet())
        c: summarizeRanks(rows.where((r) => r['category'] == c).toList()),
    },
    'by_slice': {
      for (final slice
          in rows.expand((r) => r['slices'] as List<String>).toSet())
        slice: summarizeRanks(
          rows
              .where((r) => (r['slices'] as List<String>).contains(slice))
              .toList(),
        ),
    },
    'questions': rows,
  };
}

Map<String, Object?> summarizeRanks(List<Map<String, Object?>> rows) {
  double at(int k) => rows.isEmpty
      ? 0
      : rows.where((r) => (r['rank'] as int? ?? 1 << 30) <= k).length /
            rows.length;
  final mrr = rows.isEmpty
      ? 0
      : rows
                .map((r) => r['rank'] == null ? 0.0 : 1 / (r['rank'] as int))
                .reduce((a, b) => a + b) /
            rows.length;
  return {
    'questions': rows.length,
    'recall@1': at(1),
    'recall@3': at(3),
    'recall@5': at(5),
    'recall@10': at(10),
    'mrr': mrr,
  };
}
