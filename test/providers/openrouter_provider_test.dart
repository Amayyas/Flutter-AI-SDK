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

Map<String, dynamic> openRouterResponse({
  Map<String, dynamic>? message,
  String finishReason = 'stop',
}) =>
    {
      'id': 'chatcmpl-123',
      'model': 'openrouter/auto',
      'created': 1751500000,
      'choices': [
        {
          'message': message ?? {'role': 'assistant', 'content': 'Hello!'},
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

  OpenRouterProvider buildProvider(AIConfig config) =>
      OpenRouterProvider(config, client: client);

  void stubPost([Map<String, dynamic>? data]) {
    when(
      () => client.post(
        any(),
        body: any(named: 'body'),
        headers: any(named: 'headers'),
      ),
    ).thenAnswer((_) async => jsonResponse(data ?? openRouterResponse()));
  }

  group('OpenRouterProvider metadata', () {
    test('exposes provider type, default model and capabilities', () {
      final provider = buildProvider(const AIConfig(apiKey: 'key'));

      expect(provider.providerType, AIProvider.openrouter);
      expect(provider.defaultModel, DefaultModels.openrouter);
      expect(provider.hasCapability(ModelCapability.text), isTrue);
      expect(provider.hasCapability(ModelCapability.tools), isTrue);
      expect(provider.hasCapability(ModelCapability.jsonMode), isTrue);
      expect(provider.hasCapability(ModelCapability.streaming), isTrue);
      expect(provider.hasCapability(ModelCapability.systemPrompt), isTrue);
      // Vision isn't guaranteed across all routed models.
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
    test('targets the OpenRouter chat completions endpoint', () async {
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
      expect(url, 'https://openrouter.ai/api/v1/chat/completions');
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
      expect(body['model'], 'openrouter/auto');
    });

    test('forwards app attribution headers via config.headers', () async {
      stubPost();
      final provider = buildProvider(
        const AIConfig(
          apiKey: 'key',
          headers: {
            'HTTP-Referer': 'https://example.com',
            'X-OpenRouter-Title': 'My App',
          },
        ),
      );
      await provider.chat([Message.user('Hi')]);

      // The attribution headers are set on the underlying Dio client at
      // construction time (see AIHttpClient), not per-request; this test
      // only asserts the provider doesn't reject or strip them.
      expect(provider.config.headers?['HTTP-Referer'], 'https://example.com');
    });
  });

  group('response parsing', () {
    test('parses text content and tags the OpenRouter provider', () async {
      stubPost();
      final provider = buildProvider(const AIConfig(apiKey: 'key'));
      final response = await provider.chat([Message.user('Hi')]);

      expect(response.text, 'Hello!');
      expect(response.model, 'openrouter/auto');
      expect(response.provider, AIProvider.openrouter);
      expect(response.finishReason, FinishReason.stop);
    });

    test('parses tool calls', () async {
      stubPost(
        openRouterResponse(
          message: {
            'role': 'assistant',
            'content': null,
            'tool_calls': [
              {
                'id': 'call_1',
                'type': 'function',
                'function': {
                  'name': 'get_weather',
                  'arguments': '{"city":"Paris"}',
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
      expect(call.arguments, {'city': 'Paris'});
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
                'delta': {'content': 'Hel'},
              },
            ],
          }),
          sse({
            'choices': [
              {
                'delta': {'content': 'lo'},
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
      expect(text, 'Hello');
      expect(chunks.last.isDone, isTrue);
      expect(chunks.last.finishReason, FinishReason.stop);
    });
  });

  test('dispose releases the HTTP client', () {
    buildProvider(const AIConfig(apiKey: 'key')).dispose();

    verify(() => client.dispose()).called(1);
  });
}
