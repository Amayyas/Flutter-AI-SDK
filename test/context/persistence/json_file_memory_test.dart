@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_ai_sdk/flutter_ai_sdk.dart';
import 'package:test/test.dart';

void main() {
  late Directory tempDir;
  late JsonFileMemory memory;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('json_file_memory_test');
    memory = JsonFileMemory(directoryPath: '${tempDir.path}/conversations');
  });

  tearDown(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('creates the storage directory on first save', () async {
    expect(Directory('${tempDir.path}/conversations').existsSync(), isFalse);

    await memory.saveConversation(Conversation()..addUserMessage('Hi'));

    expect(Directory('${tempDir.path}/conversations').existsSync(), isTrue);
  });

  test('saves and loads a conversation as one JSON file per id', () async {
    final conversation = Conversation(title: 'Notes')
      ..addUserMessage('Remember this');

    await memory.saveConversation(conversation);

    expect(
      File('${tempDir.path}/conversations/${conversation.id}.json')
          .existsSync(),
      isTrue,
    );
    final loaded = await memory.loadConversation(conversation.id);
    expect(loaded?.title, 'Notes');
    expect(loaded?.messages.single.text, 'Remember this');
  });

  test('loadConversation returns null when the directory does not exist',
      () async {
    expect(await memory.loadConversation('missing'), isNull);
  });

  test('loadConversation returns null for an unknown id', () async {
    await memory.saveConversation(Conversation()..addUserMessage('Hi'));

    expect(await memory.loadConversation('missing'), isNull);
  });

  test('deleteConversation removes the file and reports success', () async {
    final conversation = Conversation()..addUserMessage('Hi');
    await memory.saveConversation(conversation);

    final deleted = await memory.deleteConversation(conversation.id);

    expect(deleted, isTrue);
    expect(await memory.loadConversation(conversation.id), isNull);
  });

  test('deleteConversation returns false for an unknown id', () async {
    expect(await memory.deleteConversation('missing'), isFalse);
  });

  test('listConversationIds and listSummaries reflect stored files', () async {
    final a = Conversation(title: 'A')..addUserMessage('1');
    final b = Conversation(title: 'B')..addUserMessage('2');
    await memory.saveConversation(a);
    await memory.saveConversation(b);

    final ids = await memory.listConversationIds();
    final summaries = await memory.listSummaries();

    expect(ids, containsAll([a.id, b.id]));
    expect(summaries.map((s) => s.title), containsAll(['A', 'B']));
  });

  test('listConversationIds and listSummaries are empty before any save',
      () async {
    expect(await memory.listConversationIds(), isEmpty);
    expect(await memory.listSummaries(), isEmpty);
  });

  test('clearAll deletes every stored conversation file', () async {
    await memory.saveConversation(Conversation()..addUserMessage('A'));
    await memory.saveConversation(Conversation()..addUserMessage('B'));

    await memory.clearAll();

    expect(await memory.listConversationIds(), isEmpty);
  });

  test('round-trips a conversation with multimodal content', () async {
    final conversation = Conversation()
      ..addMessage(
        Message.user([
          const TextContent('See attached'),
          const DocumentContent.fromBase64(
            'aGVsbG8=',
            mimeType: 'application/pdf',
            name: 'report.pdf',
          ),
        ]),
      );

    await memory.saveConversation(conversation);
    final loaded = await memory.loadConversation(conversation.id);

    final doc = loaded!.messages.single.content.last as DocumentContent;
    expect(doc.data, 'aGVsbG8=');
    expect(doc.name, 'report.pdf');
  });
}
