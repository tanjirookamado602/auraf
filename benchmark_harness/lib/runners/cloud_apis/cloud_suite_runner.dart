import 'dart:async';

import 'cloud_api_client.dart';
import 'cloud_pricing.dart';
import 'prompt_suite.dart';
import 'raw_run.dart';

/// Device telemetry for one run window. On a phone the harness implements
/// this with the M2 `RunTelemetryRecorder`; from a laptop there is none.
class ProbeReading {
  const ProbeReading({this.energyMah, this.peakMemoryMb, this.peakTempCelsius});

  final double? energyMah;
  final double? peakMemoryMb;
  final double? peakTempCelsius;
}

abstract interface class RunProbe {
  /// Called before each request (e.g. to wait for the thermal cool-down).
  Future<void> beforeRun();
  Future<void> start();
  Future<ProbeReading> stop();
}

/// Runs every candidate on every prompt of the suite, [repetitions] times.
///
/// Order: repetition → prompt → candidate, so providers are interleaved and
/// slow drift (network load, time of day, phone temperature) is spread over
/// all of them instead of biasing whichever runs last.
class CloudSuiteRunner {
  CloudSuiteRunner({
    required this.clients,
    required this.suite,
    required this.deviceModel,
    this.repetitions = 3,
    CloudPricing? pricing,
    this.probe,
    this.interRequestGap = const Duration(milliseconds: 300),
    this.thermalCriticalCelsius = 42.0,
    this.log,
  }) : pricing = pricing ?? CloudPricing() {
    if (repetitions < 1) throw ArgumentError.value(repetitions, 'repetitions');
  }

  final List<CloudApiClient> clients;
  final PromptSuite suite;
  final String deviceModel;
  final int repetitions;
  final CloudPricing pricing;
  final RunProbe? probe;
  final Duration interRequestGap;
  final double thermalCriticalCelsius;
  final void Function(String message)? log;

  bool _cancelled = false;
  void cancel() => _cancelled = true;

  int get totalRuns => clients.length * suite.prompts.length * repetitions;

  /// Runs the suite, calling [onRun] after every request. Returns all runs.
  Future<List<RawRun>> run({FutureOr<void> Function(RawRun run)? onRun}) async {
    final runs = <RawRun>[];
    var done = 0;
    for (var rep = 1; rep <= repetitions && !_cancelled; rep++) {
      for (final prompt in suite.prompts) {
        for (final client in clients) {
          if (_cancelled) break;
          final run = await _runOne(client, prompt, rep);
          runs.add(run);
          done++;
          log?.call('[$done/$totalRuns] ${run.candidateId} ${prompt.id} rep $rep: '
              '${run.status.wireName}'
              '${run.status == RunStatus.ok ? ' ttft=${run.ttftMs!.toStringAsFixed(0)}ms' : ' (${run.error})'}');
          await onRun?.call(run);
          await Future<void>.delayed(interRequestGap);
        }
      }
    }
    return runs;
  }

  Future<RawRun> _runOne(CloudApiClient client, SuitePrompt prompt, int rep) async {
    await probe?.beforeRun();
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    await probe?.start();
    late final CloudCompletion c;
    ProbeReading? reading;
    try {
      c = await client.complete(CloudRequest(
        userPrompt: prompt.prompt,
        systemPrompt: suite.systemPrompt,
        maxOutputTokens: prompt.maxOutputTokens,
        temperature: suite.temperature,
      ));
    } finally {
      reading = await probe?.stop();
    }

    var status = switch (c.status) {
      CompletionStatus.ok => RunStatus.ok,
      CompletionStatus.httpError => RunStatus.httpError,
      CompletionStatus.networkError => RunStatus.networkError,
      CompletionStatus.timeout => RunStatus.timeout,
      CompletionStatus.error => RunStatus.error,
    };
    var error = c.error;
    final temp = reading?.peakTempCelsius;
    if (status == RunStatus.ok && temp != null && temp > thermalCriticalCelsius) {
      status = RunStatus.thermalViolation;
      error = 'peak temperature ${temp.toStringAsFixed(1)} °C > $thermalCriticalCelsius °C';
    }
    final cost = c.promptTokens == null
        ? null
        : pricing.costUsd(client.providerId, client.modelId, c.promptTokens!,
            c.completionTokens ?? 0);
    if (cost == null && c.succeeded) {
      error = 'no price for ${client.providerId}/${client.modelId} '
          'or no usage returned; cost_usd left empty';
    }
    return RawRun(
      placement: 'cloud',
      runtimeOrProvider: client.providerId,
      modelId: client.modelId,
      quantization: 'none',
      deviceModel: deviceModel,
      promptId: prompt.id,
      repetition: rep,
      status: status,
      error: error,
      timestamp: timestamp,
      ttftMs: _round(c.ttftMs),
      totalLatencyMs: _round(c.totalLatencyMs),
      tokensPerSec: _round(c.tokensPerSec),
      promptTokens: c.promptTokens,
      completionTokens: c.completionTokens,
      energyMah: reading?.energyMah,
      peakMemoryMb: reading?.peakMemoryMb,
      peakTempCelsius: temp,
      costUsd: cost,
      responseText: c.text,
    );
  }

  static double _round(double v) => (v * 1000).roundToDouble() / 1000;
}
