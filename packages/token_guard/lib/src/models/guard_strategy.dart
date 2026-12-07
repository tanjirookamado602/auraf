/// Which context strategy [TokenGuard] applies when a history is over budget.
enum GuardStrategy {
  /// System messages plus the newest turns that fit.
  slidingWindow('sliding_window'),

  /// System messages, the first anchor turns and the newest turns (default).
  headTail('head_tail'),

  /// System messages, the newest turns, and key sentences extracted from the
  /// middle of the conversation (no extra LLM call).
  extractiveSummary('extractive_summary');

  const GuardStrategy(this.wireName);

  /// Name used in CSV logs (`strategy` column of the M4 A/B schema).
  final String wireName;

  static GuardStrategy fromWireName(String name) =>
      GuardStrategy.values.firstWhere(
        (s) => s.wireName == name,
        orElse: () =>
            throw ArgumentError.value(name, 'name', 'unknown strategy'),
      );
}
