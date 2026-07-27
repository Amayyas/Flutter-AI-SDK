import 'package:flutter_ai_sdk/flutter_ai_sdk.dart';
import 'package:test/test.dart';

void main() {
  group('LimitedMemory', () {
    test('evicts the oldest conversation once over capacity', () async {
      final memory = LimitedMemory(
        delegate: InMemoryMemory(),
        maxConversations: 2,
      );
      final first = Conversation()..addUserMessage('1');
      final second = Conversation()..addUserMessage('2');
      final third = Conversation()..addUserMessage('3');

      await memory.saveConversation(first);
      await memory.saveConversation(second);
      await memory.saveConversation(third);

      expect(await memory.loadConversation(first.id), isNull);
      expect(await memory.loadConversation(second.id), isNotNull);
      expect(await memory.loadConversation(third.id), isNotNull);
    });

    test('loading a conversation marks it as recently used', () async {
      final memory = LimitedMemory(
        delegate: InMemoryMemory(),
        maxConversations: 2,
      );
      final first = Conversation()..addUserMessage('1');
      final second = Conversation()..addUserMessage('2');
      await memory.saveConversation(first);
      await memory.saveConversation(second);

      // Touch `first` so it becomes the most recently used entry.
      await memory.loadConversation(first.id);

      final third = Conversation()..addUserMessage('3');
      await memory.saveConversation(third);

      // `second` is now the least recently used and should be evicted.
      expect(await memory.loadConversation(second.id), isNull);
      expect(await memory.loadConversation(first.id), isNotNull);
      expect(await memory.loadConversation(third.id), isNotNull);
    });

    test('re-saving an existing conversation does not evict it', () async {
      final memory = LimitedMemory(
        delegate: InMemoryMemory(),
        maxConversations: 2,
      );
      final first = Conversation()..addUserMessage('1');
      final second = Conversation()..addUserMessage('2');
      await memory.saveConversation(first);
      await memory.saveConversation(second);

      // Re-saving `first` should not count as a new, third entry.
      await memory.saveConversation(first);

      expect(await memory.loadConversation(first.id), isNotNull);
      expect(await memory.loadConversation(second.id), isNotNull);
    });

    test('delegates listConversationIds, listSummaries and clearAll', () async {
      final delegate = InMemoryMemory();
      final memory = LimitedMemory(delegate: delegate);
      final conversation = Conversation()..addUserMessage('Hi');
      await memory.saveConversation(conversation);

      expect(await memory.listConversationIds(), [conversation.id]);
      expect((await memory.listSummaries()).single.id, conversation.id);

      await memory.clearAll();
      expect(await delegate.listConversationIds(), isEmpty);
    });

    test('deleteConversation removes it from tracking and the delegate',
        () async {
      final memory = LimitedMemory(delegate: InMemoryMemory());
      final conversation = Conversation()..addUserMessage('Hi');
      await memory.saveConversation(conversation);

      final deleted = await memory.deleteConversation(conversation.id);

      expect(deleted, isTrue);
      expect(await memory.loadConversation(conversation.id), isNull);
    });
  });
}
