// token_guard demo (M4).
//
//   dart run example/token_guard_example.dart
//   dart run example/token_guard_example.dart --conversation my_chat.json \
//       --budget 1024 --reserve 256 --provider openai --model gpt-4o-mini
//
// A conversation file is a JSON list of {"role": ..., "content": ...,
// "pinned": false} objects. Without one, a built-in 40-turn study-assistant
// conversation (~4k tokens) is used.
//
// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';

import 'package:token_guard/token_guard.dart';

void main(List<String> argv) {
  final args = <String, String>{};
  for (var i = 0; i + 1 < argv.length; i += 2) {
    args[argv[i].replaceFirst('--', '')] = argv[i + 1];
  }
  final provider = args['provider'] ?? 'openai';
  final model = args['model'] ?? 'gpt-4o-mini';
  final reserve = int.parse(args['reserve'] ?? '256');
  final budgets = args.containsKey('budget')
      ? <int>[int.parse(args['budget']!)]
      : const <int>[768, 1280, 2304];

  final history = args.containsKey('conversation')
      ? (jsonDecode(File(args['conversation']!).readAsStringSync())
              as List<Object?>)
          .cast<Map<String, Object?>>()
          .map(ChatMessage.fromJson)
          .toList()
      : demoConversation();

  final guard = TokenGuard();
  final full = guard.estimateTokens(history, providerId: provider);
  final price = guard.pricing.lookup(provider, model);
  print('Conversation: ${history.length} messages, ~$full prompt tokens '
      'for $provider/$model'
      '${price == null ? ' (no price in catalog)' : ' at \$${price.inputUsdPerMTok}/M input'}');
  print('');
  print(
      '${'strategy'.padRight(20)}${'budget'.padLeft(7)}${'tokens'.padLeft(14)}'
      '${'saved'.padLeft(8)}${'msgs'.padLeft(8)}${'input \$'.padLeft(12)}${'saved \$/1k req'.padLeft(16)}');
  for (final budget in budgets) {
    for (final strategy in GuardStrategy.values) {
      final r = guard.enforceBudget(TokenBudgetRequest(
        messages: history,
        targetTokenBudget: budget,
        reserveOutputTokens: reserve,
        providerId: provider,
        modelId: model,
        strategy: strategy,
      ));
      print('${strategy.wireName.padRight(20)}'
          '${'$budget'.padLeft(7)}'
          '${'${r.originalEstimatedTokens}->${r.estimatedInputTokens}'.padLeft(14)}'
          '${'${(r.tokenReductionRatio * 100).toStringAsFixed(0)}%'.padLeft(8)}'
          '${'${r.trimmedMessages.length}/${history.length}'.padLeft(8)}'
          '${r.estimatedInputCostUsd.toStringAsFixed(6).padLeft(12)}'
          '${(r.estimatedSavingsUsd * 1000).toStringAsFixed(4).padLeft(16)}'
          '${r.budgetExceededWarning ? '  WARNING' : ''}');
    }
  }

  // What the model actually receives with the default strategy.
  final r = guard.enforceBudget(TokenBudgetRequest(
    messages: history,
    targetTokenBudget: budgets.first,
    reserveOutputTokens: reserve,
    providerId: provider,
    modelId: model,
    strategy: GuardStrategy.extractiveSummary,
  ));
  print('\nextractive_summary @ ${budgets.first} keeps:');
  for (final m in r.trimmedMessages) {
    final text = m.content.replaceAll('\n', ' ⏎ ');
    print(
        '  [${m.role.wireName}] ${text.length > 110 ? '${text.substring(0, 110)}…' : text}');
  }

  // Calibration: fit the estimator to `usage.prompt_tokens` reported by an
  // API. These numbers are illustrative; use the M4 A/B validation split.
  final calibrated = CalibratedTokenEstimator(HeuristicTokenEstimator());
  final scale = calibrated.calibrate('anthropic', const <TokenObservation>[
    TokenObservation(estimated: 1000, actual: 1062),
    TokenObservation(estimated: 2400, actual: 2511),
    TokenObservation(estimated: 520, actual: 551),
  ]);
  print('\nanthropic calibration scale: ${scale.toStringAsFixed(3)} '
      '(use CalibratedTokenEstimator as TokenGuard(estimator: ...))');
}

/// A long, realistic study-assistant chat: task in the first turns, a long
/// middle of back-and-forth, and a final question that depends on the start.
List<ChatMessage> demoConversation() {
  final turns = <ChatMessage>[
    const ChatMessage.system(
        'You are AURAF Assistant, helping a final-year project team analyse '
        'mobile LLM benchmarks. Be concise and cite numbers.'),
    const ChatMessage.user(
        'Our task: pick one on-device runtime for the TECNO Camon 18 Pro '
        '(Helio G96, 8 GB RAM). The hard limits are a 5 second latency SLA, '
        'at most 5 mAh per request and 42 °C peak temperature.'),
    const ChatMessage.assistant(
        'Understood. I will track three constraints: total latency under 5 s, '
        'energy under 5 mAh per request, and peak temperature under 42 °C. '
        'Share the measurements when ready.'),
  ];
  const topics = <String>[
    'llama.cpp with gemma-2-2b Q4_K_M reached 9.8 tokens per second and a TTFT of 820 ms on the 512-token prompt',
    'LiteRT-LM with the same model in int4 reached 12.1 tokens per second but needed 1.4 GB of RAM',
    'the phone reached 41.2 °C after ten consecutive runs without cool-down',
    'energy per request averaged 3.9 mAh for llama.cpp and 3.1 mAh for LiteRT-LM',
    'the Q8_0 variants were 35 percent slower but scored 0.04 higher on quality',
    'qwen2.5-1.5b failed to load in LiteRT-LM because of an unsupported operator',
    'thread count 4 was faster than 8 because the A55 cores slowed the big cores down',
    'the cloud baseline gpt-4o-mini answered in 1.9 s on stable Wi-Fi',
  ];
  for (var i = 0; i < 18; i++) {
    final topic = topics[i % topics.length];
    turns
      ..add(ChatMessage.user('Update ${i + 1}: we measured that $topic. '
          'Does this change anything for the decision? We also re-ran the '
          'test on battery only, screen at minimum brightness, airplane mode '
          'off, and the harness waited for the 35 °C cool-down before every run.'))
      ..add(ChatMessage.assistant('Noted for update ${i + 1}: $topic. '
          'This matters for the SLA because latency grows with both the '
          'prompt length and the decode rate. Keep the cool-down rule so the '
          'thermal effect does not mix with the runtime effect. For energy, '
          'compare the mean mAh per request against the 5 mAh limit, and '
          'repeat each cell at least five times so the confidence interval '
          'is narrow enough to separate the two runtimes.'));
  }
  turns.add(const ChatMessage.user(
      'Given everything so far, which runtime should we lock for M5, and '
      'does it meet all three limits from the start of this chat?'));
  return turns;
}
