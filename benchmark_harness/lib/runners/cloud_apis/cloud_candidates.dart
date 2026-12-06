import 'package:http/http.dart' as http;

import 'cloud_api_client.dart';
import 'provider_clients.dart';

/// A cloud provider + model to benchmark, with the environment variable
/// that holds its API key. Keys are only ever read from the environment
/// (or, on the phone, from `--dart-define`), never from files in the repo.
class CloudCandidate {
  const CloudCandidate({
    required this.providerId,
    required this.modelId,
    required this.apiKeyEnv,
  });

  /// Parses `provider:model`, e.g. `openai:gpt-4o-mini`.
  factory CloudCandidate.parse(String spec) {
    final at = spec.indexOf(':');
    if (at <= 0 || at == spec.length - 1) {
      throw FormatException('expected provider:model, got "$spec"');
    }
    final provider = spec.substring(0, at);
    final env = keyEnvByProvider[provider];
    if (env == null) {
      throw FormatException('unknown provider "$provider" '
          '(known: ${keyEnvByProvider.keys.join(', ')})');
    }
    return CloudCandidate(providerId: provider, modelId: spec.substring(at + 1), apiKeyEnv: env);
  }

  final String providerId;
  final String modelId;
  final String apiKeyEnv;

  String get id => '$providerId/$modelId';

  static const Map<String, String> keyEnvByProvider = <String, String>{
    'openai': 'OPENAI_API_KEY',
    'gemini': 'GEMINI_API_KEY',
    'anthropic': 'ANTHROPIC_API_KEY',
    'groq': 'GROQ_API_KEY',
    'openrouter': 'OPENROUTER_API_KEY',
    'tokenharbor': 'TOKENHARBOR_API_KEY',
  };

  /// Default models per provider. Override a provider's list with
  /// `AURAF_<PROVIDER>_MODELS=a,b` (or a single `AURAF_<PROVIDER>_MODEL`), or
  /// pick candidates explicitly with `--candidate provider:model`.
  ///
  /// The OpenRouter `:free` models share one OPENROUTER_API_KEY and are
  /// rate-limited (requests per minute and per day); the clients retry 429s.
  /// Only chat models can be benchmarked: embedding and Decisions-API models
  /// do not return text answers.
  static const Map<String, List<String>> defaultModels = <String, List<String>>{
    'openai': <String>['gpt-4o-mini'],
    'gemini': <String>['gemini-2.5-flash-lite'],
    'anthropic': <String>['claude-haiku-4-5'],
    'groq': <String>['llama-3.1-8b-instant'],
    'openrouter': <String>['google/gemma-4-26b-a4b-it:free'],
    'tokenharbor': <String>['mimo-v2.6-flash:free'],
  };

  /// Default candidates, with model overrides from [env].
  static List<CloudCandidate> defaults(Map<String, String> env) => <CloudCandidate>[
        for (final e in defaultModels.entries)
          for (final model in _modelsFor(e.key, e.value, env))
            CloudCandidate(
              providerId: e.key,
              modelId: model,
              apiKeyEnv: keyEnvByProvider[e.key]!,
            ),
      ];

  static List<String> _modelsFor(String provider, List<String> fallback, Map<String, String> env) {
    final prefix = 'AURAF_${provider.toUpperCase()}';
    final list = env['${prefix}_MODELS'];
    if (list != null && list.trim().isNotEmpty) {
      return list.split(',').map((m) => m.trim()).where((m) => m.isNotEmpty).toList();
    }
    final single = env['${prefix}_MODEL'];
    return single != null && single.trim().isNotEmpty ? <String>[single.trim()] : fallback;
  }

  /// The API key from [env], or null when unset. Gemini also accepts
  /// `GOOGLE_API_KEY`.
  String? apiKey(Map<String, String> env) {
    final key = env[apiKeyEnv] ?? (providerId == 'gemini' ? env['GOOGLE_API_KEY'] : null);
    return key == null || key.trim().isEmpty ? null : key.trim();
  }

  CloudApiClient createClient(String key, {http.Client? httpClient, int? geminiThinkingBudget}) =>
      switch (providerId) {
        'openai' => OpenAiCompatibleClient.openai(modelId, key, httpClient: httpClient),
        'groq' => OpenAiCompatibleClient.groq(modelId, key, httpClient: httpClient),
        'openrouter' => OpenAiCompatibleClient.openrouter(modelId, key, httpClient: httpClient),
        'tokenharbor' => OpenAiCompatibleClient.tokenharbor(modelId, key, httpClient: httpClient),
        'gemini' => GeminiClient(
            modelId: modelId,
            apiKey: key,
            thinkingBudget: geminiThinkingBudget,
            httpClient: httpClient,
          ),
        'anthropic' => AnthropicClient(modelId: modelId, apiKey: key, httpClient: httpClient),
        _ => throw ArgumentError.value(providerId, 'providerId', 'unsupported provider'),
      };
}
