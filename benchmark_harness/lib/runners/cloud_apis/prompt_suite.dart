import 'dart:convert';

/// One prompt of the fixed M3 suite (`assets/prompts/m3_prompt_suite.json`).
class SuitePrompt {
  const SuitePrompt({
    required this.id,
    required this.category,
    required this.evalType,
    required this.prompt,
    required this.referenceAnswer,
    required this.maxOutputTokens,
  });

  factory SuitePrompt.fromJson(Map<String, Object?> json) => SuitePrompt(
        id: json['id'] as String,
        category: json['category'] as String,
        evalType: json['eval_type'] as String,
        prompt: json['prompt'] as String,
        referenceAnswer: json['reference_answer'] as String,
        maxOutputTokens: (json['max_output_tokens'] as num?)?.toInt() ?? 256,
      );

  static const Set<String> evalTypes = <String>{
    'exact_match', 'numeric', 'token_f1', 'rubric_rouge',
  };

  final String id;
  final String category;
  final String evalType;
  final String prompt;
  final String referenceAnswer;
  final int maxOutputTokens;
}

/// The whole suite: shared system prompt, temperature and prompts.
class PromptSuite {
  const PromptSuite({
    required this.suiteId,
    required this.systemPrompt,
    required this.temperature,
    required this.prompts,
  });

  factory PromptSuite.parse(String source) {
    final json = jsonDecode(source) as Map<String, Object?>;
    final prompts = (json['prompts'] as List<Object?>)
        .cast<Map<String, Object?>>()
        .map(SuitePrompt.fromJson)
        .toList(growable: false);
    final ids = <String>{};
    for (final p in prompts) {
      if (!ids.add(p.id)) throw FormatException('duplicate prompt id ${p.id}');
      if (!SuitePrompt.evalTypes.contains(p.evalType)) {
        throw FormatException('prompt ${p.id}: unknown eval_type ${p.evalType}');
      }
    }
    final temperature = (json['default_temperature'] as num?)?.toDouble() ?? 0.0;
    if (temperature > 0.1) {
      throw const FormatException('protocol requires temperature <= 0.1');
    }
    return PromptSuite(
      suiteId: json['suite_id'] as String,
      systemPrompt: json['system_prompt'] as String?,
      temperature: temperature,
      prompts: prompts,
    );
  }

  static const String assetPath = 'assets/prompts/m3_prompt_suite.json';

  final String suiteId;
  final String? systemPrompt;
  final double temperature;
  final List<SuitePrompt> prompts;
}
