import 'dart:math' as math;

import 'estimators/heuristic_token_estimator.dart';
import 'estimators/token_estimator.dart';
import 'models/chat_message.dart';
import 'models/guard_strategy.dart';
import 'models/token_budget_request.dart';
import 'models/token_budget_result.dart';
import 'pricing/provider_pricing_catalog.dart';
import 'strategies/context_strategy.dart';
import 'strategies/extractive_summary_strategy.dart';
import 'strategies/head_tail_strategy.dart';
import 'strategies/sliding_window_strategy.dart';

/// Entry point of the package: estimates tokens and cost, and enforces a
/// prompt-token budget on a conversation.
///
/// ```dart
/// final guard = TokenGuard();
/// final result = guard.enforceBudget(TokenBudgetRequest(
///   messages: history,
///   targetTokenBudget: 1024,
///   reserveOutputTokens: 256,
///   providerId: 'openai',
///   modelId: 'gpt-4o-mini',
/// ));
/// send(result.trimmedMessages);
/// ```
class TokenGuard {
  TokenGuard({
    TokenEstimator? estimator,
    ProviderPricingCatalog? pricing,
    Map<GuardStrategy, ContextStrategy>? strategies,
  })  : estimator = estimator ?? HeuristicTokenEstimator(),
        pricing = pricing ?? ProviderPricingCatalog(),
        _strategies = <GuardStrategy, ContextStrategy>{
          GuardStrategy.slidingWindow: const SlidingWindowStrategy(),
          GuardStrategy.headTail: const HeadTailStrategy(),
          GuardStrategy.extractiveSummary: const ExtractiveSummaryStrategy(),
          ...?strategies,
        };

  final TokenEstimator estimator;
  final ProviderPricingCatalog pricing;
  final Map<GuardStrategy, ContextStrategy> _strategies;

  /// Estimated prompt tokens of [messages] for [providerId].
  int estimateTokens(List<ChatMessage> messages,
          {String providerId = 'openai'}) =>
      estimator.countConversationTokens(messages, providerId: providerId);

  /// Estimated USD cost, or 0 when the model is not in the pricing catalog
  /// (check [ProviderPricingCatalog.lookup] to tell the two apart).
  double estimateCostUsd({
    required String providerId,
    String? modelId,
    required int inputTokens,
    int outputTokens = 0,
  }) =>
      pricing.estimateCostUsd(
        providerId: providerId,
        modelId: modelId,
        inputTokens: inputTokens,
        outputTokens: outputTokens,
      ) ??
      0.0;

  /// Trims `request.messages` so the prompt fits `request.effectiveBudget`.
  ///
  /// Guarantees `result.estimatedInputTokens <= result.effectiveBudget`.
  /// Throws [ArgumentError] for an invalid request.
  TokenBudgetResult enforceBudget(TokenBudgetRequest request) {
    request.validate();
    final budget = request.effectiveBudget;
    final provider = request.providerId;
    final original = estimateTokens(request.messages, providerId: provider);

    StrategyOutcome outcome;
    if (original <= budget) {
      outcome = StrategyOutcome(
          messages: List<ChatMessage>.unmodifiable(request.messages));
    } else {
      final strategy = _strategies[request.strategy];
      if (strategy == null) {
        throw StateError(
            'no ContextStrategy registered for ${request.strategy.wireName}');
      }
      outcome =
          _enforceHard(request, strategy.apply(request, estimator, budget));
    }

    final input = estimateTokens(outcome.messages, providerId: provider);
    var droppedTokens = 0;
    for (final i in outcome.droppedIndices) {
      droppedTokens += estimator.countMessageTokens(request.messages[i],
          providerId: provider);
    }
    // Priming tokens disappear too if nothing is left to send.
    final saved = original - input;
    droppedTokens = math.min(droppedTokens, saved);

    final price = pricing.lookup(provider, request.modelId);
    final originalCost = price?.costUsd(inputTokens: original) ?? 0.0;
    final inputCost = price?.costUsd(inputTokens: input) ?? 0.0;
    return TokenBudgetResult(
      trimmedMessages: outcome.messages,
      originalEstimatedTokens: original,
      estimatedInputTokens: input,
      droppedTokens: droppedTokens,
      compressedTokens: saved - droppedTokens,
      droppedMessageCount:
          outcome.droppedIndices.length + outcome.summarisedIndices.length,
      originalInputCostUsd: originalCost,
      estimatedInputCostUsd: inputCost,
      estimatedSavingsUsd: originalCost - inputCost,
      strategyApplied: request.strategy,
      budgetExceededWarning: outcome.mandatoryTruncated,
      effectiveBudget: budget,
      pricingKnown: price != null,
    );
  }

  /// Safety net for estimators that are not additive: removes the oldest
  /// optional message (then any message) until the prompt fits.
  StrategyOutcome _enforceHard(
      TokenBudgetRequest request, StrategyOutcome outcome) {
    final budget = request.effectiveBudget;
    var messages = List<ChatMessage>.of(outcome.messages);
    var mandatoryTruncated = outcome.mandatoryTruncated;
    final removed = <ChatMessage>[];
    while (messages.isNotEmpty &&
        estimateTokens(messages, providerId: request.providerId) > budget) {
      // Oldest optional message other than the newest turn; then the newest
      // turn; then mandatory messages, oldest first.
      final last = messages.length - 1;
      var at = messages.indexWhere((m) => !m.isMandatory);
      final olderOptional = messages
          .indexWhere((m) => !m.isMandatory && !identical(m, messages[last]));
      if (olderOptional >= 0 && olderOptional < last) at = olderOptional;
      if (at < 0) {
        at = 0;
        mandatoryTruncated = true;
      }
      removed.add(messages.removeAt(at));
    }
    if (removed.isEmpty) return outcome;

    final dropped = Set<int>.of(outcome.droppedIndices);
    final compressed = Set<int>.of(outcome.compressedIndices);
    final summarised = Set<int>.of(outcome.summarisedIndices);
    for (final r in removed) {
      final i = _originalIndex(request.messages, r);
      if (i == null) {
        // A summary message: its sources are now gone without a trace.
        dropped.addAll(summarised);
        summarised.clear();
      } else {
        dropped.add(i);
        compressed.remove(i);
      }
    }
    messages = List<ChatMessage>.unmodifiable(messages);
    return StrategyOutcome(
      messages: messages,
      droppedIndices: dropped,
      compressedIndices: compressed,
      summarisedIndices: summarised,
      mandatoryTruncated: mandatoryTruncated,
    );
  }

  static int? _originalIndex(List<ChatMessage> original, ChatMessage m) {
    if (m.metadata['token_guard_summary'] == true) return null;
    for (var i = 0; i < original.length; i++) {
      if (identical(original[i], m)) return i;
    }
    // Truncated copy: match on role and the surviving text.
    for (var i = 0; i < original.length; i++) {
      final o = original[i];
      if (o.role == m.role &&
          m.metadata['token_guard_truncated'] == true &&
          _sharesText(o.content, m.content)) {
        return i;
      }
    }
    return null;
  }

  static bool _sharesText(String original, String truncated) {
    final core = truncated.replaceAll('[…]', '').trim();
    return core.isNotEmpty && original.contains(core);
  }
}
