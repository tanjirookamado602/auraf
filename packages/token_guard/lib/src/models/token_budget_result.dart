import 'package:meta/meta.dart';

import 'chat_message.dart';
import 'guard_strategy.dart';

/// Output of [TokenGuard.enforceBudget].
///
/// Token identity: `originalEstimatedTokens - estimatedInputTokens ==
/// droppedTokens + compressedTokens`.
@immutable
class TokenBudgetResult {
  const TokenBudgetResult({
    required this.trimmedMessages,
    required this.originalEstimatedTokens,
    required this.estimatedInputTokens,
    required this.droppedTokens,
    required this.compressedTokens,
    required this.droppedMessageCount,
    required this.originalInputCostUsd,
    required this.estimatedInputCostUsd,
    required this.estimatedSavingsUsd,
    required this.strategyApplied,
    required this.budgetExceededWarning,
    required this.effectiveBudget,
    this.pricingKnown = true,
  });

  /// Messages to send, in original conversation order.
  final List<ChatMessage> trimmedMessages;

  /// Estimated prompt tokens of the untouched history.
  final int originalEstimatedTokens;

  /// Estimated prompt tokens of [trimmedMessages]; always `<= effectiveBudget`.
  final int estimatedInputTokens;

  /// Tokens of messages removed with no trace left in the prompt.
  final int droppedTokens;

  /// Tokens saved by truncating or summarising messages that are still
  /// represented in the prompt.
  final int compressedTokens;

  /// Original messages that no longer appear as their own message (dropped
  /// or folded into the extractive summary).
  final int droppedMessageCount;

  final double originalInputCostUsd;
  final double estimatedInputCostUsd;
  final double estimatedSavingsUsd;
  final GuardStrategy strategyApplied;

  /// True when system/pinned messages alone exceeded the budget and had to be
  /// truncated or dropped. The budget is still respected.
  final bool budgetExceededWarning;

  /// Prompt-token budget that was enforced (`target - reserveOutputTokens`).
  final int effectiveBudget;

  /// False when the pricing catalog has no entry for the provider/model, in
  /// which case the cost fields are 0.
  final bool pricingKnown;

  bool get wasTrimmed => estimatedInputTokens < originalEstimatedTokens;

  /// Fraction of prompt tokens removed (0 when nothing was trimmed).
  double get tokenReductionRatio => originalEstimatedTokens == 0
      ? 0
      : 1 - estimatedInputTokens / originalEstimatedTokens;

  Map<String, Object?> toJson() => <String, Object?>{
        'strategy': strategyApplied.wireName,
        'effective_budget': effectiveBudget,
        'original_estimated_tokens': originalEstimatedTokens,
        'estimated_input_tokens': estimatedInputTokens,
        'dropped_tokens': droppedTokens,
        'compressed_tokens': compressedTokens,
        'dropped_message_count': droppedMessageCount,
        'original_input_cost_usd': originalInputCostUsd,
        'estimated_input_cost_usd': estimatedInputCostUsd,
        'estimated_savings_usd': estimatedSavingsUsd,
        'budget_exceeded_warning': budgetExceededWarning,
        'pricing_known': pricingKnown,
      };

  @override
  String toString() => 'TokenBudgetResult(${strategyApplied.wireName}: '
      '$originalEstimatedTokens -> $estimatedInputTokens tokens, '
      '${trimmedMessages.length} messages, '
      'saved \$${estimatedSavingsUsd.toStringAsFixed(6)}'
      '${budgetExceededWarning ? ', WARNING mandatory content truncated' : ''})';
}
