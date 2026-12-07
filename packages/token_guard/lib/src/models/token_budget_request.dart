import 'package:meta/meta.dart';

import 'chat_message.dart';
import 'guard_strategy.dart';

/// Input to [TokenGuard.enforceBudget].
@immutable
class TokenBudgetRequest {
  const TokenBudgetRequest({
    required this.messages,
    required this.targetTokenBudget,
    this.providerId = 'openai',
    this.modelId,
    this.strategy = GuardStrategy.headTail,
    this.reserveOutputTokens = 0,
    this.headTurnCount = 2,
  });

  final List<ChatMessage> messages;

  /// Total tokens the request may use (prompt + reserved completion).
  final int targetTokenBudget;

  /// `openai`, `gemini`, `anthropic`, `groq`, `openrouter` or `local`.
  final String providerId;
  final String? modelId;
  final GuardStrategy strategy;

  /// Tokens kept free for the completion; the prompt gets the rest.
  final int reserveOutputTokens;

  /// Number of earliest non-system messages kept as anchors by `head_tail`.
  final int headTurnCount;

  /// Prompt-token budget the strategies must satisfy.
  int get effectiveBudget => targetTokenBudget - reserveOutputTokens;

  /// Throws [ArgumentError] if the request cannot be satisfied.
  void validate() {
    if (targetTokenBudget <= 0) {
      throw ArgumentError.value(
          targetTokenBudget, 'targetTokenBudget', 'must be > 0');
    }
    if (reserveOutputTokens < 0) {
      throw ArgumentError.value(
          reserveOutputTokens, 'reserveOutputTokens', 'must be >= 0');
    }
    if (effectiveBudget <= 0) {
      throw ArgumentError(
          'reserveOutputTokens ($reserveOutputTokens) leaves no prompt budget '
          'out of targetTokenBudget ($targetTokenBudget)');
    }
    if (headTurnCount < 0) {
      throw ArgumentError.value(headTurnCount, 'headTurnCount', 'must be >= 0');
    }
  }

  TokenBudgetRequest copyWith({
    List<ChatMessage>? messages,
    int? targetTokenBudget,
    String? providerId,
    String? modelId,
    GuardStrategy? strategy,
    int? reserveOutputTokens,
    int? headTurnCount,
  }) =>
      TokenBudgetRequest(
        messages: messages ?? this.messages,
        targetTokenBudget: targetTokenBudget ?? this.targetTokenBudget,
        providerId: providerId ?? this.providerId,
        modelId: modelId ?? this.modelId,
        strategy: strategy ?? this.strategy,
        reserveOutputTokens: reserveOutputTokens ?? this.reserveOutputTokens,
        headTurnCount: headTurnCount ?? this.headTurnCount,
      );
}
