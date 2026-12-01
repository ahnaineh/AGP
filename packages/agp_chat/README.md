# agp_chat

Stores chat turns, run status, bookmarks, and tool receipts in a durable SQLite journal. `ChatStore` manages the journal, `WriterToken` fences writes, and `ChatEvent` and `RunRecord` describe persisted events and runs. `ChatContextAssembler` and the compaction types help hosts assemble a bounded model prompt.

```dart
import 'package:agp_chat/agp_chat.dart';

Future<void> main() async {
  final chat = ChatStore.inMemory();
  try {
    final writer = await chat.acquireWriter('desktop');
    await chat.recoverInterrupted(writer);
    await chat.createConversation(
      writer,
      conversationId: 'chat-1',
      branchId: 'main',
      title: 'Meeting questions',
    );
    print((await chat.branchHead('main')).version);
  } finally {
    await chat.close();
  }
}
```

From this directory, run `dart pub get --enforce-lockfile` and `dart test`.
