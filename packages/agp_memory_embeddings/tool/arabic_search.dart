/// Arabic-aware keyword search.
///
/// Meetings in Lebanon mix Arabic and English, and one Arabic word is often
/// written in several ways: with or without short vowels, with different
/// alef and hamza forms, with taa marbuta or haa at the end, and with an
/// attached article such as "ال" (the) or "وال" (and the). Keyword search
/// matches exact tokens, so the index and the query both store each Arabic
/// word in one form. Latin text is left unchanged.
///
/// The normalization follows Lucene's ArabicNormalizer and the stemming
/// follows the light10 stemmer, which outperformed root-based stemmers for
/// Arabic retrieval in TREC evaluations (Larkey, Ballesteros and Connell,
/// 2007).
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

/// [word] with Arabic short vowels and tatweel removed, and the alef, hamza,
/// alef maqsura and taa marbuta forms written one way. Arabic-Indic digits
/// become ASCII digits.
String normalizeArabic(String word) {
  final out = StringBuffer();
  for (final c in word.codeUnits) {
    // Short vowels, shadda, sukun, Quranic marks, superscript alef, tatweel.
    if ((c >= 0x064B && c <= 0x065F) || c == 0x0670 || c == 0x0640) continue;
    out.writeCharCode(switch (c) {
      0x0622 || 0x0623 || 0x0625 || 0x0671 => 0x0627, // آ أ إ ٱ -> ا
      0x0649 => 0x064A, // ى -> ي
      0x0626 => 0x064A, // ئ -> ي
      0x0624 => 0x0648, // ؤ -> و
      0x0629 => 0x0647, // ة -> ه
      >= 0x0660 && <= 0x0669 => c - 0x0660 + 0x30, // ٠-٩
      >= 0x06F0 && <= 0x06F9 => c - 0x06F0 + 0x30, // ۰-۹
      _ => c,
    });
  }
  return out.toString();
}

/// The searchable form of one lower-cased [word]. Arabic words are
/// normalized and light-stemmed as in light10: one prefix such as an article
/// or "و" is removed, then common plural, dual, feminine and pronoun
/// suffixes. A stem keeps at least two letters, and "و" is only removed from
/// words of four letters or more. Other words are unchanged.
String searchWord(String word) {
  if (!hasArabic(word)) return word;
  var stem = normalizeArabic(word);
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
      await store.ingestMeetingSource(meeting.meeting, meeting.source);
    }
    db.createFunction(
      functionName: 'benchmark_arabic_search',
      argumentCount: const AllowedArgumentCount(1),
      function: (args) => searchText(args.single as String),
    );
    db.execute('UPDATE retrieval_fts SET body = benchmark_arabic_search(body)');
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
