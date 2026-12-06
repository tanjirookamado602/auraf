/// Cuts text to a token limit at a word or sentence boundary.
abstract final class TextTruncator {
  static const String startMarker = '[…] ';
  static const String endMarker = ' […]';

  static final RegExp _chunks = RegExp(r'\S+\s*');
  static final RegExp _sentenceEnd = RegExp(r'[.!?。？！]["\x27)\]]*$');

  /// Longest prefix (or suffix when [keepEnd]) of [text] whose [cost], with
  /// an ellipsis marker, is ≤ [maxTokens]. Prefers a sentence boundary when
  /// it keeps at least 60 % of the word-boundary cut. Returns null if not
  /// even one word (or, for a single huge word, one character) fits.
  static String? fit(
    String text,
    int maxTokens,
    int Function(String content) cost, {
    bool keepEnd = false,
  }) {
    if (maxTokens <= 0) return null;
    if (cost(text) <= maxTokens) return text;
    final chunks = _chunks.allMatches(text).map((m) => m[0]!).toList();
    if (chunks.isEmpty) return null;

    String build(int k) => keepEnd
        ? '$startMarker${chunks.sublist(chunks.length - k).join().trim()}'
        : '${chunks.sublist(0, k).join().trimRight()}$endMarker';

    // Largest k (number of chunks kept) that fits. cost() is monotone in k
    // for additive estimators; the loop below re-checks in case it is not.
    var lo = 0;
    var hi = chunks.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (cost(build(mid)) <= maxTokens) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    while (lo > 0 && cost(build(lo)) > maxTokens) {
      lo--;
    }
    if (lo == 0) return _fitCharacters(text, maxTokens, cost, keepEnd: keepEnd);

    // Snap to a sentence boundary if it does not lose too much text.
    final minKeep = (lo * 0.6).ceil();
    if (keepEnd) {
      // lo < chunks.length, so the chunk just before the kept suffix exists.
      for (var k = lo; k >= minKeep && k > 0; k--) {
        final before = chunks[chunks.length - k - 1];
        if (_sentenceEnd.hasMatch(before.trimRight())) return build(k);
      }
    } else {
      for (var k = lo; k >= minKeep && k > 0; k--) {
        if (_sentenceEnd.hasMatch(chunks[k - 1].trimRight())) return build(k);
      }
    }
    return build(lo);
  }

  static String? _fitCharacters(
    String text,
    int maxTokens,
    int Function(String content) cost, {
    required bool keepEnd,
  }) {
    final runes = text.trim().runes.toList();
    String build(int n) => keepEnd
        ? '$startMarker${String.fromCharCodes(runes.sublist(runes.length - n))}'
        : '${String.fromCharCodes(runes.sublist(0, n))}$endMarker';
    var lo = 0;
    var hi = runes.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (cost(build(mid)) <= maxTokens) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    while (lo > 0 && cost(build(lo)) > maxTokens) {
      lo--;
    }
    return lo == 0 ? null : build(lo);
  }
}
