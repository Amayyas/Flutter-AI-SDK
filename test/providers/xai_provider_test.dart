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

Map<String, dynamic> xaiResponse({
  Map<String, dynamic>? message,
  String finishReason = 'stop',
}) =>
    {
      'id': 'chatcmpl-123',
      'model': 'grok-4.5',
      'created': 1751500000,
      'choices': [
        {
          'message': message ?? {'role': 'assistant', 'content': 'Howdy!'},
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

  XAIProvider buildProvider(AIConfig config) =>
      XAIProvider(config, client: client);

  void stubPost([Map<String, dynamic>? data]) {
    when(
      () => client.post(
        any(),
        body: any(named: 'body'),
        headers: any(named: 'headers'),
      ),
    ).thenAnswer((_) async => jsonResponse(data ?? xaiResponse()));
  }

  group('XAIProvider metadata', () {
    test('exposes provider type, default model and capabilities', () {
      final provider = buildProvider(const AIConfig(apiKey: 'key'));

      expect(provider.providerType, AIProvider.xai);
      expect(provider.defaultModel, DefaultModels.xai);
      expect(provider.hasCapability(ModelCapability.text), isTrue);
      expect(provider.hasCapability(ModelCapability.vision), isTrue);
      expect(provider.hasCapability(ModelCapability.tools), isTrue);
      expect(provider.hasCapability(ModelCapability.jsonMode), isTrue);
      expect(provider.hasCapability(ModelCapability.streaming), isTrue);
      expect(provider.hasCapability(ModelCapability.systemPrompt), isTrue);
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
    test('targets the xAI chat completions endpoint', () async {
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
      expect(url, 'https://api.x.ai/v1/chat/completions');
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
      expect(body['model'], 'grok-4.5');
    });
  });

  group('response parsing', () {
    test('parses text content and tags the xAI provider', () async {
      stubPost();
      final provider = buildProvider(const AIConfig(apiKey: 'key'));
      final response = await provider.chat([Message.user('Hi')]);

      expect(response.text, 'Howdy!');
      expect(response.model, 'grok-4.5');
      expect(response.provider, AIProvider.xai);
      expect(response.finishReason, FinishReason.stop);
    });

    test('parses tool calls', () async {
      stubPost(
        xaiResponse(
          message: {
            'role': 'assistant',
            'content': null,
            'tool_calls': [
              {
                'id': 'call_1',
                'type': 'function',
                'function': {
                  'name': 'get_weather',
                  'arguments': '{"city":"Austin"}',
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
      expect(call.arguments, {'city': 'Austin'});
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
                'delta': {'content': 'Hi'},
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
      expect(text, 'Hi');
      expect(chunks.last.isDone, isTrue);
      expect(chunks.last.finishReason, FinishReason.stop);
    });
  });

  test('dispose releases the HTTP client', () {
    buildProvider(const AIConfig(apiKey: 'key')).dispose();

    verify(() => client.dispose()).called(1);
  });
}
