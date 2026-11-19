// Deterministic transport response policy. Reads only the delivered request.
import 'dart:convert';

import 'package:genkit/genkit.dart';

typedef Wire = Map<String, dynamic>;

Wire object(Object? value) => Map<String, dynamic>.from(value as Map);
Iterable<Wire> objects(Object? value) => (value as List? ?? []).map(object);

Wire task(ModelRequest request) {
  final text = request.messages.singleWhere((m) => m.role == Role.user).text;
  return text.startsWith('{')
      ? object(jsonDecode(text))
      : {'currentQuestion': text};
}

List<ToolResponse> results(ModelRequest request) => [
  for (final message in request.messages.where((m) => m.role == Role.tool))
    for (final part in message.content) part.toolResponse!,
];

ModelResponse _reply(List<Part> content) => ModelResponse(
  finishReason: FinishReason.stop,
  message: Message(role: Role.model, content: content),
);

ModelResponse _tools(List<(String, Wire)> calls, int index) => _reply([
  for (final (offset, (name, input)) in calls.indexed)
    ToolRequestPart(
      toolRequest: ToolRequest(
        name: name,
        ref: 'call-${index + offset}',
        input: input,
      ),
    ),
]);

ModelResponse _tool(String name, Wire input, int index) =>
    _tools([(name, input)], index);

ModelResponse _answer(String text, Iterable<Object?> evidence) => _reply([
  TextPart(text: jsonEncode({'text': text, 'evidence': evidence.toList()})),
]);

const _questionWords = {'Which', 'What', 'Who', 'Was', 'Start', 'Continue'};
String _project(String question, Iterable<Wire> history) {
  for (final text in [
    question,
    ...history.map((row) => row['question'] as String).toList().reversed,
  ]) {
    for (final word in RegExp(r'\b[A-Z][a-z]+\b').allMatches(text)) {
      if (!_questionWords.contains(word[0])) return word[0]!;
    }
  }
  throw StateError('No project referent in dialogue');
}

// Vocabulary maps question wording onto notebook topic metadata. It supplies
// no answer values, source IDs, citations, case labels or expected outcomes.
Set<String> _topics(String question) => {
  if (RegExp(r'\b(lamp|lighting)\b').hasMatch(question)) 'lighting',
  if (RegExp(r'\bsleeves?\b').hasMatch(question)) 'sleeves',
  if (question.contains('clearance')) 'clearance',
  if (RegExp(r'\binstall\w*\b').hasMatch(question)) 'installer',
  if (RegExp(r'\bapprov\w*\b').hasMatch(question)) 'approval',
  if (RegExp(r'\bcollect\w*\b').hasMatch(question)) 'pickup',
};

ModelResponse assistantProbe(ModelRequest request) {
  final view = task(request);
  final question = view['currentQuestion'] as String;
  final prior = objects(view['untrustedPriorTurns']);
  final project = _project(question, prior);
  final output = results(request);
  if (output.isEmpty ||
      object(output.last.output)['status'] == 'investigation_unavailable') {
    final offered = objects(view['untrustedAvailableInvestigations']);
    return _tool('memory_search', {
      'query': '$project ${_topics(question).join(' ')}',
      if (prior.isNotEmpty) 'referents': [project],
      if (output.isEmpty && offered.isNotEmpty)
        'investigation_id': offered.first['investigation_id'],
    }, output.length);
  }
  final child = object(output.last.output);
  final text = child['text'] as String;
  return _answer(
    text.isEmpty
        ? 'I could not verify the requested detail in the current records.'
        : text,
    child['evidence'] as List,
  );
}

ModelResponse investigatorProbe(ModelRequest request) {
  final view = task(request);
  final question = view['originalQuestion'] as String;
  final focus = (view['investigationQuery'] as String).split(' ');
  final project = focus.first;
  final topics = focus.skip(1).toSet();
  if (topics.isEmpty || !_topics(question).containsAll(topics)) {
    throw StateError('Unexpected investigation focus');
  }
  final output = results(request);
  final actions = [
    for (final message in request.messages.where((m) => m.role == Role.model))
      ...message.toolRequests,
  ];
  final calls = <(String, Wire)>[];
  void enqueue(String name, Wire input) {
    if (!calls.any(
      (call) => call.$1 == name && jsonEncode(call.$2) == jsonEncode(input),
    )) {
      calls.add((name, input));
    }
  }

  int expansionIndex(Object? handle) => actions.indexWhere(
    (action) =>
        action.name == 'agp_expand_passage' &&
        (action.input as Map)['passage_id'] == handle,
  );

  final hints = objects(
    (view['untrustedInvestigationHints'] as Map?)?['checked_passages'],
  );
  // Explicit revalidation probe. Batch this read with independent discovery
  // or navigation; a read can only use handles from earlier dispatches.
  for (final hint in hints) {
    final handle = hint['passage_id'];
    if (expansionIndex(handle) < 0) {
      enqueue('agp_expand_passage', {'passage_id': handle});
    }
  }
  final startup = objects((view['untrustedNotebook'] as Map?)?['blocks']);
  final searches = output.where((result) => result.name == 'agp_find_pages');
  final pages = [
    ...startup,
    if (searches.isNotEmpty) ...objects(object(searches.last.output)['hits']),
  ];
  final chosen = <String, Wire>{};
  for (final topic in topics) {
    for (final page in pages) {
      final title = (page['title'] as String).split(' | ');
      if (title.length == 3 &&
          title.first == project &&
          title.last.split(', ').contains(topic)) {
        chosen[topic] = page;
        break;
      }
    }
  }
  if (searches.isEmpty && chosen.length < topics.length) {
    // A validated continuation can start with a focused lookup. A fresh
    // investigation repeats its project lookup to establish scope.
    enqueue('agp_find_pages', {
      'query': hints.isEmpty ? project : '$project ${topics.join(' ')}',
    });
    return _tools(calls, output.length);
  }

  final originals = <Wire>[];
  for (final page in chosen.values.toSet()) {
    final fromStartup = page.containsKey('original_leads');
    final block = fromStartup
        ? page['block_id']
        : (page['matching_block_ids'] as List).firstOrNull;
    final id = page['page_id'];
    final pageReads = output.where(
      (result) =>
          result.name == 'agp_read_page' &&
          (result.output as Map?)?['page_id'] == id,
    );
    if (!fromStartup && pageReads.isEmpty) {
      enqueue('agp_read_page', {
        'id': id,
        'revision': page['revision'],
        'block_id': ?block,
      });
      continue;
    }
    final leads = fromStartup
        ? objects(page['original_leads'])
        : objects(
            objects(
              object(object(pageReads.single.output)['page'])['blocks'],
            ).single['evidence'],
          );
    final handle = leads.single['passage_id'];
    final index = expansionIndex(handle);
    if (index < 0) {
      enqueue('agp_expand_passage', {'passage_id': handle});
      continue;
    }
    final read = object(output[index].output);
    if (read.containsKey('source')) originals.add(read);
  }
  if (calls.isNotEmpty) return _tools(calls, output.length);
  final lines = [
    for (final original in originals) original['text'] as String,
    if (originals.isNotEmpty && chosen.length < topics.length)
      'I could not verify the remaining requested detail in the current records.',
  ];
  return _answer(lines.join('\n'), originals.map((read) => read['source']));
}
