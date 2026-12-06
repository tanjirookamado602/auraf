import 'dart:async';

import 'package:auraf/auraf_telemetry.dart';
import 'package:flutter/foundation.dart';

import 'local_inference_backend.dart';
import 'local_model_catalog.dart';
import 'local_runtime_driver.dart';
import 'm3_eval_prompt.dart';
import 'm3_raw_export.dart';

/// Configuration for executing Milestone 3 local model & runtime tryouts.
class M3LocalBenchmarkConfig {
  const M3LocalBenchmarkConfig({
    this.repetitions = 3,
    this.maxOutputTokens = 128,
    this.temperature = 0.0,
    this.inferenceTimeout = const Duration(seconds: 60),
    this.cooldownThresholdCelsius = 35.0,
    this.cooldownMaxWait = const Duration(seconds: 60),
    this.thermalCriticalCelsius = 42.0,
    this.interRunGap = const Duration(milliseconds: 250),
    this.searchDirs = const <String>[],
    this.liteRtComputeOverride,
  });

  factory M3LocalBenchmarkConfig.fromEnvironment() {
    const reps = int.fromEnvironment('AURAF_M3_REPS', defaultValue: 3);
    const maxOut = int.fromEnvironment('AURAF_M3_MAX_TOKENS', defaultValue: 128);
    const cooldown =
        String.fromEnvironment('AURAF_COOLDOWN_C', defaultValue: '35.0');
    const timeoutSec =
        int.fromEnvironment('AURAF_M3_TIMEOUT_S', defaultValue: 60);
    const customDir = String.fromEnvironment('AURAF_MODEL_DIR');
    const liteRtDev = String.fromEnvironment('AURAF_M3_LITERT_DEVICE');
    return M3LocalBenchmarkConfig(
      repetitions: reps,
      maxOutputTokens: maxOut,
      cooldownThresholdCelsius: double.tryParse(cooldown) ?? 35.0,
      inferenceTimeout: Duration(seconds: timeoutSec),
      searchDirs:
          customDir.trim().isNotEmpty ? <String>[customDir.trim()] : const [],
      liteRtComputeOverride: LocalComputeTarget.tryParse(liteRtDev),
    );
  }

  final int repetitions;
  final int maxOutputTokens;
  final double temperature;
  final Duration inferenceTimeout;
  final double cooldownThresholdCelsius;
  final Duration cooldownMaxWait;
  final double thermalCriticalCelsius;
  final Duration interRunGap;
  final List<String> searchDirs;
  final LocalComputeTarget? liteRtComputeOverride;
}

/// Runs all `(candidate, prompt, repetition)` combinations on real hardware
/// using M2's [DeviceStateCollector], [RunTelemetryRecorder], and [ThermalCooldown].
class M3LocalBenchmarkRunner extends ChangeNotifier {
  M3LocalBenchmarkRunner({
    required this.collector,
    required this.driver,
    required this.candidates,
    required this.prompts,
    M3LocalBenchmarkConfig? config,
  }) : config = config ?? M3LocalBenchmarkConfig.fromEnvironment();

  final DeviceStateCollector collector;
  final LocalRuntimeDriver driver;
  final List<LocalModelCandidate> candidates;
  final List<M3EvalPrompt> prompts;
  final M3LocalBenchmarkConfig config;

  final List<M3RawRunEntry> rawRuns = <M3RawRunEntry>[];
  String deviceModel = 'unknown';
  String status = 'Idle';
  int completedSteps = 0;
  bool isRunning = false;

  int get totalSteps => candidates.length * prompts.length * config.repetitions;

  Future<List<M3RawRunEntry>> runAll({
    Map<String, String> explicitPaths = const <String, String>{},
  }) async {
    if (isRunning) return List<M3RawRunEntry>.unmodifiable(rawRuns);
    isRunning = true;
    rawRuns.clear();
    completedSteps = 0;
    status = 'Inspecting device...';
    notifyListeners();

    try {
      try {
        final dev = await collector.describeDevice();
        deviceModel = dev.deviceModel;
      } catch (_) {
        deviceModel = 'unknown';
      }

      final cooldown = ThermalCooldown(
        collector,
        thresholdCelsius: config.cooldownThresholdCelsius,
        maxWait: config.cooldownMaxWait,
      );

      for (final rawCandidate in candidates) {
        final candidate = (rawCandidate.runtime == LocalRuntimeEngine.liteRtLm &&
                config.liteRtComputeOverride != null)
            ? rawCandidate.copyWith(computeDevice: config.liteRtComputeOverride)
            : rawCandidate;
        final backend = LocalRuntimeInferenceBackend(
          candidate: candidate,
          driver: driver,
          searchDirs: config.searchDirs,
          explicitModelPath: explicitPaths[candidate.candidateId],
          temperature: config.temperature,
          timeout: config.inferenceTimeout,
        );

        status = 'Loading ${candidate.candidateId}...';
        notifyListeners();

        String? loadErrorTag;
        String? loadErrorMessage;
        try {
          await backend.ensureLoaded();
        } on LocalRuntimeException catch (e) {
          loadErrorTag = e.tag;
          loadErrorMessage = e.message;
        } catch (e) {
          final lower = '$e'.toLowerCase();
          loadErrorTag = (lower.contains('memory') || lower.contains('oom'))
              ? 'oom'
              : 'load_failed';
          loadErrorMessage = '$e';
        }

        try {
          if (loadErrorTag != null) {
            // Candidate could not load (missing weights, OOM, unsupported).
            // Record disqualification cleanly without aborting remaining candidates.
            for (var rep = 1; rep <= config.repetitions; rep++) {
              for (final prompt in prompts) {
                rawRuns.add(
                  M3RawRunEntry(
                    candidateId: candidate.candidateId,
                    promptId: prompt.promptId,
                    repetition: rep,
                    runtime: candidate.runtime,
                    modelId: candidate.modelId,
                    quantization: candidate.quantization.wireName,
                    deviceModel: deviceModel,
                    ttftMs: 0.0,
                    totalLatencyMs: 0.0,
                    tokensPerSec: 0.0,
                    peakMemoryMb: 0.0,
                    energyMah: 0.0,
                    tempCelsius: 0.0,
                    promptTokens: prompt.targetTokens,
                    outputTokens: 0,
                    responseText: '',
                    succeeded: false,
                    disqualified: true,
                    notes: '$loadErrorTag: $loadErrorMessage',
                  ),
                );
                completedSteps++;
              }
            }
            notifyListeners();
            continue;
          }

          var candidateAborted = false;
          String abortNote = '';

          for (var rep = 1; rep <= config.repetitions; rep++) {
            for (final prompt in prompts) {
              if (candidateAborted) {
                rawRuns.add(
                  M3RawRunEntry(
                    candidateId: candidate.candidateId,
                    promptId: prompt.promptId,
                    repetition: rep,
                    runtime: candidate.runtime,
                    modelId: candidate.modelId,
                    quantization: candidate.quantization.wireName,
                    deviceModel: deviceModel,
                    ttftMs: 0.0,
                    totalLatencyMs: 0.0,
                    tokensPerSec: 0.0,
                    peakMemoryMb: 0.0,
                    energyMah: 0.0,
                    tempCelsius: 0.0,
                    promptTokens: prompt.targetTokens,
                    outputTokens: 0,
                    responseText: '',
                    succeeded: false,
                    disqualified: true,
                    notes: abortNote,
                  ),
                );
                completedSteps++;
                continue;
              }

              status = 'Cool-down check before ${candidate.candidateId}';
              notifyListeners();
              await cooldown.waitUntilCool(
                onWaiting: (temp, waited) {
                  status =
                      'Cooling ${temp.toStringAsFixed(1)} °C (${waited.inSeconds}s)';
                  notifyListeners();
                },
              );

              status =
                  'Running ${candidate.candidateId} · ${prompt.promptId} · rep $rep';
              notifyListeners();

              final recorder = RunTelemetryRecorder(collector);
              await recorder.start();
              late final LocalInferenceResult res;
              late final RunTelemetrySummary telemetry;
              try {
                final outCap = prompt.expectedResponseTokens < config.maxOutputTokens
                    ? prompt.expectedResponseTokens
                    : config.maxOutputTokens;
                res = await backend.generate(
                  prompt: prompt.promptText,
                  contextTokens: prompt.targetTokens,
                  outputTokens: outCap,
                );
              } finally {
                telemetry = await recorder.stop();
              }

              final thermalTripped =
                  telemetry.peakTempCelsius > config.thermalCriticalCelsius;
              final isDisqualified = res.disqualified || thermalTripped;
              final notes = <String>[
                if (res.runtimeBackendName != null) res.runtimeBackendName!,
                if (res.disqualificationTag != null) res.disqualificationTag!,
                if (thermalTripped) 'thermal_violation',
                if (res.failureReason != null) res.failureReason!,
              ].join('; ');

              if (thermalTripped ||
                  res.disqualificationTag == 'oom' ||
                  res.disqualificationTag == 'timeout') {
                candidateAborted = true;
                abortNote = notes;
              }

              rawRuns.add(
                M3RawRunEntry(
                  candidateId: candidate.candidateId,
                  promptId: prompt.promptId,
                  repetition: rep,
                  runtime: candidate.runtime,
                  modelId: candidate.modelId,
                  quantization: candidate.quantization.wireName,
                  deviceModel: deviceModel,
                  ttftMs: res.ttftMs,
                  totalLatencyMs: res.totalLatencyMs,
                  tokensPerSec: res.tokensPerSec,
                  peakMemoryMb: telemetry.peakMemoryMb,
                  energyMah: telemetry.energyMah,
                  tempCelsius: telemetry.peakTempCelsius,
                  promptTokens: res.promptTokens,
                  outputTokens: res.outputTokens,
                  responseText: res.generatedText,
                  succeeded: res.succeeded && !thermalTripped,
                  disqualified: isDisqualified,
                  notes: notes,
                ),
              );
              completedSteps++;
              notifyListeners();

              if (config.interRunGap > Duration.zero) {
                await Future<void>.delayed(config.interRunGap);
              }
            }
          }
        } finally {
          // Critical on mobile: release C++/GPU weights before loading next model.
          await backend.dispose();
        }
      }

      status = 'Finished ${rawRuns.length} local runs';
      return List<M3RawRunEntry>.unmodifiable(rawRuns);
    } finally {
      isRunning = false;
      notifyListeners();
    }
  }
}
