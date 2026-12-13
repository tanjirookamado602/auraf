import 'package:flutter/material.dart';
import 'package:token_guard/token_guard.dart';

import '../data/demo_data.dart';
import '../data/live_cloud_client.dart';

enum PlaygroundMode { noGuard, slidingWindow, headTail, extractiveSummary }

class TokenGuardPlaygroundTab extends StatefulWidget {
  const TokenGuardPlaygroundTab({super.key});

  @override
  State<TokenGuardPlaygroundTab> createState() =>
      _TokenGuardPlaygroundTabState();
}

class _TokenGuardPlaygroundTabState extends State<TokenGuardPlaygroundTab> {
  final TokenGuard _guard = TokenGuard();
  final List<ChatMessage> _messages = buildDemoConversation();

  DemoProviderPreset _preset = demoProviderPresets.first;
  PlaygroundMode _mode = PlaygroundMode.headTail;
  double _budget = 260;

  String _liveProvider = 'gemini';
  bool _liveRunning = false;
  LiveCloudAbResult? _liveResult;
  String? _liveError;

  Future<void> _runLiveCloudAbTest(List<ChatMessage> trimmedMessages) async {
    setState(() {
      _liveRunning = true;
      _liveError = null;
    });
    try {
      final result = await LiveCloudClient.runAbTest(
        providerId: _liveProvider,
        fullMessages: _messages,
        trimmedMessages: trimmedMessages,
      );
      if (!mounted) return;
      setState(() {
        _liveResult = result;
        _liveRunning = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _liveError = e.toString();
        _liveRunning = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final sw = Stopwatch()..start();
    final originalTokens = _guard.estimateTokens(
      _messages,
      providerId: _preset.providerId,
    );
    final originalCost = _guard.estimateCostUsd(
      providerId: _preset.providerId,
      modelId: _preset.modelId,
      inputTokens: originalTokens,
    );

    final TokenBudgetResult? guardedResult;
    if (_mode == PlaygroundMode.noGuard) {
      guardedResult = null;
    } else {
      final strategy = switch (_mode) {
        PlaygroundMode.slidingWindow => GuardStrategy.slidingWindow,
        PlaygroundMode.headTail => GuardStrategy.headTail,
        PlaygroundMode.extractiveSummary => GuardStrategy.extractiveSummary,
        PlaygroundMode.noGuard => GuardStrategy.headTail,
      };
      guardedResult = _guard.enforceBudget(
        TokenBudgetRequest(
          messages: _messages,
          targetTokenBudget: _budget.round(),
          providerId: _preset.providerId,
          modelId: _preset.modelId,
          strategy: strategy,
          headTurnCount: 2,
        ),
      );
    }
    sw.stop();

    final outputMessages =
        guardedResult?.trimmedMessages ?? List<ChatMessage>.unmodifiable(_messages);
    final outputTokens = guardedResult?.estimatedInputTokens ?? originalTokens;
    final outputCost = guardedResult?.estimatedInputCostUsd ?? originalCost;
    final savedPct = originalTokens == 0
        ? 0.0
        : (1 - outputTokens / originalTokens) * 100.0;
    final savedUsd = originalCost - outputCost;
    final withinBudget =
        _mode == PlaygroundMode.noGuard || outputTokens <= _budget.round();

    final retainedEarlyConstraint = outputMessages.any(
      (m) => m.content.contains('TECNO CH7n') && m.content.contains('3000 ms'),
    );

    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        _buildControlsCard(context),
        const SizedBox(height: 12),
        _buildMetricsGrid(
          context: context,
          originalTokens: originalTokens,
          outputTokens: outputTokens,
          savedPct: savedPct,
          savedUsd: savedUsd,
          elapsedUs: sw.elapsedMicroseconds,
          withinBudget: withinBudget,
          retainedEarlyConstraint: retainedEarlyConstraint,
        ),
        const SizedBox(height: 12),
        _buildLiveCloudCard(context, outputMessages),
        const SizedBox(height: 12),
        _buildMessagesCard(context, outputMessages),
      ],
    );
  }

  Widget _buildLiveCloudCard(
    BuildContext context,
    List<ChatMessage> trimmedMessages,
  ) {
    final result = _liveResult;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              'Live Cloud A/B Test (Real API)',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
            ),
            const SizedBox(height: 4),
            Text(
              'Sends Full History vs. token_guard-trimmed history to a real Cloud API.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                DropdownButton<String>(
                  value: _liveProvider,
                  items: const [
                    DropdownMenuItem(value: 'gemini', child: Text('Gemini')),
                    DropdownMenuItem(value: 'groq', child: Text('Groq')),
                    DropdownMenuItem(
                        value: 'openrouter', child: Text('OpenRouter')),
                    DropdownMenuItem(
                        value: 'tokenharbor', child: Text('TokenHarbor')),
                  ],
                  onChanged: _liveRunning
                      ? null
                      : (v) {
                          if (v != null) setState(() => _liveProvider = v);
                        },
                ),
                FilledButton.icon(
                  onPressed: _liveRunning
                      ? null
                      : () => _runLiveCloudAbTest(trimmedMessages),
                  icon: _liveRunning
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.cloud_upload_outlined),
                  label: Text(
                    _liveRunning ? 'Calling API...' : 'Run Live A/B Test',
                  ),
                ),
              ],
            ),
            if (_liveError != null) ...[
              const SizedBox(height: 10),
              Text(
                _liveError!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            if (result != null) ...[
              const SizedBox(height: 12),
              Text(
                'Model: ${result.baseline.model}  |  '
                'Saved: ${result.tokensSaved} prompt tokens '
                '(${result.savingsPercent.toStringAsFixed(1)}%)',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              Text(
                'Without token_guard: ${result.baseline.promptTokens} prompt tok, '
                '${result.baseline.latencyMs} ms',
              ),
              Text(
                'With token_guard: ${result.guarded.promptTokens} prompt tok, '
                '${result.guarded.latencyMs} ms',
              ),
              const SizedBox(height: 8),
              Text(
                'Guarded Reply: ${result.guarded.replyText}',
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildControlsCard(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              'Interactive token_guard Playground',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
            ),
            const SizedBox(height: 4),
            Text(
              'Compare naive sliding-window trimming vs. head_tail and '
              'extractive_summary offline on the same 12-turn chat.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<DemoProviderPreset>(
              initialValue: _preset,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Provider & Model Pricing',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              items: demoProviderPresets
                  .map(
                    (p) => DropdownMenuItem<DemoProviderPreset>(
                      value: p,
                      child: Text(
                        p.label,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  )
                  .toList(),
              onChanged: (value) {
                if (value != null) setState(() => _preset = value);
              },
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                const Expanded(child: Text('Token Budget')),
                Text(
                  '${_budget.round()} tokens',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ],
            ),
            Slider(
              key: const Key('budget_slider'),
              value: _budget,
              min: 140,
              max: 600,
              divisions: 23,
              label: '${_budget.round()}',
              onChanged: (value) => setState(() => _budget = value),
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                _strategyChip(PlaygroundMode.noGuard, 'No Guard'),
                _strategyChip(
                  PlaygroundMode.slidingWindow,
                  'Sliding Window (Naive)',
                ),
                _strategyChip(PlaygroundMode.headTail, 'Head + Tail'),
                _strategyChip(
                  PlaygroundMode.extractiveSummary,
                  'Extractive Summary',
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _strategyChip(PlaygroundMode mode, String label) {
    return ChoiceChip(
      label: Text(label),
      selected: _mode == mode,
      onSelected: (_) => setState(() => _mode = mode),
    );
  }

  Widget _buildMetricsGrid({
    required BuildContext context,
    required int originalTokens,
    required int outputTokens,
    required double savedPct,
    required double savedUsd,
    required int elapsedUs,
    required bool withinBudget,
    required bool retainedEarlyConstraint,
  }) {
    final elapsedLabel =
        elapsedUs < 1000 ? '< 1 ms ($elapsedUs us)' : '${(elapsedUs / 1000).toStringAsFixed(2)} ms';

    return LayoutBuilder(
      builder: (context, constraints) {
        final tileWidth = (constraints.maxWidth - 8) / 2;
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            _metricTile(
              context,
              tileWidth,
              'Prompt Tokens',
              '$outputTokens / $originalTokens',
              withinBudget ? '100% Budget OK' : 'Over Budget!',
              withinBudget ? Colors.teal : Colors.red,
            ),
            _metricTile(
              context,
              tileWidth,
              'Tokens Saved',
              '${savedPct.toStringAsFixed(1)}%',
              'Saved \$${savedUsd.toStringAsFixed(6)}/req',
              Colors.indigo,
            ),
            _metricTile(
              context,
              tileWidth,
              'Early Constraints',
              retainedEarlyConstraint ? 'PRESERVED' : 'LOST',
              retainedEarlyConstraint
                  ? 'Device & TTFT facts kept'
                  : 'Dropped by window',
              retainedEarlyConstraint ? Colors.green : Colors.orange,
            ),
            _metricTile(
              context,
              tileWidth,
              'Local Latency',
              elapsedLabel,
              'Offline, \$0 extra API cost',
              Colors.blueGrey,
            ),
          ],
        );
      },
    );
  }

  Widget _metricTile(
    BuildContext context,
    double width,
    String title,
    String value,
    String subtitle,
    Color accent,
  ) {
    return SizedBox(
      width: width,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(title, style: Theme.of(context).textTheme.labelMedium),
              const SizedBox(height: 4),
              Text(
                value,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: accent,
                    ),
              ),
              const SizedBox(height: 2),
              Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMessagesCard(
    BuildContext context,
    List<ChatMessage> outputMessages,
  ) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              'Resulting Prompt Payload (${outputMessages.length} of ${_messages.length} turns)',
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
            ),
            const SizedBox(height: 8),
            ...outputMessages.map((msg) {
              final isSummary = msg.content.contains('summary') ||
                  msg.content.startsWith('[Summary');
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Theme.of(context)
                      .colorScheme
                      .surfaceContainerHighest
                      .withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: isSummary
                        ? Colors.amber
                        : Theme.of(context).colorScheme.outlineVariant,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      msg.role.wireName.toUpperCase(),
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                    ),
                    const SizedBox(height: 2),
                    Text(msg.content),
                  ],
                ),
              );
            }),
          ],
        ),
      ),
    );
  }
}
