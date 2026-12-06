# token_guard

AURAF's context-budgeting package (Milestone 4). It does three things:

* estimates the prompt tokens and input cost of a chat request, offline;
* trims a long chat history to a token budget before it is sent;
* reports what was dropped and how much money that saved.

It is pure Dart, with no Flutter dependency, so it runs in the app, in command-line tools and under `dart test`.

**Owners:** `lib/` and `example/` are Muhammad Hammas Rasheed's (23-CS-98). `test/` and the A/B evaluation (`results/m4_token_guard/`) are Muhammad Assad Ullah's (23-CS-78).

## Usage

```dart
import 'package:token_guard/token_guard.dart';

final guard = TokenGuard();
final result = guard.enforceBudget(TokenBudgetRequest(
  messages: history,                 // List<ChatMessage>
  targetTokenBudget: 1024,           // prompt + reserved completion
  reserveOutputTokens: 256,          // so the prompt gets 768
  providerId: 'openai',
  modelId: 'gpt-4o-mini',
  strategy: GuardStrategy.headTail,  // default
));

send(result.trimmedMessages);
print(result); // head_tail: 3573 -> 478 tokens, 7 messages, saved $0.000464
```

Run the demo with `dart run example/token_guard_example.dart`. It also accepts `--conversation file.json --budget N --reserve N --provider P --model M`.

## Guarantees

* `result.estimatedInputTokens <= targetTokenBudget - reserveOutputTokens`, always. The strategies pack messages against the estimator. The engine then re-counts the final prompt, and if a non-additive estimator overshoots it removes messages until the prompt fits.
* `system` and `pinned` messages are always kept. The only exception is when they alone exceed the budget: then they are truncated and `budgetExceededWarning` is `true`.
* The newest message is always kept. If it is too long on its own, it is cut at a sentence or word boundary, keeping its end.
* Messages keep their original order.
* The token figures add up exactly: `originalEstimatedTokens - estimatedInputTokens == droppedTokens + compressedTokens`.
* Invalid requests throw `ArgumentError`: a budget ≤ 0, a reserve < 0, a reserve ≥ the budget, or `headTurnCount` < 0.

## Strategies (`lib/src/strategies/`)

| Strategy | Keeps | Best for |
| :--- | :--- | :--- |
| `sliding_window` | system/pinned messages, then the newest contiguous turns that fit | chit-chat where only recent turns matter |
| `head_tail` *(default)* | system/pinned messages, the newest message, the first `headTurnCount` messages (capped at 50 % of the remaining budget), then newest-first tail turns | tasks stated at the start. It avoids the "lost in the middle" weakness of long contexts. |
| `extractive_summary` | system/pinned messages, the newest turns (50 % of the budget), and one system message of the highest-scoring sentences from the middle turns | long histories with facts spread through them |

The extractive summary makes no extra LLM call and is deterministic. A sentence's score is the sum of five terms:

* its TF-IDF density, with messages as documents, normalised to [0, 1];
* 0.25 × its term overlap with the newest user message;
* 0.15 × its entity density (numbers, names, `code_identifiers`);
* 0.15 if it is the first sentence of its message;
* 0.05 × its recency.

Sentences are added greedily in score order until the budget is full, then printed in conversation order.

## Token estimation (`lib/src/estimators/`)

`HeuristicTokenEstimator` needs no vocabulary file. It splits text into the same pieces as the `cl100k_base` pre-tokeniser: words with their leading space, digit groups of up to three, punctuation runs and whitespace runs. It then charges each piece its average BPE cost, measured with the real tokeniser:

* about 1.08 tokens for a word of up to 7 letters, then about +0.1 per extra letter;
* each camelCase segment costed like a separate word;
* 1–2 punctuation symbols ≈ 1 token, then about +0.45 per extra symbol.

It is a hand-written scanner: a 77 kB history is counted in about 2.5 ms on a laptop.

Chat framing comes from `ProviderFraming`. OpenAI adds 3 tokens per message and 3 to prime the reply; Groq and on-device models use the Llama-3 template. Each provider also has a `contentMultiplier`.

**Accuracy.** Measured against `tiktoken` on 84 texts from this repository (prompts, Markdown, Dart and Kotlin code). The scale was fitted on half the texts and tested on the other half:

| | uncalibrated MAE | after median-ratio scale (held-out) |
| :--- | ---: | ---: |
| `cl100k_base` | 5.5 % | 2.8–3.8 % |
| `o200k_base` | 5.2 % | 2.4–3.6 % |

The default scale of 0.95 comes from this fit. Gemini's and Anthropic's tokenisers are different, so their scales are only priors. Before you quote the ±5 % gate, refit every provider from live `usage.prompt_tokens`, using the validation split:

```dart
final estimator = CalibratedTokenEstimator(HeuristicTokenEstimator());
estimator.calibrate('anthropic', validationObservations); // median actual/estimated
final error = TokenCalibration.meanAbsErrorPct(testObservations); // gate: <= 5 %
final guard = TokenGuard(estimator: estimator);
```

## Pricing (`lib/src/pricing/`)

`ProviderPricingCatalog` stores list prices in USD per million tokens for OpenAI, Gemini, Anthropic, Groq and `local` (free). A dated model id such as `gpt-4o-mini-2024-07-18` matches its longest known prefix. Unknown models give `pricingKnown == false` and zero cost; the estimate is not made up. Prices change, so check each provider's pricing page on the day of an experiment and correct the catalog with `ProviderPricingCatalog().withOverrides([...])`.

## Layout

```text
lib/token_guard.dart                    public API
lib/src/models/                         ChatMessage, GuardStrategy, TokenBudgetRequest/Result
lib/src/estimators/                     TokenEstimator, HeuristicTokenEstimator, CalibratedTokenEstimator
lib/src/strategies/                     ContextStrategy, PromptBuilder, TextTruncator, three strategies
lib/src/pricing/                        ProviderPricingCatalog, ModelPricing
lib/src/token_guard_engine.dart         TokenGuard
example/token_guard_example.dart        CLI demo
```

## Test hooks (for `test/`)

* `TokenEstimator`, `ContextStrategy` and `ProviderPricingCatalog` are plain classes, so `mocktail` can mock them.
* `TokenGuard(estimator:, pricing:, strategies:)` accepts a mock of each.
* Strategies return a `StrategyOutcome`: the indices of messages that were dropped, compressed or summarised. Use it to check per-message behaviour.
