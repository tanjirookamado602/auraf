import 'dart:math' as math;

import '../estimators/token_estimator.dart';
import '../models/chat_message.dart';
import '../models/guard_strategy.dart';
import '../models/token_budget_request.dart';
import 'context_strategy.dart';

/// System/pinned messages, the newest turns (up to [tailShare] of the
/// budget), and the highest-salience sentences of the older middle turns,
/// packed into one system message. Deterministic and offline: no LLM call.
///
/// Sentence salience =
///   TF-IDF density (messages as documents, normalised to [0, 1])
/// + 0.25 × overlap with the newest user message's terms
/// + 0.15 × entity density (numbers, names, code identifiers)
/// + 0.15 if it is the first sentence of its message
/// + 0.05 × recency.
class ExtractiveSummaryStrategy extends ContextStrategy {
  const ExtractiveSummaryStrategy(
      {this.tailShare = 0.5, this.maxCandidates = 300});

  /// Share of the budget left after the newest message given to verbatim
  /// recent turns; the rest goes to the summary.
  final double tailShare;

  /// Upper bound on scored sentences (keeps cost linear on huge histories).
  final int maxCandidates;

  static const String summaryHeader =
      'Summary of the earlier conversation (key sentences, extracted):';

  @override
  GuardStrategy get kind => GuardStrategy.extractiveSummary;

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

    // Verbatim tail, newest first, within its share.
    var tailBudget = (b.remaining * tailShare).floor();
    var firstTail = newest;
    for (final i in optional.reversed.skip(1)) {
      final cost = b.messageCost(request.messages[i]);
      if (cost > tailBudget ||
          !b.tryAdd(i.toDouble(), request.messages[i], index: i)) break;
      tailBudget -= cost;
      firstTail = i;
    }

    final middle = optional.where((i) => i < firstTail).toList();
    if (middle.isEmpty) return b.build();

    final summary = _summarise(request, b, middle);
    if (summary == null) return b.build();
    b.tryAdd(middle.first - 0.5, summary.message);
    return b.build(summarised: summary.sources);
  }

  _Summary? _summarise(
      TokenBudgetRequest request, PromptBuilder b, List<int> middle) {
    final messages = request.messages;
    final candidates = <_Sentence>[];
    for (final i in middle) {
      final parts = _splitSentences(messages[i].content);
      for (var p = 0; p < parts.length; p++) {
        final terms = _terms(parts[p]);
        if (terms.length < 3) continue;
        candidates.add(_Sentence(i, p, parts[p], terms));
      }
    }
    if (candidates.isEmpty) return null;

    // Document frequency over every non-mandatory message.
    final docs = b.optionalIndices
        .map((i) => _terms(messages[i].content).toSet())
        .toList();
    final df = <String, int>{};
    for (final d in docs) {
      for (final t in d) {
        df[t] = (df[t] ?? 0) + 1;
      }
    }
    double idf(String t) =>
        math.log((docs.length + 1) / ((df[t] ?? 0) + 1)) + 1;

    final newestUser = b.optionalIndices.lastWhere(
      (i) => messages[i].role == MessageRole.user,
      orElse: () => b.optionalIndices.last,
    );
    final query = _terms(messages[newestUser].content).toSet();
    final span = math.max(1, middle.last - middle.first);

    var maxDensity = 0.0;
    for (final s in candidates) {
      final tf = <String, int>{};
      for (final t in s.terms) {
        tf[t] = (tf[t] ?? 0) + 1;
      }
      s.density = tf.entries.fold(0.0, (a, e) => a + e.value * idf(e.key)) /
          math.sqrt(s.terms.length + 1);
      maxDensity = math.max(maxDensity, s.density);
    }
    for (final s in candidates) {
      final overlap = query.isEmpty
          ? 0.0
          : s.terms.toSet().intersection(query).length / query.length;
      final entities = _entity.allMatches(s.text).length;
      s.score = (maxDensity == 0 ? 0 : s.density / maxDensity) +
          0.25 * overlap +
          0.15 * math.min(1, entities / 3) +
          (s.position == 0 ? 0.15 : 0) +
          0.05 * (s.messageIndex - middle.first) / span;
    }

    final ranked = List<_Sentence>.of(candidates)
      ..sort((x, y) {
        final c = y.score.compareTo(x.score);
        if (c != 0) return c;
        final m = x.messageIndex.compareTo(y.messageIndex);
        return m != 0 ? m : x.position.compareTo(y.position);
      });

    // Greedy packing on per-line costs (each line priced as if it carried
    // its own "- role: " prefix, which over-estimates), then one exact check
    // of the rendered message, dropping the weakest sentences if needed.
    final chosen = <_Sentence>[];
    final header = b.messageCost(const ChatMessage.system(summaryHeader));
    var used = header;
    for (final s in ranked.take(maxCandidates)) {
      final line = b.estimator.countTextTokens(
          '\n- ${messages[s.messageIndex].role.wireName}: ${s.text}',
          providerId: request.providerId);
      if (used + line <= b.remaining) {
        chosen.add(s);
        used += line;
      }
    }
    ChatMessage? best;
    while (chosen.isNotEmpty) {
      final trial = _render(chosen, messages);
      if (b.messageCost(trial) <= b.remaining) {
        best = trial;
        break;
      }
      chosen.removeLast(); // lowest score among those chosen
    }
    if (best == null) return null;
    return _Summary(best, chosen.map((s) => s.messageIndex).toSet());
  }

  ChatMessage _render(List<_Sentence> sentences, List<ChatMessage> messages) {
    final ordered = List<_Sentence>.of(sentences)
      ..sort((x, y) {
        final m = x.messageIndex.compareTo(y.messageIndex);
        return m != 0 ? m : x.position.compareTo(y.position);
      });
    final lines = <String>[summaryHeader];
    int? current;
    for (final s in ordered) {
      if (s.messageIndex != current) {
        lines.add('- ${messages[s.messageIndex].role.wireName}: ${s.text}');
        current = s.messageIndex;
      } else {
        lines[lines.length - 1] = '${lines.last} ${s.text}';
      }
    }
    return ChatMessage(
      role: MessageRole.system,
      content: lines.join('\n'),
      metadata: <String, Object?>{
        'token_guard_summary': true,
        'source_messages': ordered.map((s) => s.messageIndex).toSet().length,
      },
    );
  }

  static final RegExp _sentenceSplit = RegExp(r'(?<=[.!?])\s+|\n+');
  static final RegExp _word = RegExp(r'[a-z0-9_]+');
  static final RegExp _entity = RegExp(
    r'\b\d[\d.,:%]*\b'
    r'|(?<=\s)[A-Z][a-zA-Z0-9]+'
    r'|\b[A-Za-z_]+(?:[._][A-Za-z0-9_]+)+\b'
    r'|\b[a-z]+[A-Z][A-Za-z0-9]*\b'
    r'|`[^`]+`',
  );

  static List<String> _splitSentences(String text) => text
      .split(_sentenceSplit)
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();

  static List<String> _terms(String text) => _word
      .allMatches(text.toLowerCase())
      .map((m) => m[0]!)
      .where((w) => w.length > 1 && !_stopwords.contains(w))
      .toList();

  static const Set<String> _stopwords = <String>{
    'a',
    'an',
    'the',
    'and',
    'or',
    'but',
    'if',
    'then',
    'else',
    'of',
    'to',
    'in',
    'on',
    'at',
    'by',
    'for',
    'with',
    'about',
    'as',
    'into',
    'from',
    'up',
    'down',
    'is',
    'are',
    'was',
    'were',
    'be',
    'been',
    'being',
    'am',
    'do',
    'does',
    'did',
    'have',
    'has',
    'had',
    'it',
    'its',
    'this',
    'that',
    'these',
    'those',
    'there',
    'here',
    'i',
    'you',
    'he',
    'she',
    'we',
    'they',
    'me',
    'him',
    'her',
    'us',
    'them',
    'my',
    'your',
    'our',
    'their',
    'what',
    'which',
    'who',
    'whom',
    'how',
    'when',
    'where',
    'why',
    'can',
    'could',
    'should',
    'would',
    'will',
    'shall',
    'may',
    'might',
    'must',
    'so',
    'not',
    'no',
    'yes',
    'all',
    'any',
    'some',
    'just',
    'also',
    'very',
    'too',
    'than',
    'only',
    'own',
    'same',
    'such',
    'more',
    'most',
    'other',
    'each',
    'both',
    'few',
    'over',
    'under',
    'again',
    'once',
    'out',
    'off',
    'now',
    'please',
    'thanks',
    'thank',
    'ok',
    'okay',
    'sure',
    'let',
    'll',
    've',
    're',
  };
}

class _Sentence {
  _Sentence(this.messageIndex, this.position, this.text, this.terms);

  final int messageIndex;
  final int position;
  final String text;
  final List<String> terms;
  double density = 0;
  double score = 0;
}

class _Summary {
  const _Summary(this.message, this.sources);

  final ChatMessage message;
  final Set<int> sources;
}
