import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';
import 'package:token_guard/token_guard.dart';

class MockTokenEstimator extends Mock implements TokenEstimator {}

class MockContextStrategy extends Mock implements ContextStrategy {}

class FakeTokenBudgetRequest extends Fake implements TokenBudgetRequest {}

List<ChatMessage> _sampleHistory({int pairs = 12}) {
  final out = <ChatMessage>[
    const ChatMessage.system(
      'You are AURAF Assistant. Always cite exact metrics and keep replies concise.',
    ),
  ];
  for (var i = 1; i <= pairs; i++) {
    out.add(
      ChatMessage.user(
        'Turn $i question: how did llama.cpp and LiteRT-LM compare on TECNO CH7n '
        'for prompt $i with latency, memory MB, and battery energy mAh?',
      ),
    );
    out.add(
      ChatMessage.assistant(
        'Turn $i update: llama.cpp reached 9.01 tok/s at 2290 MB RAM while '
        'LiteRT-LM timed out on Mali GPU after 60s. Energy averaged 2.93 mAh.',
      ),
    );
  }
  return out;
}

void main() {
  setUpAll(() {
    registerFallbackValue(FakeTokenBudgetRequest());
    registerFallbackValue(HeuristicTokenEstimator());
    registerFallbackValue(const ChatMessage.user('fallback'));
  });

  group('Models & validation', () {
    test('ChatMessage constructors, copyWith, and MessageRole wire names', () {
      const sys = ChatMessage.system('sys');
      const usr = ChatMessage.user('usr', pinned: true);
      const ast = ChatMessage.assistant('ast');
      const tl = ChatMessage(
          role: MessageRole.tool, content: 'tl', metadata: {'id': 1});

      expect(sys.role, MessageRole.system);
      expect(sys.isMandatory, isTrue);
      expect(usr.role, MessageRole.user);
      expect(usr.pinned, isTrue);
      expect(ast.role, MessageRole.assistant);
      expect(tl.role, MessageRole.tool);
      expect(tl.metadata['id'], 1);

      final roundTrip = ChatMessage.fromJson({
        'role': 'user',
        'content': 'hi',
        'pinned': true,
      });
      expect(roundTrip.pinned, isTrue);

      final modified = ast.copyWith(content: 'updated', pinned: true);
      expect(modified.content, 'updated');
      expect(modified.pinned, isTrue);
      expect(modified.role, MessageRole.assistant);
      expect(MessageRole.values.map((r) => r.wireName),
          containsAll(['system', 'user', 'assistant', 'tool']));
    });

    test('GuardStrategy.fromWireName handles valid and invalid names', () {
      expect(GuardStrategy.fromWireName('sliding_window'),
          GuardStrategy.slidingWindow);
      expect(GuardStrategy.fromWireName('head_tail'), GuardStrategy.headTail);
      expect(GuardStrategy.fromWireName('extractive_summary'),
          GuardStrategy.extractiveSummary);
      expect(() => GuardStrategy.fromWireName('unknown'), throwsArgumentError);
    });

    test(
        'TokenBudgetRequest.validate rejects invalid budgets and copyWith works',
        () {
      final base = TokenBudgetRequest(
        messages: _sampleHistory(pairs: 2),
        targetTokenBudget: 512,
        reserveOutputTokens: 128,
      );
      expect(base.effectiveBudget, 384);
      final copied = base.copyWith(
        strategy: GuardStrategy.slidingWindow,
        providerId: 'groq',
        modelId: 'llama-3.1-8b-instant',
        headTurnCount: 1,
      );
      expect(copied.strategy, GuardStrategy.slidingWindow);
      expect(copied.providerId, 'groq');
      expect(copied.modelId, 'llama-3.1-8b-instant');
      expect(copied.headTurnCount, 1);

      expect(
        () => const TokenBudgetRequest(messages: [], targetTokenBudget: 0)
            .validate(),
        throwsArgumentError,
      );
      expect(
        () => const TokenBudgetRequest(
          messages: [],
          targetTokenBudget: 100,
          reserveOutputTokens: -1,
        ).validate(),
        throwsArgumentError,
      );
      expect(
        () => const TokenBudgetRequest(
          messages: [],
          targetTokenBudget: 100,
          reserveOutputTokens: 100,
        ).validate(),
        throwsArgumentError,
      );
      expect(
        () => const TokenBudgetRequest(
          messages: [],
          targetTokenBudget: 100,
          headTurnCount: -1,
        ).validate(),
        throwsArgumentError,
      );
    });
  });

  group('Estimators & calibration', () {
    test(
        'HeuristicTokenEstimator handles empty, ASCII, CJK, and provider framings',
        () {
      final est = HeuristicTokenEstimator();
      expect(est.countTextTokens(''), 0);
      expect(est.countTextTokens('   '), 1);
      expect(est.countTextTokens('hello world!'), greaterThan(0));
      expect(est.countTextTokens('你好世界测试'), greaterThanOrEqualTo(4));

      for (final p in [
        'openai',
        'gemini',
        'anthropic',
        'groq',
        'openrouter',
        'local',
        'other'
      ]) {
        final f = est.framingFor(p);
        expect(f.perMessageTokens, greaterThanOrEqualTo(0));
        final count = est.countConversationTokens(_sampleHistory(pairs: 1),
            providerId: p);
        expect(count, greaterThan(0));
      }
      expect(est.countConversationTokens(const []), 0);
    });

    test(
        'TokenCalibration and CalibratedTokenEstimator fit scales and compute errors',
        () {
      const obs = <TokenObservation>[
        TokenObservation(estimated: 100, actual: 105),
        TokenObservation(estimated: 200, actual: 220),
        TokenObservation(estimated: 300, actual: 300),
      ];
      expect(obs.first.errorPct, closeTo(-4.76, 0.1));
      expect(const TokenObservation(estimated: 10, actual: 0).errorPct, 0);

      final medianScale = TokenCalibration.fitScale(obs);
      expect(medianScale, closeTo(1.05, 1e-6));
      expect(
        TokenCalibration.fitScale(obs.take(2).toList()),
        closeTo(1.075, 1e-6),
      );
      expect(TokenCalibration.fitScaleLeastSquares(obs), greaterThan(1.0));
      expect(TokenCalibration.meanAbsErrorPct(obs), greaterThan(0));
      expect(TokenCalibration.meanAbsErrorPct(const []), 0);
      expect(TokenCalibration.maxAbsErrorPct(obs), closeTo(9.09, 0.1));

      expect(() => TokenCalibration.fitScale(const []), throwsArgumentError);
      expect(() => TokenCalibration.fitScaleLeastSquares(const []),
          throwsArgumentError);

      final cal = CalibratedTokenEstimator(
        HeuristicTokenEstimator(),
        scales: const {'openai': 1.1},
      );
      expect(cal.scales['openai'], 1.1);
      expect(cal.framingFor('openai').perMessageTokens, 3);
      final raw = cal.base.countTextTokens('adaptive runtime architecture');
      final scaled = cal.countTextTokens('adaptive runtime architecture',
          providerId: 'openai');
      expect(scaled, greaterThanOrEqualTo(raw));

      final fitted = cal.calibrate('anthropic', obs);
      expect(fitted, closeTo(1.05, 1e-6));
      expect(
          () => CalibratedTokenEstimator(HeuristicTokenEstimator(),
              scales: const {'bad': 0}),
          throwsArgumentError);
      expect(
          () => CalibratedTokenEstimator(HeuristicTokenEstimator(),
              scales: const {'bad': double.nan}),
          throwsArgumentError);
    });
  });

  group('ProviderPricingCatalog', () {
    test('lookup handles exact, dated prefix, wildcard, unknown, and overrides',
        () {
      final catalog = ProviderPricingCatalog();
      expect(catalog.entries, isNotEmpty);

      final exact = catalog.lookup('openai', 'gpt-4o-mini');
      expect(exact?.inputUsdPerMTok, 0.15);
      expect(exact?.toJson()['model_id'], 'gpt-4o-mini');

      final roundTrip = ModelPricing.fromJson(exact!.toJson());
      expect(roundTrip.costUsd(inputTokens: 1000000, outputTokens: 500000),
          closeTo(0.45, 1e-9));

      final dated = catalog.lookup('openai', 'gpt-4o-mini-2024-07-18');
      expect(dated?.modelId, 'gpt-4o-mini');

      final local = catalog.lookup('local', 'llama-3.2-1b');
      expect(local?.inputUsdPerMTok, 0);

      expect(catalog.lookup('unknown_provider', 'x'), isNull);
      expect(
          catalog.estimateCostUsd(
              providerId: 'openai', modelId: 'gpt-4o-mini', inputTokens: 1000),
          isNotNull);
      expect(
          catalog.estimateCostUsd(
              providerId: 'unknown', modelId: 'x', inputTokens: 1000),
          isNull);

      final overridden = catalog.withOverrides(const [
        ModelPricing(
            providerId: 'tokenharbor',
            modelId: 'mimo-v2.6-flash:free',
            inputUsdPerMTok: 0,
            outputUsdPerMTok: 0),
      ]);
      expect(
          overridden
              .lookup('tokenharbor', 'mimo-v2.6-flash:free')
              ?.inputUsdPerMTok,
          0);
    });
  });

  group('TokenGuard & all 3 strategies', () {
    test('passes through unchanged when already within budget', () {
      final guard = TokenGuard();
      final history = _sampleHistory(pairs: 1);
      final result = guard.enforceBudget(
        TokenBudgetRequest(
          messages: history,
          targetTokenBudget: 4000,
          providerId: 'openai',
          modelId: 'gpt-4o-mini',
        ),
      );
      expect(result.trimmedMessages.length, history.length);
      expect(result.droppedMessageCount, 0);
      expect(result.wasTrimmed, isFalse);
      expect(result.budgetExceededWarning, isFalse);
      expect(result.tokenReductionRatio, 0);
      expect(result.toJson()['strategy'], 'head_tail');
      expect(result.toString(), contains('head_tail'));
    });

    test(
        'enforces budget 100% across sliding_window, head_tail, and extractive_summary',
        () {
      final guard = TokenGuard();
      final history = _sampleHistory(pairs: 15);
      for (final strategy in GuardStrategy.values) {
        for (final budget in const [256, 512, 1024]) {
          final res = guard.enforceBudget(
            TokenBudgetRequest(
              messages: history,
              targetTokenBudget: budget,
              reserveOutputTokens: 64,
              providerId: 'openai',
              modelId: 'gpt-4o-mini',
              strategy: strategy,
            ),
          );
          expect(res.estimatedInputTokens, lessThanOrEqualTo(budget - 64));
          expect(res.trimmedMessages.first.role, MessageRole.system);
          expect(res.droppedMessageCount, greaterThan(0));
          expect(res.droppedTokens + res.compressedTokens, greaterThan(0));
          expect(res.tokenReductionRatio, greaterThan(0));
          expect(res.estimatedSavingsUsd, greaterThan(0));
          expect(res.strategyApplied, strategy);
        }
      }
    });

    test('truncates oversized single turn cleanly at word/sentence boundaries',
        () {
      final guard = TokenGuard();
      final huge = List<String>.generate(
        80,
        (i) =>
            'Sentence number $i explains Lyapunov queue stability on Android devices.',
      ).join(' ');
      final res = guard.enforceBudget(
        TokenBudgetRequest(
          messages: [ChatMessage.user(huge)],
          targetTokenBudget: 120,
          strategy: GuardStrategy.slidingWindow,
        ),
      );
      expect(res.estimatedInputTokens, lessThanOrEqualTo(120));
      expect(res.trimmedMessages.length, 1);
      expect(res.compressedTokens, greaterThan(0));
    });

    test('hard safety clamp enforces budget even if custom strategy overflows',
        () {
      final mockStrategy = MockContextStrategy();
      final oversized = _sampleHistory(pairs: 8);
      when(() => mockStrategy.apply(any(), any(), any())).thenReturn(
        StrategyOutcome(messages: oversized),
      );

      final guard = TokenGuard(
        strategies: {GuardStrategy.headTail: mockStrategy},
      );
      final res = guard.enforceBudget(
        TokenBudgetRequest(
          messages: oversized,
          targetTokenBudget: 150,
          strategy: GuardStrategy.headTail,
        ),
      );
      expect(res.estimatedInputTokens, lessThanOrEqualTo(150));
      verify(() => mockStrategy.apply(any(), any(), 150)).called(1);
    });

    test('uses mocktail TokenEstimator for estimateTokens and estimateCostUsd',
        () {
      final mockEst = MockTokenEstimator();
      when(() => mockEst.countConversationTokens(any(),
          providerId: any(named: 'providerId'))).thenReturn(250);
      final guard = TokenGuard(estimator: mockEst);
      expect(
          guard.estimateTokens(const [ChatMessage.user('hi')],
              providerId: 'groq'),
          250);
      expect(
        guard.estimateCostUsd(
            providerId: 'openai',
            modelId: 'gpt-4o-mini',
            inputTokens: 1000,
            outputTokens: 500),
        greaterThan(0),
      );
      expect(
        guard.estimateCostUsd(providerId: 'unknown', inputTokens: 1000),
        0.0,
      );
    });
  });
}
