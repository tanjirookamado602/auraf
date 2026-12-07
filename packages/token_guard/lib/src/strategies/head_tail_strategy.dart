import '../estimators/token_estimator.dart';
import '../models/guard_strategy.dart';
import '../models/token_budget_request.dart';
import 'context_strategy.dart';

/// System/pinned messages, the first [TokenBudgetRequest.headTurnCount]
/// messages as anchors (the task statement usually lives there), and the
/// newest turns. Keeps both ends of the history and drops the middle, the
/// part long-context models use least ("lost in the middle").
///
/// Priority: mandatory → newest message → head anchors (at most
/// [maxHeadShare] of what is left) → further tail turns, newest first.
class HeadTailStrategy extends ContextStrategy {
  const HeadTailStrategy(
      {this.maxHeadShare = 0.5, this.minFragmentTokens = 24});

  /// Largest share of the budget left after the newest message that the
  /// head anchors may take, so they cannot starve the recent turns.
  final double maxHeadShare;

  /// A head anchor is truncated only if at least this many tokens remain.
  final int minFragmentTokens;

  @override
  GuardStrategy get kind => GuardStrategy.headTail;

  @override
  StrategyOutcome apply(
    TokenBudgetRequest request,
    TokenEstimator estimator,
    int effectiveBudget,
  ) {
    final b = PromptBuilder(request, estimator, effectiveBudget)
      ..addMandatory();
    final optional = b.optionalIndices;
    if (optional.isEmpty) return b.build();

    final newest = optional.last;
    if (!b.addFitting(newest, keepEnd: true)) return b.build();

    final head =
        optional.take(request.headTurnCount).where((i) => i != newest).toList();
    var headBudget = (b.remaining * maxHeadShare).floor();
    for (final i in head) {
      final before = b.remaining;
      final added = b.addFitting(
        i,
        maxTokens: headBudget,
        minTokens: minFragmentTokens,
      );
      if (!added) break;
      headBudget -= before - b.remaining;
      if (b.compressedIndices.contains(i)) break; // budget exhausted
    }

    final headSet = head.toSet();
    for (final i in optional.reversed.skip(1)) {
      if (headSet.contains(i)) break;
      if (!b.tryAdd(i.toDouble(), request.messages[i], index: i)) break;
    }
    return b.build();
  }
}
