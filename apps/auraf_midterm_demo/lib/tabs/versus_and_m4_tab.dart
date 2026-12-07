import 'package:flutter/material.dart';

import '../data/demo_data.dart';

class VersusAndM4Tab extends StatelessWidget {
  const VersusAndM4Tab({super.key});

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        Text(
          'M4 Live Cloud A/B Gates',
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
        ),
        const SizedBox(height: 4),
        Text(
          'Measured across 27 runs on Groq, DeepSeek, and MiMo '
          '(results/m4_token_guard/api_ab_comparison.csv).',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        ...m4GateMetrics.map(
          (gate) => Card(
            child: ListTile(
              leading: Icon(
                gate.passed ? Icons.check_circle : Icons.cancel,
                color: gate.passed ? Colors.green : Colors.red,
              ),
              title: Text(gate.name),
              subtitle: Text('Gate: ${gate.rule}'),
              trailing: Text(
                gate.measured,
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  color: Colors.teal,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          'token_guard vs. Competitors',
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
        ),
        const SizedBox(height: 8),
        Card(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              columns: const <DataColumn>[
                DataColumn(label: Text('Package / Tool')),
                DataColumn(label: Text('Runtime')),
                DataColumn(label: Text('Token Counting')),
                DataColumn(label: Text('Context Trimming')),
                DataColumn(label: Text('USD Cost')),
                DataColumn(label: Text('Offline Mobile')),
              ],
              rows: competitorRows
                  .map(
                    (row) => DataRow(
                      selected: row.tool.startsWith('AURAF'),
                      cells: <DataCell>[
                        DataCell(
                          Text(
                            row.tool,
                            style: TextStyle(
                              fontWeight: row.tool.startsWith('AURAF')
                                  ? FontWeight.bold
                                  : FontWeight.normal,
                            ),
                          ),
                        ),
                        DataCell(Text(row.platform)),
                        DataCell(Text(row.multiProviderCount)),
                        DataCell(Text(row.trimming)),
                        DataCell(Text(row.costEstimate)),
                        DataCell(Text(row.offlineMobile)),
                      ],
                    ),
                  )
                  .toList(),
            ),
          ),
        ),
      ],
    );
  }
}
