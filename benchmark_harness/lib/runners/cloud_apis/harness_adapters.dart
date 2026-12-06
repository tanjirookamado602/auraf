import 'package:auraf/auraf_telemetry.dart';

import '../../src/benchmark/inference_backends.dart';
import 'cloud_api_client.dart';
import 'cloud_suite_runner.dart';

/// [RunProbe] backed by the M2 State Collector: waits for the thermal
/// cool-down before each request and records energy, peak RSS and peak
/// temperature at 10 Hz while it runs. Use it when the suite runs on the
/// phone (integration_test/m3_cloud_suite_test.dart).
class CollectorRunProbe implements RunProbe {
  CollectorRunProbe(
    this.collector, {
    double cooldownThresholdCelsius = 35.0,
    Duration cooldownMaxWait = const Duration(seconds: 60),
  }) : _cooldown = ThermalCooldown(
          collector,
          thresholdCelsius: cooldownThresholdCelsius,
          maxWait: cooldownMaxWait,
        );

  final DeviceStateCollector collector;
  final ThermalCooldown _cooldown;
  RunTelemetryRecorder? _recorder;

  @override
  Future<void> beforeRun() => _cooldown.waitUntilCool();

  @override
  Future<void> start() async {
    _recorder = RunTelemetryRecorder(collector);
    await _recorder!.start();
  }

  @override
  Future<ProbeReading> stop() async {
    final summary = await _recorder!.stop();
    _recorder = null;
    return ProbeReading(
      // No sensor (emulator) or charging: report "not measured", not 0.
      energyMah: summary.energySource == EnergySource.unavailable || summary.chargingDuringRun
          ? null
          : summary.energyMah,
      peakMemoryMb: summary.peakMemoryMb,
      peakTempCelsius: summary.peakTempCelsius,
    );
  }
}

/// Lets a real cloud API stand in for the M2 `SimulatedCloudBackend`
/// behind the shared [InferenceBackend] interface (used from M6 on).
class CloudInferenceBackend implements InferenceBackend {
  CloudInferenceBackend(this.client, {this.systemPrompt, this.temperature = 0.0});

  final CloudApiClient client;
  final String? systemPrompt;
  final double temperature;

  @override
  Future<InferenceResult> generate({
    required String prompt,
    required int contextTokens,
    required int outputTokens,
  }) async {
    final c = await client.complete(CloudRequest(
      userPrompt: prompt,
      systemPrompt: systemPrompt,
      maxOutputTokens: outputTokens,
      temperature: temperature,
    ));
    return InferenceResult(
      ttftMs: c.ttftMs,
      totalLatencyMs: c.totalLatencyMs,
      outputTokens: c.completionTokens ?? 0,
      succeeded: c.succeeded,
      failureReason: c.error,
    );
  }
}
