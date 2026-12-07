import 'dart:collection';

import 'package:meta/meta.dart';

import '../estimators/token_estimator.dart';
import '../models/chat_message.dart';
import '../models/guard_strategy.dart';
import '../models/token_budget_request.dart';
import 'text_truncation.dart';

/// What a strategy kept, and what happened to each original message.
@immutable
class StrategyOutcome {
  const StrategyOutcome({
    required this.messages,
    this.droppedIndices = const <int>{},
    this.compressedIndices = const <int>{},
    this.summarisedIndices = const <int>{},
    this.mandatoryTruncated = false,
  });

  /// Prompt to send, in conversation order.
  final List<ChatMessage> messages;

  /// Original messages removed with no trace.
  final Set<int> droppedIndices;

  /// Original messages kept but truncated.
  final Set<int> compressedIndices;

  /// Original messages folded into an extractive summary.
  final Set<int> summarisedIndices;

  /// System/pinned content had to be truncated or dropped.
  final bool mandatoryTruncated;
}

/// A way of fitting a conversation into a prompt-token budget.
abstract class ContextStrategy {
  const ContextStrategy();

  GuardStrategy get kind;

  /// Returns a prompt whose `countConversationTokens` is ≤ [effectiveBudget].
  StrategyOutcome apply(
    TokenBudgetRequest request,
    TokenEstimator estimator,
    int effectiveBudget,
  );
}

/// Incrementally packs messages into a budget. Shared by the strategies.
class PromptBuilder {
  PromptBuilder(this.request, this.estimator, this.budget)
      : _framing = estimator.framingFor(request.providerId);

  final TokenBudgetRequest request;
  final TokenEstimator estimator;
  final int budget;
  final ProviderFraming _framing;

  final SplayTreeMap<double, ChatMessage> _kept =
      SplayTreeMap<double, ChatMessage>();
  final Set<int> keptIndices = <int>{};
  final Set<int> compressedIndices = <int>{};
  int _messageTokens = 0;
  bool mandatoryTruncated = false;

  List<ChatMessage> get original => request.messages;

  final Map<ChatMessage, int> _costCache = HashMap<ChatMessage, int>.identity();

  /// Token cost of [m] (framing included), memoised per message instance.
  int messageCost(ChatMessage m) => _costCache.putIfAbsent(
      m, () => estimator.countMessageTokens(m, providerId: request.providerId));

  /// Tokens still available for further messages (framing included).
  int get remaining => budget - _framing.primingTokens - _messageTokens;

  bool get isEmpty => _kept.isEmpty;

  /// Adds [message] at conversation position [order] if it fits whole.
  bool tryAdd(double order, ChatMessage message, {int? index}) {
    final cost = messageCost(message);
    if (cost > remaining) return false;
    _kept[order] = message;
    _messageTokens += cost;
    if (index != null) keptIndices.add(index);
    return true;
  }

  /// Adds original message [index], truncating it to the remaining budget
  /// (or to [maxTokens] if smaller) when it does not fit whole.
  bool addFitting(int index,
      {bool keepEnd = false, int? maxTokens, int minTokens = 1}) {
    final message = original[index];
    final limit =
        maxTokens == null || maxTokens > remaining ? remaining : maxTokens;
    if (messageCost(message) <= limit)
      return tryAdd(index.toDouble(), message, index: index);
    if (limit < minTokens) return false;
    final text = TextTruncator.fit(
      message.content,
      limit,
      (content) => messageCost(message.copyWith(content: content)),
      keepEnd: keepEnd,
    );
    if (text == null) return false;
    final truncated = message.copyWith(
      content: text,
      metadata: <String, Object?>{
        ...message.metadata,
        'token_guard_truncated': true
      },
    );
    if (!tryAdd(index.toDouble(), truncated, index: index)) return false;
    compressedIndices.add(index);
    return true;
  }

  /// Keeps system and pinned messages in order. If they exceed the budget,
  /// the first one that does not fit is truncated and later ones dropped.
  void addMandatory() {
    for (var i = 0; i < original.length; i++) {
      final m = original[i];
      if (!m.isMandatory) continue;
      if (tryAdd(i.toDouble(), m, index: i)) continue;
      mandatoryTruncated = true;
      if (remaining > 0) addFitting(i);
    }
  }

  /// Indices of non-mandatory messages, oldest first.
  List<int> get optionalIndices => <int>[
        for (var i = 0; i < original.length; i++)
          if (!original[i].isMandatory) i,
      ];

  StrategyOutcome build({Set<int> summarised = const <int>{}}) {
    final dropped = <int>{
      for (var i = 0; i < original.length; i++)
        if (!keptIndices.contains(i) && !summarised.contains(i)) i,
    };
    return StrategyOutcome(
      messages: List<ChatMessage>.unmodifiable(_kept.values),
      droppedIndices: dropped,
      compressedIndices: Set<int>.unmodifiable(compressedIndices),
      summarisedIndices: Set<int>.unmodifiable(summarised),
      mandatoryTruncated: mandatoryTruncated,
    );
  }
}
