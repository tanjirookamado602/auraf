import 'package:meta/meta.dart';

/// List price of one model, in US dollars per million tokens.
@immutable
class ModelPricing {
  const ModelPricing({
    required this.providerId,
    required this.modelId,
    required this.inputUsdPerMTok,
    required this.outputUsdPerMTok,
  });

  factory ModelPricing.fromJson(Map<String, Object?> json) => ModelPricing(
        providerId: json['provider_id'] as String,
        modelId: json['model_id'] as String,
        inputUsdPerMTok: (json['input_usd_per_mtok'] as num).toDouble(),
        outputUsdPerMTok: (json['output_usd_per_mtok'] as num).toDouble(),
      );

  final String providerId;

  /// Model id, or a prefix of dated ids (`gpt-4o-mini` matches
  /// `gpt-4o-mini-2024-07-18`). `*` is the provider-wide default.
  final String modelId;
  final double inputUsdPerMTok;
  final double outputUsdPerMTok;

  double costUsd({required int inputTokens, int outputTokens = 0}) =>
      inputTokens * inputUsdPerMTok / 1e6 +
      outputTokens * outputUsdPerMTok / 1e6;

  Map<String, Object?> toJson() => <String, Object?>{
        'provider_id': providerId,
        'model_id': modelId,
        'input_usd_per_mtok': inputUsdPerMTok,
        'output_usd_per_mtok': outputUsdPerMTok,
      };
}

/// Looks up prices and computes C_api = P_in·N_in/10⁶ + P_out·N_out/10⁶.
///
/// The built-in table is a snapshot of public list prices (standard tier,
/// no batch or cache discounts). Prices change: check each provider's
/// pricing page on the day of an experiment and pass corrections through
/// [ProviderPricingCatalog.new] or [withOverrides].
class ProviderPricingCatalog {
  ProviderPricingCatalog([Iterable<ModelPricing>? entries])
      : _entries = List<ModelPricing>.unmodifiable(entries ?? builtIn);

  final List<ModelPricing> _entries;

  List<ModelPricing> get entries => _entries;

  static const List<ModelPricing> builtIn = <ModelPricing>[
    ModelPricing(
        providerId: 'openai',
        modelId: 'gpt-4o-mini',
        inputUsdPerMTok: 0.15,
        outputUsdPerMTok: 0.60),
    ModelPricing(
        providerId: 'openai',
        modelId: 'gpt-4o',
        inputUsdPerMTok: 2.50,
        outputUsdPerMTok: 10.00),
    ModelPricing(
        providerId: 'openai',
        modelId: 'gpt-4.1-nano',
        inputUsdPerMTok: 0.10,
        outputUsdPerMTok: 0.40),
    ModelPricing(
        providerId: 'openai',
        modelId: 'gpt-4.1-mini',
        inputUsdPerMTok: 0.40,
        outputUsdPerMTok: 1.60),
    ModelPricing(
        providerId: 'openai',
        modelId: 'gpt-4.1',
        inputUsdPerMTok: 2.00,
        outputUsdPerMTok: 8.00),
    ModelPricing(
        providerId: 'gemini',
        modelId: 'gemini-1.5-flash',
        inputUsdPerMTok: 0.075,
        outputUsdPerMTok: 0.30),
    ModelPricing(
        providerId: 'gemini',
        modelId: 'gemini-2.0-flash-lite',
        inputUsdPerMTok: 0.075,
        outputUsdPerMTok: 0.30),
    ModelPricing(
        providerId: 'gemini',
        modelId: 'gemini-2.0-flash',
        inputUsdPerMTok: 0.10,
        outputUsdPerMTok: 0.40),
    ModelPricing(
        providerId: 'gemini',
        modelId: 'gemini-2.5-flash-lite',
        inputUsdPerMTok: 0.10,
        outputUsdPerMTok: 0.40),
    ModelPricing(
        providerId: 'gemini',
        modelId: 'gemini-2.5-flash',
        inputUsdPerMTok: 0.30,
        outputUsdPerMTok: 2.50),
    ModelPricing(
        providerId: 'anthropic',
        modelId: 'claude-3-5-haiku',
        inputUsdPerMTok: 0.80,
        outputUsdPerMTok: 4.00),
    ModelPricing(
        providerId: 'anthropic',
        modelId: 'claude-haiku-4-5',
        inputUsdPerMTok: 1.00,
        outputUsdPerMTok: 5.00),
    ModelPricing(
        providerId: 'anthropic',
        modelId: 'claude-sonnet-4-5',
        inputUsdPerMTok: 3.00,
        outputUsdPerMTok: 15.00),
    ModelPricing(
        providerId: 'groq',
        modelId: 'llama-3.1-8b-instant',
        inputUsdPerMTok: 0.05,
        outputUsdPerMTok: 0.08),
    ModelPricing(
        providerId: 'groq',
        modelId: 'llama-3.3-70b-versatile',
        inputUsdPerMTok: 0.59,
        outputUsdPerMTok: 0.79),
    ModelPricing(
        providerId: 'local',
        modelId: '*',
        inputUsdPerMTok: 0,
        outputUsdPerMTok: 0),
  ];

  /// A new catalog where [overrides] replace entries with the same
  /// provider and model id.
  ProviderPricingCatalog withOverrides(Iterable<ModelPricing> overrides) {
    final keyed = <String, ModelPricing>{
      for (final e in _entries) '${e.providerId}/${e.modelId}': e,
      for (final e in overrides) '${e.providerId}/${e.modelId}': e,
    };
    return ProviderPricingCatalog(keyed.values);
  }

  /// Exact id, else the longest matching prefix, else the provider's `*`
  /// entry, else null.
  ModelPricing? lookup(String providerId, String? modelId) {
    final candidates =
        _entries.where((e) => e.providerId == providerId).toList();
    if (candidates.isEmpty) return null;
    if (modelId != null) {
      for (final e in candidates) {
        if (e.modelId == modelId) return e;
      }
      ModelPricing? best;
      for (final e in candidates) {
        if (e.modelId != '*' &&
            modelId.startsWith(e.modelId) &&
            (best == null || e.modelId.length > best.modelId.length)) {
          best = e;
        }
      }
      if (best != null) return best;
    }
    for (final e in candidates) {
      if (e.modelId == '*') return e;
    }
    return null;
  }

  /// Cost in USD, or null when the model is not in the catalog.
  double? estimateCostUsd({
    required String providerId,
    String? modelId,
    required int inputTokens,
    int outputTokens = 0,
  }) =>
      lookup(providerId, modelId)
          ?.costUsd(inputTokens: inputTokens, outputTokens: outputTokens);
}
