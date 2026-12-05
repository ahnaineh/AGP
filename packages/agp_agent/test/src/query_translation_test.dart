import 'dart:async';
import 'dart:convert';

import 'package:agp_agent/agp_agent.dart';
import 'package:agp_memory/agp_memory.dart';
import 'package:genkit/genkit.dart';
import 'package:test/test.dart';

import '../../example/scripted_demo.dart';

const _arabicMeeting = '''
[00:00:05] سلمى: فاتورة الشحن رقم ٤٧ وصلت امبارح.
[00:00:12] رامي: تمام، منسجلها بالدفتر.
''';

void main() {
  group('prompt and parsing', () {
    test('asks for every configured language as JSON', () {
      final messages = queryTranslationMessages('shipping invoice', [
        'en',
        'ar',
      ]);
      expect(messages.map((m) => m.role), [Role.system, Role.user]);
      expect(messages.first.text, contains('"translations"'));
      expect(messages.first.text, contains('unchanged'));
      expect(jsonDecode(messages.last.text), {
        'query': 'shipping invoice',
        'languages': ['en', 'ar'],
      });
    });

    test('reads the list format inside prose or fences', () {
      expect(
        parseQueryTranslations(
          'Here:\n```json\n{"translations":[{"language":"AR","text":" فاتورة الشحن "},'
          '{"language":"en","text":"shipping invoice"},'
          '{"language":"de","text":"Versandrechnung"}]}\n```',
          ['en', 'ar'],
        ),
        {'ar': 'فاتورة الشحن', 'en': 'shipping invoice'},
      );
    });

    test('reads a flat object and drops empty or unrequested entries', () {
      expect(
        parseQueryTranslations('{"fr":"facture","ar":"","de":"Rechnung"}', [
          'fr',
          'ar',
        ]),
        {'fr': 'facture'},
      );
    });

    test('returns null when no requested language is present', () {
      expect(parseQueryTranslations('no json here', ['ar']), isNull);
      expect(parseQueryTranslations('{"translations": [', ['ar']), isNull);
      expect(parseQueryTranslations('{"de":"Rechnung"}', ['ar']), isNull);
    });

    test('targets are the archive\'s languages, most passages first', () {
      ({String language, int passages}) e(String l, int n) =>
          (language: l, passages: n);
      // Only English and Arabic passages: at most those two, however many
      // languages the speech provider supports.
      expect(translationTargets([e('en', 40), e('ar', 12)]), ['en', 'ar']);
      // The cap holds, in passage-count order.
      final many = [
        for (final (i, l) in ['fr', 'en', 'ar', 'de', 'es', 'tr'].indexed)
          e(l, 100 - i),
      ];
      expect(translationTargets(many), ['fr', 'en', 'ar']);
      expect(translationTargets(many, cap: 2), ['fr', 'en']);
      // Fewer than two known languages (unknown passages are not counted):
      // no translation.
      expect(translationTargets([e('ar', 9)]), isEmpty);
      expect(translationTargets(const []), isEmpty);
    });

    test('search wordings drop repeats of earlier wordings', () {
      expect(
        searchWordings(
          'Shipping invoice',
          {
            'en': 'shipping  invoice!',
            'ar': 'فاتورة الشحن',
            'fr': 'فاتوره الشحن',
          },
          ['en', 'ar', 'fr'],
        ),
        ['Shipping invoice', 'فاتورة الشحن'],
      );
    });
  });

  group('agent search', () {
    late MemoryStore store;
    late Genkit ai;
    var n = 0;
    setUp(() async {
      store = MemoryStore.inMemory();
      ai = Genkit(isDevEnv: false, promptDir: null);
      // A recording whose provider reported English, and one configured for
      // Arabic, so the archive has two known languages.
      await store.ingest(
        SourceInput(
          eventId: 'e0',
          sourceId: 'src-en',
          revision: 1,
          kind: SourceKind.transcript,
          content: '[00:00:03] Rami: The crates leave on Monday.',
          recordedAt: DateTime.utc(2026, 10, 4),
          ingestedAt: DateTime.utc(2026, 10, 4),
          finalized: true,
          language: 'en',
        ),
      );
      await store.ingestMeetingSource(
        Meeting(
          id: 'm-ar',
          title: 'Weekly',
          startedAt: DateTime.utc(2026, 10, 5),
          timezone: 'UTC',
        ),
        SourceInput(
          eventId: 'e1',
          sourceId: 'src-ar',
          revision: 1,
          kind: SourceKind.transcript,
          content: _arabicMeeting,
          recordedAt: DateTime.utc(2026, 10, 5),
          ingestedAt: DateTime.utc(2026, 10, 5),
          finalized: true,
          meetingId: 'm-ar',
          configuredLanguages: ['ar'],
        ),
      );
    });
    tearDown(() => store.close());

    /// Searches "shipping invoice" (twice when [repeat]) and cites the first
    /// passage, or answers not found.
    ModelResponse searcher(ModelRequest r, {bool repeat = false}) {
      final outputs = toolOutputs(r);
      if (outputs.isEmpty || (repeat && outputs.length == 1)) {
        return toolCall('agp_search', {'query': 'shipping invoice'});
      }
      final passages = (outputs.last! as Map)['passages'] as List;
      if (passages.isEmpty) return answer('Not found.', status: 'not_found');
      return answer(
        'Invoice 47 arrived.',
        citations: [(passages.first as Map)['cite'] as String],
      );
    }

    Future<(AssistantOutcome, AnswerRun, List<Object?>)> ask(
      QueryTranslator? translator, {
      bool repeat = false,
    }) async {
      final outputs = <Object?>[];
      final model = ai.defineModel(
        name: 'agent${n++}',
        fn: (r, _) async {
          outputs
            ..clear()
            ..addAll(toolOutputs(r));
          return searcher(r, repeat: repeat);
        },
      );
      final run = await AnswerRun.start(store, runId: 'r${n++}');
      final outcome =
          await AssistantAgent(
            ai: ai,
            model: model,
            queryTranslator: translator,
            capabilities: ModelCapabilities(
              modelName: model.name,
              locality: ModelLocality.synthetic,
              toolCalling: true,
              maxContextCharacters: 60000,
            ),
          ).answer(
            run: run,
            question: 'What was the shipping invoice number?',
            budget: RequestBudget(maxModelCalls: 6),
            allowedLocalities: {ModelLocality.synthetic},
          );
      return (outcome, run, outputs);
    }

    QueryTranslator translator(
      FutureOr<ModelResponse> Function(ModelRequest) fn, {
      Duration timeout = const Duration(seconds: 5),
      ModelLocality locality = ModelLocality.synthetic,
    }) => QueryTranslator(
      ai: ai,
      model: ai.defineModel(name: 'tr${n++}', fn: (r, _) async => fn(r)),
      locality: locality,
      timeout: timeout,
    );

    test(
      'an English question finds Arabic evidence only through translation',
      () async {
        final (without, _, _) = await ask(null);
        expect(without.answer!.status, AnswerStatus.notFound);
        expect(without.translationCalls, 0);

        final requests = <ModelRequest>[];
        final (outcome, run, outputs) = await ask(
          translator((r) {
            requests.add(r);
            return text(
              jsonEncode({
                'translations': [
                  {'language': 'en', 'text': 'Shipping  invoice'},
                  {'language': 'ar', 'text': 'فاتورة الشحن'},
                ],
              }),
            );
          }),
          repeat: true,
        );
        expect(outcome.failure, isNull);
        expect(outcome.answer!.status, AnswerStatus.answered);
        expect(outcome.answer!.sources.single.sourceId, 'src-ar');
        // The same query twice in one turn is translated once.
        expect(requests, hasLength(1));
        expect(outcome.translationCalls, 1);
        // The archive's two languages (one passage each, so by name).
        expect(jsonDecode(requests.single.messages.last.text), {
          'query': 'shipping invoice',
          'languages': ['ar', 'en'],
        });
        // The English translation repeats the query and is dropped. The trace
        // keeps metadata only.
        final event = run.trace.firstWhere(
          (e) => e['operation'] == 'translate_query',
        );
        expect(event, {
          'operation': 'translate_query',
          'status': 'ok',
          'languages': 2,
          'returned': 2,
          'wordings': 2,
        });
        expect((outputs.last! as Map).containsKey('translation_note'), isFalse);
      },
    );

    test('each wording gets its own semantic scores', () async {
      final encoded = <String>[];
      final model = ai.defineModel(
        name: 'agent${n++}',
        fn: (r, _) async => searcher(r),
      );
      final outcome =
          await AssistantAgent(
            ai: ai,
            model: model,
            semanticLocality: ModelLocality.synthetic,
            semanticScores: (q) async {
              encoded.add(q);
              return {};
            },
            queryTranslator: translator(
              (_) => text('{"ar":"فاتورة الشحن","en":"shipping invoice"}'),
            ),
            capabilities: ModelCapabilities(
              modelName: model.name,
              locality: ModelLocality.synthetic,
              toolCalling: true,
              maxContextCharacters: 60000,
            ),
          ).answer(
            run: await AnswerRun.start(store, runId: 'r${n++}'),
            question: 'What was the shipping invoice number?',
            budget: RequestBudget(maxModelCalls: 6),
            allowedLocalities: {ModelLocality.synthetic},
          );
      expect(outcome.failure, isNull);
      expect(encoded, ['shipping invoice', 'فاتورة الشحن']);
      expect(outcome.encodingCalls, 2);
    });

    for (final code in ['provider_auth', 'chatgpt_authorization']) {
      test('$code during translation stops the turn', () async {
        final (outcome, _, _) = await ask(
          translator((_) => throw AgentFailure(code)),
        );
        expect(outcome.failure, code);
        expect(outcome.answer, isNull);
        expect(outcome.modelCalls, 1);
        expect(outcome.translationCalls, 1);
      });
    }

    for (final (name, reply, code) in [
      ('a provider failure', null, 'translation_failed'),
      (
        'an unparseable reply',
        'Sure! It means invoice.',
        'translation_unparseable',
      ),
    ]) {
      test('$name falls back to the original query', () async {
        final (outcome, run, outputs) = await ask(
          translator((_) {
            if (reply == null) throw StateError('provider down');
            return text(reply);
          }),
        );
        expect(outcome.failure, isNull);
        expect(outcome.answer!.status, AnswerStatus.notFound);
        expect(outcome.translationCalls, 1);
        expect(
          run.trace.firstWhere((e) => e['operation'] == 'translate_query'),
          {
            'operation': 'translate_query',
            'status': 'error',
            'code': code,
            'fallback': 'original_query',
          },
        );
        expect((outputs.last! as Map)['translation_note'], isNotNull);
      });
    }

    Future<List<Object?>> requestedLanguages(List<SourceInput> extra) async {
      for (final source in extra) {
        await store.ingest(source);
      }
      final requests = <ModelRequest>[];
      await ask(
        translator((r) {
          requests.add(r);
          return text('{"ar":"فاتورة الشحن"}');
        }),
      );
      return [
        for (final r in requests)
          (jsonDecode(r.messages.last.text) as Map)['languages'],
      ];
    }

    SourceInput configured(String id, List<String> languages, {int n = 1}) =>
        SourceInput(
          eventId: 'e-$id',
          sourceId: id,
          revision: 1,
          kind: SourceKind.transcript,
          content: [
            for (var i = 0; i < n; i++) '[00:${10 + i}:00] Ana: Note $i.',
          ].join('\n'),
          recordedAt: DateTime.utc(2026, 10, 6),
          ingestedAt: DateTime.utc(2026, 10, 6),
          finalized: true,
          configuredLanguages: languages,
        );

    test(
      'a recording configured for several languages adds each one',
      () async {
        // Two recordings configured for French and English: fr and en each
        // count twice more than ar, and three languages fit the cap.
        expect(
          await requestedLanguages([
            configured('fr-en-1', ['fr', 'en']),
            configured('fr-en-2', ['fr', 'en']),
          ]),
          [
            ['en', 'fr', 'ar'],
          ],
        );
      },
    );

    test(
      'at most three targets however many languages are configured',
      () async {
        expect(
          await requestedLanguages([
            configured('many', [
              'de',
              'es',
              'fr',
              'it',
              'ja',
              'ko',
              'nl',
              'pl',
              'pt',
              'ru',
              'sv',
              'tr',
              'uk',
              'zh',
              'hi',
              'id',
            ]),
            configured('fr-only', ['fr']),
          ]),
          // fr counts twice, every other language once; ties go by name.
          [
            ['fr', 'ar', 'de'],
          ],
        );
      },
    );

    test('an archive of unknown languages makes no translation call', () async {
      await store.deleteSource('src-en', operationId: 'drop-en');
      await store.deleteSource('src-ar', operationId: 'drop-ar');
      // Arabic script alone says nothing about the language.
      await store.ingest(
        SourceInput(
          eventId: 'e-u',
          sourceId: 'src-unknown',
          revision: 1,
          kind: SourceKind.transcript,
          content: _arabicMeeting,
          recordedAt: DateTime.utc(2026, 10, 5),
          ingestedAt: DateTime.utc(2026, 10, 5),
          finalized: true,
        ),
      );
      expect(await store.archiveLanguages(), isEmpty);
      final (outcome, run, _) = await ask(
        translator((_) => throw StateError('no call expected')),
      );
      expect(outcome.failure, isNull);
      expect(outcome.translationCalls, 0);
      expect(run.trace.firstWhere((e) => e['operation'] == 'translate_query'), {
        'operation': 'translate_query',
        'status': 'skipped',
        'code': 'one_language',
      });
    });

    test('a single-language archive makes no translation call', () async {
      await store.deleteSource('src-en', operationId: 'drop-en');
      var calls = 0;
      final (outcome, run, _) = await ask(
        translator((_) {
          calls++;
          return text('{"en":"shipping invoice"}');
        }),
      );
      expect(outcome.failure, isNull);
      expect(calls, 0);
      expect(outcome.translationCalls, 0);
      expect(run.trace.firstWhere((e) => e['operation'] == 'translate_query'), {
        'operation': 'translate_query',
        'status': 'skipped',
        'code': 'one_language',
      });
    });

    AssistantAgent<dynamic> agentWith(
      ModelResponse Function(ModelRequest) fn,
      QueryTranslator translator, {
      SemanticScores? semantic,
    }) {
      final model = ai.defineModel(
        name: 'agent${n++}',
        fn: (r, _) async => fn(r),
      );
      return AssistantAgent(
        ai: ai,
        model: model,
        semanticLocality: ModelLocality.synthetic,
        semanticScores: semantic,
        queryTranslator: translator,
        capabilities: ModelCapabilities(
          modelName: model.name,
          locality: ModelLocality.synthetic,
          toolCalling: true,
          maxContextCharacters: 60000,
        ),
      );
    }

    test('a translation whose encoding fails is dropped, not fatal', () async {
      final run = await AnswerRun.start(store, runId: 'r${n++}');
      final outcome =
          await agentWith(
            searcher,
            translator(
              (_) => text('{"ar":"فاتورة الشحن","en":"shipping invoice"}'),
            ),
            semantic: (q) async {
              if (q != 'shipping invoice') throw StateError('encoder down');
              return {};
            },
          ).answer(
            run: run,
            question: 'What was the shipping invoice number?',
            budget: RequestBudget(maxModelCalls: 6),
            allowedLocalities: {ModelLocality.synthetic},
          );
      expect(outcome.failure, isNull);
      // Only the English query was searched, so nothing Arabic was found.
      expect(outcome.answer!.status, AnswerStatus.notFound);
      expect(run.trace.where((e) => e['status'] == 'dropped_wording'), [
        {
          'operation': 'translate_query',
          'status': 'dropped_wording',
          'code': 'encoding_failed',
          'error': 'StateError',
        },
      ]);
    });

    test('a repeated query sees a language that arrived after it', () async {
      await store.deleteSource('src-en', operationId: 'drop-en');
      final requests = <ModelRequest>[];
      final run = await AnswerRun.start(store, runId: 'r${n++}');
      late String cite;
      final outcome =
          await agentWith(
            (r) {
              final outputs = toolOutputs(r);
              // The same query twice.
              if (outputs.length < 2) {
                return toolCall('agp_search', {'query': 'invoice'});
              }
              final passages = (outputs.last! as Map)['passages'] as List;
              if (passages.isEmpty) {
                return answer('Not found.', status: 'not_found');
              }
              cite = (passages.first as Map)['cite'] as String;
              return answer('Facture 47.', citations: [cite]);
            },
            translator((r) {
              requests.add(r);
              return text('{"fr":"facture","ar":"فاتورة"}');
            }),
            semantic: (q) async {
              // A French recording arrives after the first search.
              if (await store.readSource('src-fr') == null) {
                await store.ingest(
                  SourceInput(
                    eventId: 'e-fr',
                    sourceId: 'src-fr',
                    revision: 1,
                    kind: SourceKind.transcript,
                    content: '[00:00:03] Lucie: La facture 47 est arrivée.',
                    recordedAt: DateTime.utc(2026, 10, 7),
                    ingestedAt: DateTime.utc(2026, 10, 7),
                    finalized: true,
                    configuredLanguages: ['fr'],
                  ),
                );
              }
              return {};
            },
          ).answer(
            run: run,
            question: 'Invoice?',
            budget: RequestBudget(maxModelCalls: 6),
            allowedLocalities: {ModelLocality.synthetic},
          );
      expect(outcome.failure, isNull);
      expect(requests, hasLength(1));
      expect(outcome.answer!.status, AnswerStatus.answered);
      expect(outcome.answer!.sources.single.sourceId, 'src-fr');
    });

    test('targets are read from the archive for each query', () async {
      await store.deleteSource('src-en', operationId: 'drop-en');
      final requests = <ModelRequest>[];
      final run = await AnswerRun.start(store, runId: 'r${n++}');
      final outcome =
          await agentWith(
            (r) {
              final outputs = toolOutputs(r);
              if (outputs.isEmpty) {
                return toolCall('agp_search', {'query': 'shipping invoice'});
              }
              if (outputs.length == 1) {
                return toolCall('agp_search', {'query': 'invoice number'});
              }
              return answer('Not found.', status: 'not_found');
            },
            translator((r) async {
              requests.add(r);
              return text('{"ar":"رقم الفاتورة"}');
            }),
            semantic: (q) async {
              // The archive gains an English recording during the turn.
              if (q == 'invoice number') return {};
              await store.ingest(
                SourceInput(
                  eventId: 'e-late',
                  sourceId: 'src-late',
                  revision: 1,
                  kind: SourceKind.transcript,
                  content: '[00:00:03] Rami: The crates leave on Monday.',
                  recordedAt: DateTime.utc(2026, 10, 7),
                  ingestedAt: DateTime.utc(2026, 10, 7),
                  finalized: true,
                  language: 'en',
                ),
              );
              return {};
            },
          ).answer(
            run: run,
            question: 'Invoice?',
            budget: RequestBudget(maxModelCalls: 6),
            allowedLocalities: {ModelLocality.synthetic},
          );
      expect(outcome.failure, isNull);
      // The first query saw one language; the second saw two.
      expect(
        run.trace
            .where((e) => e['operation'] == 'translate_query')
            .map((e) => e['status']),
        ['skipped', 'ok'],
      );
      expect(requests, hasLength(1));
    });

    test(
      'a remote translator is refused when only this machine is allowed',
      () async {
        var calls = 0;
        final run = await AnswerRun.start(store, runId: 'r${n++}');
        final outcome =
            await agentWith(
              searcher,
              translator((_) {
                calls++;
                return text('{"ar":"فاتورة الشحن"}');
              }, locality: ModelLocality.remote),
            ).answer(
              run: run,
              question: 'What was the shipping invoice number?',
              budget: RequestBudget(maxModelCalls: 6),
              allowedLocalities: {ModelLocality.synthetic},
            );
        expect(outcome.failure, isNull);
        expect(calls, 0);
        expect(outcome.translationCalls, 0);
        expect(
          run.trace.firstWhere((e) => e['operation'] == 'translate_query'),
          {
            'operation': 'translate_query',
            'status': 'skipped',
            'code': 'locality',
          },
        );
      },
    );

    test('a translation timeout falls back to the original query', () async {
      final never = Completer<ModelResponse>();
      final (outcome, run, _) = await ask(
        translator(
          (_) => never.future,
          timeout: const Duration(milliseconds: 50),
        ),
      );
      expect(outcome.failure, isNull);
      expect(outcome.answer!.status, AnswerStatus.notFound);
      expect(
        run.trace.firstWhere(
          (e) => e['operation'] == 'translate_query',
        )['code'],
        'translation_timeout',
      );
    });

    test('exact searches and an exhausted budget skip translation', () async {
      var calls = 0;
      final tr = translator((_) {
        calls++;
        return text('{"ar":"فاتورة الشحن"}');
      });
      final model = ai.defineModel(
        name: 'agent${n++}',
        fn: (r, _) async {
          final outputs = toolOutputs(r);
          if (outputs.isEmpty) {
            return toolCall('agp_search', {
              'query': 'shipping invoice',
              'exact': true,
            });
          }
          if (outputs.length == 1) {
            return toolCall('agp_search', {'query': 'invoice'});
          }
          return answer('Not found.', status: 'not_found');
        },
      );
      final run = await AnswerRun.start(store, runId: 'r${n++}');
      final outcome =
          await AssistantAgent(
            ai: ai,
            model: model,
            queryTranslator: tr,
            capabilities: ModelCapabilities(
              modelName: model.name,
              locality: ModelLocality.synthetic,
              toolCalling: true,
              maxContextCharacters: 60000,
            ),
          ).answer(
            run: run,
            question: 'Invoice?',
            budget: RequestBudget(maxModelCalls: 6, maxTranslationCalls: 0),
            allowedLocalities: {ModelLocality.synthetic},
          );
      expect(outcome.failure, isNull);
      expect(calls, 0);
      expect(outcome.translationCalls, 0);
      expect(run.trace.where((e) => e['operation'] == 'translate_query'), [
        {'operation': 'translate_query', 'status': 'skipped', 'code': 'budget'},
      ]);
    });

    test(
      'a turn cancelled during translation is cancelled, not answered',
      () async {
        final cancel = CancellationController();
        final model = ai.defineModel(
          name: 'agent${n++}',
          fn: (r, _) async => searcher(r),
        );
        final outcome =
            await AssistantAgent(
              ai: ai,
              model: model,
              queryTranslator: translator((_) {
                cancel.cancel();
                return Completer<ModelResponse>().future;
              }),
              capabilities: ModelCapabilities(
                modelName: model.name,
                locality: ModelLocality.synthetic,
                toolCalling: true,
                maxContextCharacters: 60000,
              ),
            ).answer(
              run: await AnswerRun.start(store, runId: 'r${n++}'),
              question: 'What was the shipping invoice number?',
              budget: RequestBudget(maxModelCalls: 6),
              allowedLocalities: {ModelLocality.synthetic},
              cancel: cancel.token,
            );
        expect(outcome.failure, 'cancelled');
      },
    );
  });
}
