import 'dart:convert';
import 'dart:io';

import 'package:agp_agent/agp_agent.dart';
import 'package:agp_chat/agp_chat.dart';
import 'package:genkit/genkit.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

void main() {
  test(
    'the continuation request keeps unsaved facts the user stated about themselves',
    () async {
      final dir = Directory.systemTemp.createTempSync('agp-continuation-');
      final chat = ChatStore.open(File('${dir.path}/chat.db'));
      final journal = RequestJournal.create('${dir.path}/journal');
      final ai = Genkit(isDevEnv: false, promptDir: null);
      addTearDown(() async {
        await chat.close();
        journal.close();
        await ai.shutdown();
        dir.deleteSync(recursive: true);
      });
      final writer = await chat.acquireWriter('writer');
      await chat.createConversation(
        writer,
        conversationId: 'conversation',
        branchId: 'branch',
        title: 'Continuation',
      );
      for (var i = 1; i <= 4; i++) {
        await chat.submit(
          writer,
          branchId: 'branch',
          expectedVersion: (await chat.branchHead('branch')).version,
          submissionId: 's$i',
          runId: 'r$i',
          text: i == 1 ? 'I am vegetarian. Who owns the launch?' : 'Turn $i',
        );
        await chat.startRun(writer, 'r$i');
        if (i < 4) {
          await chat.completeText(writer, 'r$i', [
            'Answer $i',
          ], isCancelled: () => false);
        }
      }
      final bodies = <String>[];
      final client = MockClient((request) async {
        bodies.add(request.body);
        return http.Response(
          jsonEncode({
            'model': 'gpt-6.1-terra',
            'status': 'completed',
            'output': [
              {
                'type': 'message',
                'role': 'assistant',
                'status': 'completed',
                'content': [
                  {
                    'type': 'output_text',
                    'text': 'User is vegetarian (not known to be saved).',
                  },
                ],
              },
            ],
            'usage': {
              'input_tokens': 20,
              'output_tokens': 10,
              'total_tokens': 30,
            },
          }),
          200,
        );
      });
      addTearDown(client.close);
      final registration = LiveModelRegistration(
        ai: ai,
        provider: LiveProvider.openai,
        credential: ProviderCredential(LiveProvider.openai, 'TEST-SECRET'),
        journal: journal,
        modelName: 'gpt-6.1-terra',
        client: client,
        limits: const ProviderLimits(maxRequests: 1),
      );
      final context =
          await ChatContextAssembler(
            chat,
            decodeAnswer: HistoricalAnswer.new,
          ).assemble(
            writer: writer,
            branchId: 'branch',
            runId: 'r4',
            limits: ContextLimits(maxHistoryTurns: 2),
            compaction: ChatCompaction(
              maxInputBytes: 10000,
              maxSummaryBytes: 1800,
              summarize: (input, ensureCurrent) async {
                await ensureCurrent();
                return registration.summarizeChatContinuation(input);
              },
            ),
          );
      expect(context.continuation?.text, contains('not known to be saved'));
      final body = bodies.single;
      expect(body, contains('I am vegetarian.'));
      expect(
        body,
        contains(
          'Keep every lasting fact or preference the user stated about themselves',
        ),
      );
      expect(body, contains('not known to be saved'));
      expect(body, contains('agp_personal_save'));
    },
  );
}
