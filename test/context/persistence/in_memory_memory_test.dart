import 'package:flutter_ai_sdk/flutter_ai_sdk.dart';
import 'package:test/test.dart';

void main() {
  late InMemoryMemory memory;

  setUp(() {
    memory = InMemoryMemory();
  });

  group('save and load', () {
    test('loadConversation returns null for an unknown id', () async {
      expect(await memory.loadConversation('missing'), isNull);
    });

    test('saves and loads a conversation by id', () async {
      final conversation = Conversation(title: 'Trip planning')
        ..addUserMessage('Where should I go?');

      await memory.saveConversation(conversation);
      final loaded = await memory.loadConversation(conversation.id);

      expect(loaded?.id, conversation.id);
      expect(loaded?.title, 'Trip planning');
      expect(loaded?.messages.single.text, 'Where should I go?');
    });

    test('a saved conversation is a snapshot, unaffected by later mutation',
        () async {
      final conversation = Conversation()..addUserMessage('First');
      await memory.saveConversation(conversation);

      // Mutate the original after saving — the snapshot must not change.
      conversation.addUserMessage('Second');

      final loaded = await memory.loadConversation(conversation.id);
      expect(loaded?.length, 1);
    });

    test('saving again overwrites the previous snapshot', () async {
      final conversation = Conversation()..addUserMessage('First');
      await memory.saveConversation(conversation);

      conversation.addUserMessage('Second');
      await memory.saveConversation(conversation);

      final loaded = await memory.loadConversation(conversation.id);
      expect(loaded?.length, 2);
    });
  });

  group('deleteConversation', () {
    test('returns true and removes an existing conversation', () async {
      final conversation = Conversation()..addUserMessage('Hi');
      await memory.saveConversation(conversation);

      final deleted = await memory.deleteConversation(conversation.id);

      expect(deleted, isTrue);
      expect(await memory.loadConversation(conversation.id), isNull);
    });

    test('returns false for an unknown id', () async {
      expect(await memory.deleteConversation('missing'), isFalse);
    });
  });

  group('listConversationIds and listSummaries', () {
    test('lists stored conversation ids', () async {
      final a = Conversation()..addUserMessage('A');
      final b = Conversation()..addUserMessage('B');
      await memory.saveConversation(a);
      await memory.saveConversation(b);

      final ids = await memory.listConversationIds();

      expect(ids, containsAll([a.id, b.id]));
    });

    test('lists summaries most recently updated first', () async {
      final older = Conversation(title: 'Older')..addUserMessage('Hi');
      await memory.saveConversation(older);
      await Future<void>.delayed(const Duration(milliseconds: 5));
      final newer = Conversation(title: 'Newer')..addUserMessage('Hi');
      await memory.saveConversation(newer);

      final summaries = await memory.listSummaries();

      expect(summaries, hasLength(2));
      expect(summaries.first.id, newer.id);
      expect(summaries.first.title, 'Newer');
      expect(summaries.last.id, older.id);
    });
  });

  group('clearAll', () {
    test('removes every stored conversation', () async {
      await memory.saveConversation(Conversation()..addUserMessage('A'));
      await memory.saveConversation(Conversation()..addUserMessage('B'));

      await memory.clearAll();

      expect(await memory.listConversationIds(), isEmpty);
      expect(memory.length, 0);
    });
  });

  test('conversations getter exposes all stored conversations', () async {
    await memory.saveConversation(Conversation()..addUserMessage('A'));
    await memory.saveConversation(Conversation()..addUserMessage('B'));

    expect(memory.conversations, hasLength(2));
  });
}
