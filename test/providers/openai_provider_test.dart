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

Response<dynamic> textResponse(String data) => Response<dynamic>(
      requestOptions: RequestOptions(),
      data: data,
      statusCode: 200,
    );

Map<String, dynamic> openAIResponse({
  Map<String, dynamic>? message,
  String finishReason = 'stop',
  Map<String, dynamic>? usage,
  List<dynamic>? choices,
}) =>
    {
      'id': 'chatcmpl-123',
      'model': 'gpt-5.5',
      'created': 1751500000,
      'choices': choices ??
          [
            {
              'message': message ?? {'role': 'assistant', 'content': 'Hello!'},
              'finish_reason': finishReason,
            },
          ],
      'usage': usage ??
          {'prompt_tokens': 10, 'completion_tokens': 5, 'total_tokens': 15},
    };

void main() {
  late MockAIHttpClient client;

  setUpAll(() {
    registerFallbackValue(<String, dynamic>{});
    registerFallbackValue(FormData());
  });

  setUp(() {
    client = MockAIHttpClient();
  });

  OpenAIProvider buildProvider(AIConfig config) =>
      OpenAIProvider(config, client: client);

  void stubPost([Map<String, dynamic>? data]) {
    when(
      () => client.post(
        any(),
        body: any(named: 'body'),
        headers: any(named: 'headers'),
      ),
    ).thenAnswer((_) async => jsonResponse(data ?? openAIResponse()));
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

  group('OpenAIProvider metadata', () {
    test('exposes provider type, default model and capabilities', () {
      final provider = buildProvider(const AIConfig(apiKey: 'key'));

      expect(provider.providerType, AIProvider.openai);
      expect(provider.defaultModel, DefaultModels.openai);
      expect(provider.hasCapability(ModelCapability.tools), isTrue);
      expect(provider.hasCapability(ModelCapability.jsonMode), isTrue);
      expect(provider.hasCapability(ModelCapability.vision), isTrue);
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
    test('targets the chat completions endpoint', () async {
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
      expect(url, 'https://api.openai.com/v1/chat/completions');
    });

    test('uses default model when none is configured', () async {
      final body = await capturedBody(const AIConfig(apiKey: 'key'));

      expect(body['model'], DefaultModels.openai);
      expect(body['stream'], isFalse);
    });

    test('sends sampling and penalty parameters when set', () async {
      final body = await capturedBody(
        const AIConfig(
          apiKey: 'key',
          maxTokens: 512,
          temperature: 0.7,
          topP: 0.9,
          frequencyPenalty: 0.1,
          presencePenalty: 0.2,
          stopSequences: ['END'],
        ),
      );

      expect(body['max_tokens'], 512);
      expect(body['temperature'], 0.7);
      expect(body['top_p'], 0.9);
      expect(body['frequency_penalty'], 0.1);
      expect(body['presence_penalty'], 0.2);
      expect(body['stop'], ['END']);
    });

    test('omits optional parameters when unset', () async {
      final body = await capturedBody(const AIConfig(apiKey: 'key'));

      expect(body.containsKey('max_tokens'), isFalse);
      expect(body.containsKey('temperature'), isFalse);
      expect(body.containsKey('response_format'), isFalse);
      expect(body.containsKey('stream_options'), isFalse);
    });

    test('sends response_format when configured', () async {
      final body = await capturedBody(
        const AIConfig(apiKey: 'key', responseFormat: JsonResponseFormat()),
      );

      expect(
        (body['response_format'] as Map<String, dynamic>)['type'],
        'json_object',
      );
    });

    test('uses json_schema structured outputs when a schema is given',
        () async {
      const schema = {
        'type': 'object',
        'properties': {
          'name': {'type': 'string'},
        },
        'required': ['name'],
      };
      final body = await capturedBody(
        const AIConfig(
          apiKey: 'key',
          responseFormat: JsonResponseFormat(schema: schema, strict: true),
        ),
      );

      final format = body['response_format'] as Map<String, dynamic>;
      expect(format['type'], 'json_schema');
      final jsonSchema = format['json_schema'] as Map<String, dynamic>;
      expect(jsonSchema['name'], 'response');
      expect(jsonSchema['strict'], isTrue);
      expect(jsonSchema['schema'], schema);
    });

    test('formats tools in OpenAI format', () async {
      final tool = Tool(
        name: 'get_weather',
        description: 'Get the weather',
        parameters: ToolParameters(
          properties: {'city': ToolProperty.string(description: 'City')},
          required: const ['city'],
        ),
      );
      final body = await capturedBody(AIConfig(apiKey: 'key', tools: [tool]));

      final tools = body['tools'] as List<dynamic>;
      final first = tools.single as Map<String, dynamic>;
      expect(first['type'], 'function');
      final function = first['function'] as Map<String, dynamic>;
      expect(function['name'], 'get_weather');
    });
  });

  group('message formatting', () {
    test('formats text-only messages with string content', () async {
      final body = await capturedBody(
        const AIConfig(apiKey: 'key'),
        messages: [Message.system('Be brief.'), Message.user('Hi')],
      );

      final messages = body['messages'] as List<dynamic>;
      expect(messages, hasLength(2));
      expect(messages.first, {'role': 'system', 'content': 'Be brief.'});
      expect(messages.last, {'role': 'user', 'content': 'Hi'});
    });

    test('formats multimodal messages as content parts', () async {
      final body = await capturedBody(
        const AIConfig(apiKey: 'key'),
        messages: [
          Message(
            role: MessageRole.user,
            content: const [
              TextContent('Describe this'),
              ImageContent.fromUrl('https://example.com/a.png'),
            ],
          ),
        ],
      );

      final messages = body['messages'] as List<dynamic>;
      final content =
          (messages.single as Map<String, dynamic>)['content'] as List<dynamic>;
      expect(content, hasLength(2));
      expect((content.first as Map<String, dynamic>)['type'], 'text');
    });

    test('serializes assistant tool calls', () async {
      final body = await capturedBody(
        const AIConfig(apiKey: 'key'),
        messages: [
          Message.assistant(
            'Checking...',
            toolCalls: const [
              ToolCallContent(
                id: 'call_1',
                name: 'get_weather',
                arguments: {'city': 'Paris'},
              ),
            ],
          ),
        ],
      );

      final messages = body['messages'] as List<dynamic>;
      final toolCalls = (messages.single as Map<String, dynamic>)['tool_calls']
          as List<dynamic>;
      final call = toolCalls.single as Map<String, dynamic>;
      expect(call['id'], 'call_1');
      expect(call['type'], 'function');
      final function = call['function'] as Map<String, dynamic>;
      expect(function['name'], 'get_weather');
      expect(function['arguments'], '{"city":"Paris"}');
    });

    test('formats base64 documents as file blocks', () async {
      final body = await capturedBody(
        const AIConfig(apiKey: 'key'),
        messages: [
          Message(
            role: MessageRole.user,
            content: const [
              TextContent('Summarize this'),
              DocumentContent.fromBase64(
                'aGVsbG8=',
                mimeType: 'application/pdf',
                name: 'report.pdf',
              ),
            ],
          ),
        ],
      );

      final messages = body['messages'] as List<dynamic>;
      final content =
          (messages.single as Map<String, dynamic>)['content'] as List<dynamic>;
      final file = (content.last as Map<String, dynamic>)['file']
          as Map<String, dynamic>;
      expect((content.last as Map<String, dynamic>)['type'], 'file');
      expect(file['filename'], 'report.pdf');
      expect(file['file_data'], 'data:application/pdf;base64,aGVsbG8=');
    });

    test('formats tool results with tool_call_id', () async {
      final body = await capturedBody(
        const AIConfig(apiKey: 'key'),
        messages: [
          Message.toolResult(
            toolCallId: 'call_1',
            name: 'get_weather',
            result: {'temp': 20},
          ),
        ],
      );

      final messages = body['messages'] as List<dynamic>;
      final toolMessage = messages.single as Map<String, dynamic>;
      expect(toolMessage['role'], 'tool');
      expect(toolMessage['tool_call_id'], 'call_1');
      expect(toolMessage['content'], '{"temp":20}');
    });
  });

  group('response parsing', () {
    test('parses text content, usage and metadata', () async {
      stubPost();
      final provider = buildProvider(const AIConfig(apiKey: 'key'));
      final response = await provider.chat([Message.user('Hi')]);

      expect(response.id, 'chatcmpl-123');
      expect(response.text, 'Hello!');
      expect(response.model, 'gpt-5.5');
      expect(response.provider, AIProvider.openai);
      expect(response.finishReason, FinishReason.stop);
      expect(response.usage?.promptTokens, 10);
      expect(response.usage?.completionTokens, 5);
      expect(
        response.createdAt,
        DateTime.fromMillisecondsSinceEpoch(1751500000 * 1000),
      );
    });

    test('parses automatic prompt cache hits', () async {
      stubPost(
        openAIResponse(
          usage: {
            'prompt_tokens': 1000,
            'completion_tokens': 5,
            'prompt_tokens_details': {'cached_tokens': 900},
          },
        ),
      );
      final provider = buildProvider(const AIConfig(apiKey: 'key'));
      final response = await provider.chat([Message.user('Hi')]);

      expect(response.usage?.promptTokens, 1000);
      expect(response.usage?.cachedTokens, 900);
    });

    test('parses tool calls and decodes their JSON arguments', () async {
      stubPost(
        openAIResponse(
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
      expect(response.finishReason, FinishReason.toolCalls);
      final call = response.toolCalls!.single;
      expect(call.name, 'get_weather');
      expect(call.arguments, {'city': 'Paris'});
    });

    test('throws AIModelError when no choices are returned', () async {
      stubPost(openAIResponse(choices: []));
      final provider = buildProvider(const AIConfig(apiKey: 'key'));

      expect(
        () => provider.chat([Message.user('Hi')]),
        throwsA(isA<AIModelError>()),
      );
    });

    for (final (reason, expected) in [
      ('stop', FinishReason.stop),
      ('length', FinishReason.maxTokens),
      ('content_filter', FinishReason.contentFilter),
      ('tool_calls', FinishReason.toolCalls),
      ('something_new', FinishReason.unknown),
    ]) {
      test('maps finish reason $reason to $expected', () async {
        stubPost(openAIResponse(finishReason: reason));
        final provider = buildProvider(const AIConfig(apiKey: 'key'));
        final response = await provider.chat([Message.user('Hi')]);

        expect(response.finishReason, expected);
      });
    }
  });

  group('streaming', () {
    void stubStream(List<String> lines) {
      when(
        () => client.postStream(
          any(),
          body: any(named: 'body'),
          headers: any(named: 'headers'),
        ),
      ).thenAnswer((_) => Stream.fromIterable(lines));
    }

    test('requests usage reporting in stream mode', () async {
      stubStream([]);
      final provider = buildProvider(const AIConfig(apiKey: 'key'));
      await provider.streamChat([Message.user('Hi')]).drain<void>();

      final body = verify(
        () => client.postStream(
          any(),
          body: captureAny(named: 'body'),
          headers: any(named: 'headers'),
        ),
      ).captured.single as Map<String, dynamic>;
      expect(body['stream'], isTrue);
      expect(body['stream_options'], {'include_usage': true});
    });

    test('emits start, deltas and a final done chunk', () async {
      stubStream([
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
        sse({
          'choices': <dynamic>[],
          'usage': {'prompt_tokens': 3, 'completion_tokens': 2},
        }),
        'data: [DONE]',
      ]);
      final provider = buildProvider(const AIConfig(apiKey: 'key'));
      final chunks = await provider.streamChat([Message.user('Hi')]).toList();

      expect(chunks.first.isStart, isTrue);
      final text = chunks.where((c) => c.isDelta).map((c) => c.delta).join();
      expect(text, 'Hello');
      final last = chunks.last;
      expect(last.isDone, isTrue);
      expect(last.finishReason, FinishReason.stop);
      expect(last.usage?.promptTokens, 3);
    });

    test('emits tool call deltas with partial arguments', () async {
      stubStream([
        r'data: {"choices":[{"delta":{"tool_calls":[{"function":{"arguments":"{\"ci"}}]}}]}',
        'data: [DONE]',
      ]);
      final provider = buildProvider(const AIConfig(apiKey: 'key'));
      final chunks = await provider.streamChat([Message.user('Hi')]).toList();

      final toolChunk =
          chunks.firstWhere((c) => c.type == StreamEventType.toolCallDelta);
      expect(toolChunk.metadata?['partial_args'], '{"ci');
    });

    test('emits an error chunk on malformed JSON', () async {
      stubStream(['data: {not json}']);
      final provider = buildProvider(const AIConfig(apiKey: 'key'));
      final chunks = await provider.streamChat([Message.user('Hi')]).toList();

      expect(chunks.any((c) => c.isError), isTrue);
    });
  });

  group('countTokens', () {
    test('falls back to local estimation without any HTTP call', () async {
      final provider = buildProvider(const AIConfig(apiKey: 'key'));

      final tokens = await provider.countTokens([
        Message.user('Hello there, how are you today?'),
      ]);

      expect(tokens, greaterThan(0));
      verifyNever(
        () => client.post(
          any(),
          body: any(named: 'body'),
          headers: any(named: 'headers'),
        ),
      );
    });
  });

  group('embed', () {
    void stubEmbeddingPost([Map<String, dynamic>? data]) {
      when(
        () => client.post(
          any(),
          body: any(named: 'body'),
          headers: any(named: 'headers'),
        ),
      ).thenAnswer(
        (_) async => jsonResponse(
          data ??
              {
                'model': 'text-embedding-3-small',
                'data': [
                  {
                    'embedding': [0.1, 0.2, 0.3],
                  },
                ],
                'usage': {'prompt_tokens': 4},
              },
        ),
      );
    }

    test('targets the embeddings endpoint with the default model', () async {
      stubEmbeddingPost();
      final provider = buildProvider(const AIConfig(apiKey: 'key'));
      await provider.embed(const EmbeddingRequest(input: ['Hello']));

      final captured = verify(
        () => client.post(
          captureAny(),
          body: captureAny(named: 'body'),
          headers: any(named: 'headers'),
        ),
      ).captured;
      expect(captured[0], 'https://api.openai.com/v1/embeddings');
      final body = captured[1] as Map<String, dynamic>;
      expect(body['model'], 'text-embedding-3-small');
      expect(body['input'], ['Hello']);
    });

    test('uses a configured embedding model', () async {
      stubEmbeddingPost();
      final provider = buildProvider(const AIConfig(apiKey: 'key'));
      await provider.embed(
        const EmbeddingRequest(input: ['Hi'], model: 'text-embedding-3-large'),
      );

      final body = verify(
        () => client.post(
          any(),
          body: captureAny(named: 'body'),
          headers: any(named: 'headers'),
        ),
      ).captured.single as Map<String, dynamic>;
      expect(body['model'], 'text-embedding-3-large');
    });

    test('parses embeddings, model and prompt tokens', () async {
      stubEmbeddingPost({
        'model': 'text-embedding-3-small',
        'data': [
          {
            'embedding': [0.1, 0.2],
          },
          {
            'embedding': [0.3, 0.4],
          },
        ],
        'usage': {'prompt_tokens': 7},
      });
      final provider = buildProvider(const AIConfig(apiKey: 'key'));

      final response = await provider.embed(
        const EmbeddingRequest(input: ['a', 'b']),
      );

      expect(response.embeddings, [
        [0.1, 0.2],
        [0.3, 0.4],
      ]);
      expect(response.model, 'text-embedding-3-small');
      expect(response.promptTokens, 7);
    });

    test('throws when the API key is empty', () {
      final provider = buildProvider(const AIConfig(apiKey: ''));

      expect(
        () => provider.embed(const EmbeddingRequest(input: ['Hi'])),
        throwsA(isA<ArgumentError>()),
      );
    });
  });

  group('batch', () {
    void stubUploadAndCreate({
      Map<String, dynamic>? batchResponseData,
    }) {
      when(
        () => client.postMultipart(
          any(),
          formData: any(named: 'formData'),
          headers: any(named: 'headers'),
        ),
      ).thenAnswer((_) async => jsonResponse({'id': 'file-abc'}));
      when(
        () => client.post(
          any(),
          body: any(named: 'body'),
          headers: any(named: 'headers'),
        ),
      ).thenAnswer(
        (_) async => jsonResponse(
          batchResponseData ?? {'id': 'batch_1', 'status': 'validating'},
        ),
      );
    }

    test('submitBatch uploads a JSONL file then creates the batch', () async {
      stubUploadAndCreate();
      final provider = buildProvider(const AIConfig(apiKey: 'key'));

      final job = await provider.submitBatch([
        BatchRequest(
          customId: 'q1',
          messages: [Message.user('Hi')],
          config: const AIConfig(apiKey: 'key'),
        ),
      ]);

      expect(job.id, 'batch_1');
      expect(job.status, BatchStatus.validating);

      final uploadUrl = verify(
        () => client.postMultipart(
          captureAny(),
          formData: captureAny(named: 'formData'),
          headers: any(named: 'headers'),
        ),
      ).captured.first as String;
      expect(uploadUrl, 'https://api.openai.com/v1/files');

      final batchCaptured = verify(
        () => client.post(
          captureAny(),
          body: captureAny(named: 'body'),
          headers: any(named: 'headers'),
        ),
      ).captured;
      expect(batchCaptured[0], 'https://api.openai.com/v1/batches');
      final body = batchCaptured[1] as Map<String, dynamic>;
      expect(body['input_file_id'], 'file-abc');
      expect(body['endpoint'], '/v1/chat/completions');
      expect(body['completion_window'], '24h');
    });

    test('getBatchStatus parses request_counts (total/completed/failed)',
        () async {
      when(
        () => client.get(any(), headers: any(named: 'headers')),
      ).thenAnswer(
        (_) async => jsonResponse({
          'id': 'batch_1',
          'status': 'in_progress',
          'request_counts': {'total': 10, 'completed': 6, 'failed': 1},
        }),
      );
      final provider = buildProvider(const AIConfig(apiKey: 'key'));

      final job = await provider.getBatchStatus('batch_1');

      final url = verify(
        () => client.get(captureAny(), headers: any(named: 'headers')),
      ).captured.single;
      expect(url, 'https://api.openai.com/v1/batches/batch_1');
      expect(job.status, BatchStatus.inProgress);
      expect(job.isTerminal, isFalse);
      expect(job.totalRequests, 10);
      expect(job.completedRequests, 6);
      expect(job.failedRequests, 1);
    });

    test('getBatchStatus maps completed to a terminal status', () async {
      when(
        () => client.get(any(), headers: any(named: 'headers')),
      ).thenAnswer(
        (_) async => jsonResponse({'id': 'batch_1', 'status': 'completed'}),
      );
      final provider = buildProvider(const AIConfig(apiKey: 'key'));

      final job = await provider.getBatchStatus('batch_1');

      expect(job.status, BatchStatus.completed);
      expect(job.isTerminal, isTrue);
    });

    test(
        'getBatchResults downloads the output file and parses JSONL,'
        ' matching out-of-order by custom_id', () async {
      when(
        () => client.get(any(), headers: any(named: 'headers')),
      ).thenAnswer(
        (_) async => jsonResponse({
          'id': 'batch_1',
          'status': 'completed',
          'output_file_id': 'file-out',
        }),
      );
      final jsonl = [
        jsonEncode({
          'custom_id': 'q2',
          'response': {
            'status_code': 200,
            'body': openAIResponse(
              message: {'role': 'assistant', 'content': 'Second answer'},
            ),
          },
          'error': null,
        }),
        jsonEncode({
          'custom_id': 'q1',
          'response': null,
          'error': {'code': 'invalid_request', 'message': 'bad'},
        }),
      ].join('\n');
      when(
        () => client.get(
          'https://api.openai.com/v1/files/file-out/content',
          headers: any(named: 'headers'),
        ),
      ).thenAnswer((_) async => textResponse(jsonl));
      final provider = buildProvider(const AIConfig(apiKey: 'key'));

      final results = await provider.getBatchResults('batch_1');

      expect(results, hasLength(2));
      // Results are returned in file order (q2 first) — not submission
      // order — so callers must match by customId, not by index.
      final byId = {for (final r in results) r.customId: r};
      expect(byId['q2']!.isSuccess, isTrue);
      expect(byId['q2']!.response!.text, 'Second answer');
      expect(byId['q1']!.isSuccess, isFalse);
      expect(byId['q1']!.error, {'code': 'invalid_request', 'message': 'bad'});
    });

    test('getBatchResults throws when the batch has no output file yet',
        () async {
      when(
        () => client.get(any(), headers: any(named: 'headers')),
      ).thenAnswer(
        (_) async => jsonResponse({'id': 'batch_1', 'status': 'in_progress'}),
      );
      final provider = buildProvider(const AIConfig(apiKey: 'key'));

      expect(
        () => provider.getBatchResults('batch_1'),
        throwsA(isA<AIModelError>()),
      );
    });
  });

  test('dispose releases the HTTP client', () {
    buildProvider(const AIConfig(apiKey: 'key')).dispose();

    verify(() => client.dispose()).called(1);
  });
}
