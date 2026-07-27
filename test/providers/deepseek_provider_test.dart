import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_ai_sdk/flutter_ai_sdk.dart';
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';

class MockAIHttpClient extends Mock implements AIHttpClient {}

/// Formats an event as an SSE data line.
String sse(Map<String, dynamic> event) => 'data: ${jsonEncode(event)}';

Response<dynamic> jsonResponse(Map<String, dynamic> data) => Response<dynamic>(
      requestOptions: RequestOptions(),
      data: data,
      statusCode: 200,
    );

Map<String, dynamic> deepSeekResponse({
  Map<String, dynamic>? message,
  String finishReason = 'stop',
}) =>
    {
      'id': 'chatcmpl-123',
      'model': 'deepseek-v4-flash',
      'created': 1751500000,
      'choices': [
        {
          'message': message ?? {'role': 'assistant', 'content': 'Ni hao!'},
          'finish_reason': finishReason,
        },
      ],
      'usage': {'prompt_tokens': 10, 'completion_tokens': 5},
    };

void main() {
  late MockAIHttpClient client;

  setUpAll(() {
    registerFallbackValue(<String, dynamic>{});
  });

  setUp(() {
    client = MockAIHttpClient();
  });

  DeepSeekProvider buildProvider(AIConfig config) =>
      DeepSeekProvider(config, client: client);

  void stubPost([Map<String, dynamic>? data]) {
    when(
      () => client.post(
        any(),
        body: any(named: 'body'),
        headers: any(named: 'headers'),
      ),
    ).thenAnswer((_) async => jsonResponse(data ?? deepSeekResponse()));
  }

  /// Runs a chat and returns the captured request body.
  Future<Map<String, dynamic>> capturedBody(
    AIConfig config, {
    List<Message>? messages,
  }) async {
    stubPost();
    final provider = buildProvider(config);
    await provider.chat(messages ?? [Message.user('Hi')]);
    final captured = verify(
      () => client.post(
        any(),
        body: captureAny(named: 'body'),
        headers: any(named: 'headers'),
      ),
    ).captured;
    return captured.single as Map<String, dynamic>;
  }

  group('DeepSeekProvider metadata', () {
    test('exposes provider type, default model and capabilities', () {
      final provider = buildProvider(const AIConfig(apiKey: 'key'));

      expect(provider.providerType, AIProvider.deepseek);
      expect(provider.defaultModel, DefaultModels.deepseek);
      expect(provider.hasCapability(ModelCapability.text), isTrue);
      expect(provider.hasCapability(ModelCapability.tools), isTrue);
      expect(provider.hasCapability(ModelCapability.jsonMode), isTrue);
      expect(provider.hasCapability(ModelCapability.streaming), isTrue);
      expect(provider.hasCapability(ModelCapability.systemPrompt), isTrue);
      expect(provider.hasCapability(ModelCapability.thinking), isTrue);
      // DeepSeek doesn't support vision.
      expect(provider.hasCapability(ModelCapability.vision), isFalse);
    });

    test('chat throws when API key is empty', () {
      final provider = buildProvider(const AIConfig(apiKey: ''));

      expect(
        () => provider.chat([Message.user('Hi')]),
        throwsA(isA<ArgumentError>()),
      );
    });
  });

  group('request building', () {
    test('targets the DeepSeek chat completions endpoint without /v1',
        () async {
      stubPost();
      final provider = buildProvider(const AIConfig(apiKey: 'key'));
      await provider.chat([Message.user('Hi')]);

      final url = verify(
        () => client.post(
          captureAny(),
          body: any(named: 'body'),
          headers: any(named: 'headers'),
        ),
      ).captured.single;
      expect(url, 'https://api.deepseek.com/chat/completions');
    });

    test('honours a custom base URL', () async {
      stubPost();
      final provider = buildProvider(
        const AIConfig(apiKey: 'key', baseUrl: 'https://proxy.example.com'),
      );
      await provider.chat([Message.user('Hi')]);

      final url = verify(
        () => client.post(
          captureAny(),
          body: any(named: 'body'),
          headers: any(named: 'headers'),
        ),
      ).captured.single;
      expect(url, 'https://proxy.example.com/chat/completions');
    });

    test('uses the default model when none is configured', () async {
      stubPost();
      final provider = buildProvider(const AIConfig(apiKey: 'key'));
      await provider.chat([Message.user('Hi')]);

      final body = verify(
        () => client.post(
          any(),
          body: captureAny(named: 'body'),
          headers: any(named: 'headers'),
        ),
      ).captured.single as Map<String, dynamic>;
      expect(body['model'], 'deepseek-v4-flash');
    });
  });

  group('response parsing', () {
    test('parses text content and tags the DeepSeek provider', () async {
      stubPost();
      final provider = buildProvider(const AIConfig(apiKey: 'key'));
      final response = await provider.chat([Message.user('Hi')]);

      expect(response.text, 'Ni hao!');
      expect(response.model, 'deepseek-v4-flash');
      expect(response.provider, AIProvider.deepseek);
      expect(response.finishReason, FinishReason.stop);
    });

    test('parses tool calls', () async {
      stubPost(
        deepSeekResponse(
          message: {
            'role': 'assistant',
            'content': null,
            'tool_calls': [
              {
                'id': 'call_1',
                'type': 'function',
                'function': {
                  'name': 'get_weather',
                  'arguments': '{"city":"Beijing"}',
                },
              },
            ],
          },
          finishReason: 'tool_calls',
        ),
      );
      final provider = buildProvider(const AIConfig(apiKey: 'key'));
      final response = await provider.chat([Message.user('Weather?')]);

      expect(response.hasToolCalls, isTrue);
      final call = response.toolCalls!.single;
      expect(call.name, 'get_weather');
      expect(call.arguments, {'city': 'Beijing'});
    });

    test('maps reasoning_content into ThinkingContent', () async {
      stubPost(
        deepSeekResponse(
          message: {
            'role': 'assistant',
            'content': 'The answer is 4.',
            'reasoning_content': '2 + 2 = 4',
          },
        ),
      );
      final provider = buildProvider(const AIConfig(apiKey: 'key'));
      final response = await provider.chat([Message.user('2+2?')]);

      expect(response.text, 'The answer is 4.');
      expect(response.thinking, '2 + 2 = 4');
      expect(response.hasThinking, isTrue);
    });
  });

  group('thinking', () {
    test('sends thinking: enabled only when ThinkingConfig is set', () async {
      stubPost();
      final provider = buildProvider(
        const AIConfig(apiKey: 'key', thinking: ThinkingConfig()),
      );
      await provider.chat([Message.user('Hi')]);

      final body = verify(
        () => client.post(
          any(),
          body: captureAny(named: 'body'),
          headers: any(named: 'headers'),
        ),
      ).captured.single as Map<String, dynamic>;
      expect(body['thinking'], {'type': 'enabled'});
    });

    test('omits thinking field when ThinkingConfig is not set', () async {
      final body = await capturedBody(const AIConfig(apiKey: 'key'));

      expect(body.containsKey('thinking'), isFalse);
    });

    test('emits thinking deltas separately from text deltas', () async {
      when(
        () => client.postStream(
          any(),
          body: any(named: 'body'),
          headers: any(named: 'headers'),
        ),
      ).thenAnswer(
        (_) => Stream.fromIterable([
          sse({
            'choices': [
              {
                'delta': {'reasoning_content': 'Thinking...'},
              },
            ],
          }),
          sse({
            'choices': [
              {
                'delta': {'content': 'Answer.'},
              },
            ],
          }),
          sse({
            'choices': [
              {'delta': <String, dynamic>{}, 'finish_reason': 'stop'},
            ],
          }),
          'data: [DONE]',
        ]),
      );
      final provider = buildProvider(
        const AIConfig(apiKey: 'key', thinking: ThinkingConfig()),
      );
      final chunks = await provider.streamChat([Message.user('Hi')]).toList();

      final thinkingText =
          chunks.where((c) => c.isThinkingDelta).map((c) => c.delta).join();
      final text = chunks.where((c) => c.isDelta).map((c) => c.delta).join();
      expect(thinkingText, 'Thinking...');
      expect(text, 'Answer.');
    });
  });

  group('streaming', () {
    test('emits start, deltas and a final done chunk', () async {
      when(
        () => client.postStream(
          any(),
          body: any(named: 'body'),
          headers: any(named: 'headers'),
        ),
      ).thenAnswer(
        (_) => Stream.fromIterable([
          sse({
            'choices': [
              {
                'delta': {'content': 'Ni'},
              },
            ],
          }),
          sse({
            'choices': [
              {'delta': <String, dynamic>{}, 'finish_reason': 'stop'},
            ],
          }),
          'data: [DONE]',
        ]),
      );
      final provider = buildProvider(const AIConfig(apiKey: 'key'));
      final chunks = await provider.streamChat([Message.user('Hi')]).toList();

      expect(chunks.first.isStart, isTrue);
      final text = chunks.where((c) => c.isDelta).map((c) => c.delta).join();
      expect(text, 'Ni');
      expect(chunks.last.isDone, isTrue);
      expect(chunks.last.finishReason, FinishReason.stop);
    });
  });

  test('dispose releases the HTTP client', () {
    buildProvider(const AIConfig(apiKey: 'key')).dispose();

    verify(() => client.dispose()).called(1);
  });
}
