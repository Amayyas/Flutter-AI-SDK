import 'package:flutter_ai_sdk/flutter_ai_sdk.dart';
import 'package:test/test.dart';

void main() {
  group('ContextManager', () {
    late ContextManager contextManager;

    setUp(() {
      contextManager = ContextManager(
        maxTokens: 4000,
        reservedTokens: 500,
        systemPrompt: 'You are a helpful assistant.',
      );
    });

    tearDown(() {
      contextManager.dispose();
    });

    test('creates with default parameters', () {
      final cm = ContextManager();

      expect(cm.maxTokens, 8000);
      expect(cm.reservedTokens, 1000);
      expect(cm.systemPrompt, isNull);

      cm.dispose();
    });

    test('creates with custom parameters', () {
      expect(contextManager.maxTokens, 4000);
      expect(contextManager.reservedTokens, 500);
      expect(contextManager.systemPrompt, 'You are a helpful assistant.');
    });

    test('addMessage adds to conversation', () {
      contextManager.addMessage(Message.user('Hello'));

      expect(contextManager.conversation.length, 1);
      expect(contextManager.conversation.messages.first.text, 'Hello');
    });

    test('addUserMessage and addAssistantMessage work', () {
      contextManager
        ..addUserMessage('Hello')
        ..addAssistantMessage('Hi there!');

      expect(contextManager.conversation.length, 2);
    });

    test('estimatedTokens calculates token estimate', () {
      contextManager.addMessage(Message.user('Hello world'));

      final tokens = contextManager.estimatedTokens;

      // Basic estimation: ~4 characters per token
      expect(tokens, greaterThan(0));
    });

    test('availableTokens returns remaining tokens', () {
      final initial = contextManager.availableTokens;

      contextManager.addMessage(Message.user('Hello world'));

      expect(contextManager.availableTokens, lessThan(initial));
    });

    test('clear clears conversation', () {
      contextManager
        ..addUserMessage('Hello')
        ..addAssistantMessage('Hi!')
        ..clear();

      expect(contextManager.conversation.isEmpty, isTrue);
    });

    test('messages includes system prompt', () {
      contextManager.addMessage(Message.user('Hello'));

      final messages = contextManager.messages;

      expect(messages.first.role, MessageRole.system);
      expect(messages.first.text, 'You are a helpful assistant.');
      expect(messages.length, 2);
    });

    test('messages works without system prompt', () {
      final cm = ContextManager()..addMessage(Message.user('Hello'));

      final messages = cm.messages;

      expect(messages.length, 1);
      expect(messages.first.role, MessageRole.user);

      cm.dispose();
    });

    group('truncation strategies', () {
      test('slidingWindow keeps recent messages', () {
        final cm = ContextManager(
          maxTokens: 100, // Low limit to force truncation
          reservedTokens: 0,
        );

        // Add many messages
        for (var i = 0; i < 10; i++) {
          cm.addMessage(Message.user('Message $i with some extra content'));
        }

        final messages = cm.messages;

        // Should have fewer messages due to truncation
        expect(messages.length, lessThan(10));

        cm.dispose();
      });

      test('summarize strategy is available', () {
        final cm = ContextManager(
          windowStrategy: WindowStrategy.summarize,
        );

        expect(cm.windowStrategy, WindowStrategy.summarize);

        cm.dispose();
      });

      test('truncateOldest strategy is available', () {
        final cm = ContextManager(
          windowStrategy: WindowStrategy.truncateOldest,
        );

        expect(cm.windowStrategy, WindowStrategy.truncateOldest);

        cm.dispose();
      });
    });

    group('stream updates', () {
      test('emits updates when messages are added', () async {
        final updates = <ContextUpdate>[];

        contextManager.updates.listen(updates.add);

        contextManager.addMessage(Message.user('Hello'));
        await Future<void>.delayed(const Duration(milliseconds: 10));

        expect(updates, isNotEmpty);
        expect(updates.last.type, ContextUpdateType.messageAdded);
      });

      test('emits updates when context is cleared', () async {
        final updates = <ContextUpdate>[];

        contextManager.updates.listen(updates.add);

        contextManager
          ..addMessage(Message.user('Hello'))
          ..clear();
        await Future<void>.delayed(const Duration(milliseconds: 10));

        expect(updates.any((u) => u.type == ContextUpdateType.cleared), isTrue);
      });
    });

    group('conversation management', () {
      test('conversation getter returns the conversation', () {
        contextManager
          ..addUserMessage('Hello')
          ..addAssistantMessage('Hi!');

        expect(contextManager.conversation.length, 2);
      });

      test('toJson returns JSON-serializable data', () {
        contextManager
          ..addUserMessage('Hello')
          ..addAssistantMessage('Hi!');

        final json = contextManager.conversation.toJson();

        expect(json.containsKey('id'), isTrue);
        expect(json.containsKey('messages'), isTrue);
        expect((json['messages'] as List).length, 2);
      });
    });

    group('memory persistence', () {
      test('attachMemory saves immediately and on every update', () async {
        final memory = InMemoryMemory();
        contextManager.addUserMessage('Before attaching');

        await contextManager.attachMemory(memory);
        expect(
          (await memory.loadConversation(contextManager.conversation.id))
              ?.length,
          1,
        );

        contextManager.addAssistantMessage('After attaching');
        await Future<void>.delayed(const Duration(milliseconds: 10));

        expect(
          (await memory.loadConversation(contextManager.conversation.id))
              ?.length,
          2,
        );
      });

      test('detachMemory stops auto-saving further updates', () async {
        final memory = InMemoryMemory();
        await contextManager.attachMemory(memory);
        await contextManager.detachMemory();

        contextManager.addUserMessage('Not saved');
        await Future<void>.delayed(const Duration(milliseconds: 10));

        final loaded =
            await memory.loadConversation(contextManager.conversation.id);
        expect(loaded?.length, 0);
      });

      test('attaching a new memory replaces the previous one', () async {
        final first = InMemoryMemory();
        final second = InMemoryMemory();
        await contextManager.attachMemory(first);

        await contextManager.attachMemory(second);
        contextManager.addUserMessage('Goes to second only');
        await Future<void>.delayed(const Duration(milliseconds: 10));

        final id = contextManager.conversation.id;
        expect((await first.loadConversation(id))?.length, 0);
        expect((await second.loadConversation(id))?.length, 1);
      });

      test('loadFromMemory replaces the current conversation', () async {
        final memory = InMemoryMemory();
        final saved = Conversation(title: 'Restored')
          ..addUserMessage('Hello from the past');
        await memory.saveConversation(saved);

        final result = await contextManager.loadFromMemory(memory, saved.id);

        expect(result, isTrue);
        expect(contextManager.conversation.id, saved.id);
        expect(contextManager.conversation.title, 'Restored');
      });

      test(
          'loadFromMemory returns false and keeps the current conversation '
          'for an unknown id', () async {
        final memory = InMemoryMemory();
        contextManager.addUserMessage('Keep me');

        final result = await contextManager.loadFromMemory(memory, 'missing');

        expect(result, isFalse);
        expect(contextManager.conversation.length, 1);
      });
    });
  });
}
