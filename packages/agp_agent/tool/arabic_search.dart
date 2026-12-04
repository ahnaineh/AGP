/// Experimental Light10 condition for the multilingual retrieval benchmark.
///
/// Uses the production spelling fold and adds Light10 stemming (Larkey,
/// Ballesteros and Connell, 2007) for comparison.
library;

import 'package:agp_memory/agp_memory.dart';
import 'package:drift/native.dart';
import 'package:sqlite3/sqlite3.dart';

/// Light10 prefixes (Larkey, Ballesteros and Connell), in the order Lucene's
/// ArabicStemmer checks them. Only the first match is removed.
const _prefixes = ['ال', 'وال', 'بال', 'كال', 'فال', 'لل', 'و'];

/// Light10 suffixes after normalization (ة is already ه). Each match is
/// removed in turn.
const _suffixes = ['ها', 'ان', 'ات', 'ون', 'ين', 'يه', 'ه', 'ي'];

/// True when [c] is an Arabic letter, mark or digit.
bool _isArabic(int c) =>
    (c >= 0x0600 && c <= 0x06FF) ||
    (c >= 0x0750 && c <= 0x077F) ||
    (c >= 0xFB50 && c <= 0xFDFF) ||
    (c >= 0xFE70 && c <= 0xFEFF);

/// True when [text] has any Arabic character.
bool hasArabic(String text) => text.codeUnits.any(_isArabic);

/// The searchable form of one lower-cased [word]. Arabic words are
/// normalized and light-stemmed as in light10: one prefix such as an article
/// or "و" is removed, then common plural, dual, feminine and pronoun
/// suffixes. A stem keeps at least two letters, and "و" is only removed from
/// words of four letters or more. Other words are unchanged.
String searchWord(String word) {
  if (!hasArabic(word)) return word;
  var stem = foldArabicForSearch(word);
  for (final prefix in _prefixes) {
    final minimum = prefix.length == 1 ? 4 : prefix.length + 2;
    if (stem.length >= minimum && stem.startsWith(prefix)) {
      stem = stem.substring(prefix.length);
      break;
    }
  }
  for (final suffix in _suffixes) {
    if (stem.length >= suffix.length + 2 && stem.endsWith(suffix)) {
      stem = stem.substring(0, stem.length - suffix.length);
    }
  }
  return stem;
}

/// The text stored in the keyword index for [text]. Text without Arabic is
/// returned unchanged; otherwise its words are kept in order, each in its
/// searchable form, so phrase search still works.
String searchText(String text) =>
    hasArabic(text) ? words(text).map(searchWord).join(' ') : text;

/// Builds the temporary index used only by the Arabic-normalized comparator.
/// Original passages, speakers, and offsets are kept for ranking and scoring.
Future<MemoryStore> materializeArabicBenchmark(Benchmark benchmark) async {
  final db = sqlite3.openInMemory();
  final store = MemoryStore.withExecutor(
    NativeDatabase.opened(db, enableMigrations: false),
  );
  try {
    for (final meeting in benchmark.meetings) {
      await store.ingestMeetingSource(meeting.meeting, meeting.source());
    }
    db.createFunction(
      functionName: 'benchmark_arabic_search',
      argumentCount: const AllowedArgumentCount(1),
      function: (args) => searchText(args.single as String),
    );
    db.execute('''
      UPDATE retrieval_fts AS f
      SET body = (
        SELECT benchmark_arabic_search(c.body)
        FROM retrieval_chunks c
        WHERE c.source_id = f.source_id AND c.revision = f.revision
          AND c.chunk_index = f.chunk_index
      )
    ''');
    return store;
  } catch (_) {
    await store.close();
    rethrow;
  }
}

/// Supplies normalized query text to the standard chunk search.
Future<List<ChunkPassage>> normalizedArabicAdapter(
  BenchmarkQuestion q,
  AnswerRun run,
  int k,
) async {
  final query = searchText(q.query);
  if (query.trim().isEmpty) return const [];
  return (await run.search(
    ChunkSearchRequest(query: query, meetingIds: q.meetingIds, limit: k),
  )).passages;
}
