/// AURAF `token_guard`: context budgeting for LLM requests.
///
/// * [TokenGuard] – estimate tokens and cost, enforce a prompt budget.
/// * Strategies – [SlidingWindowStrategy], [HeadTailStrategy] (default),
///   [ExtractiveSummaryStrategy].
/// * [HeuristicTokenEstimator] / [CalibratedTokenEstimator] – offline token
///   counts, calibrated per provider from live `usage` figures.
/// * [ProviderPricingCatalog] – USD per million tokens by provider and model.
library;

export 'src/estimators/calibrated_token_estimator.dart';
export 'src/estimators/heuristic_token_estimator.dart';
export 'src/estimators/token_estimator.dart';
export 'src/models/chat_message.dart';
export 'src/models/guard_strategy.dart';
export 'src/models/token_budget_request.dart';
export 'src/models/token_budget_result.dart';
export 'src/pricing/provider_pricing_catalog.dart';
export 'src/strategies/context_strategy.dart';
export 'src/strategies/extractive_summary_strategy.dart';
export 'src/strategies/head_tail_strategy.dart';
export 'src/strategies/sliding_window_strategy.dart';
export 'src/strategies/text_truncation.dart';
export 'src/token_guard_engine.dart';
