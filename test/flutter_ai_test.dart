import 'package:flutter_ai_sdk/flutter_ai_sdk.dart';
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';

class MockProvider extends Mock implements BaseProvider {}

class MockEmbeddingProvider extends Mock
    implements BaseProvider, EmbeddingProvider {}

class MockBatchProvider extends Mock implements BaseProvider, BatchProvider {}

AIResponse response(String text) => AIResponse(
      id: 'resp_1',
      content: [TextContent(text)],
      finishReason: FinishReason.stop,
    );

void main() {
  late MockProvider provider;
  late FlutterAI ai;

  setUpAll(() {
    registerFallbackValue(<Message>[]);
    registerFallbackValue(const EmbeddingRequest(input: []));
    registerFallbackValue(<BatchRequest>[]);
  });

  setUp(() {
    provider = MockProvider();
    ai = FlutterAI(
      provider: AIProvider.openai,
      config: const AIConfig(apiKey: 'key'),
      customProvider: provider,
    );
  });

  group('chat', () {
    test('sends context messages and records the exchange', () async {
      when(() => provider.chat(any()))
          .thenAnswer((_) async => response('Pong'));

      final result = await ai.chat('Ping');

      expect(result.text, 'Pong');
      expect(ai.history, hasLength(2));
      expect(ai.history.first.role, MessageRole.user);
      expect(ai.history.first.text, 'Ping');
      expect(ai.history.last.role, MessageRole.assistant);
      expect(ai.history.last.text, 'Pong');
    });

    test('leaves context untouched when addToContext is false', () async {
      when(() => provider.chat(any()))
          .thenAnswer((_) async => response('Pong'));

      await ai.chat('Ping', addToContext: false);

      expect(ai.history, isEmpty);
    });

    test('accumulates history across turns', () async {
      when(() => provider.chat(any()))
          .thenAnswer((_) async => response('Pong'));

      await ai.chat('One');
      await ai.chat('Two');

      final sent = verify(() => provider.chat(captureAny())).captured;
      final secondCall = sent.last as List<Message>;
      // Second request carries the full history.
      expect(
        secondCall.map((m) => m.text),
        containsAll(['One', 'Pong', 'Two']),
      );
    });
  });

  group('chatWithContent', () {
    test('wraps content in a user message', () async {
      when(() => provider.chat(any()))
          .thenAnswer((_) async => response('A cat.'));

      await ai.chatWithContent(const [
        TextContent('Describe this'),
        ImageContent.fromUrl('https://example.com/a.png'),
      ]);

      final sent = verify(() => provider.chat(captureAny())).captured.single
          as List<Message>;
      final userMessage = sent.single;
      expect(userMessage.role, MessageRole.user);
      expect(userMessage.content, hasLength(2));
    });
  });

  group('streamChat', () {
    test('yields chunks and records accumulated text', () async {
      when(() => provider.streamChat(any())).thenAnswer(
        (_) => Stream.fromIterable(const [
          StreamChunk.start(),
          StreamChunk.delta('Hel'),
          StreamChunk.delta('lo'),
          StreamChunk.done(finishReason: FinishReason.stop),
        ]),
      );

      final chunks = await ai.streamChat('Hi').toList();

      expect(chunks, hasLength(4));
      expect(ai.history.last.role, MessageRole.assistant);
      expect(ai.history.last.text, 'Hello');
    });
  });

  group('submitToolResult', () {
    test('adds the tool result to context before calling the provider',
        () async {
      when(() => provider.chat(any()))
          .thenAnswer((_) async => response('It is sunny.'));

      await ai.submitToolResult(
        toolCallId: 'call_1',
        name: 'get_weather',
        result: {'condition': 'sunny'},
      );

      final sent = verify(() => provider.chat(captureAny())).captured.single
          as List<Message>;
      expect(sent.any((m) => m.role == MessageRole.tool), isTrue);
    });
  });

  group('memory persistence', () {
    test('attachMemory auto-saves on every turn', () async {
      final memory = InMemoryMemory();
      when(() => provider.chat(any()))
          .thenAnswer((_) async => response('Pong'));

      await ai.attachMemory(memory);
      await ai.chat('Ping');
      // Auto-save runs fire-and-forget off the context update stream.
      await Future<void>.delayed(const Duration(milliseconds: 10));

      final loaded = await memory.loadConversation(ai.conversation.id);
      expect(loaded?.length, 2);
    });

    test('detachMemory stops auto-saving', () async {
      final memory = InMemoryMemory();
      when(() => provider.chat(any()))
          .thenAnswer((_) async => response('Pong'));
      await ai.attachMemory(memory);

      await ai.detachMemory();
      await ai.chat('Ping');
      await Future<void>.delayed(const Duration(milliseconds: 10));

      final loaded = await memory.loadConversation(ai.conversation.id);
      expect(loaded?.length, 0);
    });

    test('saveConversation persists once without attaching', () async {
      final memory = InMemoryMemory();
      when(() => provider.chat(any()))
          .thenAnswer((_) async => response('Pong'));
      await ai.chat('Ping');

      await ai.saveConversation(memory);

      final loaded = await memory.loadConversation(ai.conversation.id);
      expect(loaded?.length, 2);
    });

    test('loadConversation replaces the current conversation', () async {
      final memory = InMemoryMemory();
      final saved = Conversation(title: 'Restored')
        ..addUserMessage('From before');
      await memory.saveConversation(saved);

      final result = await ai.loadConversation(memory, saved.id);

      expect(result, isTrue);
      expect(ai.conversation.id, saved.id);
      expect(ai.history, hasLength(1));
    });

    test('loadConversation returns false for an unknown id', () async {
      final memory = InMemoryMemory();

      expect(await ai.loadConversation(memory, 'missing'), isFalse);
    });
  });

  group('context management', () {
    test('clearContext empties the history', () async {
      when(() => provider.chat(any()))
          .thenAnswer((_) async => response('Pong'));
      await ai.chat('Ping');

      ai.clearContext();

      expect(ai.history, isEmpty);
    });

    test('exposes provider type and config', () {
      expect(ai.provider, AIProvider.openai);
      expect(ai.config.apiKey, 'key');
    });
  });

  group('countTokens', () {
    test('delegates to the provider with context and extra message', () async {
      when(() => provider.chat(any())).thenAnswer((_) async => response('Hi'));
      when(() => provider.countTokens(any())).thenAnswer((_) async => 42);
      await ai.chat('Hello');

      final tokens = await ai.countTokens(message: 'Follow-up');

      expect(tokens, 42);
      final sent = verify(() => provider.countTokens(captureAny()))
          .captured
          .single as List<Message>;
      // context (user + assistant) + appended message
      expect(sent, hasLength(3));
      expect(sent.last.text, 'Follow-up');
    });
  });

  group('embed', () {
    test('throws AIFeatureNotSupportedError when unsupported', () async {
      expect(
        () => ai.embed('Hello'),
        throwsA(isA<AIFeatureNotSupportedError>()),
      );
    });

    test('embed returns a single vector via the EmbeddingProvider', () async {
      final embeddingProvider = MockEmbeddingProvider();
      final embeddingAi = FlutterAI(
        provider: AIProvider.openai,
        config: const AIConfig(apiKey: 'key'),
        customProvider: embeddingProvider,
      );
      when(() => embeddingProvider.embed(any())).thenAnswer(
        (_) async => const EmbeddingResponse(
          embeddings: [
            [0.1, 0.2],
          ],
        ),
      );

      final vector = await embeddingAi.embed('Hello', model: 'custom-model');

      expect(vector, [0.1, 0.2]);
      final request = verify(() => embeddingProvider.embed(captureAny()))
          .captured
          .single as EmbeddingRequest;
      expect(request.input, ['Hello']);
      expect(request.model, 'custom-model');
    });

    test('embedBatch returns one vector per input', () async {
      final embeddingProvider = MockEmbeddingProvider();
      final embeddingAi = FlutterAI(
        provider: AIProvider.openai,
        config: const AIConfig(apiKey: 'key'),
        customProvider: embeddingProvider,
      );
      when(() => embeddingProvider.embed(any())).thenAnswer(
        (_) async => const EmbeddingResponse(
          embeddings: [
            [0.1, 0.2],
            [0.3, 0.4],
          ],
        ),
      );

      final vectors = await embeddingAi.embedBatch(['a', 'b']);

      expect(vectors, [
        [0.1, 0.2],
        [0.3, 0.4],
      ]);
      final request = verify(() => embeddingProvider.embed(captureAny()))
          .captured
          .single as EmbeddingRequest;
      expect(request.input, ['a', 'b']);
    });
  });

  group('batch', () {
    test('submitBatch throws AIFeatureNotSupportedError when unsupported',
        () async {
      expect(
        () => ai.submitBatch([
          BatchRequest(
            customId: 'q1',
            messages: [Message.user('Hi')],
            config: const AIConfig(apiKey: 'key'),
          ),
        ]),
        throwsA(isA<AIFeatureNotSupportedError>()),
      );
    });

    test('getBatchStatus throws AIFeatureNotSupportedError when unsupported',
        () async {
      expect(
        () => ai.getBatchStatus('batch_1'),
        throwsA(isA<AIFeatureNotSupportedError>()),
      );
    });

    test('submitBatch delegates to the BatchProvider', () async {
      final batchProvider = MockBatchProvider();
      final batchAi = FlutterAI(
        provider: AIProvider.openai,
        config: const AIConfig(apiKey: 'key'),
        customProvider: batchProvider,
      );
      when(() => batchProvider.submitBatch(any())).thenAnswer(
        (_) async =>
            const BatchJob(id: 'batch_1', status: BatchStatus.validating),
      );

      final job = await batchAi.submitBatch([
        BatchRequest(
          customId: 'q1',
          messages: [Message.user('Hi')],
          config: const AIConfig(apiKey: 'key'),
        ),
      ]);

      expect(job.id, 'batch_1');
      final requests = verify(() => batchProvider.submitBatch(captureAny()))
          .captured
          .single as List<BatchRequest>;
      expect(requests.single.customId, 'q1');
    });

    test('getBatchResults delegates to the BatchProvider', () async {
      final batchProvider = MockBatchProvider();
      final batchAi = FlutterAI(
        provider: AIProvider.openai,
        config: const AIConfig(apiKey: 'key'),
        customProvider: batchProvider,
      );
      when(() => batchProvider.getBatchResults('batch_1')).thenAnswer(
        (_) async => const [
          BatchResult(customId: 'q1', error: 'boom'),
        ],
      );

      final results = await batchAi.getBatchResults('batch_1');

      expect(results.single.customId, 'q1');
      expect(results.single.isSuccess, isFalse);
    });

    test('waitForBatchCompletion polls until terminal', () async {
      final batchProvider = MockBatchProvider();
      final batchAi = FlutterAI(
        provider: AIProvider.openai,
        config: const AIConfig(apiKey: 'key'),
        customProvider: batchProvider,
      );
      var call = 0;
      when(() => batchProvider.getBatchStatus('batch_1')).thenAnswer((_) async {
        call++;
        return BatchJob(
          id: 'batch_1',
          status: call < 2 ? BatchStatus.inProgress : BatchStatus.completed,
        );
      });

      final jobs = await batchAi
          .waitForBatchCompletion(
            'batch_1',
            initialInterval: Duration.zero,
          )
          .toList();

      expect(jobs, hasLength(2));
      expect(jobs.last.status, BatchStatus.completed);
    });
  });

  group('capabilities', () {
    test('hasCapability delegates to the provider', () {
      when(() => provider.hasCapability(ModelCapability.vision))
          .thenReturn(true);

      expect(ai.hasCapability(ModelCapability.vision), isTrue);
      verify(() => provider.hasCapability(ModelCapability.vision)).called(1);
    });
  });

  test('dispose releases the provider', () {
    when(() => provider.dispose()).thenReturn(null);

    ai.dispose();

    verify(() => provider.dispose()).called(1);
  });

  test('creates built-in providers when no custom provider is given', () {
    final instance = FlutterAI(
      provider: AIProvider.anthropic,
      config: const AIConfig(apiKey: 'key'),
    );

    expect(instance.provider, AIProvider.anthropic);
    instance.dispose();
  });
}
