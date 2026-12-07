import 'dart:math' as math;

import 'token_estimator.dart';

/// Offline token estimator that needs no vocabulary file.
///
/// It splits text the way OpenAI's `cl100k_base` pre-tokeniser does (words
/// with their leading space or symbol, digit groups of up to 3, punctuation
/// runs, whitespace runs) and assigns each piece an expected number of BPE
/// tokens. Fractional costs are summed and rounded once, so errors on single
/// pieces average out over a prompt. The result is scaled by the provider's
/// [ProviderFraming.contentMultiplier].
///
/// The splitter is a hand-written scanner over UTF-16 code units (≈6× faster
/// than an equivalent Unicode-property regex in Dart).
class HeuristicTokenEstimator extends TokenEstimator {
  HeuristicTokenEstimator({Map<String, ProviderFraming>? framing})
      : _framing = <String, ProviderFraming>{
          ...ProviderFraming.defaults,
          ...?framing,
        };

  final Map<String, ProviderFraming> _framing;

  @override
  ProviderFraming framingFor(String providerId) =>
      _framing[providerId] ?? ProviderFraming.fallback;

  @override
  int countTextTokens(String text, {String providerId = 'openai'}) {
    if (text.isEmpty) return 0;
    final raw = baseTokens(text);
    return math.max(
        1, (raw * framingFor(providerId).contentMultiplier).round());
  }

  /// cl100k-style estimate before the provider multiplier.
  double baseTokens(String text) {
    final n = text.length;
    var total = 0.0;
    var i = 0;
    while (i < n) {
      final c = text.codeUnitAt(i);
      final next = i + 1 < n ? text.codeUnitAt(i + 1) : -1;

      // 's 't 'm 'd 're 've 'll
      if (c == 0x27) {
        final len = _contraction(text, i);
        if (len > 0) {
          total += 1;
          i += len;
          continue;
        }
      }

      // Word: optional one-character prefix (not a newline, letter or digit)
      // followed by letters.
      if (_isLetter(c) || (!_isNewline(c) && !_isDigit(c) && _isLetter(next))) {
        var j = i + 1;
        while (j < n && _isLetter(text.codeUnitAt(j))) {
          j++;
        }
        total += _wordCost(text, i, j);
        i = j;
        continue;
      }

      // Digit group of 1–3.
      if (_isDigit(c)) {
        var j = i + 1;
        while (j < n && j - i < 3 && _isDigit(text.codeUnitAt(j))) {
          j++;
        }
        total += 1;
        i = j;
        continue;
      }

      if (_isSpace(c)) {
        var j = i + 1;
        while (j < n && _isSpace(text.codeUnitAt(j))) {
          j++;
        }
        final last = text.codeUnitAt(j - 1);
        if (j < n && last == 0x20 && j - i > 1) {
          // "\s+(?!\S)": the final space becomes the next piece's prefix.
          total += 1;
          i = j - 1;
          continue;
        }
        if (!(j - i == 1 &&
            c == 0x20 &&
            j < n &&
            _isSymbol(text.codeUnitAt(j)))) {
          total += 1; // whitespace / newline run
          i = j;
          continue;
        }
        // Single space before punctuation: falls through as its prefix.
      }

      // Punctuation run with optional leading space and trailing newlines.
      var j = c == 0x20 ? i + 1 : i;
      var symbols = 0;
      while (j < n && _isSymbol(text.codeUnitAt(j))) {
        j++;
        symbols++;
      }
      while (j < n && _isNewline(text.codeUnitAt(j))) {
        j++;
      }
      total += _punctuationCost(symbols);
      i = math.max(j, i + 1);
    }
    return total;
  }

  /// Measured on cl100k: 1–2 symbols ≈ 1 token, then ≈ 0.45 per symbol
  /// (common runs such as `();` or `**` are single tokens).
  static double _punctuationCost(int symbols) {
    if (symbols == 0) return 1;
    if (symbols <= 2) return 1 + (symbols - 1) * 0.05;
    return 1 + (symbols - 2) * 0.45;
  }

  /// Expected tokens of an ASCII letter run of [length], measured on
  /// cl100k: ≈ 1.08 up to 7 letters, then ≈ +0.1 per extra letter.
  static double _segmentCost(int length) =>
      length <= 7 ? 1.08 : 1.08 + (length - 7) * 0.1;

  static int _contraction(String text, int i) {
    if (i + 1 >= text.length) return 0;
    final a = text.codeUnitAt(i + 1) | 0x20; // ASCII lower-case
    if (a == 0x73 || a == 0x74 || a == 0x6D || a == 0x64) return 2; // s t m d
    if (i + 2 >= text.length) return 0;
    final b = text.codeUnitAt(i + 2) | 0x20;
    if ((a == 0x72 && b == 0x65) ||
        (a == 0x76 && b == 0x65) ||
        (a == 0x6C && b == 0x6C)) {
      return 3; // re ve ll
    }
    return 0;
  }

  /// Cost of text[start, end): an optional prefix character, then letters.
  /// ASCII letters are costed per camelCase segment (`ListView` = 2).
  static double _wordCost(String text, int start, int end) {
    var cost = 0.0;
    var segment = 0;
    var prevLower = false;
    for (var i = start; i < end; i++) {
      final c = text.codeUnitAt(i);
      final isUpper = c >= 0x41 && c <= 0x5A;
      final isLower = c >= 0x61 && c <= 0x7A;
      if (isUpper || isLower) {
        if (isUpper && prevLower && segment > 0) {
          cost += _segmentCost(segment); // camelCase boundary
          segment = 0;
        }
        segment++;
        prevLower = isLower;
        continue;
      }
      if (segment > 0) {
        cost += _segmentCost(segment);
        segment = 0;
      }
      prevLower = false;
      if (i == start && !_isLetter(c)) {
        if (c != 0x20) cost += 0.3; // symbol prefix, often merged with the word
      } else if (_isCjk(c)) {
        cost += 1.1;
      } else if (c < 0xDC00 || c > 0xDFFF) {
        cost += 0.75; // other scripts; a surrogate pair counts once
      }
    }
    if (segment > 0) cost += _segmentCost(segment);
    return cost == 0 ? 1 : cost;
  }

  static bool _isDigit(int c) => c >= 0x30 && c <= 0x39;

  static bool _isNewline(int c) => c == 0x0A || c == 0x0D;

  static bool _isSpace(int c) =>
      c == 0x20 ||
      (c >= 0x09 && c <= 0x0D) ||
      c == 0xA0 ||
      (c >= 0x2000 && c <= 0x200A) ||
      c == 0x2028 ||
      c == 0x2029 ||
      c == 0x3000;

  /// Approximates \p{L}: ASCII letters, and non-ASCII characters outside the
  /// Latin-1 symbol range and the common punctuation blocks.
  static bool _isLetter(int c) {
    if (c < 0) return false;
    if (c < 0x80) return (c | 0x20) >= 0x61 && (c | 0x20) <= 0x7A;
    if (c < 0xC0 || c == 0xD7 || c == 0xF7) return false;
    if (c >= 0x2000 && c <= 0x2BFF)
      return false; // punctuation, arrows, maths, shapes
    if (c >= 0x3000 && c <= 0x303F) return false; // CJK punctuation
    if (c >= 0xFE30 && c <= 0xFE4F) return false;
    if (c >= 0xFF00 && c <= 0xFF0F) return false;
    return true;
  }

  static bool _isSymbol(int c) => !_isSpace(c) && !_isLetter(c) && !_isDigit(c);

  static bool _isCjk(int c) =>
      (c >= 0x3040 && c <= 0x30FF) || // kana
      (c >= 0x3400 && c <= 0x9FFF) || // CJK ideographs
      (c >= 0xAC00 && c <= 0xD7AF); // Hangul
}
