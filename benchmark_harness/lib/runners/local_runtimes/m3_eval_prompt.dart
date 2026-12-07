import 'dart:convert';

import 'package:auraf/auraf_telemetry.dart';
import 'package:flutter/services.dart';

/// Unified M3 prompt entry supporting both Hammas's M3 prompt suite
/// (`benchmark_harness/assets/prompts/`) and M2's fallback `prompts.json`.
class M3EvalPrompt {
  const M3EvalPrompt({
    required this.promptId,
    required this.category,
    required this.promptText,
    required this.expectedResponseTokens,
    this.targetTokens = 512,
    this.referenceAnswer = '',
    this.evalType = 'rubric_rouge',
  });

  final String promptId;
  final String category;
  final String promptText;
  final int expectedResponseTokens;
  final int targetTokens;
  final String referenceAnswer;
  final String evalType;

  int get contextTokens => targetTokens;

  /// Parses JSON text in either the M3 prompt schema (`prompt_id`,
  /// `prompt_text`, `reference_answer`, `eval_type`) or the M2
  /// `BenchmarkPrompt` schema (`id`, `prompt`, `expected_response_tokens`).
  static List<M3EvalPrompt> parseJsonList(String rawJson) {
    final decoded = jsonDecode(rawJson);
    final items = switch (decoded) {
      final List<dynamic> list => list,
      final Map<String, dynamic> map when map['prompts'] is List<dynamic> =>
        map['prompts'] as List<dynamic>,
      _ => throw const FormatException('Expected JSON array or {prompts: []}'),
    };
    return items.map((dynamic entry) {
      final map = entry as Map<String, dynamic>;
      if (map.containsKey('prompt_id') ||
          map.containsKey('prompt_text') ||
          map.containsKey('reference_answer') ||
          map.containsKey('max_output_tokens')) {
        return M3EvalPrompt(
          promptId: map['prompt_id']?.toString() ??
              map['id']?.toString() ??
              'unknown',
          category: map['category']?.toString() ?? 'general',
          promptText: map['prompt_text']?.toString() ??
              map['prompt']?.toString() ??
              '',
          expectedResponseTokens:
              (map['expected_response_tokens'] as num?)?.toInt() ??
                  (map['max_output_tokens'] as num?)?.toInt() ??
                  (map['max_tokens'] as num?)?.toInt() ??
                  128,
          targetTokens: (map['target_tokens'] as num?)?.toInt() ?? 512,
          referenceAnswer: map['reference_answer']?.toString() ?? '',
          evalType: map['eval_type']?.toString() ?? 'rubric_rouge',
        );
      }
      final m2 = BenchmarkPrompt.fromMap(map);
      return M3EvalPrompt(
        promptId: m2.id,
        category: m2.category,
        promptText: m2.prompt,
        expectedResponseTokens: m2.expectedResponseTokens,
        targetTokens: m2.targetTokens,
      );
    }).toList(growable: false);
  }

  /// Loads prompts from M3 `benchmark_harness/assets/prompts/` when present,
  /// otherwise falls back cleanly to M2 `packages/auraf/assets/prompts.json`.
  static Future<List<M3EvalPrompt>> load({
    AssetBundle? bundle,
    String m3AssetPath = 'assets/prompts/m3_prompt_suite.json',
    String m2FallbackPath = 'packages/auraf/assets/prompts.json',
    int? maxPrompts,
    int maxTargetTokens = 2048,
  }) async {
    final b = bundle ?? rootBundle;
    late final String raw;
    try {
      raw = await b.loadString(m3AssetPath);
    } catch (_) {
      try {
        raw = await b.loadString('assets/prompts/m3_prompts.json');
      } catch (_) {
        raw = await b.loadString(m2FallbackPath);
      }
    }
    final parsed = parseJsonList(raw)
        .where((p) => p.targetTokens <= maxTargetTokens)
        .toList(growable: false);
    if (maxPrompts != null && maxPrompts > 0 && parsed.length > maxPrompts) {
      return parsed.take(maxPrompts).toList(growable: false);
    }
    return parsed;
  }
}

/// Convenience alias matching `M3PromptLoader.loadDefault(...)`.
abstract final class M3PromptLoader {
  static Future<List<M3EvalPrompt>> loadDefault({
    AssetBundle? bundle,
    int? maxPrompts,
    int maxTargetTokens = 2048,
  }) =>
      M3EvalPrompt.load(
        bundle: bundle,
        maxPrompts: maxPrompts,
        maxTargetTokens: maxTargetTokens,
      );
}
