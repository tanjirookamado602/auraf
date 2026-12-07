import 'dart:convert';
import 'dart:io';

import 'package:token_guard/token_guard.dart';

class _EvalConversation {
  const _EvalConversation({
    required this.id,
    required this.messages,
    required this.expectedFacts,
  });

  final String id;
  final List<ChatMessage> messages;
  final List<String> expectedFacts;
}

class _ApiTarget {
  const _ApiTarget({
    required this.providerId,
    required this.modelId,
    required this.endpoint,
    required this.apiKey,
    required this.pricingProvider,
    required this.pricingModel,
  });

  final String providerId;
  final String modelId;
  final Uri endpoint;
  final String apiKey;
  final String pricingProvider;
  final String pricingModel;
}

class _LlmCallResult {
  const _LlmCallResult({
    required this.text,
    required this.promptTokens,
    required this.completionTokens,
    required this.latencyMs,
  });

  final String text;
  final int promptTokens;
  final int completionTokens;
  final double latencyMs;
}

List<_EvalConversation> _buildConversations() {
  List<ChatMessage> buildTurns({
    required String sys,
    required String anchorUser,
    required String anchorAssistant,
    required String finalQuestion,
    required String topic,
  }) {
    final msgs = <ChatMessage>[
      ChatMessage.system(sys),
      ChatMessage.user(anchorUser),
      ChatMessage.assistant(anchorAssistant),
    ];
    for (var i = 1; i <= 18; i++) {
      msgs.add(
        ChatMessage.user(
          'Intermediate log $i for $topic: please confirm you recorded '
          'iteration $i telemetry batch (CPU load ${(35 + i) % 90}%, '
          'heap ${(180 + i * 7)} MB, RSS ${(620 + i * 11)} MB, '
          'battery ${(4120 - i * 8)} mV, ambient temp ${(31.0 + i * 0.2).toStringAsFixed(1)} C) '
          'and keep this turn in our session trace for auditability.',
        ),
      );
      msgs.add(
        ChatMessage.assistant(
          'Recorded iteration $i for $topic: CPU ${(35 + i) % 90}%, '
          'heap ${(180 + i * 7)} MB, RSS ${(620 + i * 11)} MB, '
          'voltage ${(4120 - i * 8)} mV, temperature ${(31.0 + i * 0.2).toStringAsFixed(1)} C. '
          'All telemetry buffers remain nominal and queued for aggregation.',
        ),
      );
    }
    msgs.add(ChatMessage.user(finalQuestion));
    return msgs;
  }

  return [
    _EvalConversation(
      id: 'conv_auraf_m3',
      messages: buildTurns(
        sys:
            'You are AURAF Assistant. Answer concisely using exact numbers from the conversation.',
        anchorUser:
            'Anchor benchmark facts on TECNO CH7n: qwen2_5_1_5b_q4_llamacpp achieved 9.008 tok/s '
            'with 2290.50 MB peak RAM, while llama3_2_1b_q8_llamacpp achieved 1910.38 ms TTFT and '
            '2.06 mAh energy. LiteRT-LM timed out at 60s on Mali GPU.',
        anchorAssistant:
            'Stored TECNO CH7n anchor results: qwen2_5_1_5b_q4_llamacpp (9.008 tok/s, 2290.50 MB RAM), '
            'llama3_2_1b_q8_llamacpp (1910.38 ms TTFT, 2.06 mAh), LiteRT-LM (60s GPU timeout).',
        finalQuestion:
            'Based strictly on our anchor results above, state the exact tok/s of '
            'qwen2_5_1_5b_q4_llamacpp, the TTFT in ms of llama3_2_1b_q8_llamacpp, and what happened to LiteRT-LM.',
        topic: 'M3 TECNO CH7n',
      ),
      expectedFacts: const ['9.008', '1910.38', 'LiteRT-LM', '60'],
    ),
    _EvalConversation(
      id: 'conv_lyapunov_ctrl',
      messages: buildTurns(
        sys:
            'You are AURAF Assistant. Answer concisely using exact numbers from the conversation.',
        anchorUser:
            'Anchor Lyapunov parameters: penalty weight V = 2.5, thermal ceiling = 42.0 C, '
            'energy virtual queue Q_e, quality virtual queue Q_q, and minimum voltage = 3600 mV.',
        anchorAssistant:
            'Stored Lyapunov control config: V = 2.5, thermal ceiling 42.0 C, '
            'virtual queues Q_e and Q_q, minimum battery voltage 3600 mV.',
        finalQuestion:
            'Recall the exact anchor Lyapunov parameters: what are V, the thermal ceiling in C, '
            'the two virtual queue names, and the minimum voltage in mV?',
        topic: 'Lyapunov Control',
      ),
      expectedFacts: const ['2.5', '42.0', 'Q_e', 'Q_q', '3600'],
    ),
    _EvalConversation(
      id: 'conv_token_guard_spec',
      messages: buildTurns(
        sys:
            'You are AURAF Assistant. Answer concisely using exact numbers from the conversation.',
        anchorUser:
            'Anchor M4 acceptance gates: token estimation error <= 5%, budget compliance = 100%, '
            'token and cost savings >= 40%, quality drop <= 0.05, and test coverage >= 80%.',
        anchorAssistant:
            'Stored M4 acceptance gates: <= 5% estimation error, 100% budget compliance, '
            '>= 40% token/cost savings, <= 0.05 quality drop, >= 80% coverage.',
        finalQuestion:
            'List the five exact numeric M4 acceptance gate thresholds from our anchor message.',
        topic: 'M4 TokenGuard Gates',
      ),
      expectedFacts: const ['5%', '100%', '40%', '0.05', '80%'],
    ),
  ];
}

Future<_LlmCallResult> _callOpenAiCompatible(
  HttpClient client,
  _ApiTarget target,
  List<ChatMessage> messages, {
  int maxTokens = 512,
}) async {
  for (var attempt = 0; attempt < 4; attempt++) {
    final sw = Stopwatch()..start();
    final req = await client.postUrl(target.endpoint);
    req.headers.set('Authorization', 'Bearer ${target.apiKey}');
    req.headers.set('Content-Type', 'application/json');
    req.add(
      utf8.encode(
        jsonEncode(<String, Object?>{
          'model': target.modelId,
          'messages': messages
              .map((m) => <String, String>{
                    'role': m.role.wireName,
                    'content': m.content
                  })
              .toList(),
          'max_tokens': maxTokens,
          'temperature': 0.0,
        }),
      ),
    );
    final resp = await req.close().timeout(const Duration(seconds: 60));
    final body = await resp.transform(utf8.decoder).join();
    sw.stop();

    if (resp.statusCode == 429 && attempt < 3) {
      await Future<void>.delayed(Duration(seconds: 12 * (attempt + 1)));
      continue;
    }
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw HttpException('HTTP ${resp.statusCode}: $body');
    }
    final json = jsonDecode(body) as Map<String, dynamic>;
    final choices = json['choices'] as List<dynamic>;
    final msg = (choices.first as Map<String, dynamic>)['message']
        as Map<String, dynamic>;
    final text = (msg['content'] as String?) ?? '';
    final usage = json['usage'] as Map<String, dynamic>?;
    final promptTokens = (usage?['prompt_tokens'] as num?)?.toInt() ?? 0;
    final completionTokens =
        (usage?['completion_tokens'] as num?)?.toInt() ?? 0;
    return _LlmCallResult(
      text: text,
      promptTokens: promptTokens,
      completionTokens: completionTokens,
      latencyMs: sw.elapsedMicroseconds / 1000.0,
    );
  }
  throw StateError(
      'Exhausted retries for ${target.providerId}/${target.modelId}');
}

double _scoreFacts(String response, List<String> expectedFacts) {
  if (expectedFacts.isEmpty) return 1.0;
  final lower = response.toLowerCase();
  var matched = 0;
  for (final fact in expectedFacts) {
    if (lower.contains(fact.toLowerCase())) {
      matched++;
    }
  }
  return matched / expectedFacts.length;
}

Future<void> main(List<String> args) async {
  final env = Platform.environment;
  final targets = <_ApiTarget>[];

  final thKey1 = env['TOKENHARBOR_API_KEY_1'] ?? env['TOKENHARBOR_API_KEY'];
  if (thKey1 != null && thKey1.isNotEmpty) {
    targets.add(
      _ApiTarget(
        providerId: 'tokenharbor_mimo',
        modelId: env['TOKENHARBOR_MODEL_1'] ?? 'mimo-v2.6-flash:free',
        endpoint: Uri.parse('https://tokenharbor.ai/v1/chat/completions'),
        apiKey: thKey1,
        pricingProvider: 'openai',
        pricingModel: 'gpt-4o-mini',
      ),
    );
  }
  final thKey2 = env['TOKENHARBOR_API_KEY_2'];
  if (thKey2 != null && thKey2.isNotEmpty) {
    targets.add(
      _ApiTarget(
        providerId: 'tokenharbor_deepseek',
        modelId: env['TOKENHARBOR_MODEL_2'] ?? 'deepseek-v4.1-flash:free',
        endpoint: Uri.parse('https://tokenharbor.ai/v1/chat/completions'),
        apiKey: thKey2,
        pricingProvider: 'openai',
        pricingModel: 'gpt-4o-mini',
      ),
    );
  }
  final groqKey = env['GROQ_API_KEY'];
  if (groqKey != null && groqKey.isNotEmpty) {
    targets.add(
      _ApiTarget(
        providerId: 'groq',
        modelId: env['AURAF_GROQ_MODEL'] ?? 'openai/gpt-oss-120b',
        endpoint: Uri.parse('https://api.groq.com/openai/v1/chat/completions'),
        apiKey: groqKey,
        pricingProvider: 'groq',
        pricingModel: 'llama-3.3-70b-versatile',
      ),
    );
  }

  if (targets.isEmpty) {
    stderr.writeln('No API keys found in environment.');
    exit(1);
  }

  final outPath = '../../results/m4_token_guard/api_ab_comparison.csv';
  final outFile = File(outPath);
  await outFile.parent.create(recursive: true);

  final baseEst = HeuristicTokenEstimator();
  final calEst = CalibratedTokenEstimator(baseEst);
  final pricing = ProviderPricingCatalog();
  final conversations = _buildConversations();
  final client = HttpClient();

  final rows = <String>[
    'conversation_id,turn_count,provider_id,model_id,strategy,budget_tokens,'
        'mode,estimated_prompt_tokens,api_reported_prompt_tokens,estimation_error_pct,'
        'completion_tokens,input_cost_usd,quality_score,latency_ms',
  ];

  try {
    // 1. Calibrate each provider using the first conversation (without guard) + 1 short prompt.
    for (final target in targets) {
      stdout.writeln('Calibrating ${target.providerId}/${target.modelId}...');
      final obs = <TokenObservation>[];
      for (final conv in conversations) {
        final est = baseEst.countConversationTokens(conv.messages,
            providerId: target.providerId);
        final res = await _callOpenAiCompatible(client, target, conv.messages,
            maxTokens: 256);
        if (res.promptTokens > 0) {
          obs.add(TokenObservation(estimated: est, actual: res.promptTokens));
        }
      }
      if (obs.isNotEmpty) {
        final scale = calEst.calibrate(target.providerId, obs);
        stdout.writeln('  fitted scale=${scale.toStringAsFixed(4)}');
      }
    }

    // 2. Run A/B trials across all conversations & strategies.
    const strategies = <GuardStrategy>[
      GuardStrategy.headTail,
      GuardStrategy.extractiveSummary,
    ];
    const budgetTokens = 768;

    for (final target in targets) {
      final guard = TokenGuard(estimator: calEst, pricing: pricing);
      for (final conv in conversations) {
        // Baseline: without_token_guard
        final baseEstTokens =
            guard.estimateTokens(conv.messages, providerId: target.providerId);
        final baseCall = await _callOpenAiCompatible(
            client, target, conv.messages,
            maxTokens: 512);
        final baseCost = guard.estimateCostUsd(
          providerId: target.pricingProvider,
          modelId: target.pricingModel,
          inputTokens: baseCall.promptTokens,
        );
        final baseErr = baseCall.promptTokens == 0
            ? 0.0
            : (baseEstTokens - baseCall.promptTokens) /
                baseCall.promptTokens *
                100.0;
        final baseQuality = _scoreFacts(baseCall.text, conv.expectedFacts);

        rows.add(
          '${conv.id},${conv.messages.length},${target.providerId},${target.modelId},'
          'none,4096,without_token_guard,$baseEstTokens,${baseCall.promptTokens},'
          '${baseErr.toStringAsFixed(2)},${baseCall.completionTokens},'
          '${baseCost.toStringAsFixed(6)},${baseQuality.toStringAsFixed(3)},'
          '${baseCall.latencyMs.toStringAsFixed(2)}',
        );
        stdout.writeln(
          '[${target.providerId}] ${conv.id} baseline: '
          'est=$baseEstTokens api=${baseCall.promptTokens} err=${baseErr.toStringAsFixed(2)}% '
          'q=${baseQuality.toStringAsFixed(2)}',
        );

        for (final strat in strategies) {
          final guarded = guard.enforceBudget(
            TokenBudgetRequest(
              messages: conv.messages,
              targetTokenBudget: budgetTokens,
              providerId: target.providerId,
              modelId: target.modelId,
              strategy: strat,
              headTurnCount: 2,
            ),
          );
          final call = await _callOpenAiCompatible(
            client,
            target,
            guarded.trimmedMessages,
            maxTokens: 512,
          );
          final cost = guard.estimateCostUsd(
            providerId: target.pricingProvider,
            modelId: target.pricingModel,
            inputTokens: call.promptTokens,
          );
          final err = call.promptTokens == 0
              ? 0.0
              : (guarded.estimatedInputTokens - call.promptTokens) /
                  call.promptTokens *
                  100.0;
          final quality = _scoreFacts(call.text, conv.expectedFacts);

          rows.add(
            '${conv.id},${conv.messages.length},${target.providerId},${target.modelId},'
            '${strat.wireName},$budgetTokens,with_token_guard,${guarded.estimatedInputTokens},'
            '${call.promptTokens},${err.toStringAsFixed(2)},${call.completionTokens},'
            '${cost.toStringAsFixed(6)},${quality.toStringAsFixed(3)},'
            '${call.latencyMs.toStringAsFixed(2)}',
          );
          stdout.writeln(
            '[${target.providerId}] ${conv.id} ${strat.wireName}: '
            'est=${guarded.estimatedInputTokens} api=${call.promptTokens} err=${err.toStringAsFixed(2)}% '
            'q=${quality.toStringAsFixed(2)}',
          );
        }
      }
    }
  } finally {
    client.close();
  }

  await outFile.writeAsString('${rows.join('\n')}\n');
  stdout.writeln('Wrote ${rows.length - 1} rows to $outPath');
}
