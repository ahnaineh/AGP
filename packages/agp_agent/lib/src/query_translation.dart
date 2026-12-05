import 'dart:async';
import 'dart:convert';

import 'package:agp_memory/agp_memory.dart'
    show SourceInput, foldArabicForSearch, words;
import 'package:genkit/genkit.dart';

import 'core.dart';

const _instructions =
    'You translate search queries for a meeting archive. Write the query in '
    'each requested language (ISO 639-1 codes) as a short search query a '
    'speaker of that language would use. Keep names, numbers, dates and '
    'identifiers as they are. Do not answer the query or add words. If the '
    'query is already in a requested language, return it unchanged for that '
    'language. Reply with only JSON: '
    '{"translations":[{"language":"<code>","text":"<query>"}]} '
    'with one entry per requested language.';

/// The two messages of a translation request for [query].
List<Message> queryTranslationMessages(String query, List<String> languages) =>
    [
      Message(
        role: Role.system,
        content: [TextPart(text: _instructions)],
      ),
      Message(
        role: Role.user,
        content: [
          TextPart(text: jsonEncode({'query': query, 'languages': languages})),
        ],
      ),
    ];

/// The requested languages' texts from a model reply, or null when the reply
/// has none. Accepts code fences or prose around the JSON, and a flat
/// `{"<code>": "<text>"}` object.
Map<String, String>? parseQueryTranslations(
  String raw,
  List<String> languages,
) {
  final start = raw.indexOf('{'), end = raw.lastIndexOf('}');
  if (start < 0 || end <= start) return null;
  Object? decoded;
  try {
    decoded = jsonDecode(raw.substring(start, end + 1));
  } on FormatException {
    return null;
  }
  if (decoded is! Map) return null;
  final entries = switch (decoded['translations']) {
    final List<Object?> list => [
      for (final e in list)
        if (e is Map) (e['language'], e['text']),
    ],
    _ => [for (final e in decoded.entries) (e.key, e.value)],
  };
  final requested = {for (final l in languages) l.toLowerCase(): l};
  final out = <String, String>{};
  for (final (language, text) in entries) {
    if (language is! String || text is! String) continue;
    final code = requested[language.trim().toLowerCase()];
    final value = text.trim();
    if (code == null || value.isEmpty || value.length > 500) continue;
    out.putIfAbsent(code, () => value);
  }
  return out.isEmpty ? null : out;
}

/// The languages to translate queries into: the archive's known languages
/// (see [SourceInput.passageLanguages]), most passages first, at most
/// [cap]. Fewer than two known languages: none, so no translation call is
/// made.
List<String> translationTargets(
  List<({String language, int passages})> archive, {
  int cap = 3,
}) => archive.length < 2
    ? const []
    : [for (final entry in archive.take(cap)) entry.language];

/// The wordings to search for [query]: the query, then each translation in
/// [languages] order that differs from every earlier wording (ignoring case,
/// punctuation and Arabic spelling variants).
List<String> searchWordings(
  String query,
  Map<String, String> translations,
  List<String> languages,
) {
  String key(String text) => words(foldArabicForSearch(text)).join(' ');
  final seen = {key(query)};
  return [
    query,
    for (final language in languages)
      if (translations[language] case final text? when seen.add(key(text)))
        text,
  ];
}

/// Translates search queries into the languages of the user's archive (see
/// [translationTargets]), with one small call to the chat model per query.
/// There is no language detection: the model returns the query unchanged for
/// a language it is already in.
class QueryTranslator {
  QueryTranslator({
    required this.ai,
    required this.model,
    required this.locality,
    this.timeout = const Duration(seconds: 12),
  });
  final Genkit ai;
  final ModelRef<dynamic> model;

  /// Where [model] runs. A request that does not allow this locality is
  /// never translated, as it would not be answered by such a model.
  final ModelLocality locality;
  final Duration timeout;

  /// Language code to text for each of [languages]. Throws [AgentFailure]: `cancelled` when [cancel]
  /// fires, `translation_timeout`, `translation_failed` when the provider
  /// fails, or `translation_unparseable` when the reply has no translation.
  /// Provider authorization failures retain their original code.
  Future<Map<String, String>> translate(
    String query,
    List<String> languages, {
    CancellationToken? cancel,
  }) async {
    final controller = CancellationController();
    final unlink = cancel?.link(controller);
    final timer = Timer(timeout, controller.cancel);
    try {
      final response = await Future.any([
        ai.generate<Object?, dynamic>(
          model: model,
          messages: queryTranslationMessages(query, languages),
          maxTurns: 1,
          cancel: controller.token,
        ),
        controller.token.whenCancelled.then<Never>(
          (_) => throw const AgentFailure('stopped'),
        ),
      ]);
      switch (response.cause) {
        case final AgentFailure failure
            when failure.isProviderAuthorizationFailure:
          throw failure;
        case final Object _:
          throw const AgentFailure('translation_failed');
      }
      final texts = parseQueryTranslations(
        response.message?.text ?? '',
        languages,
      );
      if (texts == null) throw const AgentFailure('translation_unparseable');
      return texts;
    } catch (error) {
      if (cancel?.isCancelled ?? false) throw const AgentFailure('cancelled');
      if (controller.isCancelled) {
        throw const AgentFailure('translation_timeout');
      }
      if (error is AgentFailure) rethrow;
      throw const AgentFailure('translation_failed');
    } finally {
      timer.cancel();
      unlink?.call();
    }
  }
}
