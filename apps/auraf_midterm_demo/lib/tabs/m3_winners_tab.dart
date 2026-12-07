import 'package:flutter/material.dart';

import '../data/demo_data.dart';

class M3WinnersTab extends StatelessWidget {
  const M3WinnersTab({super.key});

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        Text(
          'M3 Locked Winners (28-Prompt Suite)',
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
        ),
        const SizedBox(height: 4),
        Text(
          'Combined on-device + cloud leaderboard from '
          'analysis/m3_m4_reports/m3_locked_winners.json.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        ...m3LockedWinners.map(
          (w) => Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: <Widget>[
                      Chip(label: Text(w.badge)),
                      Text(
                        'Score: ${w.score}',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    w.candidate,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  Text(
                    '${w.pool} • ${w.device}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Quality: ${w.quality} | TTFT: ${w.ttftMs} | Speed: ${w.tokPerSec}',
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        const Card(
          child: Padding(
            padding: EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  'Cross-Device Runtime Findings (TECNO CH7n + vivo V2546)',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                SizedBox(height: 6),
                Text(
                  '• llama.cpp ran 1B–1.5B Q4/Q8 models reliably on both '
                  'MediaTek (Android 12) and Snapdragon (Android 16).\n'
                  '• LiteRT-LM 1.5B–1.7B hit Android LMK on CPU (:nocache) '
                  'or 60s timeout / delegate errors on Mali/Adreno GPUs.\n'
                  '• 3.8B (Phi-3.5-mini Q8) hit the 7.4 GB RAM ceiling on vivo V2546.',
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
