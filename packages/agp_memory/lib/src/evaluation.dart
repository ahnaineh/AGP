import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'memory_store.dart';
import 'embedding_encoder.dart';
import 'memory_run.dart';
import 'models.dart';
import 'timestamps.dart';

Map<String, dynamic> _object(Object? value) =>
    Map<String, dynamic>.from(value as Map);
String _string(Object? value) {
  if (value is! String || value.trim().isEmpty) {
    throw FormatException('Expected nonempty string');
  }
  return value;
}

/// Validated scorer-owned fixture. Never pass this object to an answer adapter.
class ReplayFixture {
  ReplayFixture._(this._json, this.hash);
  final Map<String, dynamic> _json;
  Map<String, dynamic> get json => _object(jsonDecode(jsonEncode(_json)));
  final String hash;

  factory ReplayFixture.parse(String input) {
    final data = _object(jsonDecode(input));
    if (data['fixture_version'] != '0.1') {
      throw FormatException('Unsupported fixture version');
    }
    _string(data['id']);
    final meetings = <String>{};
    for (final raw in data['meetings'] as List) {
      final meeting = Meeting.fromJson(_object(raw));
      if (!meetings.add(meeting.id)) throw FormatException('Duplicate meeting');
    }
    final sources = <String, SourceInput>{};
    final revisions = <String>{};
    final declaredIdentities = <String, SourceInput>{};
    for (final raw in data['sources'] as List) {
      final source = SourceInput.fromJson(_object(raw));
      if (sources.containsKey(source.eventId) ||
          !revisions.add('${source.sourceId}:${source.revision}')) {
        throw FormatException('Duplicate source event/revision');
      }
      if (source.meetingId != null && !meetings.contains(source.meetingId)) {
        throw FormatException('Unknown meeting');
      }
      final declared = declaredIdentities[source.sourceId];
      if (declared != null &&
          (declared.kind != source.kind ||
              declared.meetingId != source.meetingId)) {
        throw FormatException('Conflicting source identity declarations');
      }
      declaredIdentities[source.sourceId] = source;
      sources[source.eventId] = source;
    }
    final checkpoints = <String, Set<String>>{};
    final visible = <String, int>{};
    final used = <String>{};
    final identities = <String, SourceInput>{};
    final tombstones = <String>{};
    DateTime clock = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    for (final raw in data['steps'] as List) {
      final step = _object(raw);
      final action = _string(step['action']);
      switch (action) {
        case 'ingest':
          final source = sources[_string(step['event_id'])];
          if (source == null) throw FormatException('Unknown event');
          if (tombstones.contains(source.sourceId)) {
            throw FormatException('Cannot ingest an unavailable source');
          }
          if (!used.add(source.eventId)) {
            throw FormatException('Repeated ingest step');
          }
          if (source.revision != (visible[source.sourceId] ?? 0) + 1) {
            throw FormatException('Invalid revision order');
          }
          final previousInput = identities[source.sourceId];
          if (previousInput != null &&
              (previousInput.kind != source.kind ||
                  previousInput.meetingId != source.meetingId ||
                  source.reason == null ||
                  source.reason!.trim().isEmpty)) {
            throw FormatException('Invalid source correction');
          }
          identities[source.sourceId] = source;
          for (final ref in source.replaces) {
            if (ref.sourceId != source.sourceId ||
                ref.revision != source.revision - 1) {
              throw FormatException('Unsupported replacement');
            }
            if (visible[ref.sourceId] != ref.revision) {
              throw FormatException('Replacement not visible');
            }
          }
          visible[source.sourceId] = source.revision;
          if (source.ingestedAt.isAfter(clock)) clock = source.ingestedAt;
        case 'checkpoint':
          final id = _string(step['id']);
          if (checkpoints.containsKey(id)) {
            throw FormatException('Duplicate checkpoint');
          }
          checkpoints[id] = {
            for (final e in visible.entries) '${e.key}:${e.value}',
          };
        case 'delete':
        case 'exclude':
          final id = _string(step['source_id']);
          // Eligibility and existence differ: excluded sources remain known
          // and can later be purged. Repeated lifecycle calls are store no-ops.
          if (!identities.containsKey(id)) {
            throw FormatException('Lifecycle source has not been ingested');
          }
          if (action == 'delete' &&
              step['purge'] != 'source_and_dependent_content') {
            throw FormatException('Unsupported purge scope');
          }
          visible.remove(id);
          tombstones.add(id);
        case 'advance_clock':
          final next = parseTimestamp(step['to']);
          if (next.isBefore(clock)) {
            throw FormatException('Clock cannot move backward');
          }
          clock = next;
        case 'background':
          _string(step['goal']);
          if (step['max_jobs'] is! int || (step['max_jobs'] as int) < 0) {
            throw FormatException('Invalid job budget');
          }
        case 'update':
          final request = _object(step['request']);
          _string(request['instruction']);
          for (final rawRef in request['source_refs'] as List) {
            final ref = SourceRef.fromJson(_object(rawRef));
            if (visible[ref.sourceId] != ref.revision) {
              throw FormatException('Update evidence not visible');
            }
          }
        default:
          throw FormatException('Unsupported replay action: $action');
      }
    }
    final questionIds = <String>{};
    for (final raw in data['questions'] as List) {
      final question = _object(raw);
      if (!questionIds.add(_string(question['id']))) {
        throw FormatException('Duplicate question');
      }
      _string(question['query']);
      final frontier = checkpoints[_string(question['checkpoint'])];
      if (frontier == null) throw FormatException('Unknown checkpoint');
      final scope = _object(question['scope']);
      if (scope.keys.any((key) => key != 'meeting_ids')) {
        throw FormatException('Unsupported replay scope');
      }
      for (final id in scope['meeting_ids'] as List? ?? []) {
        if (!meetings.contains(id)) {
          throw FormatException('Unknown scope meeting');
        }
      }
      final gold = _object(question['gold']);
      for (final key in ['required_propositions', 'forbidden_claims']) {
        for (final value in gold[key] as List) {
          _string(value);
        }
      }
      for (final group in gold['acceptable_evidence_groups'] as List) {
        if ((group as List).isEmpty) {
          throw FormatException('Empty evidence group');
        }
        final members = <(String, int)>{};
        for (final rawRef in group) {
          final ref = SourceRef.fromJson(_object(rawRef));
          if (!members.add((ref.sourceId, ref.revision))) {
            throw FormatException('Duplicate gold evidence member');
          }
          if (!frontier.contains('${ref.sourceId}:${ref.revision}')) {
            throw FormatException('Gold evidence unavailable at checkpoint');
          }
        }
      }
    }
    // Copy through JSON so caller mutation cannot alter the validated input.
    return ReplayFixture._(
      _object(jsonDecode(jsonEncode(data))),
      sha256.convert(utf8.encode(input)).toString(),
    );
  }
}

class ReplayAnswer {
  ReplayAnswer({this.text, List<SourceRef> citations = const []})
    : citations = List.unmodifiable(citations);
  final String? text;
  final List<SourceRef> citations;
}

typedef ReplayAdapter =
    Future<ReplayAnswer> Function(
      String query,
      Map<String, dynamic> scope,
      MemoryRun context,
    );

class ReplayResult {
  ReplayResult(this.json);
  final Map<String, dynamic> json;
  Map<String, dynamic> toJson() => json;
  String encode() => const JsonEncoder.withIndent('  ').convert(json);
  Future<void> export(File file) async {
    await file.parent.create(recursive: true);
    await file.writeAsString(encode());
  }
}

/// Isolated replay host. Inference is an explicit optional capability; semantic
/// synthesis and answer quality remain ungraded.
class ReplayRunner {
  ReplayRunner({required this.adapter, required this.adapterId, this.encoder}) {
    _string(adapterId);
  }
  final ReplayAdapter adapter;
  final String adapterId;

  /// Explicit evaluation capability; sees only currently eligible source text.
  /// Never receives fixture questions, gold labels or unreplayed events.
  final EmbeddingEncoder? encoder;

  Future<ReplayResult> run(
    ReplayFixture fixture, {
    Map<String, dynamic> config = const {},
    String engineRevision = 'unknown',
  }) async {
    if (config.keys.any(
      (key) => !{'max_calls', 'query_timeout_ms'}.contains(key),
    )) {
      throw ArgumentError('Unknown replay configuration key');
    }
    final timeoutMs = config['query_timeout_ms'] ?? 30000;
    if (timeoutMs is! int || timeoutMs < 1) {
      throw ArgumentError('query_timeout_ms must be positive');
    }
    final maxCalls = config['max_calls'] ?? 100;
    if (maxCalls is! int || maxCalls < 1) {
      throw ArgumentError('max_calls must be positive');
    }
    final resolvedConfig = {
      'max_calls': maxCalls,
      'query_timeout_ms': timeoutMs,
    };
    // Revalidate before opening or mutating storage, including caller mutations.
    final validated = ReplayFixture.parse(jsonEncode(fixture.json));
    final data = validated.json;
    var clock = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    final store = MemoryStore.inMemory(clock: () => clock);
    final receipts = <Map<String, dynamic>>[];
    final questions = <Map<String, dynamic>>[];
    final failures = <Map<String, dynamic>>[];
    final heads = <String, int>{};
    final started = DateTime.now().toUtc();
    final timer = Stopwatch()..start();
    try {
      final sources = {
        for (final raw in data['sources'] as List)
          _object(raw)['event_id']: SourceInput.fromJson(_object(raw)),
      };
      final sourceMeetings = <String, String?>{};
      final meetings = {
        for (final raw in data['meetings'] as List)
          _object(raw)['id']: Meeting.fromJson(_object(raw)),
      };
      var index = 0;
      for (final raw in data['steps'] as List) {
        final step = _object(raw);
        final action = step['action'];
        final watch = Stopwatch()..start();
        final receipt = <String, dynamic>{'step': index++, 'action': action};
        try {
          switch (action) {
            case 'ingest':
              final source = sources[step['event_id']]!;
              if (source.ingestedAt.isAfter(clock)) clock = source.ingestedAt;
              if (source.meetingId != null) {
                await store.putMeeting(meetings[source.meetingId]!);
              }
              receipt['commit'] = (await store.ingest(source)).toJson();
              heads[source.sourceId] = source.revision;
              sourceMeetings[source.sourceId] = source.meetingId;
            case 'delete':
            case 'exclude':
              final id = step['source_id'] as String;
              receipt['commit'] =
                  (action == 'delete'
                          ? await store.deleteSource(
                              id,
                              operationId:
                                  'replay_${fixture.hash}_lifecycle_$index',
                            )
                          : await store.excludeSource(
                              id,
                              operationId:
                                  'replay_${fixture.hash}_lifecycle_$index',
                            ))
                      .toJson();
              heads.remove(id);
              sourceMeetings.remove(id);
            case 'advance_clock':
              clock = parseTimestamp(step['to']);
            case 'background':
            case 'update':
              receipt['status'] = 'unsupported';
              receipt['reason'] =
                  'No synthesis/update provider configured; no jobs consumed or semantic changes fabricated.';
            case 'checkpoint':
              if (encoder != null) {
                final generation = 'replay_${step['id']}';
                IndexCoverage coverage;
                do {
                  coverage = await buildEmbeddingBatch(
                    store,
                    generation,
                    encoder!,
                  );
                } while (!coverage.complete);
                await store.activateEmbeddingGeneration(generation);
                receipt['embedding_coverage'] = (await store.embeddingCoverage(
                  generation,
                )).toJson();
              }
              receipt['checkpoint'] = step['id'];
              receipt['visible_frontier'] = Map<String, int>.from(heads);
              for (final rawQuestion in data['questions'] as List) {
                final question = _object(rawQuestion);
                if (question['checkpoint'] != step['id']) continue;
                final result = <String, dynamic>{
                  'id': question['id'],
                  'checkpoint': step['id'],
                  'semantic_status': 'ungraded',
                  'clock': clock.toIso8601String(),
                };
                final queryTimer = Stopwatch()..start();
                MemoryRun? gateway;
                try {
                  gateway = await MemoryRun.start(
                    store,
                    runId: 'replay_${question['id']}',
                    maxCalls: maxCalls,
                    readOnly: true,
                  );
                  final answer = await adapter(
                    question['query'] as String,
                    _object(jsonDecode(jsonEncode(question['scope']))),
                    gateway,
                  ).timeout(Duration(milliseconds: timeoutMs));
                  await gateway.finish();
                  final refs = {
                    for (final r in answer.citations)
                      '${r.sourceId}:${r.revision}:${r.historical}': r,
                  }.values.toList();
                  final completedRun = gateway;
                  final scopedMeetings =
                      _object(question['scope'])['meeting_ids'] as List?;
                  bool validCitation(SourceRef r) =>
                      heads[r.sourceId] == r.revision &&
                      !r.historical &&
                      completedRun.hasReadSource(r) &&
                      (scopedMeetings == null ||
                          scopedMeetings.contains(sourceMeetings[r.sourceId]));
                  final valid = refs.where(validCitation).length;
                  final keys = {
                    for (final r in refs)
                      if (validCitation(r)) '${r.sourceId}:${r.revision}',
                  };
                  final groups =
                      _object(question['gold'])['acceptable_evidence_groups']
                          as List;
                  final hits = groups
                      .where(
                        (group) => (group as List).every((rawRef) {
                          final r = SourceRef.fromJson(_object(rawRef));
                          return keys.contains('${r.sourceId}:${r.revision}');
                        }),
                      )
                      .length;
                  final recalls = groups.map((group) {
                    final members = (group as List)
                        .map((raw) => SourceRef.fromJson(_object(raw)))
                        .toList();
                    return members
                            .where(
                              (r) =>
                                  keys.contains('${r.sourceId}:${r.revision}'),
                            )
                            .length /
                        members.length;
                  }).toList();
                  result.addAll({
                    'status': 'completed',
                    'citations': refs.map((r) => r.toJson()).toList(),
                    'citation_count': refs.length,
                    'valid_citation_count': valid,
                    'citation_validity': refs.isEmpty
                        ? null
                        : valid / refs.length,
                    'evidence_group_count': groups.length,
                    'evidence_groups_recalled': hits,
                    'best_evidence_group_recall': recalls.isEmpty
                        ? null
                        : recalls.reduce((a, b) => a > b ? a : b),
                    'sufficient_evidence': groups.isEmpty ? null : hits > 0,
                    'trace': gateway.trace,
                  });
                  // Answer text is deliberately not persisted: later deletion must not
                  // leave source-bearing adapter output in the exported run history.
                } catch (error) {
                  result.addAll({
                    'status': 'failed',
                    'failure_category': error is TimeoutException
                        ? 'adapter_timeout'
                        : 'adapter_failure',
                    if (error is MemoryException) 'code': error.code,
                  });
                  failures.add({
                    'question': question['id'],
                    'category': error is TimeoutException
                        ? 'adapter_timeout'
                        : 'adapter_failure',
                    'type': error.runtimeType.toString(),
                  });
                }
                gateway?.cancel();
                result['trace'] = gateway?.trace ?? [];
                result['elapsed_us'] = queryTimer.elapsedMicroseconds;
                questions.add(result);
              }
          }
          receipt.putIfAbsent('status', () => 'completed');
        } catch (error) {
          receipt.addAll({
            'status': 'failed',
            'failure_category': 'replay_failure',
            'error_type': error.runtimeType.toString(),
          });
          failures.add({'step': index - 1, 'category': 'replay_failure'});
          // Continuing would measure a different source frontier than the fixture.
          receipts.add(receipt);
          break;
        }
        receipt.addAll({
          'clock': clock.toIso8601String(),
          'elapsed_us': watch.elapsedMicroseconds,
        });
        receipts.add(receipt);
      }
      final recordedQuestions = questions.map((q) => q['id']).toSet();
      for (final raw in data['questions'] as List) {
        final question = _object(raw);
        if (!recordedQuestions.contains(question['id'])) {
          questions.add({
            'id': question['id'],
            'checkpoint': question['checkpoint'],
            'status': 'failed',
            'failure_category': 'replay_aborted',
            'semantic_status': 'ungraded',
          });
          failures.add({
            'question': question['id'],
            'category': 'replay_aborted',
          });
        }
      }
      return ReplayResult({
        'manifest': {
          'fixture_id': data['id'],
          'fixture_hash': fixture.hash,
          'adapter_version': adapterId,
          'config': resolvedConfig,
          'config_hash': sha256
              .convert(utf8.encode(jsonEncode(resolvedConfig)))
              .toString(),
          'engine_revision': engineRevision,
          'scorer_version': 'deterministic-evidence-v1',
          'runtime': Platform.version,
          'operating_system': Platform.operatingSystem,
          'started_at': started.toIso8601String(),
          'ended_at': DateTime.now().toUtc().toIso8601String(),
          'runner_provider_calls': encoder == null ? 0 : 'encoder_managed',
          'embedding_profile': encoder?.profile.toJson(),
          'embedding_profile_id': encoder?.profile.id,
          'adapter_provider_calls': identical(adapter, lexicalReplayAdapter)
              ? 0
              : 'unknown',
          'semantic_grading': 'ungraded',
          'answer_text_retention': 'omitted',
        },
        'steps': receipts,
        'questions': questions,
        'failures': failures,
        'elapsed_us': timer.elapsedMicroseconds,
        'limitations': [
          'Evidence IDs and recall only; no claim support or temporal semantic grading.',
          'Background synthesis and update steps unsupported.',
          'No physical storage purge audit, model/provider evaluation, or external action evaluation.',
          'Historical citations are not supported by this current-source scorer.',
        ],
      });
    } finally {
      await store.close();
    }
  }
}

/// Literal token baseline. It retrieves originals; it does not synthesize answers.
Future<ReplayAnswer> lexicalReplayAdapter(
  String query,
  Map<String, dynamic> scope,
  MemoryRun context,
) async {
  if (scope.keys.any((key) => key != 'meeting_ids')) {
    throw UnsupportedError('Unsupported lexical baseline scope');
  }
  final meetings = (scope['meeting_ids'] as List?)?.cast<String>().toSet();
  const stop = {
    'what',
    'where',
    'when',
    'who',
    'why',
    'how',
    'did',
    'the',
    'is',
    'we',
    'our',
    'in',
    'at',
    'a',
    'an',
    'to',
    'of',
    'on',
    'and',
    'it',
    'you',
    'have',
    'do',
    'with',
    'from',
    'say',
    'was',
    'for',
  };
  final terms = RegExp(r"[a-z0-9]+(?:-[a-z0-9]+)*")
      .allMatches(query.toLowerCase())
      .map((m) => m[0]!)
      .where((t) => !stop.contains(t))
      .toSet();
  final sources = <String, SourceSnapshot>{};
  for (final term in terms.take(20)) {
    for (final source in await context.findSources(term, limit: 100)) {
      if (meetings == null || meetings.contains(source.input.meetingId)) {
        sources[source.input.sourceId] = source;
      }
    }
  }
  final ranked = sources.values.toList()
    ..sort((a, b) {
      int score(SourceSnapshot s) =>
          terms.where((t) => s.input.content.toLowerCase().contains(t)).length;
      final order = score(b).compareTo(score(a));
      return order != 0 ? order : a.input.sourceId.compareTo(b.input.sourceId);
    });
  return ReplayAnswer(
    citations: ranked
        .take(20)
        .map(
          (s) =>
              SourceRef(sourceId: s.input.sourceId, revision: s.input.revision),
        )
        .toList(),
  );
}

/// Same gateway and scorer as lexical replay. Encoder is supplied explicitly;
/// this adapter retrieves evidence only and does not synthesize an answer.
ReplayAdapter retrievalReplayAdapter({
  required RetrievalMode mode,
  EmbeddingEncoder? encoder,
  int limit = 20,
}) => (query, scope, context) async {
  if (scope.keys.any((key) => key != 'meeting_ids')) {
    throw UnsupportedError('Unsupported retrieval scope');
  }
  await context.checkpoint();
  final result = await context.retrieve(
    query,
    mode: mode,
    queryVector: mode == RetrievalMode.lexical
        ? null
        : await encoder?.encodeQuery(query),
    meetingIds: (scope['meeting_ids'] as List?)?.cast<String>().toSet(),
    limit: limit,
  );
  return ReplayAnswer(
    citations: [
      for (final hit in result.hits)
        SourceRef(
          sourceId: hit.source.input.sourceId,
          revision: hit.source.input.revision,
        ),
    ],
  );
};
