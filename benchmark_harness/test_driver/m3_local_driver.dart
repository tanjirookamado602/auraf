import 'dart:convert';
import 'dart:io';

import 'package:auraf_benchmark_harness/runners/local_runtimes/local_model_catalog.dart';
import 'package:auraf_benchmark_harness/runners/local_runtimes/m3_raw_export.dart';
import 'package:integration_test/integration_test_driver.dart';

/// Host-side Flutter Driver receiving M3 local runtime results from the phone
/// and writing (or merging when `AURAF_M3_APPEND=true`) into
/// `results/m3_model_comparison/`.
Future<void> main() {
  return integrationDriver(
    responseDataCallback: (Map<String, dynamic>? data) async {
      if (data == null) return;
      final dir = Directory(
        Platform.environment['AURAF_M3_RESULTS_DIR'] ??
            '../results/m3_model_comparison',
      );
      await dir.create(recursive: true);

      final appendMode = Platform.environment['AURAF_M3_APPEND'] == 'true';
      final newJsonl = data['local_raw_runs_jsonl'] as String?;

      if (appendMode && newJsonl != null) {
        final mergedByKey = <String, M3RawRunEntry>{};
        void ingestJsonl(String raw) {
          for (final line in raw.split('\n')) {
            final trimmed = line.trim();
            if (trimmed.isEmpty) continue;
            final map = jsonDecode(trimmed) as Map<String, dynamic>;
            final entry = M3RawRunEntry(
              candidateId: map['candidate_id'] as String,
              promptId: map['prompt_id'] as String,
              repetition: (map['repetition'] as num).toInt(),
              runtime: LocalRuntimeEngine.parse(
                map['runtime_or_provider'] as String,
              ),
              modelId: map['model_id'] as String,
              quantization: map['quantization'] as String,
              deviceModel: map['device_model'] as String,
              ttftMs: (map['ttft_ms'] as num).toDouble(),
              totalLatencyMs: (map['total_latency_ms'] as num).toDouble(),
              tokensPerSec: (map['tokens_per_sec'] as num).toDouble(),
              peakMemoryMb: (map['peak_memory_mb'] as num).toDouble(),
              energyMah: (map['energy_mah'] as num).toDouble(),
              tempCelsius: (map['temp_celsius'] as num).toDouble(),
              promptTokens: (map['prompt_tokens'] as num).toInt(),
              outputTokens: (map['output_tokens'] as num).toInt(),
              responseText: map['response_text'] as String,
              succeeded: map['succeeded'] as bool,
              disqualified: (map['disqualified'] as num).toInt() != 0,
              notes: (map['notes'] as String?) ?? '',
            );
            final key =
                '${entry.candidateId}|${entry.promptId}|${entry.repetition}|${entry.deviceModel}';
            mergedByKey[key] = entry;
          }
        }

        final existingFile = File('${dir.path}/local_raw_runs.jsonl');
        if (await existingFile.exists()) {
          ingestJsonl(await existingFile.readAsString());
        }
        ingestJsonl(newJsonl);

        final merged = mergedByKey.values.toList();
        await File('${dir.path}/local_raw_runs.jsonl')
            .writeAsString(M3RawExporter.toJsonLines(merged));
        await File('${dir.path}/local_raw_runs.csv')
            .writeAsString(M3RawExporter.toRawCsv(merged));
        final summary = M3RawExporter.aggregateLocalCandidates(merged);
        await File('${dir.path}/local_summary.csv')
            .writeAsString(M3RawExporter.toRankedCsv(summary));
      } else {
        Future<void> writeText(String key, String fileName) async {
          final value = data[key];
          if (value is String) {
            await File('${dir.path}/$fileName').writeAsString(value);
          }
        }

        await writeText('local_raw_runs_csv', 'local_raw_runs.csv');
        await writeText('local_raw_runs_jsonl', 'local_raw_runs.jsonl');
        await writeText('local_summary_csv', 'local_summary.csv');
      }

      final meta = data['local_run_meta_json'];
      if (meta is String) {
        await File('${dir.path}/local_run_meta.json').writeAsString(meta);
      }
      stdout.writeln('AURAF M3 local results written to ${dir.absolute.path}');
    },
  );
}
