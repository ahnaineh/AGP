import 'dart:convert';

import 'package:agp_agent/agp_agent.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:genkit/genkit.dart';

import 'desktop_personal_memory.dart';

/// The caller supplies the canonical user event and the explicitly connected
/// generation adapter. A replay has no model or write side effects.
Future<List<PersonalMemoryEntry>> synthesizePersonalMemory({
  required DesktopPersonalMemory store,
  required ContextRequest source,
  PersonalMemoryAuthorization? authorization,
  required DateTime recordedAt,
  required SynthesisGenerate generate,
  required CancellationToken cancel,
  required Future<bool> Function() sourceIsLive,
  void Function(int)? onApplied,
}) async {
  if (!permitsPersonalMemoryLearning(source.text) ||
      cancel.isCancelled ||
      !await sourceIsLive() ||
      cancel.isCancelled ||
      !store.reserveSubmission(source.submissionId, source.text)) {
    return const [];
  }
  final revision = store.revision;
  authorization ??= store.resolveScope(source.text);
  final candidates = store.synthesisCandidates(
    source.text,
    authorization: authorization,
  );
  final response = await generate(
    ModelRequest(
      messages: [
        Message(
          role: Role.system,
          content: [TextPart(text: PersonalMemoryProposal.instructions)],
        ),
        Message(
          role: Role.user,
          content: [
            TextPart(
              text: jsonEncode({
                'userText': source.text,
                'existing': [
                  for (final entry in candidates)
                    {
                      ...entry.toContext(),
                      'key': entry.key,
                      'id': entry.id.toString(),
                      'status': entry.status.name,
                      'original_phrase': store
                          .sources(entry.id)
                          .firstOrNull
                          ?.quote,
                    },
                ],
              }),
            ),
          ],
        ),
      ],
    ),
    cancel: cancel,
  );
  if (cancel.isCancelled) return const [];
  final message = response.message;
  if (response.finishReason != FinishReason.stop ||
      message == null ||
      message.role != Role.model ||
      message.content.isEmpty ||
      message.content.any((part) => !part.isText)) {
    throw const FormatException();
  }
  final proposed = PersonalMemoryProposal.parse(
    message.text,
    userText: source.text,
    visibleIds: candidates.map((entry) => entry.id.toString()).toSet(),
    visibleTopicLabels: {
      for (final entry in candidates)
        if (entry.scope == PersonalMemoryScope.topic) entry.label,
    },
  );
  if (!await sourceIsLive() || cancel.isCancelled) return const [];
  final proposals = store.bindProposals(source.text, proposed, candidates);
  store.verifyProposalScopes(
    source.text,
    proposals,
    authorization: authorization,
  );
  final saved = store.apply(
    proposals,
    submissionId: source.submissionId,
    recordedAt: recordedAt,
    expectedRevision: revision,
  );
  onApplied?.call(store.revision);
  return saved;
}
