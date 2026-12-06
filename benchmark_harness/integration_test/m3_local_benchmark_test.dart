import 'dart:convert';
import 'dart:io';

import 'package:auraf/auraf_telemetry.dart';
import 'package:auraf_benchmark_harness/runners/local_runtimes/local_runtimes.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';

/// Milestone 3 On-Device Runtime Tryouts Integration Test (Assad Ullah).
///
/// Runs candidate local SLMs across `llama.cpp` (.gguf) and `LiteRT-LM`
/// (.litertlm) on the physical Android device with real 10 Hz `StateCollector`
/// telemetry, thermal cooldown checks, and exports raw responses + summary CSV
/// back to `results/m3_model_comparison/` via `test_driver/m3_local_driver.dart`.
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('M3 local runtimes benchmark (llama.cpp + LiteRT-LM)', (tester) async {
    const suite = String.fromEnvironment('AURAF_M3_SUITE', defaultValue: 'smoke');
    const candidateFilter = String.fromEnvironment('AURAF_M3_CANDIDATES');
    const maxPrompts = int.fromEnvironment('AURAF_M3_MAX_PROMPTS', defaultValue: 2);

    final onlyIds = candidateFilter.trim().isEmpty
        ? null
        : candidateFilter
            .split(',')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList();

    final candidates = LocalModelCatalog.selectSuite(
      suite: suite,
      onlyCandidateIds: onlyIds,
    );
    expect(candidates, isNotEmpty, reason: 'No M3 candidates selected');

    final prompts = await M3EvalPrompt.load(maxPrompts: maxPrompts);
    expect(prompts, isNotEmpty, reason: 'No evaluation prompts loaded');

    final collector = DeviceStateCollector();
    final probe = await collector.sample();
    expect(probe.availableRamMb, greaterThan(0));

    final tempDir = await getTemporaryDirectory();
    final appSupportDir = await getApplicationSupportDirectory();
    final extDir = await getExternalStorageDirectory();
    final cacheDir = Directory('${tempDir.path}/litert_cache');
    await cacheDir.create(recursive: true);

    final config = M3LocalBenchmarkConfig.fromEnvironment();
    final searchDirs = <String>[
      ...config.searchDirs,
      '${appSupportDir.path}/models',
      if (extDir != null) '${extDir.path}/models',
      ...LocalModelCatalog.defaultAndroidSearchDirs,
    ];

    final runner = M3LocalBenchmarkRunner(
      collector: collector,
      driver: const LlamadartRuntimeDriver(liteRtCacheDir: ':nocache'),
      candidates: candidates,
      prompts: prompts,
      config: M3LocalBenchmarkConfig(
        repetitions: config.repetitions,
        maxOutputTokens: config.maxOutputTokens,
        temperature: config.temperature,
        inferenceTimeout: config.inferenceTimeout,
        cooldownThresholdCelsius: config.cooldownThresholdCelsius,
        cooldownMaxWait: config.cooldownMaxWait,
        thermalCriticalCelsius: config.thermalCriticalCelsius,
        interRunGap: config.interRunGap,
        searchDirs: searchDirs,
        liteRtComputeOverride: config.liteRtComputeOverride,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          backgroundColor: const Color(0xFF0F172A),
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: AnimatedBuilder(
                animation: runner,
                builder: (context, _) {
                  final total = runner.totalSteps == 0 ? 1 : runner.totalSteps;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Text(
                        'AURAF M3 On-Device Tryouts',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Suite: $suite | Device: ${runner.deviceModel}',
                        style: const TextStyle(color: Color(0xFF94A3B8)),
                      ),
                      const SizedBox(height: 16),
                      LinearProgressIndicator(value: runner.completedSteps / total),
                      const SizedBox(height: 12),
                      Text(
                        '${runner.completedSteps} / ${runner.totalSteps} · ${runner.status}',
                        style: const TextStyle(color: Color(0xFF38BDF8)),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final runFuture = runner.runAll();
    while (runner.isRunning) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await tester.pump();
    }
    final rawRuns = await runFuture;
    expect(rawRuns.length, candidates.length * prompts.length * config.repetitions);

    final summaryRows = M3RawExporter.aggregateLocalCandidates(rawRuns);
    final rawCsv = M3RawExporter.toRawCsv(rawRuns);
    final rawJsonl = M3RawExporter.toJsonLines(rawRuns);
    final summaryCsv = M3RawExporter.toRankedCsv(summaryRows);

    final meta = <String, Object?>{
      'suite': suite,
      'device_model': runner.deviceModel,
      'candidates_count': candidates.length,
      'prompts_count': prompts.length,
      'repetitions': config.repetitions,
      'total_runs': rawRuns.length,
      'succeeded_runs': rawRuns.where((r) => r.succeeded && !r.disqualified).length,
      'disqualified_candidates':
          summaryRows.where((r) => r.disqualified).map((r) => r.candidateId).toList(),
      'search_dirs': searchDirs,
    };

    binding.reportData = <String, Object?>{
      'local_raw_runs_csv': rawCsv,
      'local_raw_runs_jsonl': rawJsonl,
      'local_summary_csv': summaryCsv,
      'local_run_meta_json': const JsonEncoder.withIndent('  ').convert(meta),
    };
    await tester.pump(const Duration(seconds: 1));
  }, timeout: Timeout.none);
}
