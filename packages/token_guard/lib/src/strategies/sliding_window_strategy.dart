import '../estimators/token_estimator.dart';
import '../models/guard_strategy.dart';
import '../models/token_budget_request.dart';
import 'context_strategy.dart';

/// System/pinned messages plus the newest contiguous run of turns that fits.
///
/// If the newest message alone is too large it is truncated, keeping its
/// end (where the actual question usually is) and cutting at a sentence or
/// word boundary.
class SlidingWindowStrategy extends ContextStrategy {
  const SlidingWindowStrategy();

  @override
  GuardStrategy get kind => GuardStrategy.slidingWindow;

  @override
  StrategyOutcome apply(
    TokenBudgetRequest request,
    TokenEstimator estimator,
    int effectiveBudget,
  ) {
    final b = PromptBuilder(request, estimator, effectiveBudget)
      ..addMandatory();
    final optional = b.optionalIndices;
    var keptAny = false;
    for (final i in optional.reversed) {
      if (b.tryAdd(i.toDouble(), request.messages[i], index: i)) {
        keptAny = true;
        continue;
      }
      if (!keptAny) b.addFitting(i, keepEnd: true);
      break; // keep the window contiguous
    }
    return b.build();
  }
}
