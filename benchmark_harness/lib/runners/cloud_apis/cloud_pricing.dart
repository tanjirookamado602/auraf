import 'dart:convert';

/// USD per million tokens for the M3 cloud candidates (OpenRouter `:free`
/// models are priced at 0).
///
/// Snapshot of public list prices (standard tier, no batch/cache discounts).
/// Check each provider's pricing page on the day of the experiment and pass
/// corrections with `--pricing <file.json>`:
/// `[{"provider_id": "openai", "model_id": "gpt-4o-mini",
///    "input_usd_per_mtok": 0.15, "output_usd_per_mtok": 0.6}]`.
class CloudPricing {
  CloudPricing([Map<String, (double, double)>? prices])
      : _prices = <String, (double, double)>{...builtIn, ...?prices};

  factory CloudPricing.withJsonOverrides(String json) {
    final list = jsonDecode(json) as List<Object?>;
    return CloudPricing(<String, (double, double)>{
      for (final e in list.cast<Map<String, Object?>>())
        '${e['provider_id']}/${e['model_id']}': (
          (e['input_usd_per_mtok'] as num).toDouble(),
          (e['output_usd_per_mtok'] as num).toDouble(),
        ),
    });
  }

  final Map<String, (double, double)> _prices;

  static const Map<String, (double, double)> builtIn = <String, (double, double)>{
    'openai/gpt-4o-mini': (0.15, 0.60),
    'openai/gpt-4o': (2.50, 10.00),
    'openai/gpt-4.1-nano': (0.10, 0.40),
    'openai/gpt-4.1-mini': (0.40, 1.60),
    'gemini/gemini-2.0-flash': (0.10, 0.40),
    'gemini/gemini-2.5-flash-lite': (0.10, 0.40),
    'gemini/gemini-2.5-flash': (0.30, 2.50),
    'anthropic/claude-3-5-haiku': (0.80, 4.00),
    'anthropic/claude-haiku-4-5': (1.00, 5.00),
    'anthropic/claude-sonnet-4-5': (3.00, 15.00),
    'groq/llama-3.1-8b-instant': (0.05, 0.08),
    'groq/llama-3.3-70b-versatile': (0.59, 0.79),
    'groq/openai/gpt-oss-120b': (0.15, 0.60),
  };

  /// (input, output) price for `provider/model`, matching dated model ids by
  /// their longest known prefix; null if unknown.
  (double, double)? lookup(String providerId, String modelId) {
    final exact = _prices['$providerId/$modelId'];
    if (exact != null) return exact;
    // OpenRouter and TokenHarbor `:free` variants cost nothing per token.
    if ((providerId == 'openrouter' || providerId == 'tokenharbor') &&
        modelId.endsWith(':free')) {
      return (0.0, 0.0);
    }
    String? best;
    for (final key in _prices.keys) {
      final slash = key.indexOf('/');
      if (key.substring(0, slash) != providerId) continue;
      final model = key.substring(slash + 1);
      if (modelId.startsWith(model) && (best == null || model.length > best.length)) {
        best = model;
      }
    }
    return best == null ? null : _prices['$providerId/$best'];
  }

  /// C_api = P_in·N_in/10⁶ + P_out·N_out/10⁶, or null if the price is unknown.
  double? costUsd(String providerId, String modelId, int promptTokens, int completionTokens) {
    final p = lookup(providerId, modelId);
    if (p == null) return null;
    return promptTokens * p.$1 / 1e6 + completionTokens * p.$2 / 1e6;
  }
}
