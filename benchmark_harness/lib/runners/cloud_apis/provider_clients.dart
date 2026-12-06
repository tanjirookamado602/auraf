import 'package:http/http.dart' as http;

import 'cloud_api_client.dart';

int? _int(Object? v) => v is num ? v.toInt() : null;

/// OpenAI Chat Completions streaming API. Also used for the
/// OpenAI-compatible endpoints of Groq and OpenRouter.
class OpenAiCompatibleClient extends CloudApiClient {
  OpenAiCompatibleClient({
    required super.providerId,
    required super.modelId,
    required super.apiKey,
    required this.baseUrl,
    this.maxTokensField = 'max_completion_tokens',
    this.sendTemperature = true,
    super.httpClient,
    super.timeout,
    super.maxRetries,
    super.retryBaseDelay,
  });

  factory OpenAiCompatibleClient.openai(String model, String key, {http.Client? httpClient}) =>
      OpenAiCompatibleClient(
        providerId: 'openai',
        modelId: model,
        apiKey: key,
        baseUrl: 'https://api.openai.com/v1',
        // Reasoning models (o-series, gpt-5) reject a temperature setting.
        sendTemperature: !RegExp(r'^(o\d|gpt-5)').hasMatch(model),
        httpClient: httpClient,
      );

  factory OpenAiCompatibleClient.groq(String model, String key, {http.Client? httpClient}) =>
      OpenAiCompatibleClient(
        providerId: 'groq',
        modelId: model,
        apiKey: key,
        baseUrl: 'https://api.groq.com/openai/v1',
        maxTokensField: 'max_tokens',
        httpClient: httpClient,
      );

  factory OpenAiCompatibleClient.openrouter(String model, String key, {http.Client? httpClient}) =>
      OpenAiCompatibleClient(
        providerId: 'openrouter',
        modelId: model,
        apiKey: key,
        baseUrl: 'https://openrouter.ai/api/v1',
        maxTokensField: 'max_tokens',
        httpClient: httpClient,
      );

  factory OpenAiCompatibleClient.tokenharbor(String model, String key, {http.Client? httpClient}) =>
      OpenAiCompatibleClient(
        providerId: 'tokenharbor',
        modelId: model,
        apiKey: key,
        baseUrl: 'https://tokenharbor.ai/v1',
        maxTokensField: 'max_tokens',
        httpClient: httpClient,
      );

  final String baseUrl;
  final String maxTokensField;
  final bool sendTemperature;

  @override
  http.Request buildRequest(CloudRequest request) => jsonPost(
        Uri.parse('$baseUrl/chat/completions'),
        <String, String>{'authorization': 'Bearer $apiKey'},
        <String, Object?>{
          'model': modelId,
          'messages': <Map<String, String>>[
            if (request.systemPrompt != null)
              <String, String>{'role': 'system', 'content': request.systemPrompt!},
            <String, String>{'role': 'user', 'content': request.userPrompt},
          ],
          maxTokensField: request.maxOutputTokens,
          if (sendTemperature) 'temperature': request.temperature,
          'stream': true,
          'stream_options': <String, bool>{'include_usage': true},
        },
      );

  @override
  void onEvent(SseEvent event, StreamState state) {
    if (event.data == '[DONE]') {
      state.done = true;
      return;
    }
    final json = event.json;
    if (json == null) return;
    final error = json['error'];
    if (error is Map) {
      state.error = '${error['message'] ?? error}';
      return;
    }
    final choices = json['choices'];
    if (choices is List && choices.isNotEmpty) {
      final delta = (choices.first as Map)['delta'];
      if (delta is Map && delta['content'] is String) {
        state.text.write(delta['content'] as String);
      }
    }
    // OpenAI and OpenRouter: top-level `usage` in the final chunk.
    // Groq: `x_groq.usage`.
    final groq = json['x_groq'];
    final usage = json['usage'] ?? (groq is Map ? groq['usage'] : null);
    if (usage is Map) {
      state.promptTokens = _int(usage['prompt_tokens']) ?? state.promptTokens;
      state.completionTokens = _int(usage['completion_tokens']) ?? state.completionTokens;
    }
  }
}

/// Google Gemini API (`streamGenerateContent` with `alt=sse`).
class GeminiClient extends CloudApiClient {
  GeminiClient({
    required super.modelId,
    required super.apiKey,
    this.baseUrl = 'https://generativelanguage.googleapis.com/v1beta',
    this.thinkingBudget,
    super.httpClient,
    super.timeout,
    super.maxRetries,
    super.retryBaseDelay,
  }) : super(providerId: 'gemini');

  final String baseUrl;

  /// Optional `thinkingConfig.thinkingBudget` for 2.5-series models; 0 turns
  /// thinking off where the model allows it.
  final int? thinkingBudget;

  @override
  http.Request buildRequest(CloudRequest request) => jsonPost(
        Uri.parse('$baseUrl/models/$modelId:streamGenerateContent?alt=sse'),
        <String, String>{'x-goog-api-key': apiKey},
        <String, Object?>{
          if (request.systemPrompt != null)
            'systemInstruction': <String, Object?>{
              'parts': <Map<String, String>>[
                <String, String>{'text': request.systemPrompt!},
              ],
            },
          'contents': <Map<String, Object?>>[
            <String, Object?>{
              'role': 'user',
              'parts': <Map<String, String>>[
                <String, String>{'text': request.userPrompt},
              ],
            },
          ],
          'generationConfig': <String, Object?>{
            'temperature': request.temperature,
            'maxOutputTokens': request.maxOutputTokens,
            if (thinkingBudget != null)
              'thinkingConfig': <String, Object?>{'thinkingBudget': thinkingBudget},
          },
        },
      );

  @override
  void onEvent(SseEvent event, StreamState state) {
    final json = event.json;
    if (json == null) return;
    final error = json['error'];
    if (error is Map) {
      state.error = '${error['message'] ?? error}';
      return;
    }
    final candidates = json['candidates'];
    if (candidates is List && candidates.isNotEmpty) {
      final content = (candidates.first as Map)['content'];
      final parts = content is Map ? content['parts'] : null;
      if (parts is List) {
        for (final p in parts) {
          // Skip thought summaries; only the visible answer is scored.
          if (p is Map && p['text'] is String && p['thought'] != true) {
            state.text.write(p['text'] as String);
          }
        }
      }
    }
    final usage = json['usageMetadata'];
    if (usage is Map) {
      state.promptTokens = _int(usage['promptTokenCount']) ?? state.promptTokens;
      // Thinking tokens are billed as output.
      final visible = _int(usage['candidatesTokenCount']);
      final thoughts = _int(usage['thoughtsTokenCount']) ?? 0;
      if (visible != null) state.completionTokens = visible + thoughts;
    }
  }
}

/// Anthropic Messages API with `stream: true`.
class AnthropicClient extends CloudApiClient {
  AnthropicClient({
    required super.modelId,
    required super.apiKey,
    this.baseUrl = 'https://api.anthropic.com/v1',
    super.httpClient,
    super.timeout,
    super.maxRetries,
    super.retryBaseDelay,
  }) : super(providerId: 'anthropic');

  final String baseUrl;

  @override
  http.Request buildRequest(CloudRequest request) => jsonPost(
        Uri.parse('$baseUrl/messages'),
        <String, String>{'x-api-key': apiKey, 'anthropic-version': '2023-06-01'},
        <String, Object?>{
          'model': modelId,
          'max_tokens': request.maxOutputTokens,
          'temperature': request.temperature,
          if (request.systemPrompt != null) 'system': request.systemPrompt,
          'messages': <Map<String, String>>[
            <String, String>{'role': 'user', 'content': request.userPrompt},
          ],
          'stream': true,
        },
      );

  @override
  void onEvent(SseEvent event, StreamState state) {
    final json = event.json;
    if (json == null) return;
    switch (json['type']) {
      case 'message_start':
        final message = json['message'];
        final usage = message is Map ? message['usage'] : null;
        if (usage is Map) {
          // Prompt tokens = uncached + cache writes + cache reads.
          state.promptTokens = (_int(usage['input_tokens']) ?? 0) +
              (_int(usage['cache_creation_input_tokens']) ?? 0) +
              (_int(usage['cache_read_input_tokens']) ?? 0);
          state.completionTokens = _int(usage['output_tokens']);
        }
      case 'content_block_delta':
        final delta = json['delta'];
        if (delta is Map && delta['type'] == 'text_delta' && delta['text'] is String) {
          state.text.write(delta['text'] as String);
        }
      case 'message_delta':
        final usage = json['usage'];
        if (usage is Map) {
          state.completionTokens = _int(usage['output_tokens']) ?? state.completionTokens;
        }
      case 'message_stop':
        state.done = true;
      case 'error':
        final error = json['error'];
        state.error = error is Map ? '${error['type']}: ${error['message']}' : '$error';
    }
  }
}
