import 'package:flutter/material.dart';
import 'package:token_guard/token_guard.dart';

import '../data/demo_data.dart';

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
        _buildMessagesCard(context, outputMessages),
      ],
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
