import 'package:meta/meta.dart';

import '../models/chat_message.dart';

/// Per-provider chat framing: the tokens a provider adds around messages.
///
/// A conversation costs `primingTokens + Σ (perMessageTokens + content)`.
/// An empty conversation costs 0.
@immutable
class ProviderFraming {
  const ProviderFraming({
    required this.perMessageTokens,
    required this.primingTokens,
    this.contentMultiplier = 1.0,
  });

  /// Role markers and separators added to every message.
  final int perMessageTokens;

  /// Tokens added once per request (e.g. the assistant reply header).
  final int primingTokens;

  /// Ratio of this provider's tokenizer to the cl100k-style baseline that
  /// [HeuristicTokenEstimator] approximates. Refit it from live API usage
  /// with [TokenCalibration].
  final double contentMultiplier;

  ProviderFraming copyWith({
    int? perMessageTokens,
    int? primingTokens,
    double? contentMultiplier,
  }) =>
      ProviderFraming(
        perMessageTokens: perMessageTokens ?? this.perMessageTokens,
        primingTokens: primingTokens ?? this.primingTokens,
        contentMultiplier: contentMultiplier ?? this.contentMultiplier,
      );

  /// Starting values.
  ///
  /// * Framing: OpenAI's is documented (3 tokens per message, 3 to prime the
  ///   reply); Groq/local follow the Llama-3 chat template; Gemini and
  ///   Anthropic are priors.
  /// * `contentMultiplier` 0.95 was fitted (median ratio) against the real
  ///   `cl100k_base` / `o200k_base` tokenisers on the AURAF repo corpus
  ///   (prompts, Markdown, Dart/Kotlin code): held-out mean absolute error
  ///   2.4–3.8 %. Anthropic's 1.10 is a prior (its tokenizer yields more
  ///   tokens for the same text).
  ///
  /// Refit all of them from live `usage` figures with [TokenCalibration]
  /// (M4 A/B run, validation split) before quoting accuracy.
  static const Map<String, ProviderFraming> defaults =
      <String, ProviderFraming>{
    'openai': ProviderFraming(
        perMessageTokens: 3, primingTokens: 3, contentMultiplier: 0.95),
    'openrouter': ProviderFraming(
        perMessageTokens: 3, primingTokens: 3, contentMultiplier: 0.95),
    'groq': ProviderFraming(
        perMessageTokens: 5, primingTokens: 5, contentMultiplier: 0.95),
    'local': ProviderFraming(
        perMessageTokens: 5, primingTokens: 5, contentMultiplier: 0.95),
    'gemini': ProviderFraming(
        perMessageTokens: 4, primingTokens: 0, contentMultiplier: 0.95),
    'anthropic': ProviderFraming(
        perMessageTokens: 4, primingTokens: 3, contentMultiplier: 1.10),
  };

  static const ProviderFraming fallback = ProviderFraming(
      perMessageTokens: 4, primingTokens: 3, contentMultiplier: 0.95);
}

/// Counts prompt tokens. Implementations must be additive:
/// `countConversationTokens(ms) == priming + Σ countMessageTokens(m)` for a
/// non-empty list, and 0 for an empty one. Strategies rely on this to pack
/// messages, and re-check the final prompt with [countConversationTokens].
abstract class TokenEstimator {
  const TokenEstimator();

  /// Tokens of raw text, without any chat framing.
  int countTextTokens(String text, {String providerId = 'openai'});

  /// Framing for [providerId].
  ProviderFraming framingFor(String providerId);

  /// Tokens of one message including its per-message framing.
  int countMessageTokens(ChatMessage message, {String providerId = 'openai'}) =>
      framingFor(providerId).perMessageTokens +
      countTextTokens(message.content, providerId: providerId);

  /// Tokens of a whole prompt, including the per-request priming tokens.
  int countConversationTokens(List<ChatMessage> messages,
      {String providerId = 'openai'}) {
    if (messages.isEmpty) return 0;
    var total = framingFor(providerId).primingTokens;
    for (final m in messages) {
      total += countMessageTokens(m, providerId: providerId);
    }
    return total;
  }
}
