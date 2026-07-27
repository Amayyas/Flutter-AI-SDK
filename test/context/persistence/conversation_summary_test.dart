import 'package:flutter_ai_sdk/flutter_ai_sdk.dart';
import 'package:test/test.dart';

void main() {
  group('ConversationSummary.fromConversation', () {
    test('captures id, title, message count and timestamps', () {
      final conversation = Conversation(title: 'Trip planning')
        ..addUserMessage('Where should I go?')
        ..addAssistantMessage('How about Kyoto?');

      final summary = ConversationSummary.fromConversation(conversation);

      expect(summary.id, conversation.id);
      expect(summary.title, 'Trip planning');
      expect(summary.messageCount, 2);
      expect(summary.createdAt, conversation.createdAt);
      expect(summary.updatedAt, conversation.updatedAt);
    });

    test('two summaries of the same conversation are equal', () {
      final conversation = Conversation()..addUserMessage('Hi');

      final a = ConversationSummary.fromConversation(conversation);
      final b = ConversationSummary.fromConversation(conversation);

      expect(a, b);
    });
  });
}
