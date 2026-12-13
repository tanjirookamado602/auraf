import 'dart:convert';
import 'dart:io';

import 'package:token_guard/token_guard.dart';

/// Result from a live Cloud LLM API call.
class LiveCloudCallResult {
  const LiveCloudCallResult({
    required this.provider,
    required this.model,
    required this.promptTokens,
    required this.completionTokens,
    required this.latencyMs,
    required this.replyText,
  });

  final String provider;
  final String model;
  final int promptTokens;
  final int completionTokens;
  final int latencyMs;
  final String replyText;
}

/// Paired A/B result comparing Full History vs. `token_guard`-trimmed history.
class LiveCloudAbResult {
  const LiveCloudAbResult({
    required this.baseline,
    required this.guarded,
  });

  final LiveCloudCallResult baseline;
  final LiveCloudCallResult guarded;

  int get tokensSaved => baseline.promptTokens - guarded.promptTokens;

  double get savingsPercent => baseline.promptTokens > 0
      ? (tokensSaved / baseline.promptTokens) * 100.0
      : 0.0;
}

/// Lightweight HTTPS client for live Cloud API demos.
///
/// Reads API keys from `--dart-define` / `--dart-define-from-file=.env`
/// at compile time so keys can be embedded into a release APK without
/// ever committing secrets to git.
class LiveCloudClient {
  static const String geminiKey = String.fromEnvironment('GEMINI_API_KEY');
  static const String geminiModel = String.fromEnvironment(
    'AURAF_GEMINI_MODEL',
    defaultValue: 'gemini-2.5-flash-lite',
  );

  static const String groqKey = String.fromEnvironment('GROQ_API_KEY');
  static const String groqModel = String.fromEnvironment(
    'AURAF_GROQ_MODEL',
    defaultValue: 'openai/gpt-oss-120b',
  );

  static const String openRouterKey =
      String.fromEnvironment('OPENROUTER_API_KEY');
  static const String openRouterModel = String.fromEnvironment(
    'OPENROUTER_MODEL_2',
    defaultValue: 'google/gemma-4-26b-a4b-it:free',
  );

  static const String tokenHarborKey =
      String.fromEnvironment('TOKENHARBOR_API_KEY');
  static const String tokenHarborModel = String.fromEnvironment(
    'TOKENHARBOR_MODEL_1',
    defaultValue: 'mimo-v2.6-flash:free',
  );

  static Future<LiveCloudAbResult> runAbTest({
    required String providerId,
    required List<ChatMessage> fullMessages,
    required List<ChatMessage> trimmedMessages,
  }) async {
    final baseline = await _callProvider(providerId, fullMessages);
    final guarded = await _callProvider(providerId, trimmedMessages);
    return LiveCloudAbResult(baseline: baseline, guarded: guarded);
  }

  static Future<LiveCloudCallResult> _callProvider(
    String providerId,
    List<ChatMessage> messages,
  ) async {
    switch (providerId) {
      case 'gemini':
        if (geminiKey.isEmpty) {
          throw StateError('GEMINI_API_KEY not embedded in APK.');
        }
        return _callGemini(geminiKey, geminiModel, messages);
      case 'groq':
        if (groqKey.isEmpty) {
          throw StateError('GROQ_API_KEY not embedded in APK.');
        }
        return _callOpenAiCompatible(
          provider: 'groq',
          endpoint: 'https://api.groq.com/openai/v1/chat/completions',
          apiKey: groqKey,
          model: groqModel,
          messages: messages,
        );
      case 'openrouter':
        if (openRouterKey.isEmpty) {
          throw StateError('OPENROUTER_API_KEY not embedded in APK.');
        }
        return _callOpenAiCompatible(
          provider: 'openrouter',
          endpoint: 'https://openrouter.ai/api/v1/chat/completions',
          apiKey: openRouterKey,
          model: openRouterModel,
          messages: messages,
        );
      case 'tokenharbor':
        if (tokenHarborKey.isEmpty) {
          throw StateError('TOKENHARBOR_API_KEY not embedded in APK.');
        }
        return _callOpenAiCompatible(
          provider: 'tokenharbor',
          endpoint: 'https://api.tokenharbor.ai/v1/chat/completions',
          apiKey: tokenHarborKey,
          model: tokenHarborModel,
          messages: messages,
        );
      default:
        throw StateError('Unsupported live provider: $providerId');
    }
  }

  static Future<LiveCloudCallResult> _callGemini(
    String apiKey,
    String model,
    List<ChatMessage> messages,
  ) async {
    final uri = Uri.parse(
      'https://generativelanguage.googleapis.com/v1beta/models/'
      '$model:generateContent?key=$apiKey',
    );

    final systemParts = messages
        .where((m) => m.role == MessageRole.system)
        .map((m) => {'text': m.content})
        .toList();
    final contents = messages
        .where((m) => m.role != MessageRole.system)
        .map((m) => {
              'role': m.role == MessageRole.assistant ? 'model' : 'user',
              'parts': [
                {'text': m.content}
              ],
            })
        .toList();

    final payload = <String, dynamic>{
      if (systemParts.isNotEmpty) 'systemInstruction': {'parts': systemParts},
      'contents': contents,
      'generationConfig': {'maxOutputTokens': 128, 'temperature': 0.2},
    };

    final sw = Stopwatch()..start();
    final json = await _postJson(uri, payload);
    sw.stop();

    final usage = (json['usageMetadata'] as Map<String, dynamic>?) ?? {};
    final candidates = (json['candidates'] as List?) ?? const [];
    String reply = '';
    if (candidates.isNotEmpty) {
      final content = (candidates.first as Map)['content'] as Map?;
      final parts = (content?['parts'] as List?) ?? const [];
      if (parts.isNotEmpty) {
        reply = ((parts.first as Map)['text'] as String?) ?? '';
      }
    }

    return LiveCloudCallResult(
      provider: 'gemini',
      model: model,
      promptTokens: (usage['promptTokenCount'] as num?)?.toInt() ?? 0,
      completionTokens: (usage['candidatesTokenCount'] as num?)?.toInt() ?? 0,
      latencyMs: sw.elapsedMilliseconds,
      replyText: reply.trim(),
    );
  }

  static Future<LiveCloudCallResult> _callOpenAiCompatible({
    required String provider,
    required String endpoint,
    required String apiKey,
    required String model,
    required List<ChatMessage> messages,
  }) async {
    final uri = Uri.parse(endpoint);
    final payload = <String, dynamic>{
      'model': model,
      'messages': messages
          .map((m) => {'role': m.role.name, 'content': m.content})
          .toList(),
      'max_tokens': 128,
      'temperature': 0.2,
    };

    final sw = Stopwatch()..start();
    final json = await _postJson(
      uri,
      payload,
      headers: {'Authorization': 'Bearer $apiKey'},
    );
    sw.stop();

    final usage = (json['usage'] as Map<String, dynamic>?) ?? {};
    final choices = (json['choices'] as List?) ?? const [];
    String reply = '';
    if (choices.isNotEmpty) {
      final msg = (choices.first as Map)['message'] as Map?;
      reply = (msg?['content'] as String?) ?? '';
    }

    return LiveCloudCallResult(
      provider: provider,
      model: model,
      promptTokens: (usage['prompt_tokens'] as num?)?.toInt() ?? 0,
      completionTokens: (usage['completion_tokens'] as num?)?.toInt() ?? 0,
      latencyMs: sw.elapsedMilliseconds,
      replyText: reply.trim(),
    );
  }

  static Future<Map<String, dynamic>> _postJson(
    Uri uri,
    Map<String, dynamic> body, {
    Map<String, String> headers = const {},
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await client.postUrl(uri);
      req.headers.contentType = ContentType.json;
      headers.forEach(req.headers.set);
      req.write(jsonEncode(body));
      final res = await req.close().timeout(const Duration(seconds: 25));
      final raw = await utf8.decodeStream(res);
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      if (res.statusCode < 200 || res.statusCode >= 300) {
        final err = decoded['error'];
        throw HttpException('HTTP ${res.statusCode}: $err');
      }
      return decoded;
    } finally {
      client.close(force: true);
    }
  }
}
